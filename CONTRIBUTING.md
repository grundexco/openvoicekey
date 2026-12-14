# Contributing to OpenVoiceKey

Use the build and test commands in the README. Keep pull requests focused.
Include the operating system, test results, and anything left unverified.

The Swift core owns the settings, cleanup rules, transcript expiration,
session transitions and provider protocols. Native Mac code owns audio, the
menu, shortcuts, insertion and Keychain access. Keep platform-specific code
separate so other platforms can implement the same behavior.

## Manual test guide

Use a disposable document and synthetic phrases. Do not include recordings,
API keys, private dictations or screenshots of unrelated work in reports.

1. With no microphone permission, verify that launching and browsing models
   never prompts. Start a recording, decline access and verify recovery.
2. Enable a non-modifier shortcut, press and hold it, then release. It should start once.
   A second press stops. Test another shortcut if the first conflicts.
3. Dictate into an empty TextEdit document. Confirm the cursor receives the
   transcript once. Repeat in a browser and an editor. A manual copy result
   is expected when the field cannot be verified.
4. Switch apps or move the cursor before recognition finishes. Confirm that
   the wrong field receives no text. Verify normal dictation leaves clipboard
   contents unchanged. Test a selection and a blank secure field with fake text.
5. Cancel during recording and transcription. Disconnect the microphone and
   sleep the Mac during a take. The next dictation should still work.
6. Turn history off and restart. Check that transcripts are gone. Disconnect
   the network and confirm an installed model still works.
7. Optional cloud tests may incur charges. Use your own key and synthetic
   phrases only. Verify an invalid key shows an error without a second provider.
8. Try a modifier tap, then use that modifier while typing. Only a tap should
   trigger recording. Test Cancel in the shortcut recorder and a reserved chord.
9. Preview each indicator style. Drag the timer, relaunch, switch displays and
   confirm the indicator is reachable. The preview must never start capture.
10. In a disposable test profile, verify all five outputs, including the second
    clipboard menu actions, clipboard independence and expiration.
11. Change models and check separate hints and system prompts. Try the local
    editor with synthetic text if available. Check that a failed edit returns
    the unedited transcript for review without copying or insertion.

12. Choose Right Option and Test key. Tap left Option, then right Option twice.
    The count should be two and the mic should remain off. Check the local
    fallback before allowing Input Monitoring. Check All apps with a disposable
    text editor focused, including after sleep and after reopening the app.
13. Close the window, reopen it from the Dock and try Restore Menu Bar Icon.
    Check both menus and verify only one microphone item appears.
14. Preview each sound. Test mute, volume and a cancelled take. A fast result
    skips processing. A slower result plays one processing cue. Check that
    speaker playback does not create a spurious transcript on a silent take.

Run the package script before tagging a release. Verify the archive, checksum,
version, bundled license and privacy defaults. Document which tests actually ran.
