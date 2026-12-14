"""Render the original OpenVoiceKey cues offline. Requires Python 3 and NumPy."""
from pathlib import Path
import wave

import numpy as np

RATE = 48000
ROOT = Path(__file__).resolve().parents[1] / "Resources" / "Sounds"
# Length, peak, and individual contacts (time in ms, resonance in Hz, intensity).
GLASS = {
    "Start": (198, .36, [(0, 329.63, 1), (27, 493.88, .57)]),
    "Stop": (196, .33, [(0, 493.88, .78), (35, 329.63, 1)]),
    "Processing": (204, .15, [(0, 493.88, .74), (75, 554.37, .65)]),
    "Done": (294, .21, [(0, 493.88, .72), (61, 659.25, .84)]),
    "Error": (310, .32, [(0, 392, .8), (119, 261.63, 1)]),
    "Cancel": (209, .26, [(0, 293.66, 1), (40, 220, .58)]),
}


# Ceramic is a low, padded switch underneath a much smaller porcelain cap.
# Each contact excites its own damped body and a close pair of upper modes.
CERAMIC = {
    "Start": (169, .40, [(0, 345, .18), (8, 202, 1), (16, 268, .27)]),
    "Stop": (172, .36, [(0, 224, .68), (15, 294, .87)]),
    "Processing": (192, .16, [(0, 329, .77), (79, 392, .58)]),
    "Done": (234, .23, [(0, 293.66, .42), (40, 440, .64)]),
    "Error": (281, .33, [(0, 246.94, .8), (101, 185, 1)]),
    "Cancel": (176, .24, [(0, 222, .66), (23, 166, .82)]),
}


def ceramic_contact(t, hz, rng, ring):
    # A quick pressure rise, a low body and a brief pitched return. The
    # cap decays a little longer than its switch, especially on completion.
    phase = 2 * np.pi * hz * t
    attack = (1 - np.exp(-t / .00165))**2
    shell = (np.sin(phase + 1.2 * (1 - np.exp(-t / .004))) * np.exp(-t / .014) +
             .37 * np.sin(phase * 1.52) * np.exp(-t / .009))
    cap = (.245 * np.sin(phase * 2.003) + .098 * np.sin(phase * 2.024 + .32) +
           .081 * np.sin(phase * 3.27 + .5)) * np.exp(-t / ring)
    grain = unit(shape(rng.standard_normal(len(t)), 500, 1460))
    return unit(attack * (shell + cap + .57 * grain * np.exp(-t / .0065)))


def unit(x):
    return x / np.max(np.abs(x))


def delayed(x, ms):
    n = round(ms * RATE / 1000)
    return np.pad(x, (n, 0))[:len(x)]


def shape(x, low, high):
    f = np.fft.rfftfreq(len(x), 1 / RATE)
    return np.fft.irfft(np.fft.rfft(x) * (1 - np.exp(-(f / low)**4)) /
                        (1 + (f / high)**6), n=len(x))


def glass_contact(t, hz, tail, rng):
    modes = [(1, 1, 1), (2.007, .16, .48), (2.99, .052, .22)]
    attack = .0048
    bend = .20
    phase = 2 * np.pi * hz * t + bend * (1 - np.exp(-t / .0035))
    body = sum(gain * np.exp(-t / (tail * decay)) * np.sin(ratio * phase)
               for ratio, gain, decay in modes)
    body *= (1 - np.exp(-t / attack))**2
    # Band-limited surface texture, not a full-band noise spike.
    grain = shape(rng.standard_normal(len(t)), 370, 1760)
    grain *= (1 - np.exp(-t / .0018))**2 * np.exp(-t / .007)
    return unit(body) + .045 * unit(grain)


def render(name, spec, seed, ceramic=False):
    ms, peak, contacts = spec
    rng = np.random.default_rng(seed)
    t = np.arange(round(ms * RATE / 1000)) / RATE
    tail = .049
    if name == "Done":
        tail = .057
    if name == "Processing":
        tail *= .65
    def strike(hz):
        if ceramic:
            return ceramic_contact(t, hz, rng, .037 if name == "Done" else .021)
        return glass_contact(t, hz, tail, rng)
    x = sum(gain * delayed(strike(hz), at) for at, hz, gain in contacts)
    x = shape(x, 105, 1650 if ceramic else 1900)
    # Narrow reflections preserve the center image on laptop speakers.
    stereo = np.stack([x + .072 * delayed(x, 6.8) + .039 * delayed(x, 15.2),
                       x + .067 * delayed(x, 8.1) + .041 * delayed(x, 12.7)], axis=1)
    for ramp in (t / .002, t[::-1] / .026):
        stereo *= (.5 - .5 * np.cos(np.pi * np.minimum(1, ramp)))[:, None]
    stereo = unit(stereo) * peak
    data = np.round(stereo * 8388607).astype("<i4").view(np.uint8).reshape(-1, 4)[:, :3]
    prefix = "Ceramic-" if ceramic else "Glass-"
    path = ROOT / (prefix + name + ".wav")
    with wave.open(str(path), "wb") as f:
        f.setparams((2, 3, RATE, 0, "NONE", ""))
        f.writeframes(data.tobytes())


if __name__ == "__main__":
    for index, name in enumerate(GLASS):
        render(name, GLASS[name], index + 100)
        render(name, CERAMIC[name], index + 200, ceramic=True)
