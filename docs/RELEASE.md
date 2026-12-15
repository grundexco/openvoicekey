# Mac installation and recovery

**Status · 0.19.0 (28) is a local rehearsal.** The public preview is older. The rehearsal is ad hoc signed. No public distribution or broad editor compatibility claim is approved.

## What changed

Setup separates the destination choice from Accessibility. Only typing requires that permission. Open at login is selected initially and applied when a new user finishes setup. General reflects the actual macOS Login Items state. Right Option remains the default, with Option + Space and Right Command as quick alternatives. Models now leads to a per-model System prompt editor. Prompt editing stays optional.

The position map reflects the current display. Drag Custom at any stage, including while transcribing or viewing a result. A message waits until you let go before its timer restarts. All four positions now use solid black. Both sides curves into the screen edge as it expands, with a brief reflection along the sides. Bottom and Custom ease into place. Reduce Motion disables the animation and highlight.

Settings → Appearance has one choice of position. Drop down remains the default. Both sides places a low-profile waveform on the left and the timer beside Stop on the right. After Stop, a waveform pointing to text and a bright ring indicate transcription. The panel opens in the camera row and can temporarily cover adjacent menus. It falls back to Drop down on displays without space for both controls or without a cutout. Bottom and Custom share the same waveform and Stop control. Previously saved corner and top placements appear under Custom.

Choose from eight packs in Settings → Audio. Luma is the default and replaces retired packs. Volume, mute and processing choices carry over. Start + stop previews the pair with the microphone off.

Compare local models by download size in Setup and Models. Start up to two downloads and continue Setup. Check Models to cancel or retry each one. The last model requested wins even if the first one finishes later. An existing model stays available until the replacement verifies and any take finishes. Use the hotkey test for microphone-off feedback below the camera. Try a 20-second local voice sample with an optional typing check. Choose what closing the window does in Setup or Settings → General.

First launch guides you through microphone, model, destination, hotkey and a microphone-off test. On upgrade, a working configuration gets a short review. Choose Toggle or Hold in General. The menu previews the latest take and up to three previous results. Turn previews off in Settings → Privacy.

The sidebar keeps Dictate, History, Dictionary, Models and Settings. Setup is visible until ready and remains available from Settings. Prompts live in Models. General includes shortcut and output.

Record for up to an hour. Local recognition runs in short windows while you speak. A time limit, suspected loop, disputed fact or partial local result requires review before delivery. A cancelled recording is discarded. Cloud uploads start only at Stop and can require several paid requests. Check long recordings for boundary mistakes.

