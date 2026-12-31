#!/bin/bash
# Builds build/Photopus <version>.dmg. No Apple membership needed: the app is signed without an identity.
set -euo pipefail
cd "$(dirname "$0")/.."
fail() { echo "Stopped: $1" >&2; exit 1; }

[ -d Photopus/Models/DepthAnythingV2SmallF16.mlpackage ] || fail "the depth model is missing, so Auto focus would not work. Run scripts/get-model.sh first."

# The welcome screen draws its own copy of the icon's octopus.
shapes() { grep -o ' d="[^"]*"' "$1"; }
[ "$(shapes Photopus/UI/OctopusBody.svg)" = "$(shapes Photopus/AppIcon.icon/Assets/body.svg)" ] || fail "OctopusBody.svg no longer matches the icon."

# The last setting leaves out the debugging permission that Xcode adds to local builds.
xcodebuild build -quiet -scheme Photopus -configuration Release -destination 'generic/platform=macOS' \
    -derivedDataPath build/release CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO

app=build/release/Build/Products/Release/Photopus.app
[ -d "$app/Contents/Resources/DepthAnythingV2SmallF16.mlmodelc" ] || fail "the depth model is not in the app."
[ -f "$app/Contents/Resources/AppIcon.icns" ] || fail "the icon is not in the app."
codesign --verify --deep --strict "$app"
codesign -d --entitlements - "$app" 2>&1 | grep -q get-task-allow && fail "the app still has the debugging permission."

version=$(defaults read "$PWD/$app/Contents/Info" CFBundleShortVersionString)
folder=build/dmg dmg="build/Photopus $version.dmg"
rm -rf "$folder" "$dmg"
mkdir -p "$folder"
ditto "$app" "$folder/Photopus.app"
ln -s /Applications "$folder/Applications"
sed "s/PHOTOPUS VERSION/PHOTOPUS $version/" "scripts/Read Me First.txt" > "$folder/Read Me First.txt"
hdiutil create -quiet -volname "Photopus $version" -srcfolder "$folder" -format ULFO "$dmg"
hdiutil verify -quiet "$dmg"
rm -rf "$folder"
echo "$dmg"
