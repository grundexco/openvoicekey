#!/bin/bash
# Run on the final installed copy after an in-place update, never staging.
# This operates on one validated OpenVoiceKey bundle only. It cannot approve
# access or change the entries managed by Privacy & Security.
set -euo pipefail
[[ $# -eq 1 ]] || { echo "Usage: bash Scripts/refresh-mac-registration.sh /path/to/OpenVoiceKey.app" >&2; exit 2; }
app="$(cd "$1" && pwd -P)"
[[ "$app" == */OpenVoiceKey.app ]]
info="$app/Contents/Info.plist"
read_key() { /usr/bin/plutil -extract "$1" raw "$info"; }
id="$(read_key CFBundleIdentifier)"
case "$id" in
    io.github.grundexco.openvoicekey|io.github.grundexco.openvoicekey.dev) ;;
    *) echo "Choose the installed application." >&2; exit 2 ;;
esac
[[ "$(read_key CFBundleDisplayName)" == OpenVoiceKey && "$(read_key CFBundleExecutable)" == OpenVoiceKey ]]
[[ "$(read_key CFBundleIconFile)" == OpenVoiceKey.icns && -s "$app/Contents/Resources/OpenVoiceKey.icns" ]]
/usr/bin/codesign --verify --strict "$app"
/usr/bin/swift - "$app" "$id" <<'SWIFT'
import AppKit
import CoreServices
let live = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let id = CommandLine.arguments[2]
let running = NSRunningApplication.runningApplications(withBundleIdentifier: id)
guard running.allSatisfy({ $0.bundleURL?.resolvingSymlinksInPath().path == live.path }) else {
    fputs("A different copy is running. Quit it before registering this copy.\n", stderr)
    exit(2)
}
guard LSRegisterURL(live as CFURL, true) == noErr,
      NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.resolvingSymlinksInPath().path == live.path,
      NSImage(contentsOf: live.appendingPathComponent("Contents/Resources/OpenVoiceKey.icns"))?.isValid == true
else { fputs("Check for other registered copies of this app.\n", stderr); exit(1) }
print("Launch Services resolves this copy and its icon file decodes.")
SWIFT
version="$(read_key CFBundleShortVersionString)"
/usr/bin/mdimport -i "$app"
for round in {1..20}; do
    if [[ "$(/usr/bin/mdls -raw -name kMDItemVersion "$app")" == "$version" &&
          "$(/usr/bin/mdls -raw -name kMDItemDisplayName "$app")" == OpenVoiceKey &&
          "$(/usr/bin/mdls -raw -name kMDItemCFBundleIdentifier "$app")" == "$id" ]]; then
        echo "Spotlight matches OpenVoiceKey $version ($id). Check the Accessibility row separately."
        exit 0
    fi
    sleep 0.25
done
echo "The Spotlight index is excluded, unavailable or stale. No privacy settings changed." >&2
exit 1
