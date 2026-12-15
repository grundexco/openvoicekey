# Changelog

## 0.19.0 · Build 28 · Unreleased Mac rehearsal

- Record up to one hour. Process local speech during the take, recover partial local results and keep suspect repetitions out of automatic delivery.
- Add optional local model rechecks, quiet-speech leveling, low-frequency filtering and a generated-audio benchmark. Cloud requests begin after Stop and may incur multiple charges.
- Add spoken punctuation, explicit corrections, Verbatim and Polished. Protect important details during editing. Apply local aliases after cloud editing.
- Offer optional window-title spelling or one manually chosen window with on-device word selection. No continuous capture. Copy an explicit correction and optionally remember it without rewriting the original entry.

## 0.18.0 · Build 27 · Unreleased Mac rehearsal

- Download two local models together. Check either from the menu bar and cancel or retry independently. Use the first ready model while waiting for a larger one. Preserve explicit model choices and never switch mid-take.
- Restore the native Accessibility request from Setup. Keep the Settings link and drag fallback. Add a targeted registration check for the installed copy. The existing System Settings row still needs visual verification.

## 0.17.0 · Build 26 · Unreleased Mac rehearsal

- Start a model download and continue Setup. Show connection, progress, verification, retry and cancellation. Keep a working local model available during download and finish the current take before switching.
- Replace a single, stable selection in an editable field at Stop. Recheck the target, range and available change notifications before insertion. Keep recovery available for uncertain destinations.
- Separate test and development bundle identities and register the launched app with macOS to resolve the installed name and icon.
- Group settings into General, Appearance, Audio and Privacy. Enlarge the position preview and give the timer and Stop more room in Both sides. Crossfade controls and use a waveform-to-text symbol during transcription.
- Keep eight lossless packs with Luma as the default. Retired packs use Luma and retain the user's sound controls.

## 0.16.1 · Build 25 · Unreleased Mac rehearsal

- Drag the Custom pill through recording, transcription and results. Keep actions clickable and pause message dismissal during a drag.
- Use the B1 waveform for Both sides. Keep the timer next to Stop and limit the 11 bars on the left to 15 points high.
- Curve the upper corners into the top edge of the display. Add a brief reflection as the sides open. Keep every position solid black and remove the translucency slider.

## 0.16.0 · Build 24 · Unreleased Mac rehearsal

- Show all five destinations in Setup. Ask separately for Accessibility only when typing needs it.
- Offer Open at login in Setup and General. Respect existing Mac login items.
- Keep Right Option as the default and add Option + Space and Right Command to quick choices.
- Make the per-model System prompt editor easier to find. Keep prompt editing opt-in.
- Match the position map to the display. Move Custom on the desktop during preview or recording.
- Share one Solid–Glass slider across positions. Add a gentle floating transition and a brief start highlight.

## 0.15.0 · Build 23 · Unreleased Mac rehearsal

- Expand Both sides horizontally in the camera row. Keep Drop down as the default.
- Use one position selector and a working preview of the recording controls.
- Match the floating indicators to the notch design. Preserve existing top and corner placements under Custom.

## 0.14.0 · Build 22 · Unreleased Mac rehearsal

- Make Luma the default for new profiles, unset preferences and retired Felt selections.
- Add ten more lossless sound packs and keep Glass and Ceramic in Classics.
- Preview a Start and Stop pair or any individual cue in Settings → Sounds.
- Load only the selected pack. Preserve volume, mute and processing preferences.

## 0.13.1 · Build 21 · Unreleased Mac rehearsal

- Use one waveform and recording height. Extend both sides opens a single panel from the notch, replacing the detached side layouts.
- Retire Felt and use Glass by default. Keep Ceramic and preserve saved volume, mute and processing choices.
- Check both fresh and incremental builds for stale sound files.

## 0.13.0 · Build 20 · Unreleased Mac rehearsal

- Keep the floating indicator at its original size when its saved position falls between points.
- Give Compact 2 more points of space above and below the controls while keeping the notch width and Stop button size unchanged.
- Compare offline models by download size and use case in Setup and Models. Keep native menu navigation for input and destination choices.
- Display a dedicated hotkey test banner at the notch, including when the normal indicator is elsewhere.
- Practice one local take with optional typing and explicit confirmation. Keep samples out of history, cloud editing, and automatic clipboard output.
- Choose Menu bar, Keep in Dock or Quit app on window close. Preserve a Dock fallback if the menu item is hidden.

## 0.12.0 · Build 19 · Unreleased Mac rehearsal

