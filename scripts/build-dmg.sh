#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

output_dir="$PWD/dist"
output="$output_dir/FreeClipMenu-universal.dmg"
mkdir -p "$output_dir"
staging_dir="$(mktemp -d "$output_dir/.build-dmg.XXXXXX")"
volume="$staging_dir/volume"
mountpoint="$staging_dir/mounted"
image="$staging_dir/FreeClipMenu-universal.dmg"
mounted=false

cleanup() {
    if [ "$mounted" = true ]; then
        hdiutil detach "$mountpoint" || return 1
    fi
    rm -rf "$staging_dir"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

FREECLIP_APP_OUTPUT_DIR="$volume" ./scripts/build-app.sh --universal
ln -s /Applications "$volume/Applications"
hdiutil create -srcfolder "$volume" -volname 'FreeClip Menu' -fs HFS+ -format UDZO "$image"
hdiutil verify "$image"

mkdir "$mountpoint"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$mountpoint" "$image"
mounted=true
app="$mountpoint/FreeClip Menu.app"
lipo "$app/Contents/MacOS/FreeClipMenu" -verify_arch arm64 x86_64
codesign --verify --deep --strict --all-architectures "$app"
test "$(readlink "$mountpoint/Applications")" = /Applications
hdiutil detach "$mountpoint"
mounted=false

mv -f "$image" "$output"
printf '%s\n' "$output"
