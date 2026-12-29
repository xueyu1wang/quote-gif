"""The same font, four-row layout and speaker palette as on macOS."""

from dataclasses import dataclass
from functools import lru_cache
import hashlib
import math

from PIL import Image, ImageDraw, ImageFilter, ImageFont

from . import FONT, HOST, HEIGHT, WIDTH, Problem
from .captions import label, separate

COLORS = ((255, 198, 101), (151, 202, 230), (153, 222, 178))
DIGEST = "d92b378a2d08ac1e5c2b87d03b9939fdfae93d3c336b6a13ac4e00ce44f6db9e"
SCALE = 2


@dataclass
class Layout:
    rows: list
    size: int
    height: int

    @property
    def still(self):
        return HEIGHT - (len(self.rows)-1)*self.height


@lru_cache(maxsize=1)
def check_font():
    if not FONT.is_file() or hashlib.sha256(FONT.read_bytes()).hexdigest() != DIGEST:
        raise Problem("缺少完整的阿里巴巴普惠 Medium 字体，请重新获取 Resources 文件夹。")


@lru_cache(maxsize=6)
def _font(size):
    check_font()
    return ImageFont.truetype(str(FONT), size*SCALE, layout_engine=ImageFont.Layout.BASIC)


def _break(text, i):
    a, b = text[i-1], text[i]
    if b in "，。！？；：、）》”’…,.!?:;)]】" or a in "《“‘（(【[":
        return math.inf
    if a in "。！？.!?":
        return -14
    if a in "，；：,;:":
        return -10
    if a.isspace() or b.isspace() or a == "、":
        return -2
    if a.isascii() and b.isascii() and (a.isalnum() or a in "-.") and (b.isalnum() or b in "-."):
        return 900
    if text[i:].startswith(("但", "而是", "其实", "不代表", "不是", "都", "才", "没有", "总是", "能不能",
                            "就能", "还要", "这个", "就会", "是为了", "还是", "最终", "应该", "只会", "而且", "现在", "更是")):
        return -6
    if b in "了的着是吗啊呢吧、" or a in "不一在和把让每很而为有更比或要这到那就才可":
        return 35
    if text[:i].endswith(("用户", "对于", "如果", "选择", "产品", "时代", "时候", "人们", "设计",
                          "我们", "今天", "市场", "很多人")):
        return -3
    return 6


def _wrap(text, prefix, size, manual):
    font = _font(size)
    unit = size*SCALE
    widths = {c: font.getlength(c)/unit for c in set(text)}
    sums = [0.]
    for c in text:
        sums.append(sums[-1]+widths[c])
    extra = font.getlength(prefix)/unit
    total = sums[-1]+extra
    width = 990/size
    ideal = 1 if manual or total < 15 else 2 if total < 36 else 3 if total < 57 else 4
    minimum = max(ideal, math.ceil(total/width))
    if minimum > 4:
        return []
    n = len(text)
    penalties = [0]+[_break(text, i) for i in range(1, n)]+[0]
    for count in range(minimum, min(4, n)+1):
        goal = total/count
        costs = {0: (0, [])}
        for k in range(count):
            current = {}
            for i, (prev, parts) in costs.items():
                for j in range(i+1 if k+1 < count else n, n+1):
                    units = sums[j]-sums[i]+(0 if i else extra)
                    if units > width:
                        break
                    value = prev + (units-goal)**2*.185 + penalties[j] + (25 if units < 5 and count > 1 else 0)
                    if value < current.get(j, (math.inf,))[0]:
                        row = text[i:j].strip()
                        if row:
                            current[j] = value, parts+[row]
            costs = current
        if n in costs:
            return costs[n][1]
    return []


def layout(text, speaker=None):
    lines = [separate(s) for s in text.splitlines() if s.strip()]
    if not lines or not any(c.isalnum() for _, s in lines for c in s):
        raise Problem("请填写要显示的金句。")
    if len(lines) > 4 or len(text) > 220:
        raise Problem("金句最多显示四行，请精简内容或减少手动换行。")
    if speaker is not None and (len(speaker) > 25 or any(c in speaker for c in "\r\n")):
        raise Problem("请使用不超过 25 个字的单行署名。")
    labelled = any(name for name, _ in lines)
    spans = []
    for i, (name, para) in enumerate(lines):
        if (not i and not labelled) or name == HOST:
            if speaker is not None:
                name = label(speaker)
            elif not labelled:
                name = HOST
        spans.append((name+"：" if name else "", para))
    chars = sum(c.isalnum() for c in text)
    for size in range(40 if chars <= 22 else 36 if chars < 55 else 33, 25, -1):
        rows = []
        for prefix, para in spans:
            result = _wrap(para, prefix, size, len(spans) > 1)
            if not result:
                break
            rows.extend((prefix if i == 0 else "", line) for i, line in enumerate(result))
        else:
            if 0 < len(rows) <= 4 and all(_font(size).getlength(a+b) <= 1000*SCALE for a,b in rows):
                return Layout(rows, size, 54 if len(rows) == 4 else 62 if len(rows) == 3 else 68)
    raise Problem("这段话在四行内放不下，请精简文字或减少手动换行。")


def overlay(settings):
    """Draw only the lower part of the frame, supersampling glyph contours."""
    y0 = settings.still - round(1.92*settings.height)
    layer = Image.new("RGBA", (WIDTH, HEIGHT-y0))
    brush = ImageDraw.Draw(layer)
    for j in range(settings.still-y0):
        t = j/(settings.still-y0)
        alpha = .16*t/.43 if t < .43 else .16+.51*(t-.43)/.57
        brush.line((0, j, WIDTH, j), fill=(0, 0, 0, round(alpha*255)))
    for j in range(1, len(settings.rows)):
        top = settings.still-y0+(j-1)*settings.height
        brush.rectangle((0, top, WIDTH, top+settings.height-1), fill=(0,0,0,156 if j%2 == 0 else 140))
        brush.line((0, top, WIDTH, top), fill=(72, 72, 72, 165))
    writing = Image.new("RGBA", (WIDTH*SCALE, layer.height*SCALE))
    draw = ImageDraw.Draw(writing)
    font = _font(settings.size)
    colors = {}
    for j, (prefix, text) in enumerate(settings.rows):
        word = prefix + text
        left, top, right, bottom = font.getbbox(word)
        x = round((WIDTH*SCALE-left-right)/2)
        y = round((settings.still-y0+(j-.5)*settings.height)*SCALE - (top+bottom)/2)
        draw.text((x,y), word, font=font, fill="white", stroke_width=round(2.55*SCALE), stroke_fill=(4,4,4))
        if prefix:
            color = colors.setdefault(prefix, COLORS[len(colors) % len(COLORS)])
            draw.text((x,y), prefix, font=font, fill=color)
    writing = writing.resize(layer.size, Image.Resampling.LANCZOS)
    shade = Image.new("RGBA", layer.size)
    shade.putalpha(writing.getchannel("A").filter(ImageFilter.GaussianBlur(1.5)).point(lambda a: .75*a))
    layer.alpha_composite(shade, (0, 1))
    layer.alpha_composite(writing)
    return layer
