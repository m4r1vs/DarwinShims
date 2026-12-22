#!/usr/bin/env bash
# Mock script simulating rofi-calculator.nix
set -euo pipefail

if [ $# -eq 0 ]; then
    # Turn 1: empty initial list
    exit 0
fi

SELECTION="$1"

# Check if selecting an action
if [[ "$SELECTION" == "󰆏"* ]] || [[ "$SELECTION" == ""* ]] || [[ "$SELECTION" == ""* ]]; then
    # Action taken: exit cleanly with empty stdout
    exit 0
fi

# User typed expression / query
if [ "$SELECTION" = "2 + 2" ] || [ "$SELECTION" = "4" ]; then
    RESULT="4"
elif [ "$SELECTION" = "10 * 10" ]; then
    RESULT="100"
else
    RESULT="Result for $SELECTION"
fi

echo -e "󰆏 $RESULT"
echo -e " $RESULT"
echo -e " $RESULT"
