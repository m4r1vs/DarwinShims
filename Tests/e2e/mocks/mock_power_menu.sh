#!/usr/bin/env bash
# Mock script simulating rofi-power-menu.nix
set -euo pipefail

if [ $# -eq 0 ]; then
    # Directives and initial entries
    echo -e "\0no-custom\x1ftrue"
    echo -e "\0markup-rows\x1ftrue"
    echo -e "\0prompt\x1fPower menu"
    echo -e "\u200e\u2068Lock\u2069"
    echo -e "\u200e\u2068Suspend\u2069"
    echo -e "\u200e\u2068Reboot\u2069"
    echo -e "\u200e\u2068Shutdown\u2069"
    exit 0
fi

SELECTION="$1"

if [[ "$SELECTION" == *"Reboot"* ]]; then
    # Irreversible action: ask confirmation
    echo -e "\0no-custom\x1ftrue"
    echo -e "\0prompt\x1fAre you sure"
    echo -e "\u200bYes, reboot"
    echo -e "\u200bNo, cancel"
    exit 0
elif [[ "$SELECTION" == *"Yes, reboot"* ]]; then
    # Confirmation accepted: execute action and close
    exit 0
elif [[ "$SELECTION" == *"No, cancel"* ]]; then
    # Cancelled: exit 0 with empty stdout closes picker
    exit 0
elif [[ "$SELECTION" == *"Lock"* ]]; then
    # Lock action executed
    exit 0
fi

exit 0
