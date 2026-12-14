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
2. Enable a shortcut, press and hold it, then release. It should start once.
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

Run the package script before tagging a release. Verify the archive, checksum,
version, bundled license and privacy defaults. Document which tests actually ran.
