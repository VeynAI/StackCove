"""Export installed app identities and device-supplied icons over an existing pairing."""
import argparse
import asyncio
import base64
import hashlib
import io
import json
import plistlib
import shutil
import struct
import subprocess
import sys
import tempfile
import unicodedata
import uuid
from contextlib import AsyncExitStack, asynccontextmanager
from functools import cached_property
from pathlib import Path

from PIL import Image, UnidentifiedImageError
from pymobiledevice3.exceptions import ConnectionTerminatedError, InvalidServiceError, StartServiceError
from pymobiledevice3.lockdown import create_using_usbmux
from pymobiledevice3.services.installation_proxy import InstallationProxyService
from pymobiledevice3.services.springboard import SpringBoardServicesService
from pymobiledevice3.usbmux import list_devices

FORMAT = "com.stevefang.stackcove.icon-index"
MAGIC = b"SCICON2\n"
ATTRS = ["CFBundleIdentifier", "CFBundleDisplayName", "CFBundleName", "CFBundlePackageType",
         "INAlternativeAppNames", "iTunesMetadata"]


def _label(value):
    if not isinstance(value, str):
        return None
    value = " ".join(value.split())
    # Keep the offline reader's name and alias limits in sync with the iPhone.
    try:
        normalized = unicodedata.normalize("NFC", value.casefold()).encode()
    except UnicodeError:
        return None
    return value if 0 < len(normalized) <= 2048 else None


def installed_apps(records, layout):
    apps = {}
    for app in records:
        if not isinstance(app, dict):
            continue
        bundle = app.get("CFBundleIdentifier")
        if not isinstance(bundle, str) or not bundle or app.get("CFBundlePackageType", "APPL") != "APPL":
            continue
        if (len(bundle.encode()) > 1024 or not bundle.strip() or
                any(unicodedata.category(c) in {"Cc", "Cf"} for c in bundle)):
            raise ValueError("有无法用于索引的 App 标识，已保留原文件。")
        entry = apps.setdefault(bundle, {"bundleID": bundle, "name": bundle, "aliases": set()})
        meta = app.get("iTunesMetadata")
        if isinstance(meta, bytes):
            try:
                meta = plistlib.loads(meta)
            except (ValueError, plistlib.InvalidFileException):
                meta = None
        labels = [app.get("CFBundleDisplayName"), app.get("CFBundleName")]
        if isinstance(meta, dict):
            labels += [meta.get("itemName"), meta.get("bundleDisplayName")]
        alternatives = app.get("INAlternativeAppNames")
        if isinstance(alternatives, list):
            labels += [v.get("INAlternativeAppName") for v in alternatives if isinstance(v, dict)]
        for name in map(_label, labels):
            if name:
                entry["aliases"].add(name)
                if entry["name"] == bundle:
                    entry["name"] = name

    def visit(item):
        if isinstance(item, list):
            for child in item:
                visit(child)
        elif isinstance(item, dict):
            bundle = item.get("displayIdentifier") or item.get("bundleIdentifier")
            name = _label(item.get("displayName"))
            if isinstance(bundle, str) and bundle in apps and name:
                if apps[bundle]["name"] == bundle:
                    apps[bundle]["name"] = name
                apps[bundle]["aliases"].add(name)
            visit(item.get("iconLists"))

    visit(layout)
    for entry in apps.values():
        entry["aliases"] = sorted(entry["aliases"] - {entry["name"]})[:256]
    return sorted(apps.values(), key=lambda app: app["bundleID"])


def icon_png(data):
    if not isinstance(data, (bytes, bytearray)) or not data:
        return b""
    try:
        with Image.open(io.BytesIO(data), formats=["PNG"]) as image:
            if max(image.size) > 4096 or min(image.size) < 1:
                return b""
            image.thumbnail((192, 192), Image.Resampling.LANCZOS)
            out = io.BytesIO()
            raster = image.convert("RGBA")
            raster.info.clear()
            raster.save(out, format="PNG", compress_level=3)
            return out.getvalue()
    except (UnidentifiedImageError, OSError, ValueError, Image.DecompressionBombError):
        return b""


