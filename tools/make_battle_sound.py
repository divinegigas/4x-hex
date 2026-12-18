"""Render the battle sting: assets/audio/battle_horns.ogg.

Two war horns, a crowd of shouting soldiers, drums and the clash of steel,
about four seconds long, played when the battle screen opens (Arlo, Dec 17:
"there should be a battle noise, shouting and horns"). An original sound made
from scratch here (no samples, no licence strings), so it can ship in a sold
game. Seeded, so the same command makes the same file. Needs Python 3 + numpy
and ffmpeg with libvorbis.

    python3 tools/make_battle_sound.py [out.ogg]
"""
import subprocess
import sys

import numpy as np

SR = 44100
LENGTH = 4.2
N = int(SR * LENGTH)
rng = np.random.default_rng(1217)
left = np.zeros(N)
right = np.zeros(N)


def place(sig, start, pan):
    """Add a mono `sig` at `start` seconds, panned -1 (left) to 1 (right)."""
    i = int(start * SR)
    if i >= N:
        return
    sig = sig[: N - i]
    left[i:i + len(sig)] += sig * np.sqrt((1 - pan) / 2)
    right[i:i + len(sig)] += sig * np.sqrt((1 + pan) / 2)


def shape(sig, peaks):
    """Filter `sig` in the frequency domain through gaussian peaks [(hz, width, gain)]."""
    spec = np.fft.rfft(sig)
    f = np.fft.rfftfreq(len(sig), 1 / SR)
    h = np.zeros_like(f)
    for hz, width, gain in peaks:
        h += gain * np.exp(-0.5 * ((f - hz) / width) ** 2)
    return np.fft.irfft(spec * h, len(sig))


def envelope(n, attack, release):
    e = np.ones(n)
    a = max(1, int(attack * SR))
    r = max(1, int(release * SR))
    e[:a] = np.linspace(0, 1, a) ** 1.5
    e[-r:] *= np.linspace(1, 0, r) ** 1.3
    return e


# 1. War horns: brassy, getting brighter as they swell, a little vibrato.
def horn(f0, dur, glide):
    n = int(dur * SR)
    t = np.arange(n) / SR
    env = envelope(n, 0.35, 0.6) * (0.8 + 0.2 * np.sin(np.pi * t / dur))
    pitch = f0 * (1 + glide * np.exp(-t / 0.12)) * (1 + 0.006 * np.sin(2 * np.pi * 5.2 * t))
    phase = 2 * np.pi * np.cumsum(pitch) / SR
    out = np.zeros(n)
    for k in range(1, 14):
        bright = 2.6 - 1.4 * env
        out += np.sin(k * phase) / (k ** bright)
    breath = shape(rng.standard_normal(n), [(f0 * 3, 300, 1.0)]) * 0.02
    return (out * 0.22 + breath) * env


place(horn(110.0, 2.1, -0.06), 0.00, -0.35)
place(horn(165.0, 1.9, -0.05), 0.45, 0.35)
place(horn(110.0 * 2 ** (3 / 12), 1.4, -0.05), 1.55, -0.1)


# 2. Drums: low thumps under the horns.
def drum(f0, dur):
    n = int(dur * SR)
    t = np.arange(n) / SR
    body = np.sin(2 * np.pi * f0 * (1 + 1.5 * np.exp(-t / 0.03)) * t) * np.exp(-t / 0.22)
    skin = shape(rng.standard_normal(n), [(180, 120, 1.0)]) * np.exp(-t / 0.05) * 0.4
    return (body + skin) * 0.55


for at, pan in ((0.0, 0.0), (0.42, -0.2), (0.84, 0.2), (1.1, 0.0), (1.32, -0.1), (2.2, 0.1)):
    place(drum(55 + rng.uniform(-4, 4), 0.8), at, pan)


# 3. Shouting soldiers: many voices, each a rough voiced yell through vowel formants.
VOWELS = {
    "ah": [(750, 110, 1.0), (1200, 140, 0.6), (2550, 220, 0.25)],
    "oh": [(500, 90, 1.0), (850, 120, 0.55), (2450, 220, 0.18)],
    "eh": [(580, 90, 1.0), (1750, 160, 0.5), (2500, 220, 0.25)],
}


