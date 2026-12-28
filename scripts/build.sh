#!/bin/bash
# Usage: scripts/build.sh [Debug|Release]
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/env.sh
config=${1:-Debug}

command -v xcodegen >/dev/null || { echo "XcodeGen is missing. Run: brew install xcodegen" >&2; exit 1; }
scripts/setup-signing.sh
xcodegen generate --quiet
xcodebuild -project Thumbdesk.xcodeproj -scheme Thumbdesk -configuration "$config" \
  -destination "generic/platform=macOS" -derivedDataPath build/DerivedData -quiet build

app="build/DerivedData/Build/Products/$config/Thumbdesk.app"
codesign --verify --strict "$app"
if codesign -dv "$app" 2>&1 | grep -q "Signature=adhoc"; then
  echo "The app was signed ad hoc, so macOS would forget its permissions." >&2
  exit 1
fi
echo "Built $app"
