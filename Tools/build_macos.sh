#!/bin/bash
set -euo pipefail

project_dir="$(cd "$(dirname "$0")/.." && pwd)"
if [[ ! -e "$project_dir/JieTu/Resources/Boundaries.sqlite" ]]; then
  python3 "$project_dir/Tools/restore_map_data.py"
fi
python3 "$project_dir/Tools/restore_map_data.py" --check
output="${1:-$project_dir/JieTu-1.0-macOS-Universal.dmg}"
output_dir="$(cd "$(dirname "$output")" && pwd)"
output="$output_dir/$(basename "$output")"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/jietu-mac.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT

xcodebuild -project "$project_dir/JieTu.xcodeproj" -scheme JieTu -configuration Release \
  -destination 'generic/platform=macOS,variant=Mac Catalyst' \
  -derivedDataPath "$scratch/DerivedData" ONLY_ACTIVE_ARCH=NO ARCHS='arm64 x86_64' \
  DEPLOYMENT_POSTPROCESSING=YES DEPLOYMENT_LOCATION=NO STRIP_INSTALLED_PRODUCT=YES STRIP_STYLE=all \
  CODE_SIGN_IDENTITY=- CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO DEVELOPMENT_TEAM= build

app="$scratch/DerivedData/Build/Products/Release-maccatalyst/JieTu.app"
lipo "$app/Contents/MacOS/JieTu" -verify_arch arm64 x86_64
codesign --verify --deep --strict "$app"
if LC_ALL=C grep -aFq -e "$project_dir/" -e "$scratch/" "$app/Contents/MacOS/JieTu"; then
  echo "Release executable contains a local build path." >&2
  exit 1
fi
id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")"
if [[ "$id" != "maccatalyst.org.jietu.boundarymap" ]]; then
  echo "Unexpected application identifier: $id" >&2
  exit 1
fi
for item in Boundaries.sqlite HongKongMacau.sqlite TaiwanLocal.sqlite Townships.sqlite PlaceLabels.json; do
  cmp "$project_dir/JieTu/Resources/$item" "$app/Contents/Resources/$item"
done

mkdir "$scratch/volume"
ditto "$app" "$scratch/volume/界图.app"
ln -s /Applications "$scratch/volume/Applications"
hdiutil create -volname 界图 -srcfolder "$scratch/volume" -format UDZO "$scratch/JieTu.dmg"
hdiutil verify "$scratch/JieTu.dmg"
mv -f "$scratch/JieTu.dmg" "$output"
printf '%s\n' "$output"
