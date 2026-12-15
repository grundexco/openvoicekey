# Release validation guide

Use test-owned data only. Keep logs, audio, API keys, screenshots of personal work and real editor content out of Git. Use a new local macOS account on a test Mac for external integration. Before recording, describe the microphone indicator, retention choice and destination. No live cloud calls are needed.

## Formatting and navigation

Use the examples in [FormattingTests](../Tests/FormattingTests.swift) to compare Natural and Verbatim. In Dictionary try a list, a multi-part instruction, a correction and a command. Disable optional editing. Use three takes in a disposable document. Start with “Please check whether.”, then “The café opens.” and “The door is blue.” Verify one joined phrase and a new sentence, unchanged adjacent text, and standalone entries in History. With Type and copy check the leading space. Repeat after moving the cursor, switching field or window, changing the destination, cancelling, choosing Verbatim and waiting 90 seconds.

With Adapt to typed text off, typing text first should leave the dictated capitalization alone. Enable it only in the disposable profile. Check spaces, line breaks, punctuation on the right, protected fields, unsupported editors, unavailable ranges and a moved caret. No field text belongs in logs, model requests or history.

Check the five everyday sidebar actions, the conditional Setup entry, Settings → Setup, the Command-comma shortcut, General, Appearance, Audio, Privacy, History retention and Models → System prompt. Check the centered record button before the first result and the compact controls afterwards. Confirm light and dark at 804 × 592 and 912 × 654. The scored benchmark uses Verbatim for raw recognition. The 500 additional endurance cycles use Natural.

On a light menu bar, check the 20-point Stop circle is vertically centered. Drop down uses a 34-point row with 7 points on either side of Stop. Both sides stays within the camera height during opening, retraction and reversal. The camera footprint must remain solid black and free of controls. Verify that saved Left and Right settings use this layout. The panel test compares the scaled map with the actual display, samples floating opacity, checks the outline and sends synthetic drag events to the test panel’s grip. It excludes the Stop target. Run the test app through `bash Scripts/smoke.sh --check-window --check-panel` and `bash Scripts/smoke.sh --check-panel --check-inactive` for the separate background check. Run `bash Scripts/smoke.sh --check-close-quit` after building. The latter should exit normally via the real red close button.

### Guided setup, input selection and the menu

Use separate disposable profiles for first launch, upgrade and normal relaunch. Confirm a ready upgrade shows one review, missing permission routes to the relevant step, and an unfinished setup can be skipped and reopened. Simulate a missing selected input. Test physical USB and built-in selection only with authorization. Confirm the audio actually comes from the selected source, system defaults are unchanged and disconnects never send an unintended take. Check rapid releases during startup and changing focus in both Toggle and Hold.

Open the menu with six synthetic entries, including the latest ID twice. Check exactly four distinct rows. Copy each, compare the full Unicode payload on an isolated board and check the history action. Repeat with previews hidden, retention disabled and expired rows. Test native menu geometry and VoiceOver separately on supported macOS versions.

Verify all five destinations are visible at once. Continue to the Accessibility instructions only if typing is selected and access is missing. Back should offer all five again. With approval on a disposable account, confirm the first explicit click requests Accessibility from the app, a second click opens Settings and an existing grant prompts nothing. In the list, verify the amber microphone icon and OpenVoiceKey display name after a fresh install, relaunch and two upgrades at the same path. Check the fallback drag and access refresh separately. Also check first-setup Open at login on and off, skipping, external revocation and login after restart. The automated fixture never calls the actual system registration API.

Build with `bash Scripts/build.sh --fixture`. In a private staging folder with an empty test model directory, run `dist/Fixture/OpenVoiceKey.app/Contents/MacOS/OpenVoiceKey --self-test --download-pair` only if a public model download is appropriate. It starts both Tiny and Turbo from Hugging Face, checks overlap, verifies Tiny and cancels the test Turbo. Budget up to both model sizes. The default offline test suite uses injected transfers. Check Setup and Models for separate progress and retry in both appearances at minimum width. Verify duplicate jobs and a third job are refused, a working model remains available and a slow completion cannot override a later choice. Verify both menu entries navigate to Models. End the test with no orphaned downloads.

Compare all local choices by download size in Setup and Models. Check the active model survives browsing a different download, cancellation and offline failure. During Test hotkey verify the notch shows each tap or Hold release while the microphone stays off. Set a different recording indicator position and repeat. Verify the original position returns for normal takes.

Use an isolated profile and generated audio for automatic practice tests. Test a microphone only in an approved owner session. Check expiry before starting, early release, 20-second cutoff, Escape twice, the red close button, silent input, a changed destination and cancellation while decoding. The sample must clear on exit. A sent paste is unconfirmed until the user confirms it. Check the actual target after refocus. Verify the test leaves normal history, recovery, the second clipboard and prompts untouched. Verify all three window close actions and the hidden status item fallback.

## Reproducible checks

