#!/bin/bash
# Run by server.py for the UI test, which can't do these things from inside the simulator.
#   host.sh pose closed|open|half|table
#   host.sh picture <name>
set -e
case $1 in
  picture)
    mkdir -p "${PICTURES:=pictures}"
    xcrun simctl io "$SIMULATOR" screenshot --mask=alpha "$PICTURES/$(python3 -c 'import sys, urllib.parse; print(urllib.parse.unquote(sys.argv[1]))' "$2").png"
    ;;
  pose)
    echo "not known yet: $2"
    exit 1
    ;;
esac
