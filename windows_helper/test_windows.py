import asyncio
import base64
import hashlib
import io
import json
import struct
import tempfile
import unittest
from contextlib import asynccontextmanager
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import AsyncMock, patch

from PIL import Image
from PIL.PngImagePlugin import PngInfo
import backend
import reader


@asynccontextmanager
async def session(value):
    yield value


def phone(serial="test", **overrides):
    values = {"serial": serial, "is_usb": True, "connection_type": "USB"}
    return SimpleNamespace(**(values | overrides))


class WindowsExportTests(unittest.IsolatedAsyncioTestCase):
    async def test_device_specific_missing_artwork_is_filtered_without_deduplicating_real_icons(self):
        def picture(color, note):
            data = io.BytesIO()
            metadata = PngInfo()
            metadata.add_text("note", note)
            Image.new("RGB", (30, 30), color).save(data, "PNG", pnginfo=metadata)
            return data.getvalue()

        probes = []
        shared_real = picture("blue", "legitimate shared icon")
        async def fetch(bundle):
            if bundle.startswith("invalid.stackcove."):
                probes.append(bundle)
                return picture("gray", bundle)
            return picture("gray", "same pixels, different encoding") if bundle == "missing" else shared_real

        read = await reader.device_artwork_reader(fetch)
        self.assertEqual(len(set(probes)), 2)
        self.assertIsNone(await read("missing"))
        self.assertEqual(await read("real.a"), shared_real)
        self.assertEqual(await read("real.b"), shared_real)
        changing = AsyncMock(side_effect=[picture("gray", ""), shared_real, shared_real])
        unchecked = await reader.device_artwork_reader(changing)
        self.assertEqual(await unchecked("real"), shared_real)

    async def test_discovery_filters_network_untrusted_and_ipad(self):
        async def connect(device, label):
            self.assertEqual(label, "StackCove Windows")
            return session(SimpleNamespace(paired=device.serial != "untrusted",
                all_values={"ProductType": "iPad8,1" if device.serial == "ipad" else "iPhone",
                            "DeviceName": "测试机"}))
        devices = [phone("ok"), phone("ipad"), phone("untrusted"), phone("lan", is_usb=False)]
        with patch.object(reader, "list_devices", AsyncMock(return_value=devices)), patch.object(reader, "connect", connect):
            self.assertEqual(await backend.devices(), [{"id": "ok", "name": "测试机", "connection": "USB"}])

    async def test_selected_device_full_export_merges_second_source_and_rejects_placeholders(self):
        data = io.BytesIO()
        Image.new("RGBA", (200, 200), "teal").save(data, "PNG")
        png = data.getvalue()
        spring = SimpleNamespace(get_icon_state=AsyncMock(return_value=[]),
                                 get_icon_pngdata=AsyncMock(side_effect=lambda key: png if key == "one" else None))
        client = SimpleNamespace(paired=True, all_values={"ProductType": "iPhone"})
        apps = SimpleNamespace(browse=AsyncMock(return_value=[{"CFBundleIdentifier": "one", "CFBundleName": "认证"}]))
        extra = [{"bundleIdentifier": "two", "name": "认证"}, {"bundleIdentifier": "three", "name": "无图"}]
        async def fetch(bundle_identifier, **args):
            self.assertFalse(args["allow_placeholder"])
            return SimpleNamespace(is_placeholder=bundle_identifier == "three", png_data=png)
        with patch.object(reader, "list_devices", AsyncMock(return_value=[phone()])), \
             patch.object(reader, "connect", AsyncMock(return_value=session(client))), \
             patch.object(reader, "InstallationProxyService", return_value=session(apps)), \
             patch.object(reader, "SpringBoardServicesService", side_effect=lambda _: session(spring)), \
             patch.object(backend, "UserspaceRsdTunnel", return_value=session(phone_rsd := SimpleNamespace(udid="test"))) as tunnel, \
             patch.object(backend, "AppServiceService", return_value=session(SimpleNamespace(list_apps=AsyncMock(return_value=extra)))), \
             patch.object(backend, "IconService", return_value=session(SimpleNamespace(fetch_icon=fetch))) as icons, \
             tempfile.TemporaryDirectory() as folder:
            dest = Path(folder, "新索引.stackcoveindex")
            steps = []
            result = await backend.export("test", dest, lambda *values: steps.append(values))
            self.assertEqual(result, {"apps": 3, "icons": 2, "usedDeveloperInventory": True,
                                      "missing": [{"name": "无图", "bundleID": "three"}]})
            self.assertEqual(steps[-1], (3, 3, 2))
            tunnel.assert_called_once_with(serial="test", autopair=False, remotepairing_fallback=False)
            icons.assert_called_once_with(phone_rsd)
            with dest.open("rb") as index:
                self.assertEqual(index.read(8), reader.MAGIC)
                manifest = json.loads(index.read(struct.unpack(">I", index.read(4))[0]))
                self.assertEqual(base64.b64decode(manifest["iconDataSHA256"]),
                                 hashlib.sha256(dest.read_bytes()[index.tell():]).digest())
                items = manifest["apps"]
                self.assertEqual([item["name"] for item in items].count("认证"), 2)
                for item in items:
                    image = index.read(item["iconBytes"])
                    if item["bundleID"] == "three":
                        self.assertFalse(image)
                    else:
                        self.assertEqual(Image.open(io.BytesIO(image)).size, (192, 192))
                self.assertEqual(index.read(), b"")

    async def test_optional_service_unavailable_and_wrong_device(self):
        @asynccontextmanager
        async def offline(**kwargs):
            raise ConnectionError("service unavailable")
            yield
        with patch.object(backend, "UserspaceRsdTunnel", offline):
            async with backend.windows_supplement("target") as (records, fetch):
                self.assertFalse(records)
                self.assertIsNone(await fetch("app"))
        with patch.object(backend, "UserspaceRsdTunnel", return_value=session(SimpleNamespace(udid="other"))):
            with self.assertRaisesRegex(ValueError, "不一致"):
                async with backend.windows_supplement("target"):
                    self.fail("wrong iPhone")

    async def test_failed_or_empty_read_preserves_previous_file(self):
        with tempfile.TemporaryDirectory() as folder:
            dest = Path(folder, "existing.stackcoveindex")
            dest.write_bytes(b"previous")
            for read, error in [(AsyncMock(return_value=None), ValueError),
                                (AsyncMock(side_effect=ConnectionError), ConnectionError),
                                (AsyncMock(side_effect=asyncio.CancelledError), asyncio.CancelledError)]:
                with self.assertRaises(error):
                    await reader.write_index([{"bundleID": "one"}], read, dest, require_icons=True)
                self.assertEqual(dest.read_bytes(), b"previous")
                self.assertEqual(list(Path(folder).iterdir()), [dest])


