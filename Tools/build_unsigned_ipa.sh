#!/bin/bash
set -euo pipefail

project_dir="$(cd "$(dirname "$0")/.." && pwd)"
python3 "$project_dir/Tools/restore_map_data.py" --check
output="${1:-$project_dir/JieTu-Unsigned.ipa}"
output_dir="$(cd "$(dirname "$output")" && pwd)"
output="$output_dir/$(basename "$output")"
build_dir="$(mktemp -d "${TMPDIR:-/tmp}/jietu-build.XXXXXXXX")"
trap 'rm -rf "$build_dir"' EXIT

xcodebuild -project "$project_dir/JieTu.xcodeproj" -scheme JieTu \
  -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' \
  -derivedDataPath "$build_dir/DerivedData" \
  DEPLOYMENT_POSTPROCESSING=YES DEPLOYMENT_LOCATION=NO STRIP_INSTALLED_PRODUCT=YES STRIP_STYLE=all \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= build

app="$build_dir/DerivedData/Build/Products/Release-iphoneos/JieTu.app"
/usr/bin/codesign --remove-signature "$app/JieTu" 2>/dev/null || true
if /usr/bin/codesign -d "$app" 2>/dev/null; then
  echo "Unexpected code signature in the build." >&2
  exit 1
fi
if LC_ALL=C grep -aFq -e "$project_dir/" -e "$build_dir/" "$app/JieTu"; then
  echo "Release executable contains a local build path." >&2
  exit 1
fi
mkdir "$build_dir/Payload"
ditto "$app" "$build_dir/Payload/JieTu.app"
(cd "$build_dir" && /usr/bin/zip -q -r "$build_dir/JieTu.ipa" Payload)
/usr/bin/unzip -tq "$build_dir/JieTu.ipa"
mv -f "$build_dir/JieTu.ipa" "$output"
printf '%s\n' "$output"