- Require the receiving test app to verify every requested change of window, field, selection or caret. Report movement, focus, refusal and clipboard failures separately.
- Check that a Stop without a focused window stays rejected. Wait for the disposable editor to confirm its own caret before testing fresh insertions.
- Give the notch reveal and its controls a shared start time. Test the original animation being applied again while the panel is opening.
- Guide first launch through microphone, model, output, hotkey and practice. Show a short review on upgrades that have working settings.
- Choose System default or an individual microphone. The app sets its own audio input. It refuses an unavailable selection.
- Keep Toggle as the default. Hold starts on a deliberate modifier hold or a key combination and finishes on release.
- Copy the latest dictation or three recent entries from the menu. Open All dictations for History. Hide previews in Settings → Privacy.
- Prevent a repeated ID from crashing menu construction. Test full-length Unicode copies, History Off, expiry, hotkey interruptions and staged device changes.

## 0.11.0 · Build 15 · Unreleased Mac rehearsal

- Give Dictate one central microphone when empty. Keep four everyday pages and one Settings destination. Find Prompts in Models, and Setup in Settings after completing onboarding.
- Rename Light to Natural while keeping existing preferences readable. Apply conservative local English punctuation and preserve phrasing, repeated words and corrections.
- Match consecutive takes to the expected caret for 90 seconds. Keep History standalone. Offer an optional, local check of up to three UTF-16 units before and one after the cursor for typed text.
- Exercise consecutive takes with generated speech, three insertions into an independent AppKit process, protected fields and offline tests. External editors, physical inputs and trusted distribution still require validation.

## 0.10.1 · Build 14 · Unreleased Mac rehearsal

- Extend the black recording panel into the camera cutout so the rounded corners meet a continuous edge. Keep the controls below the camera and mark the panel stationary during Mission Control.
- Choose Left, Center or Right in Indicator. Compact uses a 30-point row and a shorter waveform. Existing preferences default to Center.
- Check nine rendered layouts, the camera seam, Retina coordinates, preview animation and upgrades with the new preference. The physical bezel and desktop gestures still need human verification.

## 0.10.0 · Build 13 · Unreleased Mac rehearsal

- Keep a newer clipboard copy when dictation finishes, and retain a manual recovery path after editing failure or timeout.
- Pin the window and the first observed field while waiting for the browser caret. Ignore late repeats of a held modifier.
- Drain the local engine before quitting. Remove damaged history on launch when retention is Off. Explain how to recover an unreadable local profile.
- Keep the manual dictionary and exclude the experimental window picker from standard builds. Label cloud connectors experimental. Add a previewable support summary.
- Add signed-build gates, a hardened ad hoc rehearsal, cross-version profile checks, deterministic stress and offline performance tests.
- External editor validation, physical devices, Developer ID, notarization, fresh installs and beta outcomes remain open.

## 0.9.0 · Mac preview (unreleased)

- Display elapsed time and audio levels together in all three styles. Keep one stop button while recording. Double Escape and the menu still discard a take.
- Reveal the notch panel from a fixed top edge. Start the audio engine off the main thread and preserve short peaks between meter updates.
- Choose a waveform, microphone, key or speech bubble from Indicator. Keep the existing menu item and its placement.
- Add six original Ceramic cues alongside Felt and Glass. Preserve the existing sound and volume choices.

## 0.8.0 · Mac preview (unreleased)

- Find the waveform in the right-hand menu bar. Open Sounds, Indicator or shortcut settings directly from its menu. Keep the Dock icon available when macOS gives the menu item no visible slot.
- Fit a fixed-width black recording panel to the Mac camera housing, with a centered white waveform, a red stop control and a discard button on hover.
- Choose between Felt and Glass in Sounds. Twelve original cues replace the recorded key samples. Existing volume and mute preferences carry over.
- Separate local development and release identifiers, and keep automated menu tests out of the system menu bar.

## 0.7.0 · Mac preview (unreleased)

- Switch apps while speaking and stop in the field you want to fill. Briefly retry when a returning browser has yet to expose the cursor.
- Check the app, window, field and cursor again before delivery. Skip automatic insertion on timeout or when the destination becomes unsafe.
- Close the window with the red button or ⌘W to keep the menu bar microphone and hide the Dock icon. Choose Show dictation to bring both back.
- Add regression tests for rapid switches, two windows in one app, delayed focus and repeated menu bar reopening.

## 0.6.2 · Mac preview (unreleased)

