#!/bin/bash
# Runs the test on a simulator, after xcodebuild build-for-testing into build/. Pictures end up in pictures/<device>.
#   tests/run.sh "iPhone Duo" 27.1
set -o pipefail
cd "$(dirname "$0")/.."
SIMULATOR=$(xcrun simctl list devices available -j | jq -r --arg d "$1" --arg r "iOS-${2/./-}" '.devices | to_entries[] | select(.key | contains($r)) | .value[] | select(.name == $d) | .udid' | head -1)
[ -n "$SIMULATOR" ] || { echo "No $1 with iOS $2"; exit 1; }
export SIMULATOR PICTURES="$PWD/pictures/$1"
mkdir -p "$PICTURES"
# A Mac has no timeout command, and a simulator can hang.
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }
step() { echo "$(date +%T) $*"; }
step "Starting $1"
limit 120 xcrun simctl boot "$SIMULATOR"
python3 -u tests/server.py > "$PICTURES/server.log" 2>&1 &
# GitHub's Macs only have memory for one simulator, so this one must be gone before the next is started.
trap 'kill %1; limit 120 xcrun simctl shutdown "$SIMULATOR"; pkill -9 -f launchd_sim; sleep 5' EXIT
limit 300 xcrun simctl bootstatus "$SIMULATOR" | tail -1
step "Testing"
limit 960 xcodebuild test-without-building -test-timeouts-enabled YES -maximum-test-execution-time-allowance 900 -project Orihon.xcodeproj -scheme Orihon -destination "id=$SIMULATOR" -derivedDataPath build 2>&1 | tee "$PICTURES/test.log" | grep -E "error:|\*\* |passed|failed|^Pose"
result=$?
step "Done: $result"
if [ $result != 0 ]; then
  find ~/Library/Logs/DiagnosticReports -name "Orihon*" -newer "$PICTURES/server.log" -exec cp {} "$PICTURES" \;
  top -l 2 -n 15 -o cpu | tail -28 > "$PICTURES/top.log"
  limit 60 xcrun simctl io "$SIMULATOR" screenshot "$PICTURES/zz-last.png"
  grep -E "    t = " "$PICTURES/test.log" | tail -40
  tail -30 "$PICTURES/server.log"
fi
exit $result
