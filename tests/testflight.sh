#!/bin/bash
# Builds the app and sends it to TestFlight. The secrets APP_STORE_KEY, APP_STORE_KEY_ID, APP_STORE_ISSUER_ID and APPLE_TEAM_ID are only
# on GitHub. The log can be read by everyone, so nothing is shown but errors, without the name of the team.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
show() { grep -E "error:|\*\* " | sed -E 's/[Tt]eam "[^"]*"/the team/g' | sort -u || true; }

(umask 077 && printf '%s\n' "$APP_STORE_KEY" > "$work/key.p8")
openssl pkey -in "$work/key.p8" -noout 2>/dev/null || { echo "::error::APP_STORE_KEY isn't the whole key. It begins with -----BEGIN PRIVATE KEY----- and ends with -----END PRIVATE KEY-----"; exit 1; }

# Copied on a phone, a value easily gets a space or a line with it.
clean() { printf '%s' "$1" | tr -d '[:space:]'; }
APP_STORE_KEY_ID=$(clean "$APP_STORE_KEY_ID") APP_STORE_ISSUER_ID=$(clean "$APP_STORE_ISSUER_ID" | tr A-F a-f) APPLE_TEAM_ID=$(clean "$APPLE_TEAM_ID")
export APP_STORE_KEY_ID APP_STORE_ISSUER_ID
# The Bogreol one can subscribe to in the app, by the year or the month. Without it nothing is sold.
ORIHON_SERVICE=$(clean "${ORIHON_SERVICE:-}")
case "$ORIHON_SERVICE" in
  "") echo "Without a library to subscribe to: ORIHON_SERVICE isn't set" ;;
  https://?*) ;;
  *) echo "::error::ORIHON_SERVICE must be a whole address that begins with https://"; exit 1 ;;
esac
team=$(python3 tests/apple.py "$work/key.p8")
echo "::add-mask::$team"
[ "$team" = "$APPLE_TEAM_ID" ] || echo "::warning::APPLE_TEAM_ID isn't the team the key belongs to. The key's own team is used"
APPLE_TEAM_ID=$team

# The tests only build with DEBUG. What is in Testing.swift must be in both its halves, or this is where it stops.
# Apple signs it when it is sent. Signed here, every new Mac would ask Apple for another certificate, and there is a limit to those.
xcodebuild archive -project Orihon.xcodeproj -scheme Orihon -destination "generic/platform=iOS" -archivePath "$work/Orihon.xcarchive" -derivedDataPath "$work/build" CODE_SIGNING_ALLOWED=NO DEVELOPMENT_TEAM="$APPLE_TEAM_ID" ORIHON_SERVICE="${ORIHON_SERVICE:-}" 2>&1 | show
app="$work/Orihon.xcarchive/Products/Applications/Orihon.app"
[ -d "$app" ]
[ "$(/usr/libexec/PlistBuddy -c "Print :OrihonService" "$app/Info.plist")" = "$ORIHON_SERVICE" ] || { echo "::error::The app wasn't given the address of the library"; exit 1; }
# What each part may do is read from its signature, so they get one of their own first. The innermost comes first.
for part in "$app"/PlugIns/*.appex "$app"; do codesign --force --sign - --entitlements AppGroup.entitlements "$part"; done

send() {
  cat > "$work/$1.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>method</key><string>app-store-connect</string>
<key>destination</key><string>$1</string>
<key>signingStyle</key><string>automatic</string>
<key>teamID</key><string>$APPLE_TEAM_ID</string>
<key>manageAppVersionAndBuildNumber</key><true/>
</dict></plist>
PLIST
  xcodebuild -exportArchive -archivePath "$work/Orihon.xcarchive" -exportOptionsPlist "$work/$1.plist" -exportPath "$work/$1" -allowProvisioningUpdates \
    -authenticationKeyPath "$work/key.p8" -authenticationKeyID "$APP_STORE_KEY_ID" -authenticationKeyIssuerID "$APP_STORE_ISSUER_ID" 2>&1 | show
}
# Without the app group the widgets and the share button would be empty, and nobody would be told.
send export
unzip -q "$work"/export/*.ipa -d "$work/ipa"
for part in "$work"/ipa/Payload/Orihon.app "$work"/ipa/Payload/Orihon.app/PlugIns/*.appex; do
  codesign -d --entitlements - --xml "$part" 2>/dev/null | grep -q group.dk.byhartvig.orihon || { echo "::error::$(basename "$part") lost its app group"; exit 1; }
done
send upload
