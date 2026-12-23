#!/bin/bash
# Builds the package and assembles <out>/Applications/DarwinShims.app and <out>/bin.
# Usage: scripts/bundle.sh [out]   (default: build/)
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
out=${1:-$root/build}
scratch=${SCRATCH_PATH:-$root/.build}

# Inside Nix these point swift at the wrong SDK and standard library
unset LD CC CXX DEVELOPER_DIR SDKROOT MACOSX_DEPLOYMENT_TARGET NIX_LDFLAGS NIX_CFLAGS_COMPILE
export PATH="/usr/bin:/usr/sbin:/bin:/sbin:$PATH"

# -S leaves out the debug map. It holds absolute paths, so the same app would get
# another signature in every build directory and lose its Accessibility grant.
build=(/usr/bin/swift build -c release --disable-sandbox -Xlinker -S --package-path "$root" --scratch-path "$scratch")
"${build[@]}"
bin=$("${build[@]}" --show-bin-path)

app="$out/Applications/DarwinShims.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$out/bin"
cp "$root/Resources/Info.plist" "$app/Contents/Info.plist"
cp "$root/Resources/Assets.car" "$root/Resources/AppIcon.icns" "$app/Contents/Resources/"
cp "$root"/Resources/Fonts/*.otf "$app/Contents/Resources/"
cp "$root/Resources/Fonts/LICENSE.md" "$app/Contents/Resources/Fonts-LICENSE.md"
cp "$bin/DarwinShims" "$app/Contents/MacOS/DarwinShims"
/usr/bin/codesign --force --sign - --identifier dev.niveri.DarwinShims "$app"
/usr/bin/codesign --verify --strict "$app"

cp -f "$bin/darwin-shims" "$out/bin/darwin-shims"
ln -sfn darwin-shims "$out/bin/rofi"
echo "Built $app"
