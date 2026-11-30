#!/bin/zsh
# Quick development build of Chalky.app into ./build (this Mac's architecture only).
# Usage: ./build.sh [--run]        For a distributable release, use scripts/release.sh.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
scripts/make-app.sh "$(swift build -c release --show-bin-path)/Chalky" build/Chalky.app
codesign --force --sign - build/Chalky.app >/dev/null
echo "Built build/Chalky.app"

if [[ "${1:-}" == "--run" ]]; then
    pkill -x Chalky 2>/dev/null || true
    open build/Chalky.app --args --show
fi
