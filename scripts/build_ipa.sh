#!/bin/bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
work=$(mktemp -d "${TMPDIR:-/tmp}/stackcove-ipa.XXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir -p delivery "$work/Payload"

xcodebuild -project StackCove.xcodeproj -scheme StackCove -configuration Release \
    -destination 'generic/platform=iOS' -derivedDataPath "$work/derived" \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO SWIFT_SERIALIZE_DEBUGGING_OPTIONS=NO \
    "OTHER_SWIFT_FLAGS=\$(inherited) -file-prefix-map \"$root=.\" -debug-prefix-map \"$root=.\" -file-prefix-map \"$work=./build\"" build

app="$work/Payload/StackCove.app"
ditto --noextattr --norsrc "$work/derived/Build/Products/Release-iphoneos/StackCove.app" "$app"
widget="$app/PlugIns/StackCoveWidget.appex"
# A local ad hoc signature preserves the requested App Group for re-signing tools.
# Only the user's final signature and provisioning profiles authorize installation.
group=$(/usr/libexec/PlistBuddy -c 'Print :StackCoveAppGroup' "$app/Info.plist")
test "$group" = "$(/usr/libexec/PlistBuddy -c 'Print :StackCoveAppGroup' "$widget/Info.plist")"
plutil -create xml1 "$work/entitlements.plist"
plutil -insert com\\.apple\\.security\\.application-groups -xml "<array><string>$group</string></array>" "$work/entitlements.plist"
for bundle in "$widget" "$app"; do
    test ! -e "$bundle/embedded.mobileprovision"
    executable=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$bundle/Info.plist")
    xcrun strip -S "$bundle/$executable"
    codesign --force --sign - --timestamp=none --entitlements "$work/entitlements.plist" "$bundle"
    codesign --verify --strict "$bundle"
done
(cd "$work" && /usr/bin/zip -q -r -X unsigned.ipa Payload)
mv "$work/unsigned.ipa" delivery/StackCove.ipa
(cd delivery && shasum -a 256 StackCove.ipa > SHA256SUMS)
