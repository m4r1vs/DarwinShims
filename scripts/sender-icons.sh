#!/bin/bash
# Compiles Resources/Senders/*.icon into <out>/<icon>/{Assets.car,<icon>.icns}.
# Does nothing if <out> is up to date: actool's output differs on every run, and
# the app's signature covers it. Not committed, because it is 2 MB per icon.
# Usage: scripts/sender-icons.sh <out>
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
out=$1
unset LD CC CXX DEVELOPER_DIR SDKROOT MACOSX_DEPLOYMENT_TARGET NIX_LDFLAGS NIX_CFLAGS_COMPILE
export PATH="/usr/bin:/usr/sbin:/bin:/sbin:$PATH"

cd "$root/Resources/Senders"
sum=$(find . -type f ! -name .DS_Store -print0 | LC_ALL=C sort -z | xargs -0 shasum | shasum)
if [ "$(cat "$out/sum" 2>/dev/null)" = "$sum" ]; then exit; fi

rm -rf "$out"
mkdir -p "$out"
compile() { # <icon> <out>
  mkdir "$2/$1"
  if ! xcrun actool "$1.icon" --compile "$2/$1" \
    --app-icon "$1" --platform macosx --minimum-deployment-target 27.0 \
    --output-partial-info-plist "$2/$1/partial.plist" \
    --output-format human-readable-text --warnings --errors >"$2/$1/log" 2>&1 ||
    ! [ -s "$2/$1/Assets.car" ] || ! [ -s "$2/$1/$1.icns" ]; then
    cat "$2/$1/log" >&2
    return 1
  fi
  rm "$2/$1/partial.plist" "$2/$1/log"
}
export -f compile
printf '%s\0' *.icon | sed 's/\.icon//g' | xargs -0 -P 6 -I {} bash -c 'compile "$1" "$2"' _ {} "$out"
printf '%s\n' "$sum" >"$out/sum"
