"""Shared workflow for the Windows desktop and CLI, with non-destructive output."""

from concurrent.futures import ThreadPoolExecutor
from dataclasses import asdict, dataclass, field
import hashlib
import json
import math
from pathlib import Path
import re
import shutil
import tempfile
import threading

from . import (DELAY, FONT_PS, FRAMES, LOOP, MODES, Cancelled, Choice, Cue, Movie,
               Problem, Sample, Shot, clock, noop)
from . import captions, lettering, listen, media, ranking, render, vision

VERSION = "win-2"
DETAILS = "资料"


@dataclass
class Project:
    video: Path
    movie: Movie
    folder: Path
    key: str
    cues: list
    candidates: list
    samples: list
    band: float | None
    notes: list
    strict: bool
    cached: bool = False
    refined: dict = field(default_factory=dict)

    @property
    def speaker(self):
        return captions.default_speaker(self.cues)

    def shot(self, choice, start=None, report=noop):
        if start is not None:
            if not 0 <= start < self.movie.duration:
                raise Problem(f"取景起点须在原片内，视频时长 {clock(self.movie.duration)}。")
            duration = min(LOOP, self.movie.duration-start)
            faces = [s.face for s in self.samples
                     if s.faces == 1 and s.face and start <= s.time < start+duration]
            return Shot(start, duration, media.median_face(faces))
        key = (choice.first, choice.last, choice.start, choice.end)
        if key not in self.refined:
            self.refined[key] = media.refine(self.video, self.movie, choice, self.strict, report)
        return self.refined[key]

    def selection(self, a, b):
        return ranking.chosen(self.cues, a-1, b-1, self.samples, self.movie, self.strict)

    def summary(self):
        return dict(video=str(self.video), folder=str(self.folder), cached=self.cached, notes=self.notes,
                    candidates=[dict(id=c.id, start=c.start, end=c.end, text=c.text, reason=c.reason,
                                     cues=[c.first+1, c.last+1], score=c.score) for c in self.candidates])


def _digest(file, report=noop):
    sha = hashlib.sha256()
    size = max(1, file.stat().st_size)
    with file.open("rb") as source:
        while block := source.read(4*1024*1024):
            sha.update(block)
            report(source.tell()/size, "核对文件，查找已有项目")
    return sha.hexdigest()


def _json(file, obj):
    file.write_text(json.dumps(obj, ensure_ascii=False, indent=2, allow_nan=False), "utf-8")


def _load_cache(folder, key, video, movie, strict):
    # Do not use paths stored in a previous project's JSON.
    data = folder/DETAILS
    if folder.is_symlink() or data.is_symlink() or not (data/"识别.json").is_file():
        return
    try:
        item = json.loads((data/"识别.json").read_text("utf-8"))
        if item["key"] != key:
            return
        raw = item["analysis"]
        cues = [Cue(**v) for v in raw["cues"]]
        samples = [Sample(**v) for v in raw["samples"]]
        candidates = []
        for obj in raw["candidates"]:
            obj["shot"] = Shot(**obj["shot"])
            candidate = Choice(**obj)
            if (not 0 <= candidate.start < candidate.end <= movie.duration+.01
                    or not 0 <= candidate.first <= candidate.last < len(cues)
                    or not 0 <= candidate.shot.start < movie.duration
                    or not 0 < candidate.shot.duration <= LOOP+.01
                    or candidate.id != len(candidates)+1):
                return
            candidates.append(candidate)
        if not candidates or not samples:
            return
        return Project(video, movie, folder, key, cues, candidates, samples, raw["bandTop"],
                       raw["notes"], strict, True)
    except (OSError, KeyError, ValueError, TypeError, AttributeError):
        return


def _existing(parent, name, key, video, movie, strict):
    if not parent.is_dir():
        return
    pattern = re.compile(re.escape(name)+r"(?: \((\d+)\))?$")
    paths = []
    for folder in parent.iterdir():
        match = pattern.fullmatch(folder.name)
        if match and folder.is_dir():
            paths.append((int(match[1] or 1), folder))
    for _, folder in sorted(paths, reverse=True):
        result = _load_cache(folder, key, video, movie, strict)
        if result:
            return result


