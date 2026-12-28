#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/env.sh

# The two suites are independent, so run them at the same time.
node --test Web/test/*.test.js &
web=$!
status=0
swift test --package-path HostCore || status=1
wait "$web" || status=1
exit "$status"
