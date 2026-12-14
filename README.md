# OpenVoiceKey

**Type out loud.** Open-source dictation for Apple silicon Macs.

One shortcut starts dictation. Press it again to finish. Use an offline Whisper
model or supply your own OpenAI or Google API key.

This is an early development build. The first milestone is the speech engine,
dictionary, retention policy and tests. A native menu bar interface is in development.

## Run the tests

Use macOS 14 or later on Apple silicon with Xcode and CMake. Run these commands
from the project root.

```sh
bash Scripts/test.sh
bash Scripts/integration.sh
```

The integration test builds a pinned version of [whisper.cpp](https://github.com/ggml-org/whisper.cpp)
and downloads a checksum-verified Base English model into `.build`. It synthesizes
a sentence with macOS speech and transcribes it twice. No microphone or API keys
are required.

Released under the [MIT license](LICENSE).
