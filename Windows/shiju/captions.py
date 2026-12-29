"""Timed subtitles and speaker labels. Never rewrite names inside quoted speech."""

from html import unescape
from pathlib import Path
import re

from . import HOST, Cue, Problem, seconds

_ALIASES = {"主持人", "主持", "主播", "host", "老任", "我就是老任", "主持人老任", "老任主持人"}
_SPEAKER = re.compile(r"^\s*[-— ]*(?:【([^】\r\n]{1,24})】|\[([^\]\r\n]{1,24})\]|([^：:\r\n]{1,26})[：:])\s*(.+)$")
_PLAIN = ("问题是", "结论是", "原因是", "比如", "例如", "注意", "第一", "第二", "第三", "答案是", "换句话说", "也就是说")
_TAGS = re.compile(r"<[^>]*>|\{\\[^}]*\}")


def label(name):
    stripped = re.sub(r"[\s@＠()（）]", "", name).lower()
    return HOST if stripped in _ALIASES else name.strip()


def separate(line):
    match = _SPEAKER.match(line.strip())
    if match:
        raw = (match[1] or match[2] or match[3]).strip()
        value = label(raw)
        handle = value.startswith(("@", "＠"))
        if (value and value not in _PLAIN and (value[0].isalpha() or handle)
                and len(value) <= (25 if handle else 8) and
                all(c.isalnum() or c in " @＠·_" for c in value)):
            return value, match[4].strip()
    return "", line.strip()


def discover(video: Path):
    for ext in (".srt", ".vtt", ".zh.srt", ".zh-CN.srt", ".zh.vtt", ".zh-CN.vtt", ".SRT", ".VTT"):
        path = video.with_suffix(ext)
        if path.is_file():
            return path
    return None


def parse(raw, duration):
    if isinstance(raw, bytes):
        if raw[:2] in (b"\xff\xfe", b"\xfe\xff"):
            raw = raw.decode("utf-16")
        else:
            try:
                raw = raw.decode("utf-8-sig")
            except UnicodeDecodeError:
                raw = raw.decode("gb18030")
    lines = raw.replace("\ufeff", "").splitlines()
    cues = []
    for i, line in enumerate(lines):
        if "-->" not in line:
            continue
        try:
            first, last = line.strip().split("-->")
            start, end = seconds(first), min(duration, seconds(last.split()[0]))
        except (ValueError, Problem, IndexError):
            continue
        if not start < end:
            continue
        for j in range(i+1, len(lines)):
            row = lines[j].strip()
            if not row or "-->" in row:
                break
            row = re.sub(r"<v(?:\.[^ >]+)?\s+([^>]+)>", r"\1：", row)
            name, text = separate(unescape(_TAGS.sub("", row)))
            if text:
                cues.append(Cue(start, end, text, name))
    if not cues:
        raise Problem("字幕没有与视频时间相符的有效内容。")
    return sorted(cues, key=lambda c: c.start)


def srt(cues):
    def timestamp(t):
        h, ms = divmod(round(t*1000), 3600000)
        m, ms = divmod(ms, 60000)
        s, ms = divmod(ms, 1000)
        return f"{h:02d}:{m:02d}:{s:02d},{ms:03d}"
    blocks = []
    for i, c in enumerate(cues, 1):
        speaker = c.speaker+"：" if c.speaker else ""
        blocks.append(f"{i}\n{timestamp(c.start)} --> {timestamp(c.end)}\n{speaker}{c.text}\n")
    return "\n".join(blocks)


def default_speaker(cues):
    return "" if any(c.speaker for c in cues) else HOST
