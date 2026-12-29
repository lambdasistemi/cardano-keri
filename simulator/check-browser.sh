#!/usr/bin/env bash
# The consumer page in Chromium, with the browser and Playwright of the pinned nixpkgs.
#   bash simulator/check-browser.sh <screenshot directory>
set -euo pipefail
screenshots=$(realpath -m "${1:?screenshot directory required}")
cd "$(dirname "${BASH_SOURCE[0]}")/.."
check=$(nix-build nix/consumer-browser.nix --no-out-link)
"$check/bin/consumer-browser-check" "$screenshots"