Natural supports spoken punctuation and explicit corrections. Verbatim preserves the old Faithful setting. Spelling and Polished are available too. Optional title hints and one-window spelling operate locally. The larger-model recheck requires installed weights and is off by default. See [cleanup examples and cursor privacy](../README.md#choose-the-right-level-of-cleanup). A typed-text check is optional and disabled by default.

## Install and update

Use a Developer ID signed and notarized download when the maintainer publishes one. Compare its SHA-256 against the published release. Expand the ZIP, move OpenVoiceKey into Applications and launch that copy from Finder. If Gatekeeper blocks the app, stop and report the build and download source. Do not turn off Gatekeeper. Allow microphone input only when ready to dictate. Choose Review for manual use, or allow Accessibility for insertion. Listening to Right Option and writing to another app require separate checks. Normal dictation needs no screen permission.

Before upgrading, finish or discard the current take, quit the app from the menu bar and retain the prior verified download. Back up the OpenVoiceKey folder using Settings → Privacy → Show local storage in Finder. Treat the backup as sensitive plain text. Install the replacement in the same location. Check Setup, dictionary, model, output and retention before speaking. Confirm that the app can open offline after installing a local model. Catalog checks update the list of models only. App updates are manual.

Use a single copy at a time. Development and release have separate bundle identifiers but share the local data folder. A development build or a switch in signing identity may require new approvals. The presence of the app name in Settings alone does not prove the current copy has access.

## If something goes wrong

- **No words appeared.** Look at the destination before pasting again. Paste sent means a command was posted. Verify the actual text, then use Copy latest or Dictate if needed. Keep the cursor or single selection in focus after Stop. A stable highlight in an editable field can be replaced. Changed ranges, secure fields and unverifiable targets are refused. Automatic stop does not choose a destination.
- **A copy changed while you were waiting.** The new copy takes priority. Review the transcript and copy it manually. When automatic insertion is unsuitable, choose Review or Second clipboard.
- **Accessibility shows a blank icon or .app suffix.** Finish any takes and downloads. Keep one installed copy at a stable path. Reopen System Settings and check that the switch and the microphone-off test agree. If access is missing, click Allow Accessibility… in Setup to request it from the running app. Open Accessibility takes you to the list if the prompt was previously dismissed. Drag the icon from Setup only if the app is missing. A visual mismatch alone does not mean access is off. Developers can run `bash Scripts/refresh-mac-registration.sh /path/to/OpenVoiceKey.app` on the installed copy after an update. This checks the bundle and refreshes its Launch Services and Spotlight metadata. It cannot alter privacy permissions or force System Settings to redraw a cached entry.
- **Right Option only works inside the app.** Keep a working chord while running the microphone-off test in Setup. Verify two taps outside the app. If the status and the Settings switch differ, check which copy is running. Check Accessibility separately for insertion. A typed chord while holding Option should never start capture.
- **The microphone stops or the input disappears.** Check Sound → Input, reconnect the device and try a new take. A cancelled or interrupted recording is not archived. A successfully recognized transcript remains available when optional editing fails.
- **Model or disk error.** Check available space. Use Models to retry the verified download. Do not remove the only working model before a replacement works. If a profile cannot be read, quit, make a private backup and restore the damaged file from a known-good copy. Do not share the profile with support.

## Compatibility under evaluation

Apple silicon and macOS 14 or newer are the build target. AppKit and an isolated WebKit editor have automated coverage. TextEdit, Notes, Safari, Chromium, VS Code, Firefox and Codex require the [physical trials](TESTING.md). Until verified, choose review or manual copy for sensitive work. Cloud connectors are experimental and require separate provider validation.

## Support

Report a non-sensitive [issue on GitHub](https://github.com/grundexco/openvoicekey/issues). Use invented examples only. Settings → Privacy → Preview support summary shows the full optional summary before copying. It is never automatically uploaded. Security reports should use the repository’s private vulnerability reporting channel if available. If it is unavailable, ask the maintainer for a private contact without posting details. A confirmed private channel is required before launch.

## Rollback and removal

If a build inserts into an unintended field, loses recognized text, uploads unexpectedly or crashes repeatedly, stop using it and preserve only non-sensitive reproduction details. The maintainer should halt distribution pending investigation. Quit before replacing the application with the prior trusted signed build. Restore the matching private data backup only if necessary. A rollback can restore expired history, so check retention before using it. Recheck permission status and a disposable dictation. If no trusted signed build exists, leave the app stopped.

To uninstall, remove saved API keys from Models first. Clear history and the second clipboard if desired. Quit, remove the app, and remove the local OpenVoiceKey data folder only if no other copy needs those models or settings. Backups, clipboard managers and third-party provider data are managed separately.

## Maintainer gates

1. Freeze the exact Git SHA, version, higher bundle build number, dependency hashes and fixture versions. Keep the approved icon, licenses and cue credits. Rebuild from a clean checkout. Run the [validation guide](TESTING.md). Retain the private run manifest. Obtain green CI for that SHA.
2. For ongoing local development select one Apple Development identity with OPENVOICEKEY_SIGN_IDENTITY, run bash Scripts/build.sh --development and keep the same dev path. Verify preflight before and after two changed signed builds. Never assume ad hoc hash changes preserve grants. See [Apple code identity](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements).
3. On the owner-approved release Mac select the exact Developer ID Application identity and OPENVOICEKEY_TEAM_ID. Run bash Scripts/package.sh --distribution. Require the correct team, timestamp, hardened runtime and only the audio-input entitlement. This step uses signing credentials. No script submits software to Apple.
4. With separate approval follow [Apple’s notarization workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow). Submit the signed ZIP, retain the accepted result, staple to the original app and validate the ticket. Create a **new ZIP from the stapled app** without rebuilding it. Recompute the checksum. Extract it into an empty directory and run bash Scripts/verify-signature.sh with the extracted app path and --stapled. Compare the entire bundle to the stapled original.
5. Run the extracted package tests again, then normal browser download, clean install, offline relaunch, permissions and signed-to-signed upgrade, rollback, physical editor and beta trials. Preserve failures and invalidate affected evidence on each change. Obtain explicit approval before any public tag or release.
