# OpenVoiceKey sound effects

All 78 stereo cues are original synthesizer work released under the project's
MIT license. They use no recordings or third-party samples.

Luma, Undertow, Kite, Honey, Viola, Vesper, Aurora, Parallax, Prism, Arc and
Daybreak use 96 kHz, 24-bit lossless FLAC. These files are the masters.
Glass and Ceramic use 48 kHz, 24-bit PCM WAV. To regenerate those two
classic packs, run `python3 Scripts/render_sounds.py` with NumPy.

Each set contains Start, Stop, Processing, Done, Error and Cancel.
The app plays the bundled files locally with macOS audio services.
Playback uses the device's current output rate.
