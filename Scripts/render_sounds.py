"""Optional developer tool. Pass the original CC0 ZIP described in Resources/Sounds/CREDITS.md.
Python 3 and NumPy are needed only when remastering. Normal builds use the bundled masters.
"""
import hashlib
import io
from pathlib import Path
import sys
import wave
import zipfile

import numpy as np

RATE = 48000
root = Path(__file__).resolve().parents[1] / "Resources" / "Sounds"
archive = Path(sys.argv[1]).read_bytes()
if hashlib.sha256(archive).hexdigest() != "935eae2fa5c3742eacdd38c4ea0e9047f3887faa0701996498492c256db1b351":
    sys.exit("Unexpected sample archive. Check its source and license.")
bank = zipfile.ZipFile(io.BytesIO(archive))


def unit(x):
    return x / np.max(np.abs(x))


def key(number, start_ms, speed, cutoff):
    # Separate each contact from the return stroke. Remove hum, soften top end.
    with wave.open(io.BytesIO(bank.read(f"Single Keys/keypress-{number:03}.wav"))) as f:
        assert (f.getframerate(), f.getsampwidth(), f.getnchannels()) == (44100, 2, 1)
        x = np.frombuffer(f.readframes(f.getnframes()), "<i2").astype(float)
    source = np.arange(len(t)) * (44100 / RATE) * speed + 44.1 * start_ms
    x = np.interp(source, np.arange(len(x)), x, right=0)
    x *= np.clip(t / 0.0015, 0, 1) * np.clip((0.068 - t * speed) / 0.018, 0, 1)
    freq = np.fft.rfftfreq(len(t), 1 / RATE)
    eq = (1 - np.exp(-(freq / 160)**4)) / (1 + (freq / cutoff)**4)
    return unit(np.fft.irfft(np.fft.rfft(x) * eq, n=len(t)))


def body(hz, decay=0.013):
    # Short, inharmonic keycap and plate resonances excited by the impact.
    phase = 2 * np.pi * hz * t + 0.6 * (1 - np.exp(-420 * t))
    y = np.zeros_like(t)
    for ratio, gain, damping in [(1, 1, 1), (1.57, .54, 1.9), (2.76, .35, 1.65), (4.9, .2, 3)]:
        y += np.sin(phase * ratio) * np.exp(-t * damping / decay) * gain
    return unit(y * (1 - np.exp(-1750 * t)))


def at(ms, x):
    i = round(ms * RATE / 1000)
    return np.pad(x, (i, 0))[:len(x)]


def render(name, ms, level):
    global t
    t = np.arange(round(RATE * ms / 1000)) / RATE
    if name == "Start":
        x = .26 * key(7, 0, 1.02, 7400)
        x += at(9, key(12, 11, .72, 5600) + .68 * body(198) + .31 * body(362, .01))
    elif name == "Stop":
        x = .76 * key(20, 7, .86, 5600) + at(6, .45 * body(254))
        x += at(18, key(8, 115, .98, 6900) + .19 * body(593))
    elif name == "Processing":
        x = key(3, 8, 1.23, 4500) + at(4, body(407, .009))
        x += at(55, .83 * key(7, 0, 1.18, 4200) + .75 * body(486, .009))
    elif name == "Done":
        x = .74 * key(12, 11, 1.15, 5900) + at(4, .7 * body(440, .024))
        x += at(55, .53 * key(8, 115, 1.08, 6100) + body(660, .035))
    elif name == "Error":
        x = key(20, 7, .89, 4700) + at(8, .69 * body(314, .022))
        x += at(102, key(12, 11, .73, 4600) + .95 * body(212, .023))
    elif name == "Cancel":
        x = key(3, 8, .71, 3250) + at(4, body(172, .014))
    # Narrow early reflections keep the impact centered on headphones and in mono.
    stereo = np.stack([x + .095 * at(5.7, x) + .04 * at(15, x),
                       x + .086 * at(7.4, x) + .05 * at(12.9, x)], axis=1)
    stereo *= (np.minimum(t / .001, 1) * np.minimum(t[::-1] / .015, 1))[:, None]
    stereo = unit(np.tanh(1.32 * unit(stereo))) * level
    data = np.round(stereo * 8388607).astype("<i4").view(np.uint8).reshape(-1, 4)[:, :3]
    with wave.open(str(root / (name + ".wav")), "wb") as f:
        f.setparams((2, 3, RATE, 0, "NONE", ""))
        f.writeframes(data.tobytes())


for args in [("Start", 104, .84), ("Stop", 108, .76), ("Processing", 139, .29),
             ("Done", 234, .48), ("Error", 238, .64), ("Cancel", 112, .52)]:
    render(*args)
