#!/bin/bash
set -euo pipefail
src=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$src/.." && pwd)
work="$repo/build/paired-icon-index"
(cd "$repo/desktop_ui" && npm ci --no-audit --no-fund && npm run build)
stage=$(mktemp -d "${TMPDIR:-/tmp}/stackcove-mac.XXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir -p "$work" "$repo/delivery"
python_bin="${STACKCOVE_BUILD_PYTHON:-$work/venv/bin/python}"
if [[ -z "${STACKCOVE_BUILD_PYTHON:-}" ]]; then
    uv venv --allow-existing --python 3.13 "$work/venv"
    uv pip sync --python "$python_bin" "$src/requirements.lock"
fi
"$python_bin" -m PyInstaller --noconfirm --onedir --name stackcove-reader \
    --distpath "$work/dist" --workpath "$work/work" --specpath "$work" \
    --exclude-module IPython --exclude-module matplotlib --exclude-module pyqt5 \
    --copy-metadata pymobiledevice3 "$src/reader.py" > "$work/reader-build.log" 2>&1
app="$stage/StackCove Mac.app"
res="$app/Contents/Resources"
mkdir -p "$res" "$app/Contents/MacOS"
cp "$repo/LICENSE" "$res/StackCove-LICENSE.txt"
cp "$src/Info.plist" "$app/Contents/Info.plist"
ditto --noextattr --norsrc "$work/dist/stackcove-reader" "$res/reader"
cp "$src/reader.py" "$res/"
cp "$repo/desktop_ui/dist/index.html" "$res/index.html"
cp -R "$repo/desktop_ui/licenses" "$res/UI-Licenses"
cp "$repo/desktop_ui/dist/ui-licenses.md" "$res/UI-Licenses/"
iconset="$stage/StackCove.iconset"
mkdir -p "$iconset"
sips -s format png "$repo/resources/Assets.xcassets/CoveMark.imageset/mark.svg" --out "$stage/mark.png" >/dev/null
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$stage/mark.png" --out "$iconset/icon_${size}x${size}.png" >/dev/null
    sips -z "$((size*2))" "$((size*2))" "$stage/mark.png" --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$res/StackCove.icns"
"$python_bin" "$src/copy_licenses.py" "$res/Licenses"
arch=$(uname -m)
xcrun swiftc -O -swift-version 5 -target "$arch-apple-macos14.0" -parse-as-library \
    "$src/MacHelper.swift" "$src/IndexReader.swift" -o "$app/Contents/MacOS/StackCoveMac"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
# Archive exactly the application; no private device index goes into this package.
(cd "$stage" && /usr/bin/zip -qry "$stage/StackCoveMac.zip" "StackCove Mac.app")
cp "$stage/StackCoveMac.zip" "$repo/delivery/StackCove-Mac-$arch.zip"
# Keep a directly runnable local copy outside cloud-synced workspace metadata.
dst="$work/StackCove Mac.app"
ditto --noextattr --norsrc "$app" "$dst"
printf 'Mac helper: %s\nArchive: %s\n' "$dst" "$repo/delivery/StackCove-Mac-$arch.zip"