- Prefer the original editor’s Paste command for web fields and Insert and copy. A direct Accessibility write can silently fail in an embedded editor.
- Verify native insertion, targeted Paste and a WebKit input event in separate processes using a private test pasteboard.

## 0.6.1 · Mac preview (unreleased)

- Check Accessibility first for cursor insertion and reuse that grant for Right Option. Offer a second, modifier-only AppKit listener if a trusted session tap cannot connect.
- Test Right Option in another app before replacing a working shortcut combination. Show the result in the indicator and end test mode when leaving the page.
- Keep the output choice separate from permission setup. Offer Copy and Setup when macOS blocks insertion.
- Add a read-only permission check and optional signing with an existing developer identity.

## 0.6.0 · Mac preview (unreleased)

- Start new installations with Insert at cursor. Offer Accessibility first and reuse existing access for modifier shortcuts.
- Press Esc twice within two seconds to discard a recording or pending transcript. Hold a key or tap once to see the reminder without cancelling.
- Keep the writing app in front. Offer Copy or View in the indicator when delivery needs attention.
- Add an optional targeted Paste for verified text fields that cannot accept a direct write. Restore the previous clipboard unless a new copy arrives.
- Anchor the indicator to the physical notch, use Liquid Glass on macOS 26, animate the reveal independently of the meter and allow dragging only in Custom preview.
- Retire extracted test apps after packaging and drag the running bundle by reference during permission setup.

## 0.5.1 · Mac preview (unreleased)

- Ask macOS to list OpenVoiceKey in Input Monitoring when the user enables a modifier across apps. Reuse existing access when available.
- Offer the running app as a draggable icon and a Finder selection if it is missing. Resume setup after Quit & Reopen for up to five minutes.
- Verify two taps in another app with the mic off. Taps inside OpenVoiceKey no longer count as proof of a global shortcut.

## 0.5.0 · Mac preview (unreleased)

- Add the M1 Classic app icon and a matching key on Dictate. The key lights up during capture and goes dark when processing begins.
- Group local models in one list, keep cloud costs visible and put recovery steps beside the selectable transcript.
- Add six bundled stereo cues made from recorded keystrokes. Let the release finish before a fast completion, and play a quieter processing cue only on slower runs.
- Check all five output choices with isolated clipboards. Verify the icon and sound files in the extracted app and render 22 synthetic states at two sizes in both appearances.

## 0.4.0 · Mac preview

- Guide first launch and upgrades through microphone, model, shortcut and text insertion checks. Keep every page in one sidebar.
- Check a writable cursor in shortcut test mode without recording or inserting. Keep a manual review option.
- Handle duplicate modifier changes, retry disconnected listeners and keep the saved shortcut after registration conflicts.
- Slide the indicator within a clipped panel, support interrupted transitions and hide the grip along the top edge.
- Optionally select a single window and approve temporary spelling hints for one local Whisper dictation. No image files or background monitoring.

## 0.3.0 · Mac preview

- Put dictation, shortcut status, cleanup and output on the main screen. Move infrequent controls into Settings.
- Add a Right Option preset, a tap counter that keeps the mic off, and an in-app fallback when global modifier access is unavailable.
- Enable newly recorded shortcuts when saved. Previously disabled shortcuts remain off until enabled.
- Show a Dock icon and a menu bar microphone with a Restore Menu Bar Icon command.
- Add six locally generated sound cues, previews, volume, quick mute and an optional processing cue for slower results.

## 0.2.0 · Mac preview

- Record custom shortcuts and individual modifier taps, or choose one of four presets.
- Preview a waveform, level meter or compact timer. Position it below the notch, at six screen anchors or drag it anywhere.
- Select review, cursor insertion, the system clipboard, an in-memory second clipboard or combined insertion and copying.
- Set recognition hints and optional editing instructions per model. Local editing uses Apple Intelligence on supported Macs. Cloud editing requires explicit opt-in.
- Preserve existing shortcuts, insertion preferences, dictionaries and retention choices during upgrade.

## 0.1.0 · Mac preview

- Native menu bar app for Apple silicon, with a toggle shortcut and recording indicator.
- Four downloadable Whisper models, checksum verification and optional catalog checks.
- Optional OpenAI and Google transcription with keys in the Mac Keychain.
- Local name and phrase rules, three cleanup modes and searchable expiring text history.
- Guarded direct insertion with manual copying when the cursor cannot be verified.
- Core tests, synthetic speech integration, app self-test and archive verification.

See the README for preview limitations and build instructions.
