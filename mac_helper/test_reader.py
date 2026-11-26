import io
import json
import plistlib
import struct
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from PIL import Image
from reader import DeveloperDevice, MAGIC, installed_apps, write_index


class DeviceExportTests(unittest.IsolatedAsyncioTestCase):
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
                entries = json.loads(manifest)["apps"]
                for entry in entries:
                    if entry["iconBytes"]:
                        icon = Image.open(io.BytesIO(f.read(entry["iconBytes"])))
                        self.assertEqual(icon.size, (192, 192))
                    elif entry["bundleID"] == "dev.two":
                        self.assertEqual(entry["name"], "dev.two")
                self.assertEqual(f.read(), b"")
