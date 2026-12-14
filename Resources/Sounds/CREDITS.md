# OpenVoiceKey sound effects

The key contacts use individual recordings 003, 007, 008, 012 and 020 from
[Keyboard Soundpack #1](https://opengameart.org/content/keyboard-soundpack-1-typing-and-single-keystrokes)
by unicaegames, released under [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/).
The originals are mono 44.1 kHz recordings. OpenVoiceKey trims, filters,
retunes and layers them with synthesized resonances and stereo reflections.
The six finished cues are bundled as 48 kHz, 24-bit stereo PCM.

To regenerate the masters from the original ZIP, run
`python3 Scripts/render_sounds.py /path/to/pack.zip` with NumPy installed.
The renderer checks the source digest. Builds and playback require no network
access for these sounds.
