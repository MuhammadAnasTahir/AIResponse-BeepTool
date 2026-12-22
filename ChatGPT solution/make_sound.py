"""Render seconds five through nine of Beep.mp3 for desktop and Chrome playback."""
from pathlib import Path
import wave
import av

folder = Path(__file__).resolve().parent
source = folder.parent / "Beep.mp3"
destination = folder.parent / "chrome-extension/beep.wav"
with av.open(str(source)) as media:
    stream = media.streams.audio[0]
    rate = stream.codec_context.sample_rate
    converter = av.AudioResampler(format="s16", layout="stereo", rate=rate)
    skip = rate * 5
    remaining = rate * 4
    pcm = bytearray()
    for frame in media.decode(stream):
        for chunk in converter.resample(frame):
            start = min(skip, chunk.samples)
            skip -= start
            count = min(chunk.samples - start, remaining)
            pcm.extend(chunk.to_ndarray().tobytes()[start * 4:(start + count) * 4])
            remaining -= count
        if not remaining:
            break
    if remaining:
        raise ValueError("Beep.mp3 is shorter than nine seconds")
with wave.open(str(destination), "wb") as output:
    output.setparams((2, 2, rate, 0, "NONE", "not compressed"))
    output.writeframes(pcm)
print(f"Saved {destination} ({rate * 4} frames, 4.000 seconds)")
