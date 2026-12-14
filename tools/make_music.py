"""Render the background music loop: assets/audio/dark_ambient_loop.ogg.

An original, very simple dark ambient piece made from scratch here (no samples),
so it can ship in the game with no licence strings attached. Seeded, so the same
command makes the same file. Needs Python 3 + numpy, and ffmpeg with libvorbis.

    python3 tools/make_music.py [out.ogg]

Everything repeats exactly every LOOP seconds (chords, drone, noise and reverb are
all wrapped round the loop), so the game can loop it with no seam.
"""
import subprocess
import sys

import numpy as np

SR = 44100
LOOP = 72.0                   # seconds; 4 chords x 18 s
N = int(SR * LOOP)
rng = np.random.default_rng(1347)
t = np.arange(N) / SR


def periodic_hz(f):
    """Nudge a frequency so a whole number of cycles fits the loop."""
    return round(f * LOOP) / LOOP


def note(name):
    names = {"C": 0, "C#": 1, "D": 2, "Eb": 3, "E": 4, "F": 5, "F#": 6, "G": 7, "Ab": 8, "A": 9, "Bb": 10, "B": 11}
    pitch, octave = name[:-1], int(name[-1])
    midi = 12 * (octave + 1) + names[pitch]
    return 440.0 * 2 ** ((midi - 69) / 12)


def add_wrapped(buf, start, sig):
    """Add `sig` into the loop buffer at sample `start`, wrapping past the end."""
    idx = (start + np.arange(len(sig))) % N
    np.add.at(buf, idx, sig)


def soft_saw(f, n, harmonics=6, phase=0.0):
    tt = np.arange(n) / SR
    out = np.zeros(n)
    for k in range(1, harmonics + 1):
        out += np.sin(2 * np.pi * f * k * tt + phase * k) / (k ** 1.6)
    return out


left = np.zeros(N)
right = np.zeros(N)

# 1. Drone: D2 and A2, slowly breathing (LFO periods divide the loop).
for f, amp, lfo in ((note("D2"), 0.16, 24.0), (note("A2"), 0.07, 36.0)):
    f = periodic_hz(f)
    swell = 0.75 + 0.25 * np.sin(2 * np.pi * t / lfo)
    d = np.zeros(N)
    for k in range(1, 6):
        d += np.sin(2 * np.pi * f * k * t) / (k ** 2.0)
    left += amp * swell * d
    right += amp * swell * np.roll(d, 211)

# 2. Pad chords, 18 s each with long fades so they overlap: Dm, Bb, Gm, A.
chords = [["D3", "F3", "A3", "D4"], ["Bb2", "D3", "F3", "Bb3"], ["G2", "Bb2", "D3", "G3"], ["A2", "C#3", "E3", "A3"]]
seg = 18.0
for i, chord in enumerate(chords):
    length = int(SR * (seg + 6.0))
    tt = np.arange(length) / SR
    env = np.minimum(1.0, tt / 5.0) * np.clip((seg + 6.0 - tt) / 6.0, 0.0, 1.0)
    env = env ** 1.5
    for j, name in enumerate(chord):
        f = note(name)
        for detune, pan in ((-0.0025, 0.3), (0.0025, 0.7)):
            s = soft_saw(f * (1 + detune), length, harmonics=4, phase=rng.uniform(0, 6.28))
            s *= env * 0.035
            add_wrapped(left, int(SR * seg * i - SR * 3.0), s * (1 - pan))
            add_wrapped(right, int(SR * seg * i - SR * 3.0), s * pan)

# 3. Sparse bell notes from D minor (D F G A C), quiet, with long decays.
scale = ["D4", "F4", "G4", "A4", "C5", "D5", "A3", "F5"]
pos = 2.0
while pos < LOOP:
    f = note(scale[rng.integers(len(scale))])
    length = int(SR * 5.0)
    tt = np.arange(length) / SR
    env = np.exp(-tt * 1.1) * np.minimum(1.0, tt / 0.01)
    s = (np.sin(2 * np.pi * f * tt) + 0.35 * np.sin(2 * np.pi * f * 2.76 * tt) * np.exp(-tt * 2.5)
         + 0.15 * np.sin(2 * np.pi * f * 5.4 * tt) * np.exp(-tt * 4.0))
    s *= env * 0.05
    pan = rng.uniform(0.25, 0.75)
    add_wrapped(left, int(SR * pos), s * (1 - pan))
    add_wrapped(right, int(SR * pos), s * pan)
    pos += rng.uniform(3.5, 7.5)

# 4. Wind: noise that is periodic by construction (random spectrum), band-limited low.
def periodic_noise(lo, hi):
    spec = np.zeros(N // 2 + 1, dtype=complex)
    freqs = np.fft.rfftfreq(N, 1 / SR)
    band = (freqs > lo) & (freqs < hi)
    spec[band] = (rng.normal(size=band.sum()) + 1j * rng.normal(size=band.sum())) / np.sqrt(np.maximum(freqs[band], 1.0))
    x = np.fft.irfft(spec, N)
    return x / np.max(np.abs(x))

gust = 0.6 + 0.4 * np.sin(2 * np.pi * t / 18.0 + 1.0) * np.sin(2 * np.pi * t / 8.0)
left += 0.035 * gust * periodic_noise(150, 900)
right += 0.035 * gust * periodic_noise(150, 900)

# 5. Reverb: circular convolution with a decaying noise tail (keeps the loop seamless).
def reverb(x, seconds=3.2, mix=0.35):
    n_ir = int(SR * seconds)
    ir = rng.normal(size=n_ir) * np.exp(-np.arange(n_ir) / SR * 6.9 / seconds)
    ir[: int(SR * 0.02)] = 0.0
    ir /= np.sqrt(np.sum(ir ** 2))
    pad = np.zeros(N)
    pad[:n_ir] = ir
    wet = np.fft.irfft(np.fft.rfft(x) * np.fft.rfft(pad), N)
    return (1 - mix) * x + mix * wet

left, right = reverb(left), reverb(right)
peak = max(np.max(np.abs(left)), np.max(np.abs(right)))
stereo = np.stack([left, right], axis=1) / peak * 0.7
pcm = (stereo * 32767).astype("<i2").tobytes()

out = sys.argv[1] if len(sys.argv) > 1 else "assets/audio/dark_ambient_loop.ogg"
subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-f", "s16le", "-ar", str(SR), "-ac", "2", "-i", "-",
                "-c:a", "libvorbis", "-q:a", "2", out], input=pcm, check=True)
print("wrote", out)