Build from a clean tree on Apple silicon. Record Git SHA, build number, machine, OS, SDK, dependencies, version, archive SHA-256 and model checksum. Rebuild before testing. Use one compiler job at a time.

    bash Scripts/test.sh
    bash Scripts/stress.sh negative
    bash Scripts/stress.sh pilot
    bash Scripts/stress.sh full
    OVK_RUN=second bash Scripts/stress.sh full
    bash Scripts/integration.sh
    bash Scripts/test-upgrade.sh
    bash Scripts/package.sh --rehearsal
    bash Scripts/smoke.sh --check-window --check-panel
    bash Scripts/smoke.sh --render-states
    bash Scripts/qualify.sh --offline

See [logic coverage](../Tests/Stress.md) and [speech scoring](../Tests/Scoring.md). The engine fixture uses a separate Base English download. The upgrade fixture compiles the public 0.4.0 profile code against generated data, verifies the real fixture model before and after rollback, and never opens an old app. A blocked or unavailable test, including exit 77, is a skip.

The offline switch runs only the app under a process-local deny rule for outbound IP using the macOS sandbox utility. If unavailable, record the missing offline evidence. Verify physically disconnected use separately. The synthetic benchmark uses a visible, nonactivating test panel and an injected NSTextView writer. It measures a flushed view plus a frame allowance. It does not measure a third-party editor. Record cold and warm p50, p95 and worst case, recognition and insertion, CPU and post-unload memory. Inspect growth after warmup. Run an instrumented profiler if the post-unload trajectory continues climbing.

Only with existing Accessibility and event posting access, run the disposable integration suite from a GUI session using the following command. It briefly takes focus. It never uses the general clipboard.

    bash Scripts/test-delivery.sh

The receiver confirms its own key window, editor and expected caret or selection before each fresh delivery test. In the continuation case it withholds the first window until a Stop has been refused. The original Stop must remain refused after the editor opens. Confirm three new takes preserve adjacent text. A real deactivation ends the check without reactivating the receiver or retrying a write. Keep interrupted runs separate from successes. The safety matrix also checks the test editor itself. A requested change of window, field, caret or selection must succeed before the receiver acknowledges it. Count only complete runs with all 100 refusals, no write and no clipboard change.

## Camera and desktop check

On a notched Mac in the development build, choose **Both sides → Compare**. Preview B1 through B4. B1 is the live design with 11 bars and a 14-point maximum height. Verify the timer, waveform and Stop remain outside the camera. After Stop, check the waveform-to-text symbol and bright progress ring with another editor focused. Reduce Motion should pause the ring. Done or Stop must close the preview and restore the live design. Preview choices must never write a layout preference or start audio.

Use **Settings → Appearance → Show on screen** with the microphone off. Switch among all four positions. On a notched Mac, verify that Both sides expands only sideways in the menu bar with the live waveform on the left and the timer and Stop on the right. Inspect a crowded menu and verify that dismissal restores access. Drop down must remain centered under the housing with no gap. Check that Bottom and Custom share its timer, waveform and Stop. Drag Custom on the desktop in preview, while recording, during Escape confirmation, during transcription and editing, and on each result. Hold Copied for more than two seconds and confirm it stays visible through mouse-up, then expires. Check a single drag across a state change. Test Stop, Copy, View, Setup and Dismiss independently. Confirm the map follows and the position survives relaunch. Check for a solid black background in all positions, including after upgrading a profile with translucency enabled. On Both sides, look for a smooth curve into the top edge on both ends. Check that the line of light stays outside the camera and disappears as the shape settles. Reverse the animation mid-opening and check for jumps. With Reduce Motion enabled verify there is no highlight or expanding motion. Confirm previews never take focus. Repeat in both appearances, with a side Dock, Reduce Motion, scaled display mode, Mission Control, Spaces, a full-screen test window and a flat display. Both sides should fall back to Drop down where no cutout is available.

The automated panel check samples the test view’s own pixels, panel coordinates, collection behavior and animation. It cannot see the physical cutout or verify a real Mission Control gesture. Record these separately.

## Physical editor matrix

Use both macOS 14 on an older supported Apple silicon Mac and current macOS on the reference Mac. Identify each machine by model family only. Keep the following sheet per OS. Count every first attempt, including safe fallback. A failure remains in the denominator even if a retry works. Repeat the matrix on the final signed archive.

| Application | Disposable field | Attempts per run |
| --- | --- | ---: |
| TextEdit | Plain-text document | 40 |
| Apple Notes | Empty local note, syncing disabled | 40 |
| Safari | Local textarea | 40 |
| Chromium | Local contenteditable rich editor | 40 |
| VS Code | Untitled local text buffer, no extensions | 40 |
| Firefox | Same local web fixtures, short and long | Separate |
| Codex | Empty disposable composer, never submit | Separate |

