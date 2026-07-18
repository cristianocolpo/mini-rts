#!/bin/bash
set -euo pipefail

configuration="${1:-release}"
if [[ "$configuration" != "debug" && "$configuration" != "release" ]]; then
    echo "Usage: $0 [debug|release]" >&2
    exit 2
fi

script_dir="$(cd "$(dirname "$0")" && pwd)"
project_dir="$(cd "$script_dir/.." && pwd)"
app_path="$project_dir/dist/Diadochi RTS.app"
icon_source="$project_dir/Sources/MiniRTS/Assets/Generated/AppIcon/DiadochiRTS-AppIcon-macOS-v2.png"

if [[ ! -f "$icon_source" ]]; then
    echo "Application icon not found: $icon_source" >&2
    exit 1
fi

cd "$project_dir"
swift build -c "$configuration" --product MiniRTS
bin_path="$(swift build -c "$configuration" --show-bin-path)"
executable="$bin_path/MiniRTS"
resource_bundle="$bin_path/MiniRTS_MiniRTS.bundle"

if [[ ! -x "$executable" || ! -d "$resource_bundle" ]]; then
    echo "SwiftPM build output is incomplete." >&2
    exit 1
fi

rm -rf "$app_path"
mkdir -p "$app_path/Contents/MacOS" "$app_path/Contents/Resources"
cp "$executable" "$app_path/Contents/MacOS/MiniRTS"
cp -R "$resource_bundle" "$app_path/Contents/Resources/MiniRTS_MiniRTS.bundle"

icon_workspace="$(mktemp -d)"
trap 'rm -rf "$icon_workspace"' EXIT
iconset="$icon_workspace/DiadochiRTS.iconset"
mkdir -p "$iconset"

make_icon() {
    local pixels="$1"
    local filename="$2"
    sips --resampleHeightWidth "$pixels" "$pixels" "$icon_source" \
        --out "$iconset/$filename" >/dev/null
}

make_icon 16 icon_16x16.png
make_icon 32 icon_16x16@2x.png
make_icon 32 icon_32x32.png
make_icon 64 icon_32x32@2x.png
make_icon 128 icon_128x128.png
make_icon 256 icon_128x128@2x.png
make_icon 256 icon_256x256.png
make_icon 512 icon_256x256@2x.png
make_icon 512 icon_512x512.png
make_icon 1024 icon_512x512@2x.png
iconutil -c icns "$iconset" -o "$app_path/Contents/Resources/DiadochiRTS-v2.icns"

plist="$app_path/Contents/Info.plist"
plutil -create xml1 "$plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleDevelopmentRegion string en" "$plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleDisplayName string Diadochi RTS" "$plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleExecutable string MiniRTS" "$plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string DiadochiRTS-v2.icns" "$plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleIdentifier string com.cristianocolpo.DiadochiRTS" "$plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleInfoDictionaryVersion string 6.0" "$plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleName string Diadochi RTS" "$plist"
/usr/libexec/PlistBuddy -c "Add :CFBundlePackageType string APPL" "$plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleShortVersionString string 0.1.0" "$plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleVersion string 2" "$plist"
/usr/libexec/PlistBuddy -c "Add :LSApplicationCategoryType string public.app-category.strategy-games" "$plist"
/usr/libexec/PlistBuddy -c "Add :LSMinimumSystemVersion string 13.0" "$plist"
/usr/libexec/PlistBuddy -c "Add :NSHighResolutionCapable bool true" "$plist"
/usr/libexec/PlistBuddy -c "Add :NSPrincipalClass string NSApplication" "$plist"
printf 'APPL????' > "$app_path/Contents/PkgInfo"

xattr -cr "$app_path"
codesign --force --sign - --timestamp=none "$app_path"
codesign --verify --deep --strict "$app_path"
plutil -lint "$plist" >/dev/null

echo "Created $app_path"
