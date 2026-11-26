"""USB export for StackCove Windows. All device sessions are read-only."""
import asyncio
import sys
from contextlib import AsyncExitStack, asynccontextmanager
from pathlib import Path

from pymobiledevice3.exceptions import CoreDeviceError, PyMobileDevice3Exception
from pymobiledevice3.remote.core_device.app_service import AppServiceService
from pymobiledevice3.remote.core_device.icon_service import IconService
from pymobiledevice3.remote.userspace_tunnel import UserspaceRsdTunnel

# The source checkout and the Windows distribution preserve the same layout.
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "mac_helper"))
from reader import run

DEVICE_ERRORS = (PyMobileDevice3Exception, OSError, EOFError, asyncio.IncompleteReadError)


def app_records(payload):
    if isinstance(payload, dict):
        payload = payload.get("apps", [])
    if not isinstance(payload, list):
        return []
    records = []
    for app in payload:
        if not isinstance(app, dict):
            continue
        bundle = app.get("bundleIdentifier") or app.get("CFBundleIdentifier")
        if isinstance(bundle, str) and bundle:
            records.append({"CFBundleIdentifier": bundle,
                            "CFBundleDisplayName": app.get("name") or app.get("displayName") or app.get("CFBundleDisplayName")})
    return records


@asynccontextmanager
async def windows_supplement(serial):
    """Use developer services only when offered by this same paired phone."""
    async with AsyncExitStack() as sessions:
        records = []
        icons = None
        try:
            tunnel = UserspaceRsdTunnel(serial=serial, autopair=False, remotepairing_fallback=False)
            rsd = await asyncio.wait_for(sessions.enter_async_context(tunnel), 18)
            if rsd.udid != serial:
                raise ValueError("补充清单的设备标识与所选 iPhone 不一致。")
            try:
                async with asyncio.timeout(25):
                    async with AppServiceService(rsd) as apps:
                        records = app_records(await apps.list_apps())
            except DEVICE_ERRORS:
                pass
            icons = await asyncio.wait_for(sessions.enter_async_context(IconService(rsd)), 8)
        except DEVICE_ERRORS:
            pass

        async def fetch(bundle):
            nonlocal icons
            if icons is None:
                return None
            try:
                icon = await asyncio.wait_for(icons.fetch_icon(bundle_identifier=bundle, width=192,
                                                               height=192, scale=1, allow_placeholder=False), 8)
                return None if icon.is_placeholder else icon.png_data
            except CoreDeviceError:
                return None
            except DEVICE_ERRORS:
                # Do not reuse a channel with a timed-out or partial response.
                icons = None
                return None

        yield records, fetch


async def devices():
    try:
        return await asyncio.wait_for(run(None, None, usb_only=True, label="StackCove Windows"), 35)
    except DEVICE_ERRORS as error:
        raise RuntimeError("无法连接 Apple 移动设备服务。请安装或打开「Apple 设备」，确认能看到 iPhone 后刷新。") from error


async def export(serial, destination, progress=None):
    return await run(serial, destination, supplement=windows_supplement, usb_only=True,
                     label="StackCove Windows", progress=progress, require_icons=True, detect_placeholder=True)
