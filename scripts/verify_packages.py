"""Check local StackCove distribution archives without launching or installing them."""
import argparse
import hashlib
import json
import plistlib
import struct
from pathlib import Path
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
PHONE = "Payload/StackCove.app/"
WIDGET = PHONE + "PlugIns/StackCoveWidget.appex/"
MAC = "StackCove Mac.app/Contents/"
WIN = "StackCove Windows/"
CONFIGURATIONS = {name + suffix for name in ("SelectSmallCard", "SelectCard", "SelectLargeCard")
                  for suffix in ("", "On26")}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def check_archive(archive):
    paths = archive.namelist()
    require(len(set(paths)) == len(paths), "Repeated entry in " + archive.filename)
    for name in paths:
        normalized = name.replace("\\", "/")
        base = normalized.rsplit("/", 1)[-1].lower()
        require(not normalized.startswith("/") and ".." not in normalized.split("/"), name)
        private = (".p12", ".p8", ".mobileprovision", ".stackcoveindex", ".stackcovecards", "-positions.txt")
        require(not base.endswith(private) and base not in {"cards-v3.json", "pairediconindex-v1.json"}, name)
    problem = archive.testzip()
    require(problem is None, f"Corrupt member: {problem}")


def check_iphone(archive):
    def actions(root):
        file = root + "Metadata.appintents/extract.actionsdata"
        return set(json.loads(archive.read(file))["actions"]) if file in archive.namelist() else set()

    app, widget = [plistlib.loads(archive.read(p + "Info.plist")) for p in (PHONE, WIDGET)]
    for root in (PHONE, WIDGET):
        require(root + "PrivacyInfo.xcprivacy" in archive.namelist(), "Missing privacy manifest")
        assets = root + "Assets.car"
        if assets in archive.namelist():
            require(b"CoveMark" not in archive.read(assets), "Desktop-only artwork in " + assets)
    group = app.get("StackCoveAppGroup", "")
    require(group.startswith("group.") and group == widget.get("StackCoveAppGroup"), "Shared group mismatch")
    require(widget["CFBundleIdentifier"] == app["CFBundleIdentifier"] + ".widget", "Extension identifier mismatch")
    require(widget["CFBundleVersion"] == app["CFBundleVersion"], "Build number mismatch")
    require(app["UIDeviceFamily"] == widget["UIDeviceFamily"] == [1], "Expected iPhone-only targets")
    require(actions(PHONE).isdisjoint(CONFIGURATIONS), "The main app contains a widget configuration")
    require(actions(WIDGET).issuperset(CONFIGURATIONS), "Missing widget configuration")
    types = {item["UTTypeIdentifier"] for item in app["UTExportedTypeDeclarations"]}
    require({"com.stevefang.stackcove.icon-index", "org.stackcove.card-layouts"} <= types, "Missing file type")
    print("iPhone: widget-only configuration, shared group, file types and device family verified")


def check_desktop(mac, windows):
    html = mac.read(MAC + "Resources/index.html")
    require(html == windows.read(WIN + "app/desktop_ui/index.html"), "Different desktop interfaces")
    require(b"cancel_export" in html and b"stackcoveProgress" in html, "Missing offline progress bridge")
    reader = (ROOT / "mac_helper/reader.py").read_bytes()
    require(mac.read(MAC + "Resources/reader.py") == reader, "Stale Mac reader source")
    require(windows.read(WIN + "app/mac_helper/reader.py") == reader, "Stale Windows reader source")
    for name in ("main.py", "backend.py", "Launcher.cs"):
        require(windows.read(WIN + "app/windows_helper/" + name) == (ROOT / "windows_helper" / name).read_bytes(),
                "Stale Windows file: " + name)
    executable = mac.read(MAC + "MacOS/StackCoveMac")
    require(struct.unpack_from("<II", executable) == (0xFEEDFACF, 0x0100000C), "Expected Apple silicon helper")
    require(mac.getinfo(MAC + "Resources/reader/stackcove-reader").file_size > 0, "Missing Mac reader")
    for file in ("StackCove Windows.exe", "runtime/pythonw.exe"):
        data = windows.read(WIN + file)
        offset, = struct.unpack_from("<I", data, 60)
        require(data[:2] == b"MZ" and data[offset:offset + 6] == b"PE\0\0\x64\x86", "Expected x64 " + file)
    print("Desktop: matching UI and reader sources, arm64 Mac and x64 Windows executables verified")
    print("UI SHA-256", hashlib.sha256(html).hexdigest())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path, nargs="?", default=ROOT / "delivery")
    directory = parser.parse_args().directory
    with ZipFile(directory / "StackCove.ipa") as phone:
        check_archive(phone)
        check_iphone(phone)
    with (ZipFile(directory / "StackCove-Mac-arm64.zip") as mac,
          ZipFile(directory / "StackCove-Windows-x64.zip") as windows):
        check_archive(mac)
        check_archive(windows)
        check_desktop(mac, windows)


if __name__ == "__main__":
    main()
