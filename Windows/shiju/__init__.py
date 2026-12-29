"""拾句的 Windows 版共用数据结构。只读源视频，输出单独保存。"""

from dataclasses import dataclass
from pathlib import Path
import math
import os

ROOT = Path(__file__).resolve().parents[2]
ASSETS = Path(os.environ.get("SHIJU_RUNTIME", ROOT / ".runtime" / "packages"))
FONT = ROOT / "Resources" / "AlibabaPuHuiTi-3-65-Medium.ttf"
FONT_PS = "AlibabaPuHuiTi_3_65_Medium"
HOST = "@我就是老任"
WIDTH, HEIGHT, FRAMES, DELAY = 1080, 680, 47, 60
LOOP = FRAMES * DELAY / 1000
MODES = {"auto": "自动识别", "ocr": "只读画面", "speech": "只听原声"}


class Problem(Exception):
    """Message safe to show in the UI."""


class Cancelled(Problem):
    pass


def clock(sec):
    t = int(max(0, sec))
    m, s = divmod(t, 60)
    h, m = divmod(m, 60)
    return (f"{h}:" if h else "") + f"{m:02d}:{s:02d}"


def seconds(value):
    parts = str(value).strip().replace(",", ".").split(":")
    try:
        if not 1 <= len(parts) <= 3:
            raise ValueError
        result = 0
        for i, part in enumerate(parts):
            n = float(part)
            if not math.isfinite(n) or n < 0 or (i and n >= 60):
                raise ValueError
            result = 60 * result + n
        if not math.isfinite(result):
            raise ValueError
        return result
    except (ValueError, OverflowError):
        raise Problem("请填写有效时间，例如 04:32.5 或 272.5。") from None


@dataclass
class Cue:
    start: float
    end: float
    text: str
    speaker: str = ""
    source: str = "字幕"
    confidence: float = 1.0
    boundary: str = ""


@dataclass
class Shot:
    start: float
    duration: float
    face: tuple | None = None


@dataclass
class Choice:
    id: int
    start: float
    end: float
    text: str
    reason: str
    first: int
    last: int
    score: float = 0
    shot: Shot | None = None


@dataclass
class Movie:
    duration: float
    width: int
    height: int
    audio: bool
    rotation: int
    fps: float


@dataclass
class Sample:
    time: float
    detail: float
    luma: float
    motion: float
    face: tuple | None
    faces: int
    top: float = 1.0
    caption: str = ""
    confidence: float = 0.0


def noop(*_):
    pass