class DeveloperDevice:
    """Optional second inventory and icon source for the same paired iPhone."""

    def __init__(self, device):
        self.device = device

    @cached_property
    def tool(self):
        try:
            # Avoid xcrun's installer prompt on a Mac without developer tools.
            if subprocess.run(["/usr/bin/xcode-select", "-p"], capture_output=True, timeout=4).returncode:
                return None
            result = subprocess.run(["/usr/bin/xcrun", "--find", "devicectl"], capture_output=True,
                                    text=True, timeout=5, check=True)
            path = result.stdout.strip()
            if not path:
                return None
            subprocess.run([path, "device", "info", "details", "--device", self.device, "--timeout", "6"],
                           capture_output=True, timeout=9, check=True)
            return path
        except (OSError, subprocess.SubprocessError):
            return None

    def app_records(self):
        if not self.tool:
            return None
        try:
            with tempfile.TemporaryDirectory() as scratch:
                path = Path(scratch) / "apps.json"
                subprocess.run([self.tool, "device", "info", "apps", "--device", self.device, "--include-all-apps",
                                "--json-output", str(path), "--timeout", "20"],
                               capture_output=True, timeout=25, check=True)
                apps = json.loads(path.read_bytes())["result"]["apps"]
                if not isinstance(apps, list):
                    return None
                return [{"CFBundleIdentifier": app.get("bundleIdentifier"), "CFBundleDisplayName": app.get("name")}
                        for app in apps if isinstance(app, dict)]
        except (OSError, subprocess.SubprocessError, ValueError, KeyError, TypeError):
            return None

    def _read_icon(self, bundle):
        try:
            if not self.tool:
                return None
            with tempfile.TemporaryDirectory() as scratch:
                path = Path(scratch) / "device.png"
                result = subprocess.run([self.tool, "device", "info", "appIcon", "--device", self.device,
                                         "--app-bundle-id", bundle, "--allow-placeholder", "false", "--width", "192",
                                         "--height", "192", "--destination", str(path), "--timeout", "6"],
                                        capture_output=True, timeout=9)
                return path.read_bytes() if result.returncode == 0 and path.is_file() else None
        except (OSError, subprocess.TimeoutExpired):
            return None

    async def read_icon(self, bundle):
        return await asyncio.to_thread(self._read_icon, bundle)


def icon_fingerprint(data):
    if not isinstance(data, (bytes, bytearray)) or not data:
        return None
    try:
        with Image.open(io.BytesIO(data), formats=["PNG"]) as image:
            if min(image.size) < 1 or max(image.size) > 4096:
                return None
            return image.size, hashlib.sha256(image.convert("RGBA").tobytes()).digest()
    except (UnidentifiedImageError, OSError, ValueError, Image.DecompressionBombError):
        return None


async def device_artwork_reader(read_icon):
    # Identify this device's missing-icon response using two independent, nonexistent IDs.
    # Dimensions and full-resolution pixels must match. PNG metadata is immaterial.
    sample = await read_icon(f"invalid.stackcove.{uuid.uuid4().hex}")
    missing = icon_fingerprint(sample)
    if missing is None or missing != icon_fingerprint(await read_icon(f"invalid.stackcove.{uuid.uuid4().hex}")):
        return read_icon

    async def read_real_icon(bundle):
        data = await read_icon(bundle)
        return None if data == sample or icon_fingerprint(data) == missing else data

    return read_real_icon


async def write_index(apps, read_icon, output, fallback_icon=None, *, progress=None, require_icons=False):
    if not apps:
        raise ValueError("未读到 App。请解锁 iPhone，确认信任，再试一次。")
    if len(apps) > 10_000:
        raise ValueError("应用记录超过文件格式上限。")
    with tempfile.TemporaryFile() as images:
        count = 0
        icon_data = hashlib.sha256()
        for position, app in enumerate(apps, 1):
            # Some local readers return immediately. Yield so a user cancellation
            # can still interrupt a sequence of cache hits or missing entries.
            if position % 8 == 0:
                await asyncio.sleep(0)
            png = icon_png(await read_icon(app["bundleID"]))
            if not png and fallback_icon is not None:
                png = icon_png(await fallback_icon(app["bundleID"]))
            app["iconBytes"] = len(png)
            images.write(png)
            icon_data.update(png)
            count += bool(png)
            if progress:
                progress(position, len(apps), count)
        if require_icons and not count:
            raise ValueError("iPhone 没有返回可用图标。请解锁后重试。")
        manifest = json.dumps({
            "format": FORMAT, "version": 2, "apps": apps,
            "iconDataSHA256": base64.b64encode(icon_data.digest()).decode("ascii"),
        }, ensure_ascii=False, separators=(",", ":")).encode()
        if len(manifest) > 16 * 1024 * 1024:
            raise ValueError("应用索引目录过大。")
        await asyncio.sleep(0)
        header = MAGIC + struct.pack(">I", len(manifest)) + manifest
        size = images.tell()
        images.seek(0)
        with tempfile.NamedTemporaryFile(dir=output.parent, delete=False) as dest:
            temporary = Path(dest.name)
        try:
            with temporary.open("w+b") as dest:
                dest.write(header)
                shutil.copyfileobj(images, dest)
                written = dest.tell()
                dest.seek(0)
                if (written != len(header) + size or dest.read(len(header)) != header
                        or hashlib.file_digest(dest, "sha256").digest() != icon_data.digest()):
                    raise ValueError("图标索引写入校验失败，已保留原文件。")
            await asyncio.sleep(0)
            temporary.replace(output)
        finally:
            temporary.unlink(missing_ok=True)
    return {"apps": len(apps), "icons": count}


