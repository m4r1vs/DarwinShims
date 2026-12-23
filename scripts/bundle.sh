#!/bin/bash
# Builds the package and assembles <out>/Applications/Nix.app, <out>/bin and <out>/share.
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

app="$out/Applications/Nix.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$out/bin"
cp "$root/Resources/Info.plist" "$app/Contents/Info.plist"
cp "$root/Resources/Assets.car" "$root/Resources/AppIcon.icns" "$app/Contents/Resources/"
cp "$root"/Resources/Fonts/*.otf "$app/Contents/Resources/"
cp "$root/Resources/Fonts/LICENSE.md" "$app/Contents/Resources/Fonts-LICENSE.md"
cp "$bin/DarwinShims" "$app/Contents/MacOS/DarwinShims"

# One sender for every icon in Resources/Senders. The flake compiles the icons
# beforehand and passes the directory, see scripts/sender-icons.sh.
icons=${SENDER_ICONS:-$scratch/sender-icons}
[ -n "${SENDER_ICONS:-}" ] || "$root/scripts/sender-icons.sh" "$icons"
settings=
for source in "$root"/Resources/Senders/*.icon; do
  icon=$(basename "$source" .icon)
  id="dev.niveri.DarwinShims.$icon"
  sender="$app/Contents/Helpers/$icon.app"
  # nix-mascot-with-clock is called "Nix with clock" in System Settings
  name=${icon#nix-mascot-}
  mkdir -p "$sender/Contents/MacOS" "$sender/Contents/Resources"
  sed -e "s/@ID@/$id/" -e "s/@ICON@/$icon/" -e "s/@NAME@/Nix ${name//-/ }/" \
    "$root/Resources/Sender-Info.plist" >"$sender/Contents/Info.plist"
  cp "$icons/$icon/Assets.car" "$icons/$icon/$icon.icns" "$sender/Contents/Resources/"
  cp "$bin/NotifySender" "$sender/Contents/MacOS/NotifySender"
  /usr/bin/codesign --force --sign - --identifier "$id" "$sender"
  settings+="<dict>
<key>BundleIdentifier</key><string>$id</string>
<key>NotificationsEnabled</key><true/>
<key>AlertType</key><integer>1</integer>
<key>ShowInNotificationCenter</key><true/>
<key>ShowInLockScreen</key><true/>
<key>BadgesEnabled</key><false/>
<key>SoundsEnabled</key><false/>
</dict>
"
done

# Allows all senders at once, or macOS would have to ask for each. The IDs in it
# stay, so that a new version replaces the installed one.
profile="$out/share/darwin-shims/notifications.mobileconfig"
mkdir -p "$(dirname "$profile")"
{
  sed '/@SETTINGS@/,$d' "$root/Resources/Notifications.mobileconfig"
  printf '%s' "$settings"
  sed '1,/@SETTINGS@/d' "$root/Resources/Notifications.mobileconfig"
} >"$profile"
/usr/bin/plutil -lint -s "$profile"

/usr/bin/codesign --force --sign - --identifier dev.niveri.DarwinShims "$app"
/usr/bin/codesign --verify --strict --deep "$app"

cp -f "$bin/darwin-shims" "$out/bin/darwin-shims"
ln -sfn darwin-shims "$out/bin/rofi"
echo "Built $app"
