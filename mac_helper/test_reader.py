import asyncio
import base64
import hashlib
import io
import json
import plistlib
import struct
import tempfile
import unittest
from pathlib import Path
from contextlib import asynccontextmanager
from types import SimpleNamespace
from unittest.mock import AsyncMock, patch

from PIL import Image
import reader
from reader import DeveloperDevice, MAGIC, installed_apps, write_index


class DeviceExportTests(unittest.IsolatedAsyncioTestCase):
    def test_bad_metadata_does_not_spoil_other_apps(self):
        records = [None, {}, {"CFBundleIdentifier": "dev.app", "CFBundleDisplayName": "🧭  Compass",
                              "INAlternativeAppNames": 123, "iTunesMetadata": b"bad"},
                   {"CFBundleIdentifier": "dev.test", "CFBundleDisplayName": " "},
                   {"CFBundleIdentifier": "dev.long", "CFBundleDisplayName": "x" * 4096,
                    "INAlternativeAppNames": [{"INAlternativeAppName": str(i)} for i in range(300)]}]
        layout = [[{"bundleIdentifier": "dev.test", "displayName": "来自桌面"}]]
        apps = {app["bundleID"]: app for app in installed_apps(records, layout)}
        self.assertEqual(apps["dev.app"]["name"], "🧭 Compass")
        self.assertEqual(apps["dev.test"]["name"], "来自桌面")
        self.assertLessEqual(len(apps["dev.long"]["aliases"]), 256)
        with self.assertRaises(ValueError):
            installed_apps([{"CFBundleIdentifier": "invalid\nid"}], [])

    async def test_mac_discovery_requires_pairing_and_prefers_usb(self):
        devices = [SimpleNamespace(serial=key, is_usb=usb, connection_type="USB" if usb else "Network")
                   for key, usb in [("one", False), ("two", False), ("one", True),
                                    ("untrusted", True), ("tablet", True), ("stale", False)]]

        @asynccontextmanager
        async def session(client):
            yield client

        async def connect(device, label):
            if device.serial == "stale":
                raise ConnectionResetError()
            product = "iPad" if device.serial == "tablet" else "iPhone17,2"
            return session(SimpleNamespace(paired=device.serial != "untrusted", all_values={"ProductType": product}))

        with patch.object(reader, "list_devices", AsyncMock(return_value=devices)), \
                patch.object(reader, "connect", connect):
            self.assertEqual(await reader.run(None, None), [
                {"id": "one", "name": "iPhone", "connection": "USB"},
                {"id": "two", "name": "iPhone", "connection": "Network"}])
            with self.assertRaisesRegex(ValueError, "信任"):
                await reader.run("untrusted", None)

    async def test_mac_default_uses_real_fallback_and_rejects_all_placeholders(self):
        def icon(color):
            data = io.BytesIO()
            Image.new("RGB", (192, 192), color).save(data, "PNG")
            return data.getvalue()

        @asynccontextmanager
        async def session(client):
            yield client

        device = SimpleNamespace(serial="one", is_usb=True, connection_type="USB")
        fallback = AsyncMock(side_effect=lambda key: icon("green") if key == "extra" else None)

        @asynccontextmanager
        async def supplement(serial):
            self.assertEqual(serial, device.serial)
            yield [{"CFBundleIdentifier": "extra", "CFBundleDisplayName": "Extra"}], fallback

        phone = SimpleNamespace(paired=True, all_values={"ProductType": "iPhone"})
        apps = SimpleNamespace(browse=AsyncMock(return_value=[{"CFBundleIdentifier": "main"}]))
        spring = SimpleNamespace(get_icon_state=AsyncMock(return_value=[]),
                                 get_icon_pngdata=AsyncMock(return_value=icon("gray")))
        with patch.object(reader, "list_devices", AsyncMock(return_value=[device])), \
                patch.object(reader, "connect", AsyncMock(return_value=session(phone))), \
                patch.object(reader, "InstallationProxyService", return_value=session(apps)), \
                patch.object(reader, "SpringBoardServicesService", side_effect=lambda _: session(spring)), \
                tempfile.TemporaryDirectory() as directory:
            target = Path(directory, "device.stackcoveindex")
            result = await reader.run("one", target, supplement=supplement)
            self.assertEqual(result["icons"], 1)
            self.assertEqual(result["missing"], [{"name": "main", "bundleID": "main"}])
            self.assertTrue(result["usedDeveloperInventory"])
            original = target.read_bytes()
            fallback.side_effect = None
            fallback.return_value = None
            with patch.object(reader, "connect", AsyncMock(return_value=session(phone))), \
                    patch.object(reader, "InstallationProxyService", return_value=session(apps)):
                with self.assertRaisesRegex(ValueError, "没有返回可用图标"):
                    await reader.run("one", target, supplement=supplement)
            self.assertEqual(target.read_bytes(), original)
            self.assertEqual(list(target.parent.iterdir()), [target])

    async def test_changed_payload_cannot_replace_previous_index(self):
        data = io.BytesIO()
        Image.new("RGB", (192, 192), "blue").save(data, "PNG")

        def corrupt(source, dest):
            payload = bytearray(source.read())
            payload[-1] ^= 1
            dest.write(payload)

        with tempfile.TemporaryDirectory() as directory, patch.object(reader.shutil, "copyfileobj", corrupt):
            target = Path(directory, "existing.stackcoveindex")
            target.write_bytes(b"original")
            with self.assertRaisesRegex(ValueError, "校验失败"):
                await write_index([{"bundleID": "a"}], AsyncMock(return_value=data.getvalue()), target)
            self.assertEqual(target.read_bytes(), b"original")
            self.assertEqual(list(target.parent.iterdir()), [target])

    async def test_cancellation_at_last_progress_callback_cannot_commit(self):
        data = io.BytesIO()
        Image.new("RGB", (192, 192), "blue").save(data, "PNG")
        with tempfile.TemporaryDirectory() as directory:
            file = Path(directory, "file")
            file.write_bytes(b"original")
            task = asyncio.create_task(write_index([{"bundleID": "a"}], AsyncMock(return_value=data.getvalue()),
                                                   file, progress=lambda *_: asyncio.current_task().cancel()))
            with self.assertRaises(asyncio.CancelledError):
                await task
            self.assertEqual(file.read_bytes(), b"original")

    def test_coredevice_only_app_and_alias_survive_the_merge(self):
        device = DeveloperDevice("paired-phone")
        device.tool = "devicectl"

        def respond(args, **kwargs):
            self.assertIn("--include-all-apps", args)
            self.assertEqual(args[args.index("--device") + 1], device.device)
            path = Path(args[args.index("--json-output") + 1])
            path.write_text(json.dumps({"result": {"apps": [
                {"bundleIdentifier": "one.existing", "name": "Localized name"},
                {"bundleIdentifier": "one.additional", "name": "Another app", "url": "private"},
            ]}}))

        with patch("reader.subprocess.run", side_effect=respond):
            extra = device.app_records()
        original = [{"CFBundleIdentifier": "one.existing", "CFBundleDisplayName": "Existing"},
                    {"CFBundleIdentifier": "dev.local", "CFBundleDisplayName": "Debug"}]
        apps = {a["bundleID"]: a for a in installed_apps(original + extra, [])}
        self.assertEqual(set(apps), {"one.existing", "one.additional", "dev.local"})
        self.assertEqual(apps["one.existing"]["name"], "Existing")
        self.assertEqual(apps["one.existing"]["aliases"], ["Localized name"])
        self.assertEqual(apps["one.additional"], {"bundleID": "one.additional", "name": "Another app", "aliases": []})

    def test_optional_inventory_is_unavailable_without_tool_or_valid_output(self):
        device = DeveloperDevice("paired-phone")
        device.tool = None
        self.assertIsNone(device.app_records())
        device.tool = "devicectl"
        with patch("reader.subprocess.run", side_effect=OSError):
            self.assertIsNone(device.app_records())
        with patch("reader.subprocess.run"):
            self.assertIsNone(device.app_records())

    async def test_all_detected_apps_keep_identity_aliases_and_icon_boundaries(self):
        records = [
            {"CFBundleIdentifier": "dev.one", "CFBundleDisplayName": "English", "CFBundleName": "Internal",
             "iTunesMetadata": plistlib.dumps({"itemName": "Product", "private": "do not export"})},
            {"CFBundleIdentifier": "dev.two", "SBAppTags": ["hidden"]},
            {"CFBundleIdentifier": "dev.three", "CFBundleDisplayName": "Third"},
            {"CFBundleIdentifier": "dev.one", "CFBundleDisplayName": "One"},
            {"CFBundleIdentifier": "dev.extension", "CFBundlePackageType": "XPC!"},
        ]
        layout = [[{"iconLists": [[{"displayIdentifier": "dev.one", "displayName": "本地名称"},
                                   {"displayIdentifier": "never.installed", "displayName": "Other"}]]}]]
        apps = installed_apps(records, layout)
        self.assertEqual({a["bundleID"] for a in apps}, {"dev.one", "dev.two", "dev.three"})
        self.assertEqual(apps[0]["aliases"], sorted(["Internal", "Product", "One", "本地名称"]))
        original = io.BytesIO()
        Image.new("RGB", (500, 500), "green").save(original, format="PNG")
        calls = []

        async def read(bundle):
            calls.append(bundle)
            return {"dev.one": original.getvalue(), "dev.two": None, "dev.three": b"corrupt"}[bundle]

        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "export"
            fallback_calls = []

            async def fallback(bundle):
                fallback_calls.append(bundle)
                return original.getvalue() if bundle == "dev.three" else None

            self.assertEqual(await write_index(apps, read, output, fallback), {"apps": 3, "icons": 2})
            self.assertEqual(fallback_calls, ["dev.three", "dev.two"])
            self.assertEqual(calls, [app["bundleID"] for app in apps])
            with output.open("rb") as f:
                self.assertEqual(f.read(len(MAGIC)), MAGIC)
                length, = struct.unpack(">I", f.read(4))
                manifest = f.read(length)
                self.assertNotIn(b"do not export", manifest)
                document = json.loads(manifest)
                self.assertEqual(base64.b64decode(document["iconDataSHA256"]),
                                 hashlib.sha256(output.read_bytes()[f.tell():]).digest())
                entries = document["apps"]
                for entry in entries:
                    if entry["iconBytes"]:
                        icon = Image.open(io.BytesIO(f.read(entry["iconBytes"])))
                        self.assertEqual(icon.size, (192, 192))
                    elif entry["bundleID"] == "dev.two":
                        self.assertEqual(entry["name"], "dev.two")
                self.assertEqual(f.read(), b"")
