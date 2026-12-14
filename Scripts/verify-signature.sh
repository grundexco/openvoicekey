#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="$1"
mode="$2"
codesign --verify --strict "$app"
details="$(codesign -dv --verbose=4 "$app" 2>&1)"
grep -q 'flags=.*runtime' <<< "$details"
grep -qx 'Identifier=io.github.grundexco.openvoicekey' <<< "$details"
[[ "$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")" == "$(plutil -extract CFBundleVersion raw Resources/Info.plist)" ]]
codesign -d --entitlements - --xml "$app" 2>/dev/null | python3 -c '
import plistlib,sys
entitlements=plistlib.loads(sys.stdin.buffer.read())
if entitlements != {"com.apple.security.device.audio-input":True}:
    sys.exit("Unexpected runtime entitlements")'
case "$mode" in
  --rehearsal)
    grep -qx 'Signature=adhoc' <<< "$details"
    echo 'PASS · local hardened runtime and audio-input only, ad hoc, no distribution approval' ;;
  --distribution|--stapled)
    [[ "${OPENVOICEKEY_TEAM_ID:-}" =~ ^[A-Z0-9]{10}$ ]]
    grep -qx "TeamIdentifier=$OPENVOICEKEY_TEAM_ID" <<< "$details"
    grep -Fqx "Authority=$OPENVOICEKEY_SIGN_IDENTITY" <<< "$details"
    grep -q '^Authority=Developer ID Application: ' <<< "$details"
    grep -q '^Timestamp=' <<< "$details"
    if [[ "$mode" == --stapled ]]; then
      xcrun stapler validate "$app"
      spctl --assess --type execute --verbose=4 "$app"
    fi
    echo "PASS · identity, team, timestamp, runtime and audio input ($mode)" ;;
  *) exit 2 ;;
esac
