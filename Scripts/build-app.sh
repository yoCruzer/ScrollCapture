#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.build/clang-cache"
base="build"
if [[ ${SCROLLCAPTURE_V2_BUILD:-0} == 1 ]]; then base=build/v2; fi
mkdir -p "$base"
source_sha=$(git rev-parse HEAD)
python3 Scripts/source-manifest.py > "$base"/source-before.sha256
build_args=(-c release --disable-sandbox)
out="$PWD/$base"
case "${1:-native}" in
    native) ;;
    intel) build_args+=(--arch x86_64 --scratch-path "$PWD/.build/intel-review"); out="$out/intel" ;;
    *) echo "usage: $0 [native|intel]" >&2; exit 2 ;;
esac
swift build "${build_args[@]}"
bin_dir=$(swift build "${build_args[@]}" --show-bin-path)
python3 Scripts/source-manifest.py > "$base"/source-after.sha256
cmp "$base"/source-before.sha256 "$base"/source-after.sha256
test "$source_sha" = "$(git rev-parse HEAD)"
app="$out/ScrollCapture.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin_dir/ScrollCapture" "$app/Contents/MacOS/ScrollCapture"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
printf '%s\n' "$source_sha" > "$app/Contents/Resources/source-sha.txt"
if test -z "$(git status --porcelain --untracked-files=normal)"; then dirty=no; else dirty=yes; fi
printf 'working_tree_dirty=%s\n' "$dirty" >> "$app/Contents/Resources/source-sha.txt"
cp "$base"/source-before.sha256 "$app/Contents/Resources/source-files.sha256"
codesign --force --sign "${SCROLLCAPTURE_SIGN_IDENTITY:--}" --identifier com.yocruzer.ScrollCapture "$app"
codesign --verify --strict "$app"
# Updating only Contents leaves the outer directory unchanged. IconServices may
# continue serving the generic icon of an earlier build at this exact path.
touch "$app"
printf '%s\n' "$app"
