# OpenVoiceKey

[![macOS](https://github.com/grundexco/openvoicekey/actions/workflows/macos.yml/badge.svg)](https://github.com/grundexco/openvoicekey/actions/workflows/macos.yml)
[![License](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

**Type out loud.** Press a shortcut once to speak and again to finish.
OpenVoiceKey is an open-source dictation app for Apple silicon Macs. Use it
offline with Whisper or bring your own OpenAI or Google API key.

[Download the Mac preview](https://github.com/grundexco/openvoicekey/releases/tag/v0.4.0) ·
[Build from source](#build-from-source) · [Privacy](#privacy) ·
[Report a problem](https://github.com/grundexco/openvoicekey/issues)

![OpenVoiceKey dictation window](docs/dictate.png)

## Get started

The Mac preview requires macOS 14 or later on Apple silicon.
The download above is 0.4.0. This checkout is 0.19.0 (build 28), a local rehearsal for 1.0. See [known limitations and recovery](docs/RELEASE.md).
The ZIP is ad hoc signed and has no Apple notarization. macOS may prevent a
downloaded build from opening. You can also build it locally with the steps below.

OpenVoiceKey starts with a five-step setup. Pick **Set up later** to
explore. When a new version finds a working setup, review the existing
choices once. Reopen the guide in **Settings → Setup**. Press **⌘,** for
Settings.

![Microphone permission step](docs/setup.png)

1. Allow the microphone. Choose **System default** to follow your Mac or
   pick a specific input. If that microphone disappears, reconnect it or
   choose another in **Settings → Audio**.
2. Download a free Whisper model. Base English runs locally. Choose a
   multilingual model for other languages. **Other providers…** opens Models.
3. Choose **Type in the active app**, **Type and copy**, **Copy to clipboard**,
   **Review here** or **Second clipboard**. Only the two typing choices need
   Accessibility. If asked, click **Allow Accessibility…** and turn on
   OpenVoiceKey. If it’s missing, drag the app icon from Setup into the list.
   Use **Back** to choose a different destination.
4. Set your **Hotkey** and enable it. **Toggle** starts and stops with two
   separate taps. **Hold** records until you release the key. If the key
   only works inside the window, follow the [shortcut guide](#use-right-option-in-other-apps).
5. Choose whether to open at login and what happens when you close the window. Choose **Test hotkey**
   to see a short banner below the camera without recording, or **Try
   dictation** for an optional local microphone test. Select **Finish setup**
   when you’re ready. You can return through **Settings → Setup**.

![Compare free local models in Setup](docs/model-guide.png)

### Try a short dictation

Choose **Try dictation** with an installed local model. Tap the hotkey,
speak when **Test** appears, and tap again. In Hold mode, hold the key
until you finish. You can also click **Start test**. The sample stays in
Setup and clears when you leave. The test expires after a minute if you
don’t start. Each recording stops after 20 seconds.

![Local practice with an optional voice test](docs/voice-test.png)

To try a second app, enable **Also try typing in another app** for that
take. Click in a disposable text box and use the hotkey there. Check the
result before clicking **Yes** in Setup. A missing or changed target
leaves the transcript available for review. Paste can use the Mac
clipboard temporarily, and clipboard managers can retain the sample.
The test skips prompt editing, history and automatic copies.

A working hotkey and permission to type are separate. An ad hoc build can
need permission again after an update. Check the running copy in System
Settings. OpenVoiceKey checks again when you return.

**Open at login** is preselected on first setup. Finishing setup applies the
choice. Skipping setup leaves macOS login items alone. Change it anytime
in **Settings → General**. If macOS asks for approval, use **Allow in Login
Items**. Existing installs keep their current macOS preference.

### Quick copies

Click the menu bar icon to start a take, **Copy latest**, or click one
of three recent dictations to copy the full text. **All dictations…**
opens History. Previews appear when the menu opens. Turn them off in
**Settings → Privacy** to hide recent text while sharing your screen.
With History Off only the latest in-memory result is available.

Choose **Settings → Appearance → Menu bar icon** to switch between Waveform,
Microphone, Key and Speech. Under **Settings → General → On window close**,
choose **Menu bar** to hide the Dock icon when the status item is visible,
**Keep in Dock** to leave the app there, or **Quit app** to exit after
you finish the current take or download. The red button and **⌘W** use
this choice. **⌘Q** always quits.

If macOS hides the icon, try **Settings → Appearance → Restore icon**. On macOS 26,
check **System Settings → Menu Bar → Allow in the Menu Bar** for OpenVoiceKey.
If the app has no entry, quit and reopen from Finder. When the menu item
has no visible slot, OpenVoiceKey keeps its Dock icon available.

Switch apps while speaking. Before you stop, click where you want the
transcript or highlight a single passage to replace it. Leave the field
and selection unchanged until delivery. OpenVoiceKey checks the app,
window, field and range again. Replacing a selection skips nearby-text
formatting and uses range information without reading the selected words.

Changed selections, secure fields and unverifiable destinations can block
insertion. Use **Copy** on the indicator to recover the result. Editors that
omit change notifications can hide edits at the exact same range. Avoid
editing while recognition finishes. A take lasts up to **one hour**. The time limit
leaves a draft for review without automatically pasting or copying it.
When a local microphone disconnects, the app tries to recover the audio
already received. An interrupted cloud take is discarded before upload.

Local recognition starts while you speak. It uses windows up to 24 seconds,
starts a fresh pass after a two-second pause and overlaps continuous speech by one second. Only
the final result can be delivered. Check joins in long or noisy recordings.
When the recognizer gets stuck repeating itself, OpenVoiceKey keeps one
copy of the phrase and the distinct text on either side for review. It
cannot reconstruct speech that the recognizer missed.

Press **Esc twice within two seconds** to discard a recording
or pending transcription. The first press shows a reminder. Holding Esc
counts once. If another app owns Esc, choose **Cancel dictation** from the menu bar or press
Esc twice inside OpenVoiceKey. The temporary Esc binding ends with the take.
Cancelling cannot retract audio already sent to a cloud provider.

For Codex, browser editors and chat boxes, try **Type and copy** with
**Allow ⌘V in verified fields** on. OpenVoiceKey copies the transcript
and sends Paste to the app you focused at Stop if it can still verify the cursor.
If the destination declines Paste, the transcript stays available for ⌘V.

**Type in the active text box** uses direct Accessibility insertion for native fields.
Web editors can report that a direct write succeeded without displaying
anything. OpenVoiceKey uses Paste first in those fields, temporarily
replacing and restoring the clipboard. Turn off ⌘V in **Settings → General → Typing options**
for direct writes only. A sent Paste or uncertain write is never repeated.

## Shortcuts, recording and output

![Shortcut and output settings](docs/settings.png)

Try **Right Option** (default), **Option + Space** or **Right Command**.
The original combinations are under **More shortcuts**. You can also use **Record shortcut… → Save and enable**. A bare key
replaces its normal action system-wide while enabled. macOS reserves some keys.
If registration fails, OpenVoiceKey tries to restore your previous shortcut.

**Toggle** is the default. In **Hold**, a single modifier waits 180 ms for
a deliberate press. Wait for the recording indicator before speaking.
A short tap or a key combination during that wait does not start a take.
If you release during microphone startup, the take is discarded. Standalone
Escape and Caps Lock support Toggle only. The microphone button still works
as a start and stop button in either mode.

### Use Right Option in other apps

1. If you want automatic insertion, select **Type in the active app** or
   **Type and copy** in Setup. Choose **Allow Accessibility…** if asked. If macOS skips the prompt, choose **Open Accessibility**. That access can also enable modifier keys. If a combination already
   works, select **Try Right Option…** in Setup. OpenVoiceKey keeps your
   current key until you pass the test and choose **Use Right Option**.
   For review or clipboard output, **OpenVoiceKey → Set Up Input Monitoring…**
   offers **Allow in other apps…** when listening access is missing.
2. In [Input Monitoring](https://support.apple.com/guide/mac-help/mchl4cedafb6/mac),
   turn on **OpenVoiceKey**. If you don’t see a prompt, click **Open Input
   Monitoring**. If the app is missing, drag its icon from the setup card into
   the list or choose **Show in Finder** to locate the running copy.
3. Choose **Quit & Reopen** if macOS asks. The guide resumes once if the
   app restarts within five minutes of the request. Leave the guide open,
   switch to Finder and tap Right Option twice. The indicator confirms both
   taps with the microphone off. Return and click **Use Right Option** or
   **Finish**. Leave the test before starting a real dictation.

![Shortcut setup with an example permission request](docs/shortcut-setup.png)

**This window only** means the key works inside OpenVoiceKey. **All apps**
means the listener connected. The separate Input Monitoring guide uses two taps in another app even when Hold is selected. The guide works without reading a text field. You can
also choose a standard combination like Control–Option–Space to skip Input
Monitoring. Insertion into another app requires Accessibility separately.

The modifier listener uses modifier changes and aggregate event counts to
ignore typing and clicks during a tap. In Toggle, release within 1.5 seconds. Left and
right Option are distinct. Caps Lock and Globe may still trigger system actions.

### Indicator and output

Choose a position in **Settings → Appearance**. The preview uses generated
levels with the microphone off. **Show on screen** lets you try the real panel.

- **Drop down** is the default. The timer, waveform and Stop appear below the camera.
- **Both sides** opens across the camera row. The small waveform sits on the left.
  The timer sits beside Stop on the right. This can temporarily cover nearby
  menu items. Displays without enough room or a cutout use Drop down.
- **Bottom** centers the indicator above the Dock.
- **Custom** lets you move the pill anytime it’s visible, even while transcribing
  or showing a result. Drag the text or background. A result stays visible while
  you drag it. Choose **Move on screen** to bring it back.
  The small map reflects the position on your display.

All four positions use solid black. In Both sides, the upper corners curve
into the screen edge. A brief reflection follows the opening motion.
After you stop, a waveform pointing to text and a progress ring show
transcription in Both sides. The controls fade between states. Reduce Motion
turns off the highlight and transitions and pauses the ring.

The red Stop button ends the recording and
transcribes it. Press Esc twice or choose **Cancel dictation** in the menu
bar to discard it.

![Choose a recording indicator position](docs/indicator.png)

![Notch recording indicator during a simulated take](docs/notch.png)

| After dictation | Result |
| --- | --- |
| Review here | Choose View on the indicator to review the result. |
| Type in the active text box | Default for new installs. Stop with the shortcut in the field you want to fill. |
| Copy to clipboard | Replace the Mac clipboard for Command-V. |
| Second clipboard | Keep one in-memory slot in OpenVoiceKey. Use the menu bar to insert, copy or clear it. Command-V is unchanged. |
| Type and copy | Keep a copy on the Mac clipboard and paste at the cursor you chose at Stop when allowed. |

If you copy something after Stop while processing is still underway, your newer copy wins. Review the result and use Copy when ready.

The second clipboard is separate from history. Clearing the matching transcript,
expiration, replacing the slot or quitting releases it. A deliberate copy to the
Mac clipboard leaves the slot intact.

## Sound feedback

**Luma** is the default. In **Settings → Audio**, select a pack to hear
its Start cue. Try **Start + stop** to compare both cues or play any of
the six sounds individually. Previews leave the microphone off.

Choose from eight [lossless packs](Resources/Sounds/CREDITS.md). All sounds
play offline. The speaker on **Dictate** mutes feedback. Adjust volume in Audio,
where you can also
turn off the single processing cue for waits longer than 650 ms.

![Sound volume and previews](docs/sounds.png)

## Choose the right level of cleanup

In **Dictionary**, add one spelling per line. Use `GitHub` to fix capitalization
or `git hub => GitHub` for a phrase. Try the rules in the preview before recording.

| Mode | Example output with the phrase rule above |
| --- | --- |
| Verbatim | Um, check the git hub issue. |
| Spelling | Um, check the GitHub issue. |
| Natural (default) | Check the GitHub issue. |
| Polished | Check the GitHub issue. |

Polished also trims some conversational asides and separates longer thoughts
at explicit transitions. In Natural and Polished, try “Are we ready question
mark” or “Send it to John, sorry, I mean James.” Spoken commands include
period, comma, colon, semicolon, dash, space dash, question mark, exclamation
mark, new line and new paragraph. These are English heuristics. Choose
Verbatim for discussions about punctuation and literal commands.

Use **Correct…** in the last result to copy a new version of one unique phrase.
Remembering the spelling is optional. The original entry stays intact and
nothing is automatically changed in another app.

Natural is the new name for Light. It keeps the saved choice, applies your
dictionary, trims common English hesitations and punctuates clear lists and
separate instructions. This is useful for talking to an AI assistant without
asking another model to rewrite your request.

| Spoken text | Natural |
| --- | --- |
| um I need three things speed accuracy and privacy | I need three things: speed, accuracy, and privacy. |
| review the latest change and check every test then show me the failures do not publish anything | Review the latest change and check every test. Then show me the failures. Do not publish anything. |
| not 15 no I meant 50 | Not 15 no I meant 50 |

The rules use English cues. Ambiguous phrases can remain long. For the
recognizer’s own wording and punctuation choose **Verbatim**.
This preserves the old Faithful choice and skips dictionary, cleanup,
Smart transcription and editing. Your saved prompts remain available. Recognition
itself can miss words or supply punctuation. There is no automatic training.

### Picking up mid-sentence

Natural can join successive takes in the same field. For example, “Please
check whether.” followed by “The café opens.” inserts “Please check whether
the café opens.” A likely unfinished first take can lose its trailing period
at insertion time. A finished sentence keeps it. The app inserts only new
text and never goes back to edit the previous take.

Automatic joining checks the app, window, field and expected cursor position
for up to 90 seconds. It uses the last insertion’s ending and reads no draft
text. A moved cursor, editor changes, missing accessibility information or
a longer pause can leave takes separate. Familiar English words may start
lowercase mid-sentence. Unfamiliar names keep their case. Add preferred
spellings to **Dictionary**. The same cursor offset cannot prove that the
draft was unchanged.

For text you typed yourself, **Settings → General → Typing options → Adapt to typed text**
is optional and off by default. In a verified, non-secure editor it requests
up to three UTF-16 units before the cursor and one after it. Only the
spacing and punctuation decision is used. Nearby text stays in memory for
the check, is never sent to a model and is never saved. Editors without
range support can still use consecutive takes.

The adjustment applies to Natural and Polished with prompt editing off. **Type and copy**
copies the exact insertion including any joining space. History, manual Copy
and clipboard-only outputs keep standalone text.

## Private spelling preferences

Type preferred names and phrase substitutions in **Dictionary**. Recognition
hints under **Models → System prompt** apply to the selected model. For local recognition outside
Verbatim, open **Spelling from your screen**. Both sources are optional.
The title switch uses candidate names from a verified editor’s window title at
Start. No title is saved. For a one-time hint, pick one window using the
macOS sharing picker. One frame is processed locally with Vision. Confirm
up to eight names for the next local take. No image is saved. Recognized
words can still appear in the resulting transcript, history or clipboard.

![Local dictionary and sample rules](docs/dictionary.png)

## Model prompts

![Per-model prompt options](docs/prompts.png)

Choose a model, then open **System prompt**. Each local model and cloud provider
has its own preferences. Whisper and OpenAI accept short recognition hints.
Google offers Smart transcription with spoken edits. The local cleanup rules
run next.

**Apply after dictation** is optional and off by default. Add a formatting
instruction or use an example. In local mode it uses Apple Intelligence when
available on macOS 26 or newer with a compatible build. No cloud fallback is
used. With a cloud provider, this sends the current transcript and editing
instructions to the same provider in a second, potentially billable request to
[GPT-5 mini](https://developers.openai.com/api/docs/models/gpt-5-mini) or
[Gemini 3.5 Flash-Lite](https://aistudio.google.com/docs/models/gemini-3.5-flash-lite).
Local dictionary substitutions happen after cloud editing. Spoken names
and any hints you explicitly set for the provider are still sent to it.
Potential changes to numbers, dates, negations or dictionary spellings can
trigger review. Always check important facts yourself.
An empty prompt skips the edit. If editing fails, the pre-edit transcript is
shown for review without automatic insertion or copying. Check important
dictations before using them.

## Models

![On-device model manager](docs/models.png)

Start with **Base** for English or **Small** for several languages.
Compare local models in Setup or click the model in **Settings → General**.
The list is ordered by download size. Actual speed and accuracy depend on
your Mac, language, and audio.

| Choice | Good for | Download or account |
| --- | --- | --- |
| Tiny | Quick multilingual notes | 78 MB |
| Base English | Everyday English, balanced speed and accuracy | 148 MB |
| Small | Multilingual dictation with more detail than Tiny | 191 MB |
| Turbo | Detailed multilingual speech on a Mac with more memory | 575 MB |
| [OpenAI](https://developers.openai.com/api/docs/guides/speech-to-text/) | Cloud recognition | Own key for `gpt-transcribe` |
| [Google](https://ai.google.dev/gemini-api/docs/speech-to-text) | Cloud recognition | Own key for `gemini-transcribe-1` |

Cloud connectors are experimental. Automated tests use fixture responses only.
Live service availability, authentication and costs require separate verification.

Start up to two downloads and continue Setup. For example, start Turbo and
then Tiny. Open Models to see progress, cancel or retry each one separately.
The menu bar shows both downloads.

OpenVoiceKey switches to the last model you requested once it is verified
and any current take ends. Choose **Use when ready** on the other download
to change your pick, or **Keep using** to stay with your current model.
On a fresh install, the first verified model is usable while the other
downloads. Until then, the hotkey shows progress and the microphone stays
off. Quitting cancels unfinished downloads.

![Independent controls for two downloads](docs/model-downloads.png)

Local models are free to use. The app downloads the selected weights from
[Hugging Face](https://huggingface.co/ggerganov/whisper.cpp) and checks their
size and SHA-256 digest against the [catalog](Resources/models.json).
Check for updates manually or opt into daily catalog checks on GitHub.
New model files require an explicit download. Existing models are never silently
replaced. Local inference uses Metal with a CPU fallback at model load.
The model stays warm for two minutes after use. With a larger compatible
model already installed, Models lets you opt into another local pass on
low-confidence speech. This takes extra time. Conflicting facts go to review.
If a loop is detected the app may try the same model again, even with
the larger-model setting off. The recovered draft always requires review.

## Privacy

- The local provider is the default. There is no automatic cloud fallback.
  No analytics, keystroke logging, continuous screen capture or background recording.
  Normal dictation needs no screen permission. The optional one-window picker
  runs only when explicitly invoked for local spelling.
- Audio is processed in memory. OpenVoiceKey saves no audio files from dictation.
  With a cloud provider selected, uploads start at Stop. Long recordings
  use multiple potentially billable requests of up to three minutes each.
  The boundaries can overlap briefly to preserve words.
  Its charges and data policies apply. Cancelling after upload starts cannot
  recall data already sent.
- A chosen microphone ID stays in local settings. Device names and IDs stay out of support summaries.
- Keys are stored in the Mac Keychain. Settings, prompts, dictionary, models and
  optional plain-text JSON history live under
  `~/Library/Application Support/OpenVoiceKey/`. The files are local and
  unencrypted by the app. System backups may include them.
- History defaults to seven days and at most 500 transcripts. In **Settings → Privacy** choose Off, 1, 7 or 30 days. Expiration runs at launch, on wake, when saving, and every
  15 minutes while open. Off clears saved history and keeps the latest result
  and any second clipboard result in memory until replaced, cleared or quit.
- **Copy**, **Copy summary**, **Copy to clipboard** and **Type and copy** replace the Mac
  clipboard. **Type in the active text box** can use a temporary paste in web editors
  and fields without direct insertion. It keeps a short-lived in-memory backup, skips
  protected or unreadable clipboard items, and restores the previous contents
  unless something else has changed them. macOS may ask to read the clipboard.
  Other apps and clipboard managers may retain copies even after history is
  cleared. Turn off ⌘V to use only direct insertion.

**Settings → Privacy → Preview support summary** shows version, OS, model, an optional
recognition time and status categories. Review before copying. Nothing is sent.
See [support and safe reporting](docs/RELEASE.md#support).

## Build from source

Use Xcode with its command line tools and CMake on Apple silicon. Build with Xcode 26 or newer to include Apple Intelligence editing.

```sh
git clone https://github.com/grundexco/openvoicekey.git
cd openvoicekey
bash Scripts/test.sh
bash Scripts/build.sh
open dist/OpenVoiceKey.app
```

For a local development copy, run `bash Scripts/build.sh --development`
and launch `dist/Development/OpenVoiceKey.app` from Finder. This uses a
stable development bundle identifier separate from the release. The two
copies share local settings, models and history. Quit one before opening
the other. Each needs its own macOS permission approvals.

For repeated development builds, set `OPENVOICEKEY_SIGN_IDENTITY` to your
existing Apple Development signing identity before building. Otherwise the
build uses ad hoc signing and macOS may treat each new binary as a different
app. See [Apple’s explanation of code identity](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements/).
The bundled executable accepts `--check-access` to print the process’s
Accessibility, listening and posting preflight status and exit. This mode
does not prompt, record or load the user profile.

The verification scripts use Python 3. The build downloads the pinned [whisper.cpp](https://github.com/ggml-org/whisper.cpp)
source, verifies its checksum, and links it into the Swift app. Models are separate.

| Command | What it checks |
| --- | --- |
| `bash Scripts/test.sh` | Cleanup, retention, session ordering, cloud request fixtures, simulated key events, sound decoding, cue timing and audio conversion |
| `bash Scripts/test-delivery.sh` | Opt-in Mac test. Checks direct insertion, targeted ⌘V, offline WebKit and two windows in the same app using a private test pasteboard. Requires existing Accessibility and event posting access. |
| `bash Scripts/integration.sh` | Downloads Base English into `.build` and transcribes synthetic macOS speech twice |
| `bash Scripts/smoke.sh` | Runs the built app with isolated test data, renders each page and indicator, and checks the Dock, menu commands and example status item positions, Right Option Toggle and Hold sessions, permission fixtures, offscreen notch transitions, local OCR on generated text, isolated clipboards, Whisper into an AppKit text view, focus loss, dictionary, menu and deletion |
| `bash Scripts/smoke.sh --render-states` | Checks 43 synthetic states at two window sizes in light and dark mode under `.build/smoke` |
| `bash Scripts/smoke.sh --check-window` | Closes the main window twice and checks a local menu fixture, shortcut handling and Dock restoration |
| `bash Scripts/smoke.sh --check-panel` | Checks the camera seam, timer, levels and Stop across nine legacy preference combinations. Measures the joined expansion and a simulated waveform take. Reports access status without requesting permission |
| `bash Scripts/package.sh` | Rebuilds, runs the app test, packages a ZIP with a SHA-256 checksum, verifies the icon and all 48 cues and launches the extracted copy |

The tests use generated speech and never request microphone or Accessibility
access. Run the app tests from an interactive Mac desktop. After source changes,
rebuild before running the smoke test.

## Project status

The [validation guide](docs/TESTING.md) separates synthetic stress, app
fixtures, physical Mac checks and beta evidence. Run the hardened rehearsal
with **bash Scripts/package.sh --rehearsal**. It remains ad hoc signed.

This first release targets Apple silicon. Live microphone capture, physical
hotkey conflicts, text insertion across third-party apps, and paid provider
calls need real-world testing. Windows and Linux are future targets.
See the [test guide](CONTRIBUTING.md) before submitting a change.

OpenVoiceKey is released under the [MIT license](LICENSE).
The app bundles the whisper.cpp license. Model weights are downloaded separately.