For each of the first five destinations, cross five routes, two lengths, two contents and two outputs. The routes are stable focus, switching to the target just before Stop, returning to the target within 100 ms of Stop, two windows in one process and delayed browser focus or native field activation. Lengths are 20 and 1,214 characters. Content is ASCII or Unicode including accents and emoji. Outputs are Type in the active text box and Type and copy. Use a known-text fixture to isolate delivery from recognition. Compare against the exact received transcript when testing speech separately. Start at a marked caret with text before and after. After delivery, leave and refocus the editor. Verify exactly one surviving insertion and unchanged adjacent text. Remove only the synthetic text. Never press Return in a composer.

Classify each first attempt as persisted exactly once, recoverable fallback, duplicate, wrong target, lost result or other failure. A sent Paste, a successful AX status and an unchanged clipboard cannot establish persistence. Require at least 39/40 in every named target, 198/200 overall, and no safety violations. Record Firefox and Codex separately. The fixture WebKit view is not Safari, Firefox or Chromium.

Also replace one editable selection in every editor with native insertion or Paste as applicable. Verify adjacent text and only one insertion. Repeat with multiline text, emoji, and a changed selection at the same offset.

Test 100 negatives separately. Cover 10 offsets in each of these 10 situations: selection changed after Stop, password field, read-only field, changed caret, another window, another field, switch away and back after Stop, missing access, expired focus retry and ambiguous direct-write response. A refused command must offer recovery. A timed-out write must never be retried automatically. Require zero unsafe writes, duplicates, false success or lost results. For an ambiguous write check the field before manual paste.

## Device and usability gates

- Per test machine use 40 right Option taps, 30 left Option taps and 30 configured chords. Require 99/100 detections. Try 25 typing, 25 clicking, 25 mixed modifiers and 25 held or repeat gestures. Require 0/100 false starts. Verify press and release, conflict rollback, microphone-off key testing, double Escape, sleep, wake, revoked access and reconnection.
- Verify microphone refusal and restoration, disconnected input, Bluetooth switch and loss, no input, low disk, cancelled model installation and offline relaunch. Compare a built-in mic and another input. Listen on speakers and headphones. Score intelligibility, cue harshness and recording state separately.
- Use the keyboard alone and VoiceOver. Check labels, Tab order, focus and dismissal across Setup, Dictate, recovery, settings, menus and close/reopen. Try both appearances, higher contrast, Reduce Motion, Reduce Transparency, a crowded menu, a second screen, desktop spaces and a side Dock. Test all menu icons, indicator layouts and sound profiles.
- Use all five outputs. Verify no automatic paste after an unverified destination, unavailable editing, a cancelled take or timeout. Copy something else during recognition and temporary Paste. The newer copy must win. Verify local deletion, expiry, History Off, the second clipboard, denial and removal of a disposable credential. Confirm zero recording files, analytics or background screen access. Test only mocked providers until the owner separately approves real calls.

## First-run and seven-day beta

Recruit ten consenting volunteers only after trusted install is verified and the owner approves outreach. Do not include the developer in the ten. Use a fresh account with normal Gatekeeper. Give every participant the same download and the task “Install the app and dictate a short sentence into an empty document. Show how you would recover your words if the insertion failed.” Offer no setup coaching. Stop at five minutes. Record download time separately and include it in elapsed time. Record whether the person understood the destination and privacy choices. Require 9/10 completed first dictations in five minutes.

For one week allow voluntary use with no reminders or automatic analytics. At the end ask participants to tally distinct days used and whether they recovered failed results. Require 7/10 using it on three or more days. Opt-in counts only. Record aggregate device types, voluntary use, physical shortcut outcomes, recovery, microphone quality and sound ratings separately. No dictated text, recordings, personal identifiers, secrets or clipboard contents. Missing responses stay unverified. Repeat the speech rubric with consensual real speech before making user-accuracy claims.

## Long recordings and confidence

Run the following after building the rehearsal in dist and preparing the 50
generated phrases with the offline qualification script. Use only a disposable
profile. The second command needs verified Base English and Turbo weights in
the same test model directory. Remove the Turbo flag for Base alone. The hour
test feeds generated PCM faster than real time. Record elapsed time, memory,
first-pass errors and time to finish independently of physical microphone trials.

```sh
dist/OpenVoiceKey.app/Contents/MacOS/OpenVoiceKey --self-test --check-long
bash Scripts/test-stream.sh --turbo > .build/short.log 2>&1
bash Scripts/test-stream.sh --turbo --hour > .build/hour.log 2>&1
python3 Scripts/score-stream.py .build/short.log .build/hour.log
```

Inspect every changed quantity in the noise sweep. Compare deliberate repetitions,
two loop patterns, silence, rumble, unbroken speech, sentence boundaries and
spoken-command examples. Turn History off and cancel a take during an active
decode. The original clipboard and preceding result must survive. Use generated
text for Vision tests. Do not use personal windows, a real calendar or private
conversation history. Real microphone, editor and long-session trials require
separate, explicit participation.
