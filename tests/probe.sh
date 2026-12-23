#!/bin/bash
# What can this Mac do with an iPhone Duo?
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }
say() { echo "$(date +%T) load $(sysctl -n vm.loadavg | cut -d' ' -f2) $*"; }
mkdir -p probe; exec > >(tee probe/log.txt) 2>&1
sysctl -n hw.ncpu hw.memsize; df -h / | tail -1; xcrun simctl list runtimes
find_phone() { xcrun simctl list devices available -j | jq -r --arg r "$1" '.devices | to_entries[] | select(.key | contains($r)) | .value[] | select(.name == "iPhone Duo") | .udid' | head -1; }
look() { # id, name, tries
  xcrun simctl boot "$1"; say "$2 booting"; limit 400 xcrun simctl bootstatus "$1" | tail -1; say "$2 booted"
  limit 60 xcrun simctl io "$1" enumerate > "probe/$2-displays.txt"; say "displays listed: $?"
  for i in $(seq 1 "$3"); do
    limit 45 xcrun simctl io "$1" screenshot "probe/$2-$i.png" >/dev/null 2>&1; say "$2 picture $i: $? $(stat -f %z "probe/$2-$i.png" 2>/dev/null)"; sleep 20
  done
  limit 60 xcrun simctl spawn "$1" log show --last 15m --predicate 'eventMessage CONTAINS[c] "hinge"' --style compact 2>/dev/null | head -60 > "probe/$2-hinge.txt"
  limit 120 xcrun simctl shutdown "$1"; pkill -9 -f launchd_sim; sleep 5; say "$2 gone"
}
look "$(find_phone iOS-27-2)" duo-27-2 14
say "fetching iOS 27.3"
limit 1200 xcodebuild -downloadPlatform iOS -buildVersion 27.3 2>&1 | tail -3
say "fetched"; df -h / | tail -1; xcrun simctl list runtimes; xcrun simctl list devicetypes | grep -i duo
ID=$(find_phone iOS-27-3); [ -n "$ID" ] || ID=$(xcrun simctl create "iPhone Duo" com.apple.CoreSimulator.SimDeviceType.iPhone-Duo "$(xcrun simctl list runtimes -j | jq -r '.runtimes[] | select(.version | startswith("27.3")) | .identifier' | head -1)")
[ -n "$ID" ] && look "$ID" duo-27-3 10
