#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ ! -x "dist/SOMNIS Studio.app/Contents/MacOS/SomnisStudio" || "${1:-}" == "--build" ]]; then
  ./build.sh
fi
/usr/bin/open "$PWD/dist/SOMNIS Studio.app"
