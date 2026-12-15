# Contributing to OpenVoiceKey

Use the build and test commands in the README and the [release matrix](docs/TESTING.md). Keep pull requests focused.
Include the operating system, test results, and anything left unverified.

The Swift core owns the settings, cleanup rules, transcript expiration,
session transitions and provider protocols. Native Mac code owns audio, the
menu, shortcuts, insertion and Keychain access. Keep platform-specific code
separate so other platforms can implement the same behavior.

## Manual test guide

Use a disposable document and synthetic phrases. Do not include recordings,
API keys, private dictations or screenshots of unrelated work in reports.

1. With no microphone permission, verify that launching and browsing models
   never prompts. Request access in Setup, decline it and verify recovery.
2. Enable a non-modifier shortcut, press and hold it, then release. It should start once.
   A second press stops. Test another shortcut if the first conflicts.
3. Dictate into an empty TextEdit document. Confirm the cursor receives the
   transcript once. Highlight a passage before Stop and verify a single replacement. Repeat in a browser and an editor. A manual copy result
   is expected when the field cannot be verified.
4. Switch to a browser while speaking, return to the editor and stop
   immediately. Confirm one insertion. Repeat with two windows of one app
   and a long transcript. Then switch apps after Stop and return during
   recognition. Verify no insertion, including after moving the cursor,
   selecting text or focusing an empty secure field. Check that temporary
   Paste restores the clipboard and Type and copy keeps the transcript.
5. Press Esc once or hold it and confirm recording continues. Press twice
   within two seconds while recording and again during transcription. Verify
   no delivery or history entry. Test Escape in another app after the take.
   Disconnect the microphone and sleep the Mac during a take.
   The next dictation should still work.
6. Turn history off and restart. Check that transcripts are gone. Disconnect
   the network and confirm an installed model still works.
7. Optional cloud tests may incur charges. Use your own key and synthetic
   phrases only. Verify an invalid key shows an error without a second provider.
8. Try a modifier tap, then use that modifier while typing. Only a tap should
   trigger recording. Test Cancel in the shortcut recorder and a reserved chord.
9. Preview each indicator position. Select Custom, drag the preview, relaunch, switch displays and
   confirm the indicator is reachable. The preview must never start capture.
10. In a disposable test profile, verify all five outputs, including the second
    clipboard menu actions, clipboard independence and expiration.
11. Change models and check separate hints and system prompts. Try the local
    editor with synthetic text if available. Check that a failed edit returns
    the unedited transcript for review without copying or insertion.

12. Choose Right Option and Test hotkey. Tap left Option, then right Option twice.
    The count should be two and the mic should remain off. Check the local
    fallback before allowing Input Monitoring. Check All apps with a disposable
    text editor focused, including after sleep and after reopening the app.
13. Launch the actual bundle from Finder. Click the waveform on the right
    of the menu bar. Try Copy latest, a recent item and All dictations. Open Settings to find Audio and Appearance. Close with the
    red button and verify the Dock icon disappears. Choose Show OpenVoiceKey
    to restore it. Repeat with ⌘W. When macOS hides the item, check that
    the Dock remains available. The automated menu fixture cannot establish
    visibility on the user’s desktop. Check that all four icon choices
    update the same item and survive a relaunch.
14. Preview all six cues in each of the eight sound packs.
    Switch packs midway through Start + stop, then leave Audio during a preview. Test mute, volume and a cancelled take. A fast result
    skips processing. A slower result plays one processing cue. Check that
    speaker playback does not create a spurious transcript on a silent take.

15. Check Setup after an upgrade and in a new profile. With manual review
    selected, microphone access and a working model should suffice. With cursor
    output, check the global shortcut and Accessibility separately. Try Test hotkey
    with an empty TextEdit field. Verify the field remains empty.
16. Verify that Dictionary has manual spelling rules and no Choose Window
    action. Standard builds must not link ScreenCaptureKit or request screen
    permission. Generated image fixtures exercise local recognition only.
17. Preview the top indicator, stop and immediately restart the preview.
    In Compact, verify the timer stays visible, actual input levels change
    with speech and hovering reveals no extra recording button. Check
    for a smooth reveal with no grip, no jump on a single click and no stale
    dismissal. Check that only Custom preview can be dragged. Try a side Dock, Reduce Motion and Reduce Transparency.

18. Check the key in light and dark mode with increased contrast and Reduce Motion.
    Use Tab to reach the controls and Escape to cancel. Check text selection and
    VoiceOver labels for the key, timer, transcript and sound previews.
19. Compare the key press and release on laptop speakers and headphones. Listen
    for abrupt cuts and verify that a fast result leaves room for the release.

20. In a fresh test profile, open Set Up Input Monitoring. Check for a native
    request only after clicking Allow in other apps. Test prior denial, an
    existing grant, an app missing from the list and Quit & Reopen. Confirm
    Show in Finder selects the running build. Tap twice inside the app, then
    twice in Finder. Only the second pair should verify global access.

21. Test insertion in TextEdit and a web editor. Verify that the field
    focused at Stop keeps focus, that a new clipboard copy wins during a temporary
    paste, and that no direct write is duplicated. Disable the ⌘V fallback
    and check that the indicator offers Copy when direct insertion fails.

22. Start with a working shortcut combination and try Right Option. Confirm
    the combination cannot pass the modifier test. Go back and verify the
    original combo still works. Repeat with two external Right Option taps
    and confirm that the key changes only after clicking Use Right Option.
23. Rebuild without signing credentials. If the switch shows an older grant,
    compare the running build’s access with Setup and re-add the current copy.
    Check that navigating away from a mic-off test restores normal dictation.

24. In a disposable Mac session with Accessibility already granted to the
    test runner, run `bash Scripts/test-delivery.sh`. The disposable windows
    take focus briefly. The receiver routes the actual ⌘V to the private
    test board using AppKit’s readSelection method. The WebKit case must
    observe the expected content and an input event. Exit 77 means skipped.
    Also test a real web editor manually. Do not submit the text.

Run the package script before tagging a release. Verify the archive, checksum,
version, bundled license and privacy defaults. Document which tests actually ran.
