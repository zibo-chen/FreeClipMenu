#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
output_dir="$PWD/dist"
output="$output_dir/FreeClip Menu.app"
mkdir -p "$output_dir"
staging_dir="$(mktemp -d "$output_dir/.build-app.XXXXXX")"
app="$staging_dir/FreeClip Menu.app"
previous="$staging_dir/previous.app"

cleanup() {
    if [ -d "$previous" ] && [ ! -e "$output" ]; then
        mv "$previous" "$output" || return 1
    fi
    rm -rf "$staging_dir"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

# SwiftPM can retain deleted resources in an incremental build's resource bundle.
scratch_path="$staging_dir/swift-build"
swift build -c release --scratch-path "$scratch_path"
binary_path="$(swift build -c release --scratch-path "$scratch_path" --show-bin-path)"

mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$binary_path/FreeClipMenu" "$app/Contents/MacOS/FreeClipMenu"
install -m 644 scripts/Info.plist "$app/Contents/Info.plist"
ditto "$binary_path/FreeClipMenu_FreeClipMenu.bundle" \
    "$app/Contents/Resources/FreeClipMenu_FreeClipMenu.bundle"
for language in en zh-Hans; do
    localization="$app/Contents/Resources/$language.lproj"
    mkdir -p "$localization"
    install -m 644 "scripts/$language.lproj/InfoPlist.strings" "$localization/InfoPlist.strings"
done
plutil -lint "$app/Contents/Info.plist"
codesign --sign - "$app"
codesign --verify --deep --strict "$app"

if [ -e "$output" ]; then
    mv "$output" "$previous"
fi
mv "$app" "$output"
printf '%s\n' "$output"
