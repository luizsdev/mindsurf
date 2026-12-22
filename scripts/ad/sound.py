"""Writes the ad's music, made here from nothing, so there is nothing to license.
It opens wide and quiet, climbs under the question, and lands when the first line is drawn.
Usage: sound.py <out.wav> <spoken line.wav>"""
import sys, wave
import numpy as np

RATE, LENGTH = 48000, 25.5
VOICE, DROP, END = 4.85, 7.95, 19.0          # as in main.swift
BEAT = (END - DROP) / 24                      # 24 beats of drawing, about 130 a minute
n = int(RATE * LENGTH)
pads, keys, drums, bass, air = (np.zeros((n, 2)) for _ in range(5))
rng = np.random.default_rng(5)

def add(track, sound, at, gain=1.0, pan=0.0):
    i = int(at * RATE)
    if i < 0: sound, i = sound[-i:], 0
    if i >= n: return
    sound = sound[: n - i]
    track[i:i + len(sound), 0] += sound * gain * np.cos((pan + 1) * np.pi / 4) * 1.41
    track[i:i + len(sound), 1] += sound * gain * np.sin((pan + 1) * np.pi / 4) * 1.41

def hz(p): return 440 * 2 ** ((p - 69) / 12)
def time(s): return np.arange(int(s * RATE)) / RATE
def low(x, cut):
    f = np.fft.rfftfreq(len(x), 1 / RATE); g = 1 / np.sqrt(1 + (f / cut) ** 6)
    return np.fft.irfft(np.fft.rfft(x, axis=0) * (g[:, None] if x.ndim > 1 else g), len(x), axis=0)

def saw(p, s, cut, rise, fall):
    """Three soft saws, slightly apart: the wide sound of the pads."""
    t = time(s); x = np.zeros(len(t))
    for d in (0.994, 1.0, 1.006):
        for k in range(1, 9): x += np.sin(2 * np.pi * hz(p) * d * k * t + k * d * 7) / k
    return low(x / 3, cut) * np.minimum(1, t / rise) * np.minimum(1, (s - t) / fall)

def pluck(p, s=0.9):
    t = time(s); f = hz(p)
    return (np.sin(2 * np.pi * f * t + 1.6 * np.exp(-t * 16) * np.sin(4 * np.pi * f * t)) * np.exp(-t * 6)) * np.minimum(1, t / 0.002)

def kick():
    t = time(0.45); return np.tanh(1.8 * np.sin(2 * np.pi * (47 * t + 7.5 * (1 - np.exp(-t * 34)))) * np.exp(-t * 7.5))
def clap():
    t = time(0.35); x = rng.normal(size=len(t)); x -= low(x, 900)
    return x * (np.exp(-t * 17) + 0.6 * np.exp(-np.abs(t - 0.014) * 300) + 0.6 * np.exp(-np.abs(t - 0.027) * 300))
def hat(fall):
    t = time(0.12); x = rng.normal(size=len(t)); return (x - low(x, 6500)) * np.exp(-t * fall)
def boom():
    t = time(3.2); return np.sin(2 * np.pi * (34 * t + 9 * (1 - np.exp(-t * 11)))) * np.exp(-t * 1.5) + low(rng.normal(size=len(t)), 260) * np.exp(-t * 2.6) * 1.4

# D, B minor, G, A: big and open. Five beats' worth of lift, then home.
chords = [[50, 57, 62, 66, 69], [47, 54, 62, 66, 71], [43, 55, 59, 62, 69], [45, 57, 61, 64, 69], [43, 55, 59, 62, 71], [45, 57, 61, 64, 73]]
roots = [38, 35, 31, 33, 31, 33]

# Opening: one wide chord, then a second one that leans forward under the question.
add(pads, boom(), 0.0, 0.34)
for p in chords[0]: add(pads, saw(p, 4.6, 900, 0.25, 1.4), 0.0, 0.075, (p % 5 - 2) / 3)
for p in chords[2]: add(pads, saw(p, DROP - 3.4, 1300, 1.2, 0.5), 3.4, 0.070, (p % 5 - 2) / 3)
for i, p in enumerate((74, 78, 81, 86)): add(keys, pluck(p, 1.8), 0.35 + i * BEAT, 0.12, (-1) ** i * 0.4)
# The climb: a heartbeat that doubles, and air rising into the drop.
for k in range(4): add(drums, kick(), DROP - (4 - k) * BEAT, 0.30 + 0.07 * k)
t = time(3.4); x = rng.normal(size=len(t)); sweep = np.zeros(len(t))
for c0, c1, cut in ((0, 0.4, 900), (0.3, 0.75, 2400), (0.6, 1.0, 7000)):
    u = t / t[-1]; sweep += low(x, cut) * np.clip((u - c0) / 0.2, 0, 1) * np.clip((c1 + 0.05 - u) / 0.1, 0, 1)
