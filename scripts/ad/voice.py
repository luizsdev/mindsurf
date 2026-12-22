"""Speaks the ad's line with Kokoro, an open voice (Apache 2.0). Usage: voice.py <model folder> <out folder>"""
import sys
import soundfile
from kokoro_onnx import Kokoro

LINES = {"5-draw": "Can you draw a cat?"}
models, out = sys.argv[1:3]
voice = Kokoro(f"{models}/kokoro.onnx", f"{models}/voices.bin")
for name, text in LINES.items():
    sound, rate = voice.create(text, voice="af_heart", speed=1.0, lang="en-us")
    soundfile.write(f"{out}/{name}.wav", sound, rate, subtype="PCM_16")
    print(name, round(len(sound) / rate, 2), "s")