def _store(project):
    parent = project.folder.parent
    parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=parent, prefix=".shiju-") as tmp:
        data = Path(tmp)/DETAILS
        data.mkdir()
        _json(data/"识别.json", dict(key=project.key, video=project.video.name, analysis=dict(
            movie=asdict(project.movie), cues=[asdict(c) for c in project.cues], speaker=project.speaker,
            candidates=[asdict(c) for c in project.candidates], notes=project.notes, bandTop=project.band,
            samples=[asdict(s) for s in project.samples])))
        (data/"逐句字幕.srt").write_text(captions.srt(project.cues), "utf-8-sig")
        listing = "\n\n".join(f"{c.id:02}   {clock(c.start)}–{clock(c.end)}   {c.reason}   "
                              f"字幕 {c.first+1}–{c.last+1}\n{c.text}" for c in project.candidates)
        (data/"候选金句.txt").write_text(listing+"\n", "utf-8-sig")
        for n in range(1, 10000):
            folder = project.folder if n == 1 else parent/f"{project.folder.name} ({n})"
            try:
                folder.mkdir()
            except FileExistsError:
                continue
            data.rename(folder/DETAILS)
            project.folder = folder
            return
    raise Problem("同名项目过多，请换一个输出位置。")


def _combine(visual, voice, duration):
    """Use OCR for names, numbers and quotes. Fill only clear gaps from speech."""
    if not voice:
        return visual
    if not visual:
        return voice
    coverage = sum(c.end-c.start for c in visual)
    voice_time = sum(c.end-c.start for c in voice)
    if coverage < .15*min(duration, voice_time) and len(voice) > len(visual)*2:
        return voice
    combined, pos = list(visual), 0
    for line in voice:
        while pos < len(visual) and visual[pos].end < line.start:
            pos += 1
        left = visual[pos-1].end if pos else 0
        right = visual[pos].start if pos < len(visual) else duration
        if right-left < 1.1 or line.start < left-.12 or line.end > right+.12:
            continue
        text = vision.norm(line.text)
        if len(text) < 3 or any(text in vision.norm(c.text) for c in visual[max(0,pos-1):pos+1]):
            continue
        combined.append(line)
    return sorted(combined, key=lambda c: c.start)


def _recognize(video, movie, mode, side, notes, report):
    use_voice = not side and mode != "ocr" and movie.audio
    read = not side and mode != "speech"
    if not movie.audio and not side and mode == "speech":
        raise Problem("视频没有音轨。请选择自动识别、只读画面或提供同名字幕。")
    stop = threading.Event()
    progress = [0., 0. if use_voice else 1.]
    lock = threading.Lock()

    def notify(index, percent, title):
        with lock:
            if stop.is_set():
                raise Cancelled("已取消")
            progress[index] = max(progress[index], percent)
            report(.04+.83*(progress[0]*.79+progress[1]*.21),
                   title if not index or progress[0] >= 1 else "同步识别画面和原声")

    voice = []
    with ThreadPoolExecutor(1) as pool:
        future = (pool.submit(listen.words, video, movie.duration, lambda p,m: notify(1,p,m))
                  if use_voice else None)
        try:
            samples, step, band = media.scan(video, movie, read, lambda p,m: notify(0,p,m))
            if future:
                try:
                    voice = future.result()
                except Cancelled:
                    raise
                except (Problem, OSError) as exc:
                    if mode == "speech":
                        raise
                    notes.append(str(exc)+" 已改用画面字幕。")
        finally:
            stop.set()
    visual = vision.fuse(samples, step, movie.duration, voice) if read else []
    spoken = listen.phrases(voice)
    cues = side or _combine(visual, spoken, movie.duration)
    if not cues:
        raise Problem("没有识别到可用台词。请在视频旁放一份同名 SRT 或 VTT，或切换识别模式。"
                      + "\n".join(notes))
    return cues, samples, band


def prepare(video, output=None, mode="auto", subtitle=None, strict=False, refresh=False,
            taste=None, report=noop):
    if mode not in MODES:
        raise Problem("请选择自动识别、只读画面或只听原声。")
    video = Path(video).expanduser().resolve()
    movie = media.inspect(video)
    parent = Path(output).expanduser().resolve() if output else video.parent/"金句动图"
    sub = Path(subtitle).expanduser().resolve() if subtitle else captions.discover(video) if mode == "auto" else None
    notes, side, subtitle_key = [], [], "-"
    if sub:
        try:
            blob = sub.read_bytes()
            subtitle_key = hashlib.sha256(blob).hexdigest()
            side = captions.parse(blob, movie.duration)
            notes.append(f"采用外挂字幕 {sub.name}")
        except (Problem, OSError, UnicodeError) as exc:
            if subtitle:
                raise Problem(f"未能读取指定字幕。{exc}") from exc
            notes.append(f"同名字幕无法读取，已从视频识别。{exc}")
    fingerprint = _digest(video, lambda p,m: report(.04*p,m))
    key = f"{VERSION}|{fingerprint}|{subtitle_key}|{mode}|{int(strict)}"
    name = video.stem[:90].rstrip(" .") or "视频"
    if not refresh:
        found = _existing(parent, name, key, video, movie, strict)
        if found:
            report(1, "已载入上次识别结果")
            return found
    cues, samples, band = _recognize(video, movie, mode, side, notes, report)
    report(.88, "逐句分析台词")
    candidates = ranking.ranked(cues, samples, movie, strict, taste, lambda p,m: report(.88+.11*p,m))
    if not candidates:
        raise Problem("没有能在四行内排下的候选。请缩短过长的单条字幕或调整分行。")
    result = Project(video, movie, parent/name, key, cues, candidates, samples, band, notes, strict)
    report(.99, "保存候选和逐句字幕")
    _store(result)
    report(1, "识别完成")
    return result