async def connect(device, label="StackCove Mac"):
    return await create_using_usbmux(serial=device.serial, connection_type=device.connection_type,
                                     autopair=False, label=label)


@asynccontextmanager
async def mac_supplement(serial):
    developer = DeveloperDevice(serial)
    yield await asyncio.to_thread(developer.app_records), developer.read_icon


async def run(serial, output, *, supplement=mac_supplement, usb_only=False, label="StackCove Mac",
              progress=None, require_icons=True, detect_placeholder=True):
    devices = {}
    for device in await list_devices():
        if usb_only and not device.is_usb:
            continue
        if device.serial not in devices or device.is_usb:
            devices[device.serial] = device
    if serial is None:
        # A sleeping wireless device should not hold up a reachable USB phone.
        limit = asyncio.Semaphore(4)

        async def inspect(device):
            async with limit:
                try:
                    async with asyncio.timeout(8):
                        async with await connect(device, label) as client:
                            if client.paired and str(client.all_values.get("ProductType", "")).startswith("iPhone"):
                                return {"id": device.serial, "name": client.all_values.get("DeviceName") or "iPhone",
                                        "connection": device.connection_type}
                except Exception:
                    return None
                return None

        found = await asyncio.gather(*(inspect(device) for device in devices.values()))
        return [item for item in found if item]
    if serial not in devices:
        if usb_only:
            raise ValueError("iPhone 已断开。请重新通过 USB 连接并刷新。")
        raise ValueError("iPhone 已断开。请连接 USB 或已启用无线同步的局域网，再刷新。")
    async with await asyncio.wait_for(connect(devices[serial], label), 20) as client:
        if not client.paired:
            host = "「Apple 设备」" if usb_only else "访达"
            raise ValueError(f"请在{host}和 iPhone 上完成信任，再刷新。")
        if not str(client.all_values.get("ProductType", "")).startswith("iPhone"):
            raise ValueError("请选择 iPhone。")
        async with InstallationProxyService(client) as service:
            records = await asyncio.wait_for(service.browse(attributes=ATTRS), 60)
        # Some OS versions omit the layout or its labels. Use a separate connection
        # so a failed layout request cannot consume a subsequent icon response.
        try:
            async with SpringBoardServicesService(client) as springboard:
                layout = await asyncio.wait_for(springboard.get_icon_state(), 12)
        except Exception:
            layout = []
        async with supplement(serial) as (extra_records, fallback_icon), AsyncExitStack() as channels:
            if extra_records:
                records.extend(extra_records)
            apps = installed_apps(records, layout)
            service = None
            service_unavailable = False

            async def read_icon(bundle):
                nonlocal service, service_unavailable
                if service_unavailable:
                    return None
                for attempt in range(2):
                    if service is None:
                        try:
                            service = await asyncio.wait_for(channels.enter_async_context(SpringBoardServicesService(client)), 15)
                        except (StartServiceError, InvalidServiceError):
                            await asyncio.wait_for(client.get_value(key="ProductType"), 8)
                            service_unavailable = True
                            return None
                    try:
                        return await asyncio.wait_for(service.get_icon_pngdata(bundle), 15)
                    except (TimeoutError, OSError, ConnectionTerminatedError):
                        # Never reuse a channel with an outstanding or partial response.
                        await channels.aclose()
                        service = None
                        if attempt:
                            # A reachable phone with one unreadable icon can still export the rest.
                            await asyncio.wait_for(client.get_value(key="ProductType"), 8)
                            return None

            primary = await device_artwork_reader(read_icon) if detect_placeholder else read_icon
            result = await write_index(apps, primary, output, fallback_icon, progress=progress,
                                       require_icons=require_icons)
            result["missing"] = [{"name": app["name"], "bundleID": app["bundleID"]}
                                 for app in apps if not app["iconBytes"]]
            result["usedDeveloperInventory"] = bool(extra_records)
            return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--device")
    parser.add_argument("--output", type=Path)
    parser.add_argument("--progress", action="store_true", help="stream JSON progress before the final result")
    args = parser.parse_args()
    if bool(args.device) != bool(args.output):
        parser.error("--device and --output must be specified together")
    try:
        def report(done, total, icons):
            if done == 1 or done == total or done % 8 == 0:
                print(json.dumps({"progress": {"done": done, "total": total, "icons": icons}}), flush=True)
        task = run(args.device, args.output, progress=report if args.progress else None)
        print(json.dumps(asyncio.run(task if args.device else asyncio.wait_for(task, 35)), ensure_ascii=False))
    except Exception as error:
        print(str(error) or type(error).__name__, file=sys.stderr)
        sys.exit(1)
