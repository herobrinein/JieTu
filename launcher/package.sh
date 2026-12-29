#!/bin/bash
set -euo pipefail

launcher_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
web_dir="$(cd "$launcher_dir/.." && pwd)"
output_dir="${1:-$web_dir/../outputs}"
if [[ ! -d "$web_dir/dist/data" ]]; then
    echo "Missing dist/data. Export the administrative boundaries before packaging." >&2
    exit 1
fi
mkdir -p "$output_dir"
output_dir="$(cd "$output_dir" && pwd)"
go_binary="${JIETU_GO:-go}"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$launcher_dir/Info.plist")"
release_name="$(echo "$version" | sed -E 's/^([0-9]+\.[0-9]+)\.0$/\1/')"
mac_zip="JieTu-Web-$release_name-macOS-Universal.zip"
windows_zip="JieTu-Web-$release_name-Windows.zip"
staging="$(mktemp -d "${TMPDIR:-/tmp}/jietu-desktop.XXXXXXXX")"
trap 'rm -rf "$staging"' EXIT

mac_dir="$staging/JieTu-Web-macOS"
mac_contents="$mac_dir/JieTu Web.app/Contents"
windows_dir="$staging/JieTu-Web-Windows"
mkdir -p "$mac_contents/MacOS" "$mac_contents/Resources" "$windows_dir/bin"

(
    cd "$web_dir/dist"
    find . -type f ! -name '.DS_Store' -print | LC_ALL=C sort | zip -q -0 "$staging/site.zip" -@
)
cp "$staging/site.zip" "$mac_contents/Resources/site.zip"
mv "$staging/site.zip" "$windows_dir/bin/site.zip"
echo "Packaged the web assets and boundary data."

cd "$launcher_dir"
export CGO_ENABLED=0 GOTOOLCHAIN=local
GOOS=darwin GOARCH=amd64 "$go_binary" build -trimpath -ldflags '-s -w' -o "$staging/mac-amd64" .
GOOS=darwin GOARCH=arm64 "$go_binary" build -trimpath -ldflags '-s -w' -o "$staging/mac-arm64" .
xcrun lipo -create "$staging/mac-amd64" "$staging/mac-arm64" -output "$mac_contents/MacOS/JieTuWeb"
GOOS=windows GOARCH=amd64 "$go_binary" build -trimpath -ldflags '-s -w -H=windowsgui' -o "$windows_dir/bin/JieTuWeb-x64.exe" .
GOOS=windows GOARCH=arm64 "$go_binary" build -trimpath -ldflags '-s -w -H=windowsgui' -o "$windows_dir/bin/JieTuWeb-arm64.exe" .
echo "Compiled macOS Universal and Windows x64/ARM64 launchers."

cp "$launcher_dir/Info.plist" "$mac_contents/"
cp "$launcher_dir/AppIcon.icns" "$mac_contents/Resources/"
cp "$launcher_dir/使用说明.txt" "$mac_dir/"
awk '{printf "%s\r\n", $0}' "$launcher_dir/Start JieTu.cmd" > "$windows_dir/Start JieTu.cmd"
awk 'BEGIN{printf "\357\273\277"} {printf "%s\r\n", $0}' "$launcher_dir/使用说明.txt" > "$windows_dir/使用说明.txt"
codesign --force --sign - "$mac_dir/JieTu Web.app"
codesign --verify --deep --strict "$mac_dir/JieTu Web.app"

ditto -c -k --keepParent "$mac_dir" "$staging/$mac_zip"
ditto -c -k --keepParent "$windows_dir" "$staging/$windows_zip"
mv "$staging/$mac_zip" "$output_dir/"
mv "$staging/$windows_zip" "$output_dir/"
ls -lh "$output_dir/$mac_zip" "$output_dir/$windows_zip"