add(air, sweep * (t / t[-1]) ** 2.2, DROP - 3.4, 0.26)

# The drop: the drawing.
add(pads, boom(), DROP, 0.62)
for b in range(6):
    at, chord, root = DROP + b * 4 * BEAT, chords[b], roots[b]
    for p in chord: add(pads, saw(p, 4 * BEAT + 0.25, 2600, 0.02, 0.25), at, 0.082, (p % 5 - 2) / 3)
    for e in range(8):
        tt = time(BEAT * 0.46); tone = np.tanh(2.2 * np.sin(2 * np.pi * hz(root) * tt)) + 0.35 * np.sin(4 * np.pi * hz(root) * tt)
        add(bass, tone * np.minimum(1, tt / 0.004) * np.minimum(1, (tt[-1] - tt) / 0.03 + 1e-6), at + e * BEAT / 2, 0.20 if e % 2 else 0.12)
    for s in range(16):
        p = chord[[1, 3, 4, 2, 3, 1, 4, 3][s % 8]] + 12
        add(keys, pluck(p, 0.7), at + s * BEAT / 4, 0.060 + 0.020 * (s % 4 == 0), 0.55 * (-1) ** s)
    for k in range(4):
        add(drums, kick(), at + k * BEAT, 0.62)
        if k % 2: add(drums, clap(), at + k * BEAT, 0.17)
        add(drums, hat(38), at + (k + 0.5) * BEAT, 0.13, 0.2)
        for q in (0.25, 0.75): add(drums, hat(80), at + (k + q) * BEAT, 0.05, -0.3)
for k, p in ((0, 81), (3, 78), (4, 83), (7, 78), (8, 81), (11, 79), (12, 76), (14, 78), (16, 81), (18, 79), (20, 81), (22, 85)):
    add(keys, pluck(p, 1.6), DROP + k * BEAT, 0.15, 0.1)

# Home: one last landing, and it rings out under the name.
add(pads, boom(), END + 0.05, 0.62); add(drums, kick(), END + 0.05, 0.55)
for p in (38, 50, 57, 62, 66, 69, 74): add(pads, saw(p, LENGTH - END - 0.05, 1500, 0.02, 4.2), END + 0.05, 0.075, (p % 5 - 2) / 3)
for i, p in enumerate((74, 78, 81, 86, 90)): add(keys, pluck(p, 2.6), END + 0.9 + i * BEAT / 2, 0.13, (i - 2) / 3)

# Pads and bass step back for each kick, which is what makes it breathe.
t = np.arange(n) / RATE
pump = np.ones(n); on = (t >= DROP) & (t < END); pump[on] = 0.42 + 0.58 * np.minimum(1, ((t[on] - DROP) % BEAT) / (BEAT * 0.62)) ** 1.4
hall = pads * 0.35 + keys
wet = np.zeros_like(hall)
for delay, gain in ((0.031, 0.30), (0.067, 0.26), (0.113, 0.22), (0.171, 0.19), (0.263, 0.15), (0.389, 0.11), (0.547, 0.08)):
    d = int(delay * RATE); wet[d:] += low(hall, 4200)[:-d][:, ::-1] * gain
music = (pads + bass) * pump[:, None] + keys + drums + air + wet * 0.8
music *= (np.minimum(1, t / 0.03) * np.minimum(1, (LENGTH - t) / 1.2))[:, None]
# Quiet before the drop and under the voice, full after it.
music *= np.interp(t, [0, VOICE - 0.5, VOICE - 0.1, VOICE + 1.5, DROP - 0.06, DROP, LENGTH], [0.8, 0.8, 0.45, 0.5, 0.9, 1, 1])[:, None]
music = np.tanh(music / np.abs(music).max() * 1.9)

with wave.open(sys.argv[2]) as f:
    rate, line = f.getframerate(), np.frombuffer(f.readframes(f.getnframes()), "<i2") / 32768
line = np.interp(np.arange(int(len(line) * RATE / rate)) * rate / RATE, np.arange(len(line)), line)
speech = np.zeros((n, 2)); add(speech, line / np.abs(line).max(), VOICE, 0.62)
mix = music * 0.72 + speech
mix *= 0.74 / np.abs(mix).max()
with wave.open(sys.argv[1], "wb") as f:
    f.setnchannels(2); f.setsampwidth(2); f.setframerate(RATE)
    f.writeframes((mix * 32767).astype("<i2").tobytes())