def _artifact(folder, name):
    return folder/(name+".gif"), folder/DETAILS/(name+".png"), folder/DETAILS/(name+".json")


def _existing_output(folder, stem, signature):
    for path in sorted((folder/DETAILS).glob(stem+"*.json")):
        gif, poster, record = _artifact(folder, path.stem)
        try:
            meta = json.loads(record.read_text("utf-8"))
            if (meta["signature"] == signature and gif.is_file() and poster.is_file()
                    and not gif.is_symlink() and not poster.is_symlink() and
                    meta["checksum"] == _digest(gif) and meta["posterChecksum"] == _digest(poster)):
                return gif, meta
        except (ValueError, OSError, KeyError, TypeError):
            pass


def export(project, choice, text=None, speaker=None, start=None, copy=False, report=noop):
    text = choice.text if text is None else text.strip()
    if speaker is None:
        embedded = [captions.separate(line)[0] for line in text.splitlines()]
        speaker = captions.HOST if captions.HOST in embedded else project.speaker
    if speaker is not None:
        speaker = captions.label(speaker)
    cfg = lettering.layout(text, speaker)
    stem = f"{choice.id:02d}-金句" if choice.id else "自选-"+clock(choice.start).replace(":", "-")
    tag = [project.key, choice.id, choice.start, choice.end, text, speaker, start, lettering.DIGEST]
    signature = hashlib.sha256(json.dumps(tag, ensure_ascii=False).encode()).hexdigest()
    if not copy:
        previous = _existing_output(project.folder, stem, signature)
        if previous:
            report(1, "已核对并复用成品")
            return previous
    shot = project.shot(choice, start, lambda p,m: report(.12*p,m))
    if not math.isfinite(shot.start):
        raise Problem("无效的取景时间。")
    with tempfile.TemporaryDirectory(dir=project.folder/DETAILS, prefix=".render-") as tmp:
        folder = Path(tmp)
        gif, png, record = folder/"out.gif", folder/"first.png", folder/"out.json"
        render.encode(gif, png, project.video, project.movie, cfg, shot, project.band,
                      lambda p,m: report(.12+.86*p,m))
        report(.99, "保存成品及导出记录")
        meta = dict(video=project.video.name, key=project.key, signature=signature,
                    candidateID=choice.id, checksum=_digest(gif), posterChecksum=_digest(png),
                    text=text, speaker=speaker, start=choice.start, end=choice.end,
                    rendered=dict(start=shot.start, duration=shot.duration, bytes=gif.stat().st_size,
                                  font=FONT_PS, size=cfg.size, rows=[a+b for a,b in cfg.rows],
                                  frameCount=FRAMES, delayMS=DELAY))
        for n in range(1, 10000):
            name = stem if n == 1 else f"{stem} ({n})"
            targets = _artifact(project.folder, name)
            if any(p.exists() or p.is_symlink() for p in targets):
                continue
            meta["rendered"]["filename"] = targets[0].name
            _json(record, meta)
            published = []
            try:
                # Exclusive creation also protects existing files when two
                # instances export the same quote at the same time.
                for source, target in zip((gif,png,record), targets):
                    with source.open("rb") as src, target.open("xb") as out:
                        published.append(target)
                        shutil.copyfileobj(src, out, 1024*1024)
            except OSError as exc:
                for file in published:
                    file.unlink(missing_ok=True)
                if isinstance(exc, FileExistsError):
                    continue
                raise
            report(1, "动图已保存")
            return targets[0], meta
    raise Problem("已有太多同名成品，请换一个输出位置。")