class WindowCancellationTests(unittest.TestCase):
    def test_stop_during_read_preserves_file_and_can_retry(self):
        from concurrent.futures import ThreadPoolExecutor
        import main
        import threading

        entered = threading.Event()

        async def job(serial, staging, report):
            staging.write_bytes(b"staged")
            report(1, 2, 1)
            entered.set()
            await asyncio.wait_for(asyncio.Event().wait(), 6)

        async def successful(serial, staging, report):
            staging.write_bytes(b"complete")
            return {"apps": 2, "icons": 1, "usedDeveloperInventory": False,
                    "missing": [{"name": "Unknown", "bundleID": "other.app"}]}

        with tempfile.TemporaryDirectory() as folder, patch.dict("sys.modules", {
                "webview": SimpleNamespace(FileDialog=SimpleNamespace(SAVE=1))}):
            destination = Path(folder, "Example.stackcoveindex")
            destination.write_bytes(b"original")
            emitted = []
            actions = main.DeviceActions()
            actions._devices = {"paired"}
            actions._window = SimpleNamespace(create_file_dialog=lambda *a, **k: [str(destination)],
                                               run_js=emitted.append)
            self.assertFalse(actions.cancel_export("unknown"))
            with patch.object(backend, "export", job), ThreadPoolExecutor(max_workers=1) as worker:
                result = worker.submit(actions.export_index, "paired", "1")
                self.assertTrue(entered.wait(timeout=5))
                self.assertFalse(actions.cancel_export("0"))
                self.assertTrue(actions.cancel_export("1"))
                self.assertIsNone(result.result(timeout=5))
            self.assertEqual(destination.read_bytes(), b"original")
            self.assertEqual(list(Path(folder).iterdir()), [destination])
            self.assertIsNone(actions._saved)
            self.assertIn('"token": "1"', emitted[-1])
            with patch.object(backend, "export", successful):
                result = actions.export_index("paired", "2")
                self.assertEqual(result["filename"], destination.name)
                self.assertEqual(result["missing"][0]["name"], "Unknown")
                self.assertFalse(actions.cancel_export("2"))
                self.assertEqual(destination.read_bytes(), b"complete")
                self.assertEqual(actions._saved, destination)

    def test_stop_between_read_and_commit_cannot_publish(self):
        from main import _ExportSession
        with tempfile.TemporaryDirectory() as folder:
            staging, output = Path(folder, "staging"), Path(folder, "destination")
            output.write_bytes(b"old")
            staging.write_bytes(b"new")
            first = _ExportSession("a")
            self.assertTrue(first.cancel())
            self.assertFalse(first.publish(staging, output))
            self.assertEqual(output.read_bytes(), b"old")
            next_job = _ExportSession("b")
            self.assertTrue(next_job.publish(staging, output))
            self.assertFalse(next_job.cancel())
            self.assertEqual(output.read_bytes(), b"new")

    def test_dialog_cancel_and_unknown_device_never_read(self):
        import main
        actions = main.DeviceActions()
        actions._devices = {"paired"}
        actions._window = SimpleNamespace(create_file_dialog=lambda *a, **k: None)
        with patch.dict("sys.modules", {"webview": SimpleNamespace(FileDialog=SimpleNamespace(SAVE=1))}), \
                patch.object(backend, "export", AsyncMock()) as export:
            with self.assertRaisesRegex(ValueError, "刷新"):
                actions.export_index("unpaired", "1")
            self.assertIsNone(actions.export_index("paired", "2"))
            export.assert_not_called()


if __name__ == "__main__":
    unittest.main()
