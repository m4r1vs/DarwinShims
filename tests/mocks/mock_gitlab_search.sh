#!/usr/bin/env bash
# Mock script simulating rofi-gitlab-search.nix
set -euo pipefail

if [ $# -eq 0 ]; then
    # Directives and MR options with \0info metadata
    echo -e "feat: Implement Liquid Glass\0info\x1fhttps://gitlab.example.com/project/-/merge_requests/101"
    echo -e "fix: Fix Vim Navigation\0info\x1fhttps://gitlab.example.com/project/-/merge_requests/102"
    echo -e "docs: Update README\0info\x1fhttps://gitlab.example.com/project/-/merge_requests/103"
    exit 0
fi

SELECTION="$1"

if [[ "$SELECTION" == "Open in GitLab" ]] || [[ "$SELECTION" == "Copy URL" ]] || [[ "$SELECTION" == "Copy Branch" ]]; then
    # Action chosen! Verify ROFI_INFO was preserved if needed
    exit 0
fi

# MR selected -> return action choices
echo -e "Open in GitLab"
echo -e "Copy URL"
echo -e "Copy Branch"
