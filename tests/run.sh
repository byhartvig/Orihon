#!/bin/bash
# Runs the test on a simulator, after xcodebuild build-for-testing into build/. Pictures end up in pictures/<device>.
#   tests/run.sh "iPhone Duo" 27.3
# Only a part of the tests with "reading", "more" or "rest" after that, about as long each. Or one test, by its name.
set -o pipefail
cd "$(dirname "$0")/.."
# A Mac has no timeout command, and a simulator can hang.
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }
step() { echo "$(date +%T) $*"; }
find_phone() { xcrun simctl list devices available -j | jq -r --arg d "$1" --arg r "iOS-${2/./-}" '.devices | to_entries[] | select(.key | contains($r)) | .value[] | select(.name == $d) | .udid' | head -1; }
SIMULATOR=$(find_phone "$1" "$2")
if [ -z "$SIMULATOR" ]; then
  step "Fetching iOS $2"
  limit 1200 xcodebuild -downloadPlatform iOS -buildVersion "$2" | tail -1
  SIMULATOR=$(find_phone "$1" "$2")
  [ -n "$SIMULATOR" ] || SIMULATOR=$(xcrun simctl create "$1" "com.apple.CoreSimulator.SimDeviceType.${1// /-}" "com.apple.CoreSimulator.SimRuntime.iOS-${2/./-}") || exit 1
fi
export SIMULATOR PICTURES="$PWD/pictures/$1"
mkdir -p "$PICTURES"
touch "$PICTURES/started"
step "Starting $1"
limit 120 xcrun simctl boot "$SIMULATOR"
python3 -u tests/server.py > "$PICTURES/server.log" 2>&1 &
# How hard the app and its pages work: all of the time spent so far, every five seconds. It should stand still when nothing happens.
(while sleep 5; do ps -Aro time=,%cpu=,comm= | awk -v now="$(date +%T)" '/Orihon.app\/Orihon$|WebKit.(WebContent|GPU)$|backboardd$/ {n = split($0, p, "/"); print now, $1, $2, p[n]}'; done) > "$PICTURES/cpu.log" 2>&1 &
trap 'kill %1 %2; limit 60 xcrun simctl shutdown "$SIMULATOR"' EXIT
limit 600 xcrun simctl bootstatus "$SIMULATOR" | tail -1
# A new phone keeps the Mac so busy at first that its pictures are black and the test gives up. 8 minutes at most.
for i in {1..32}; do
  sleep 15
  load=$(sysctl -n vm.loadavg | awk '{print int($2)}')
  [ $i -lt 8 ] || [ $load -gt 30 ] || break
done
step "Load $load"
ALL=OrihonUITests/ReadingTests
MORE="testComic testMore testPlaces testShare testTranslation"
case "$3" in
  reading) only="-only-testing:$ALL/testReading" ;;
  more) only=$(printf -- "-only-testing:$ALL/%s " $MORE) ;;
  # Whatever the other two don't run, so a new test is never forgotten.
  rest) only=$(printf -- "-skip-testing:$ALL/%s " testReading $MORE) ;;
  test*) only="-only-testing:$ALL/$3" ;;
esac
step "Testing"
# Now and then a simulator never tells that an animation is over, and then each press takes a minute.
limit 3300 xcodebuild test-without-building -test-timeouts-enabled YES -default-test-execution-time-allowance 3000 -maximum-test-execution-time-allowance 3000 -project Orihon.xcodeproj -scheme Orihon -destination "id=$SIMULATOR" -derivedDataPath build $only 2>&1 | tee "$PICTURES/test.log" | grep -E "error:|\*\* |passed|failed|^Pose"
result=$?
step "Done: $result"
if [ $result != 0 ]; then
  # A busy Mac takes a while to write a crash down.
  sleep 30
  find ~/Library/Logs/DiagnosticReports -name "Orihon*" -newer "$PICTURES/started" -exec cp {} "$PICTURES" \;
  top -l 2 -n 15 -o cpu | tail -28 > "$PICTURES/top.log"
  limit 60 xcrun simctl io "$SIMULATOR" screenshot "$PICTURES/zz-last.png"
  grep -E "    t = " "$PICTURES/test.log" | tail -40
  tail -30 "$PICTURES/server.log"
fi
exit $result
