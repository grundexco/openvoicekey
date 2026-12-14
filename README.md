# OpenVoiceKey

[![macOS](https://github.com/grundexco/openvoicekey/actions/workflows/macos.yml/badge.svg)](https://github.com/grundexco/openvoicekey/actions/workflows/macos.yml)
[![License](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

**Type out loud.** Press a shortcut once to speak and again to finish.
OpenVoiceKey is an open-source menu bar app for Apple silicon Macs. Use it
offline with Whisper or bring your own OpenAI or Google API key.

[Download the Mac preview](https://github.com/grundexco/openvoicekey/releases/tag/v0.1.0) ·
[Build from source](#build-from-source) · [Privacy](#privacy) ·
[Report a problem](https://github.com/grundexco/openvoicekey/issues)

![OpenVoiceKey dictation window](docs/dictate.png)

## Get started

Version 0.1.0 is an early preview for macOS 14 and later on Apple silicon.
The ZIP is ad hoc signed and has no Apple notarization. macOS may prevent a
downloaded build from opening. You can also build it locally with the steps below.

1. Open **OpenVoiceKey** and choose **Models → On device**. Download Base English
   for English dictation or choose a multilingual model. The first download
   requires an internet connection. Local recognition then works offline.
2. Click **Start dictation**. Grant microphone access when prompted. Speak, then
   click **Stop and transcribe**. Copy the result or review it in History.
3. In **Settings**, enable the toggle shortcut if you want to start from another app.
   The first choice is Control–Option–Space. If it is taken, choose another.
4. For direct insertion, turn it on in Settings and allow Accessibility access.
   Place the cursor in an editable field with no selection. Press the shortcut
   once to start and again to finish. Closing the main window leaves the waveform
   menu in the menu bar. Use it to reopen the app or quit.

OpenVoiceKey tries to insert only when the same app, supported field, and cursor
position can be verified. It uses the macOS Accessibility API. Apps that do
not support direct insertion will show a copyable result instead. It never
simulates a paste. Recordings stop after three minutes. Cancel discards the take.

## Choose the right level of cleanup

In **Dictionary**, add one spelling per line. Use `GitHub` to fix capitalization
or `git hub => GitHub` for a phrase. Try the rules in the preview before recording.

| Mode | Example output with the phrase rule above |
| --- | --- |
| Faithful | Um, check the git hub issue. |
| Spelling | Um, check the GitHub issue. |
| Light (default) | Check the GitHub issue. |

These rules run locally after recognition. The recognizer can still change
punctuation or omit words. Light cleanup targets common English fillers.
There is no automatic training on edits.

## Models

![On-device model manager](docs/models.png)

| Choice | Where recognition runs | Setup |
| --- | --- | --- |
| Whisper Base English | Mac | 148 MB |
| Whisper Tiny | Mac | 78 MB, multilingual |
| Whisper Small | Mac | 191 MB, multilingual, quantized |
| Whisper Turbo | Mac | 575 MB, multilingual, quantized |
| [OpenAI](https://developers.openai.com/api/docs/guides/speech-to-text/) | Cloud | Own key for `gpt-transcribe` |
| [Google](https://ai.google.dev/gemini-api/docs/speech-to-text) | Cloud | Own key for `gemini-transcribe-1` |

Local models are free to use. The app downloads the selected weights from
[Hugging Face](https://huggingface.co/ggerganov/whisper.cpp) and checks their
size and SHA-256 digest against the [catalog](Resources/models.json).
Check for updates manually or opt into daily catalog checks on GitHub.
New model files require an explicit download. Existing models are never silently
replaced. Local inference uses Metal with a CPU fallback at model load.
The model stays warm for two minutes after use.

## Privacy

- The local provider is the default. There is no automatic cloud fallback.
  No analytics, screen capture, keystroke logging, or background recording.
- Audio is processed in memory. OpenVoiceKey saves no audio files from dictation.
  With a cloud provider selected, a finished recording is sent to that provider.
  Its charges and data policies apply. Cancelling after upload starts cannot
  recall data already sent.
- Keys are stored in the Mac Keychain. Settings, dictionary, models and
  optional plain-text JSON history live under
  `~/Library/Application Support/OpenVoiceKey/`. The files are local and
  unencrypted by the app. System backups may include them.
- History defaults to seven days and at most 500 transcripts. Choose Off, 1,
  7 or 30 days. Expiration runs at launch, on wake, when saving, and every
  15 minutes while open. Off clears saved history and keeps the latest result
  in memory until replaced, dismissed or quit.
- Only a deliberate **Copy** writes to the system clipboard. Other applications
  and clipboard managers may read or retain copied text.

## Build from source

Use Xcode with its command line tools and CMake on Apple silicon.

```sh
git clone https://github.com/grundexco/openvoicekey.git
cd openvoicekey
bash Scripts/test.sh
bash Scripts/build.sh
open dist/OpenVoiceKey.app
```

The build downloads the pinned [whisper.cpp](https://github.com/ggml-org/whisper.cpp)
source, verifies its checksum, and links it into the Swift app. Models are separate.

| Command | What it checks |
| --- | --- |
| `bash Scripts/test.sh` | Cleanup, retention, session ordering, cloud request fixtures, simulated key events and audio conversion |
| `bash Scripts/integration.sh` | Downloads Base English into `.build` and transcribes synthetic macOS speech twice |
| `bash Scripts/smoke.sh` | Runs the built app with isolated test data, renders each page and checks transcription, dictionary, menu and deletion |
| `bash Scripts/package.sh` | Rebuilds, runs the app test, packages a ZIP with a SHA-256 checksum and launches the extracted copy |

The tests use generated speech and never request microphone or Accessibility
access. Run the app tests from an interactive Mac desktop. After source changes,
rebuild before running the smoke test.

## Project status

This first release targets Apple silicon. Live microphone capture, physical
hotkey conflicts, text insertion across third-party apps, and paid provider
calls need real-world testing. Windows and Linux are future targets.
See the [test guide](CONTRIBUTING.md) before submitting a change.

OpenVoiceKey is released under the [MIT license](LICENSE).
The app bundles the whisper.cpp license. Model weights are downloaded separately.
