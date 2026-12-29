"""Local SenseVoiceSmall transcription. Keep the model's ONNX DLL in a child process."""

from collections import deque
import json
import os
from pathlib import Path
import re
import subprocess
import sys

from . import ASSETS, ROOT, Cue, Problem, noop

RATE = 16000
STOP = "。！？.!?"
PAUSE = STOP + "，,；;：:"


def _chunks(src, duration, report):
    """Split on locally quiet 120 ms spans. Keep the original video time base."""
    import av
    import numpy as np
    audio = src.streams.audio[0]
    video = src.streams.video[0]
    video_start = float((video.start_time or 0) * video.time_base)
    resampler = av.AudioResampler(format="flt", layout="mono", rate=RATE)
    pending = deque()
    size, origin = 0, None

    def blocks():
        for f in src.decode(audio):
            yield from resampler.resample(f)
        yield from resampler.resample(None)

    for frame in blocks():
        pts = None if frame.time is None else frame.time - video_start
        if origin is None:
            origin = pts if pts is not None else 0
        if pts is not None and abs(pts - origin - size / RATE) > .25:
            if size:
                yield origin, np.concatenate(pending)
            pending.clear()
            size, origin = 0, pts
        a = frame.to_ndarray().reshape(-1)
        pending.append(a)
        size += len(a)
        if size < 21 * RATE:
            continue
        data = np.concatenate(pending)
        pending.clear()
        # Avoid cutting in the middle of a word, even over background music.
        start, span = 13 * RATE, RATE // 50
        power = (data[start:20*RATE].reshape(-1, span) ** 2).mean(axis=1)
        trough = int(np.convolve(power, np.ones(6), mode="valid").argmin()) + 3
        split = start + trough * span
        yield origin, data[:split]
        origin += split / RATE
        pending.append(data[split:])
        size -= split
        report(min(.99, max(0, origin / duration)), "离线听写普通话")
    if size:
        yield origin, np.concatenate(pending)


def recognizer():
    import sherpa_onnx
    folder = ASSETS / "models" / "sense"
    if not all((folder / file).is_file() for file in ("model.int8.onnx", "tokens.txt")):
        raise Problem("缺少 SenseVoiceSmall 语音模型，请重新准备组件。")
    try:
        # Relative names keep the native model loader independent of the
        # system code page even when a Windows username is in Chinese.
        folder = Path(os.path.relpath(folder))
    except ValueError:
        pass
    return sherpa_onnx.OfflineRecognizer.from_sense_voice(
        model=str(folder / "model.int8.onnx"), tokens=str(folder / "tokens.txt"),
        num_threads=3, language="zh", use_itn=True, provider="cpu")


def listen(video, duration, report=noop):
    import av
    import numpy as np
    decoder = recognizer()
    words = []
    with av.open(str(video), options={"protocol_whitelist": "file"}) as src:
        if not src.streams.audio:
            return []
        for origin, data in _chunks(src, duration, report):
            if len(data) < RATE // 5 or (data**2).mean() < 2.5e-7:
                continue
            stream = decoder.create_stream()
            stream.accept_waveform(RATE, data)
            decoder.decode_stream(stream)
            result = stream.result
            tokens, times = result.tokens, result.timestamps
            if not tokens or len(tokens) != len(times):
                continue
            for i, (token, stamp) in enumerate(zip(tokens, times)):
                word = token.replace("▁", " ").replace("@@", "")
                if not word.strip() or word.startswith("<|"):
                    continue
                start = origin + stamp
                next_t = times[i+1] if i+1 < len(times) else len(data) / RATE
                end = origin + min(max(stamp + .025, next_t), stamp + .34)
                if start >= duration or end < 0 or (words and start < words[-1].start - .2):
                    continue
                if word in PAUSE and words:
                    words[-1].text += word
                elif word not in PAUSE:
                    words.append(Cue(round(max(0, start), 3), round(min(duration, end), 3),
                                     word, source="语音", confidence=.91))
    report(1., "原声听写完成")
    return words


def phrases(tokens):
    """Preserve explicit punctuation and gaps, avoiding long unbroken rows."""
    out, buf = [], []
    for i, t in enumerate(tokens):
        buf.append(t)
        after = tokens[i+1] if i+1 < len(tokens) else None
        text = "".join(x.text for x in buf).strip()
        if not text:
            continue
        gap = after.start - t.end if after else 0
        if (not after or text[-1] in PAUSE or gap >= .35 or
                (len(text) >= 9 and gap > .1) or len(text) >= 32 or t.end - buf[0].start > 6.5):
            if text.strip(PAUSE + "嗯呃啊哦 "):
                text = re.sub(r"(?<=[\u3400-\u9fff])\s+|\s+(?=[\u3400-\u9fff])", "", text)
                out.append(Cue(buf[0].start, t.end, text, source="语音", confidence=.91))
            buf = []
    return out


def words(video, duration, report=noop):
    """Run separately to prevent collisions between two versions of onnxruntime.dll."""
    args = [sys.executable, "-B", "-X", "utf8", str(ROOT / "Windows" / "speech_worker.py"),
            str(video.resolve()), str(duration)]
    flags = subprocess.CREATE_NO_WINDOW if os.name == "nt" else 0
    proc = subprocess.Popen(args, cwd=ROOT, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                            stderr=subprocess.PIPE, creationflags=flags)
    try:
        while True:
            try:
                data, errors = proc.communicate(timeout=.25)
                break
            except subprocess.TimeoutExpired as pending:
                # communicate buffers partial output. It also drains stderr on
                # Windows, where selectors cannot watch anonymous pipes.
                lines = (pending.output or b"").split(b"\n")
                pct = 0.
                if len(lines) > 1 and lines[-2].startswith(b"%"):
                    pct = float(lines[-2][1:])
                report(pct, "离线听写普通话")
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.communicate()
    if proc.returncode:
        detail = errors.decode("utf-8", errors="replace").strip().splitlines()
        reason = detail[-1][-260:] if detail else f"组件退出码 {proc.returncode}"
        raise Problem(f"普通话听写失败。{reason}")
    try:
        tokens = json.loads(data.split(b"\n")[-1])
    except (ValueError, IndexError) as exc:
        raise Problem("普通话听写组件未返回有效结果。") from exc
    report(1., "原声听写完成")
    return [Cue(**t) for t in tokens]
