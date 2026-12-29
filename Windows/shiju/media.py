"""Decode using PyAV's own multimedia libraries, with no system codecs or shell."""

import bisect
import math
import statistics

import av
import numpy as np
from PIL import Image

from . import FRAMES, LOOP, Movie, Problem, Sample, Shot, clock, noop
from .vision import Captions, Faces, locate


def _open(video):
    try:
        container = av.open(str(video), options={"protocol_whitelist": "file"})
    except (av.FFmpegError, OSError) as exc:
        raise Problem(f"无法读取视频。请确认文件完整、编码受支持且已下载到本机。\n{exc}") from exc
    if not container.streams.video:
        container.close()
        raise Problem("文件中没有视频轨道。")
    stream = container.streams.video[0]
    stream.thread_type = "AUTO"
    stream.thread_count = 4
    return container, stream


def inspect(video):
    if not video.is_file():
        raise Problem(f"找不到视频文件 {video.name}。")
    src, stream = _open(video)
    with src:
        frame = next(src.decode(stream), None)
        if frame is None:
            raise Problem("未读取到有效画面。")
        duration = float(stream.duration*stream.time_base if stream.duration else (src.duration or 0)/av.time_base)
        if not 0 < duration < math.inf:
            raise Problem("无法确定视频时长，请换用有时间信息的 MP4 或 MOV。")
        w, h = frame.width, frame.height
        rotation = int(round(frame.rotation / 90)) % 4
        if rotation % 2:
            w, h = h, w
        return Movie(duration, w, h, bool(src.streams.audio), rotation, float(stream.average_rate or 30))


def _image(frame, rotation, limit):
    ratio = min(1.0, limit / max(frame.width, frame.height))
    im = frame.to_image(width=max(1, round(frame.width*ratio)), height=max(1, round(frame.height*ratio)))
    if rotation:
        im = im.transpose([None, Image.Transpose.ROTATE_90, Image.Transpose.ROTATE_180,
                           Image.Transpose.ROTATE_270][rotation])
    return im


def frames(video, movie, times, limit=2160):
    """Return closest frames for monotonically increasing times, including VFR."""
    if not times:
        return
    src, stream = _open(video)
    with src:
        base = float((stream.start_time or 0)*stream.time_base)
        if times[0] > 0.04:
            try:
                src.seek(int((base+max(0, times[0]-0.12))/stream.time_base), stream=stream)
            except av.FFmpegError:
                pass
        previous, previous_t, pos = None, -math.inf, 0
        for f in src.decode(stream):
            if f.time is None:
                continue
            t = f.time-base
            while pos < len(times) and t >= times[pos]:
                use = previous if previous is not None and times[pos]-previous_t < t-times[pos] else f
                yield _image(use, movie.rotation, limit)
                pos += 1
            if pos == len(times):
                return
            previous, previous_t = f, t
        if previous is None:
            raise Problem("该取景时间没有可读取的视频画面，请向前调整。")
        tail = _image(previous, movie.rotation, limit)
        for _ in range(pos, len(times)):
            yield tail


def scan(video, movie, read=True, report=noop):
    face = Faces()
    reader = Captions() if read else None
    result, previous = [], None
    positions = []
    step = min(0.40, max(0.08, movie.duration/16))
    due = 0
    src, stream = _open(video)
    with src:
        base = float((stream.start_time or 0)*stream.time_base)
        for i, f in enumerate(src.decode(stream)):
            t = (f.time-base) if f.time is not None else i/movie.fps
            if t + 0.001 < due or t >= movie.duration:
                continue
            due = max(due+step, t+step*0.45)
            im = _image(f, movie.rotation, 960)
            tiny = np.asarray(im.convert("L").resize((56, 32), Image.Resampling.BILINEAR), dtype="float32")[:26]
            detail = (np.abs(np.diff(tiny, axis=0)).mean()+np.abs(np.diff(tiny, axis=1)).mean())/2
            delta = 0 if previous is None else np.abs(previous-tiny).mean()
            previous = tiny
            box, count = face(im)
            caption, conf, top = reader(im) if reader else ("", 0, 1)
            if reader is None:
                location = locate(im)
                if location:
                    positions.append(location[0][1]/im.height)
            result.append(Sample(round(max(0, t), 3), round(float(detail), 2),
                                 round(float(tiny.mean()), 2), round(float(delta), 2),
                                 box, count, top, caption, conf))
            if len(result) % 3 == 1:
                report(t/movie.duration, f"读取画面与字幕  {clock(t)} / {clock(movie.duration)}")
    if not result:
        raise Problem("没有可以截取的视频画面。")
    hits = [s.top for s in result if s.caption and s.confidence > 0.72] if reader else positions
    band = None
    if len(hits) >= 2:
        median = statistics.median(hits)
        regular = [v for v in hits if abs(v-median) < 0.034]
        if len(regular) >= max(2, len(hits)*0.53, 0 if reader else len(result)*.12):
            band = round(min(regular)-0.008, 4)
            for sample in result:
                if sample.caption and abs(sample.top-median) > 0.065:
                    sample.caption = ""
    report(1, "画面分析完成")
    return result, step, band


