#!/usr/bin/env bash
# Mock script simulating rofi-obsidian.nix
set -euo pipefail

if [ $# -eq 0 ]; then
    echo "Daily/2026-10-17"
    echo "Projects/RofiDarwin"
    echo "Architecture/LiquidGlass"
    exit 0
fi

NOTE="$1"
# Opened note: exit cleanly with empty stdout
exit 0
