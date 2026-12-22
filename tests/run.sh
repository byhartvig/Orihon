#!/bin/bash
# Runs the test on a simulator, after xcodebuild build-for-testing into build/. Pictures end up in pictures/<device>.
#   tests/run.sh "iPhone Duo" 27.1
set -o pipefail
cd "$(dirname "$0")/.."
SIMULATOR=$(xcrun simctl list devices available -j | jq -r --arg d "$1" --arg r "iOS-${2/./-}" '.devices | to_entries[] | select(.key | endswith($r)) | .value[] | select(.name == $d) | .udid' | head -1)
[ -n "$SIMULATOR" ] || { echo "No $1 with iOS $2"; exit 1; }
export SIMULATOR PICTURES="$PWD/pictures/$1"
mkdir -p "$PICTURES"
xcrun simctl boot "$SIMULATOR"
python3 -u tests/server.py > "$PICTURES/server.log" 2>&1 &
trap 'kill %1; xcrun simctl shutdown "$SIMULATOR"' EXIT
xcrun simctl bootstatus "$SIMULATOR" | tail -1
xcrun devicectl list devices 2>&1 | head -5
xcodebuild test-without-building -project Orihon.xcodeproj -scheme Orihon -destination "id=$SIMULATOR" -derivedDataPath build 2>&1 | tee "$PICTURES/test.log" | grep -E "error:|\*\* |passed|failed"
result=$?
if [ $result != 0 ]; then
  xcrun simctl io "$SIMULATOR" screenshot "$PICTURES/zz-last.png"
  grep -E "    t = " "$PICTURES/test.log" | tail -40
  tail -30 "$PICTURES/server.log"
fi
exit $result
