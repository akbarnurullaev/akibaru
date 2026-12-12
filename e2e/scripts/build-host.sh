#!/bin/bash
# Builds the macOS host binary the e2e fixtures start: MacHost/.build/debug/AkibaruHost
set -euo pipefail
cd "$(dirname "$0")/../../MacHost"
swift build
echo "built: $(pwd)/.build/debug/AkibaruHost"