def median_face(faces):
    return tuple(float(statistics.median(col)) for col in zip(*faces)) if faces else None


def select_shot(samples, movie, start, end, strict=False):
    """Prefer a single clear talking head and penalize cuts, overlays and stills."""
    mid = (start+end)/2
    length = min(LOOP, end-start if strict else movie.duration)
    best = Shot(max(0, min(movie.duration-length, mid-length/2)), length)
    best_score = -math.inf
    slack = 0 if strict else 14
    times = [s.time for s in samples]
    lo = bisect.bisect_left(times, start-slack)
    hi = bisect.bisect_right(times, end+slack)
    for i in range(lo, hi):
        a = times[i]
        for desired in (LOOP, 2.32, 1.65):
            d = min(desired, movie.duration-a, end-a if strict else desired)
            if d < min(1.2, length*0.75):
                continue
            group = samples[i:bisect.bisect_left(times, a+d)]
            if len(group) < 2:
                continue
            if min(x.luma for x in group) < 15:
                continue
            overlap = max(0, min(a+d, end)-max(a, start))
            motion = [s.motion for s in group[1:]]
            mean = statistics.mean(motion)
            peak = max(motion)
            score = (6*d + 7*overlap/d - 0.48*abs(mid-a-d/2)
                     - max(0, start-a-d, a-end)*0.8 - 1.1*max(0, peak-12)
                     - 0.65*abs(mean-3.2) + min(4, statistics.mean(s.detail for s in group)/3))
            if mean < 0.48:
                score -= 17
            faces = [s.face for s in group if s.faces == 1]
            focus = None
            if len(faces) >= 0.6*len(group):
                anchor = median_face(faces)
                deviation = max(sum(abs(f[k]-anchor[k]) for k in (0,1,3)) for f in faces)
                score += 32*len(faces)/len(group) - deviation*61
                if anchor[3] < 0.13 or anchor[1] > 0.55:
                    score -= 8
                if deviation < 0.17:
                    focus = anchor
            elif any(s.faces for s in group):
                score += 8
            if score > best_score:
                best_score, best = score, Shot(round(a, 3), round(d, 3), focus)
    return best


def refine(video, movie, choice, strict, report=noop):
    shot = choice.shot
    if shot.duration < 1.7 or movie.duration < 3:
        return shot
    a, b = shot.start, shot.start+shot.duration
    in_range = (min(b, choice.end)-max(a, choice.start)) > shot.duration*0.68
    left = max(choice.start if strict or in_range else 0, a-2.6)
    right = min(choice.end if strict or in_range else movie.duration, b+2.6)
    if right-left < 1.8:
        return shot
    times = np.arange(left, right-0.01, 0.06).tolist()
    thumbs = []
    for i, image in enumerate(frames(video, movie, times, 320)):
        gray = image.convert("L").resize((128, 84), Image.Resampling.BILINEAR)
        thumbs.append(np.asarray(gray, dtype="float32")[:70])
        if i % 15 == 0:
            report(i/len(times), "匹配循环首尾")
    v = np.stack(thumbs)
    motion = np.abs(np.diff(v, axis=0)).mean(axis=(1, 2))
    anchor = v[min(len(v)-1, int(((a+b)/2-left)/0.06))]
    best, score = shot, math.inf
    for i in range(len(times)-25):
        first = v[i]
        if abs(times[i]-a) > 1.98 or np.abs(first-anchor).mean() > 25:
            continue
        end = min(len(times), i+49)
        for j in range(i+max(24, int(shot.duration*12.9)), end):
            length = (times[j]-times[i])*FRAMES/(FRAMES-1)
            if times[i]+length > right+0.001:
                break
            change = motion[i:j]
            peak = change.max()
            if peak > 21:
                break
            if change.mean() < 0.23:
                continue
            value = (np.abs(v[j]-first).mean() + 2*abs(length-LOOP) + max(0, peak-5) +
                     0.22*abs(times[i]-a) + 0.7*motion[i] + 0.3*motion[j-1])
            if value < score:
                best, score = Shot(round(times[i], 3), round(length, 3), shot.face), value
    return best
