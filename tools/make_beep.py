"""Make beep.wav: the first beep of the source sound, played twice with a short gap ("beep-beep").

Usage:  python tools/make_beep.py ["Wifi Beep Beep Ringtone.mp3"] [--gap 0.08] [--count 2]
Needs:  pip install av numpy
"""
import argparse, pathlib, wave
import av, numpy as np

ROOT = pathlib.Path(__file__).resolve().parent.parent
ap = argparse.ArgumentParser()
ap.add_argument("source", nargs="?", default=str(ROOT / "Wifi Beep Beep Ringtone.mp3"))
ap.add_argument("--gap", type=float, default=0.08, help="silence between beeps, seconds")
ap.add_argument("--count", type=int, default=2)
ap.add_argument("--out", default=str(ROOT / "beep.wav"))
args = ap.parse_args()

with av.open(args.source) as c:
    s = c.streams.audio[0]
    rate = s.rate
    def planar(f):  # -> (channels, samples) for both planar and packed sample formats
        a = f.to_ndarray()
        ch = len(f.layout.channels)
        return a if a.shape[0] == ch else a.reshape(-1, ch).T
    x = np.concatenate([planar(f) for f in c.decode(s)], axis=1).astype(np.float32)
if x.dtype.kind == "i":
    x /= np.iinfo(np.int16).max
mono_env = np.abs(x).mean(axis=0)

# Find the first beep: from the first sample above 10% of peak until the level stays below 2% for 30 ms.
peak = mono_env.max()
start = int(np.argmax(mono_env > peak * 0.10))
win = int(rate * 0.005)
env = np.convolve(mono_env, np.ones(win) / win, mode="same")
quiet = env < peak * 0.02
need = int(rate * 0.03)
end = start
run = 0
for i in range(start, len(env)):
    run = run + 1 if quiet[i] else 0
    if run >= need:
        end = i - need
        break
start = max(0, start - int(rate * 0.005))
beep = x[:, start:end].copy()

# 5 ms fades so there is no click at either edge.
fade = int(rate * 0.005)
ramp = np.linspace(0, 1, fade, dtype=np.float32)
beep[:, :fade] *= ramp
beep[:, -fade:] *= ramp[::-1]

gap = np.zeros((x.shape[0], int(rate * args.gap)), dtype=np.float32)
parts = []
for i in range(args.count):
    parts.append(beep)
    if i < args.count - 1:
        parts.append(gap)
out = np.concatenate(parts, axis=1)

pcm = (np.clip(out, -1, 1) * 32767).astype("<i2").T.copy()
with wave.open(args.out, "wb") as w:
    w.setnchannels(out.shape[0]); w.setsampwidth(2); w.setframerate(rate); w.writeframes(pcm.tobytes())
print(f"beep {beep.shape[1] / rate:.3f}s x{args.count}, gap {args.gap:.2f}s -> {out.shape[1] / rate:.3f}s total: {args.out}")
