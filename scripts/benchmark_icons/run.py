"""Offline macOS timing harness. Uses synthetic icons only. See docs/quality.md."""
import argparse
import base64
import hashlib
import io
import json
import statistics
import struct
import subprocess
import tempfile
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[2]
SHARED = ["shared/StackModel.swift", "shared/StoreArtwork.swift", "shared/PairedIconIndex.swift"]
ADDITIONS = ["shared/WidgetPreviewSnapshot.swift", "app/icon_import/IconImport.swift",
             "app/icon_import/IconCatalog.swift"]


def make_icon(n):
    color = ((n * 47) % 220 + 20, (n * 83) % 220 + 20, (n * 17) % 190 + 40)
    pic = Image.new("RGBA", (192, 192), color)
    draw = ImageDraw.Draw(pic)
    draw.rounded_rectangle((32, 42, 155, 142), radius=30, outline="white", width=10)
    draw.ellipse((64, 65, 118, 119), outline="white", width=8)
    draw.ellipse((125, 58, 134, 67), fill="white")
    draw.line((33, 150 + n % 9, 80 + n % 54, 150 + n % 9), fill="white", width=4)
    buf = io.BytesIO()
    pic.save(buf, "PNG")
    return buf.getvalue()


def fixture(folder, changes, count=523):
    entries, pictures = [], []
    for i in range(count):
        png = make_icon(i + 7011 if i < changes else i)
        entries.append(dict(name=f"Device {i}", bundleID=f"demo.example.a{i}",
                            aliases=[f"軟體工具 {i}", f"Application No. {i}"], iconBytes=len(png)))
        pictures.append(png)
    payload = b"".join(pictures)
    doc = dict(format="com.stevefang.stackcove.icon-index", version=2, apps=entries,
               iconDataSHA256=base64.b64encode(hashlib.sha256(payload).digest()).decode("ascii"))

    def save(n):
        manifest = json.dumps(doc, ensure_ascii=False, separators=(",", ":")).encode()
        data = b"SCICON2\n" + struct.pack(">I", len(manifest)) + manifest + payload
        (folder / f"fixture-{n}-{changes}.stackcoveindex").write_bytes(data)

    save(count)
    if count == 10_000:
        # Keep the payload valid so the 10,001st app is the only invalid field.
        entries.append(dict(name="Extra", bundleID="demo.example.extra", aliases=[], iconBytes=0))
        save(count + 1)


def compile_swift(folder, original=None):
    out = folder / ("baseline" if original else "current")
    cmd = ["xcrun", "swiftc", "-O"]
    if original:
        for source in SHARED:
            file = folder / Path(source).name
            file.write_bytes(subprocess.check_output(["git", "show", f"{original}:{source}"], cwd=ROOT))
            cmd.append(file)
    else:
        cmd.extend(["-DOPTIMIZED", *SHARED, *ADDITIONS])
    cmd.extend([Path(__file__).with_name("main.swift").resolve(), "-o", out])
    subprocess.run(cmd, cwd=ROOT, check=True)
    return out


def run():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--baseline", help="Local pre-optimization Git revision, e.g. 89a621f")
    mode.add_argument("--check-limit", action="store_true", help="Verify 10,000 icons and reject an extra entry")
    parser.add_argument("--rounds", type=int, default=5)
    args = parser.parse_args()
    if args.rounds < 1:
        parser.error("rounds must be positive")
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        if args.check_limit:
            fixture(folder, 0, count=10_000)
            subprocess.run([compile_swift(folder), folder, "limit"], check=True)
            return
        for changes in (0, 10):
            fixture(folder, changes)
        programs = []
        if args.baseline:
            rev = subprocess.check_output(
                ["git", "rev-parse", "--verify", "--end-of-options", args.baseline + "^{commit}"],
                cwd=ROOT, text=True).strip()
            programs.append(compile_swift(folder, rev))
        programs.append(compile_swift(folder))
        timings = {}
        for trial in range(args.rounds):
            for binary in programs[::1 if trial % 2 == 0 else -1]:
                output = subprocess.check_output([binary, folder, "1"], text=True)
                for line in output.splitlines():
                    if not line.endswith(" ms"):
                        continue
                    name, value = line[:-3].rsplit(": ", 1)
                    timings.setdefault(name, {}).setdefault(binary.name, []).append(float(value))
        for row, results in timings.items():
            print(row, json.dumps(results))
            medians = {k: statistics.median(values) for k, values in results.items()}
            ratio = f" ({medians['baseline'] / medians['current']:.2f}x)" if args.baseline else ""
            print(f"median ms: {medians}{ratio}")


if __name__ == "__main__":
    run()
