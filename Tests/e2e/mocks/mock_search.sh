#!/usr/bin/env bash
# Mock script simulating rofi-search.nix
set -euo pipefail

if [ $# -ge 1 ]; then
    # Search query provided
    echo "SEARCH_QUERY: $1"
    exit 0
fi

echo "Google Search"
echo "GitHub Search"
echo "NixOS Search"