def yell(dur):
    n = int(dur * SR)
    t = np.arange(n) / SR
    f0 = rng.uniform(130, 250)
    contour = 1 + 0.18 * np.sin(np.pi * t / dur) - 0.12 * (t / dur) ** 2
    jitter = 1 + 0.02 * shape(rng.standard_normal(n), [(8, 6, 1.0)]) * 40
    phase = 2 * np.pi * np.cumsum(f0 * contour * jitter) / SR
    glottal = np.zeros(n)
    for k in range(1, 30):
        glottal += np.sin(k * phase) / k
    rasp = rng.standard_normal(n) * 0.35
    voiced = shape(glottal + rasp, VOWELS[rng.choice(list(VOWELS))])
    return voiced * envelope(n, rng.uniform(0.04, 0.15), rng.uniform(0.15, 0.4))


for _ in range(46):
    start = rng.uniform(0.35, 2.9)
    dur = rng.uniform(0.45, 1.1)
    place(yell(dur) * rng.uniform(0.02, 0.05), start, rng.uniform(-0.9, 0.9))

# The roar of the crowd behind the single voices.
roar = shape(rng.standard_normal(N), [(420, 260, 1.0), (1100, 400, 0.45)])
t_all = np.arange(N) / SR
roar_env = np.clip((t_all - 0.35) / 0.8, 0, 1) * np.clip((LENGTH - 0.2 - t_all) / 1.4, 0, 1)
place(roar * roar_env * 0.08, 0.0, 0.0)


# 4. Steel: short ringing clashes once the lines meet.
def clash(dur):
    n = int(dur * SR)
    t = np.arange(n) / SR
    out = np.zeros(n)
    base = rng.uniform(1800, 2600)
    for ratio, decay in ((1.0, 0.25), (1.47, 0.18), (2.09, 0.12), (2.76, 0.09), (3.41, 0.06)):
        out += np.sin(2 * np.pi * base * ratio * t + rng.uniform(0, 6.28)) * np.exp(-t / decay)
    hit = shape(rng.standard_normal(n), [(4000, 1500, 1.0)]) * np.exp(-t / 0.012)
    return (out * 0.05 + hit * 0.5) * 0.5


for _ in range(9):
    place(clash(0.6), rng.uniform(1.4, 3.4), rng.uniform(-0.7, 0.7))


# 5. A short hall to sit it all in one place.
def reverb(sig, seconds, mix):
    n = int(seconds * SR)
    ir = rng.standard_normal(n) * np.exp(-np.arange(n) / (SR * seconds / 5))
    ir[0] = 0
    size = len(sig) + n
    wet = np.fft.irfft(np.fft.rfft(sig, size) * np.fft.rfft(ir, size), size)[: len(sig)]
    wet /= np.max(np.abs(wet)) + 1e-9
    return sig * (1 - mix) + wet * mix * np.max(np.abs(sig))


def high_pass(sig, hz):
    spec = np.fft.rfft(sig)
    f = np.fft.rfftfreq(len(sig), 1 / SR)
    return np.fft.irfft(spec / np.sqrt(1 + (hz / np.maximum(f, 1.0)) ** 4), len(sig))


left = high_pass(left, 60)
right = high_pass(right, 60)
left = reverb(left, 1.4, 0.28)
right = reverb(right, 1.4, 0.28)
fade = np.clip((LENGTH - t_all) / 0.5, 0, 1)
stereo = np.stack([left * fade, right * fade], axis=1)
stereo *= 0.89 / np.max(np.abs(stereo))

out = sys.argv[1] if len(sys.argv) > 1 else "assets/audio/battle_horns.ogg"
pcm = (stereo * 32767).astype("<i2").tobytes()
subprocess.run(
    ["ffmpeg", "-y", "-loglevel", "error", "-f", "s16le", "-ar", str(SR), "-ac", "2", "-i", "-",
     "-c:a", "libvorbis", "-q:a", "5", out],
    input=pcm, check=True)
print("wrote", out)
