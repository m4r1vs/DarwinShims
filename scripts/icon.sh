#!/bin/bash
# Compiles Resources/AppIcon.icon into Resources/Assets.car and AppIcon.icns.
# Run it after changing the icon and commit the result. bundle.sh does not do it:
# actool's output differs on every run, so each build would get another signature
# and lose its Accessibility grant.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
unset LD CC CXX DEVELOPER_DIR SDKROOT MACOSX_DEPLOYMENT_TARGET NIX_LDFLAGS NIX_CFLAGS_COMPILE
export PATH="/usr/bin:/usr/sbin:/bin:/sbin:$PATH"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
xcrun actool "$root/Resources/AppIcon.icon" --compile "$work" \
  --app-icon AppIcon --platform macosx --minimum-deployment-target 27.0 \
  --output-partial-info-plist "$work/partial.plist" \
  --output-format human-readable-text --warnings --errors
cp "$work/Assets.car" "$work/AppIcon.icns" "$root/Resources/"
