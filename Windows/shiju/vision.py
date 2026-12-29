"""CPU-only recognition. Locate the subtitle before decoding its characters."""

from collections import Counter
from difflib import SequenceMatcher
import re
import numpy as np
from PIL import Image

from . import ASSETS, Cue


def session(name):
    import onnxruntime as ort
    options = ort.SessionOptions()
    options.intra_op_num_threads = 2
    options.inter_op_num_threads = 1
    options.log_severity_level = 3
    options.add_session_config_entry("session.intra_op.allow_spinning", "0")
    return ort.InferenceSession(str(ASSETS / "models" / name), options, providers=["CPUExecutionProvider"])


def norm(s):
    return "".join(ch for ch in s if ch.isalnum()).lower()


class Faces:
    def __init__(self):
        self.net = session("face.onnx")

    def __call__(self, image):
        a = np.asarray(image.resize((320, 240), Image.Resampling.BILINEAR), dtype=np.float32)
        scores, boxes = self.net.run(None, {"input": ((a.transpose(2, 0, 1) - 127) / 128)[None]})
        ids = np.where(scores[0, :, 1] > 0.70)[0]
        accepted = []
        for i in ids[np.argsort(-scores[0, ids, 1])]:
            x0, y0, x1, y1 = np.clip(boxes[0, i], 0, 1)
            x, y, w, h = map(float, ((x0+x1)/2, (y0+y1)/2, x1-x0, y1-y0))
            if h < 0.07 or w < 0.026 or any(abs(x-f[0]) < 0.55*(w+f[2]) and
                                           abs(y-f[1]) < 0.55*(h+f[3]) for f in accepted):
                continue
            accepted.append(tuple(round(v, 4) for v in (x, y, w, h)))
        return (max(accepted, key=lambda f: f[2]*f[3]) if accepted else None, len(accepted))


def spans(mask, gap):
    """Cluster non-empty rows / columns across small character gaps."""
    indices = np.flatnonzero(mask)
    if not len(indices):
        return []
    return [(int(g[0]), int(g[-1])+1) for g in np.split(indices, np.flatnonzero(np.diff(indices) > gap)+1)]


def locate(image, expected=None):
    w, h = image.size
    start = int(h * (0.54 if not expected else max(0.42, expected-0.09)))
    end = int(h * (0.996 if not expected else min(1, expected+0.09)))
    gray = np.asarray(image.crop((0, start, w, end)).convert("L"))
    d = max(2, round(min(h, w)*0.005))
    near = np.minimum.reduce([np.roll(gray, n, axis=i) for i in (0, 1) for n in (-d, d)])
    strokes = (gray > 183) & (near < 145)
    central = strokes[:, w//5:4*w//5]
    profile = central.sum(axis=1)
    minimum = max(7, w*0.009)
    best = None
    for y0, y1 in spans(profile >= minimum, max(2, d)):
        th = y1-y0
        if th < max(6, h*0.014) or th > min(h*0.125, w*0.20):
            continue
        cy = (start+(y0+y1)/2)/h
        counts = strokes[y0:y1].sum(axis=0)
        # A full-width Chinese punctuation glyph often leaves a large gap
        # on its right. Keep the whole line together across that gap.
        for x0, x1 in spans(counts >= max(1, int(th*0.045)), max(5, int(1.30*th))):
            tw = x1-x0
            offset = abs((x1+x0)/2-w*0.5)/w
            if tw < 1.35*th or offset > 0.122:
                continue
            coverage = counts[x0:x1].sum() / (tw*th)
            if coverage < 0.052 or coverage > 0.57:
                continue
            score = (2.0 - offset*24 - abs(cy-(expected or 0.887))*4.0 -
                     abs(th/min(h,w)-0.053)*4.2 + min(0.5, tw/w))
            if best is None or score > best[0]:
                pad = max(3, int(th*0.19))
                box = (max(0, x0-pad), max(0, start+y0-pad),
                       min(w, x1+pad), min(h, start+y1+pad))
                best = (score, box, cy)
    return best[1:] if best and best[0] >= 0.35 else None


class Captions:
    def __init__(self):
        self.net = session("ch_PP-OCRv4_rec_infer.onnx")
        self.keys = [""] + self.net.get_modelmeta().custom_metadata_map["character"].split("\n") + [" "]
        self.hits = Counter()

    def read(self, crop):
        width = max(32, min(1248, 8*round(6*crop.width/crop.height)))
        rgb = np.asarray(crop.resize((width, 48), Image.Resampling.BILINEAR), dtype=np.float32)
        # Dark glyphs on a near-white surface are easier to decode when
        # text is superimposed on changing pictures or a white tabletop.
        mask = 255 - np.clip((rgb.min(axis=2)-162)*3.5, 0, 255)
        high = np.repeat(mask[:, :, None], 3, axis=2)
        inputs = np.stack([high, rgb[:, :, ::-1]]).transpose(0, 3, 1, 2)/127.5-1.0
        values = self.net.run(None, {"x": inputs})[0]
        results = {}
        for y in values:
            ids = y.argmax(1)
            keep = (ids != 0) & np.r_[True, ids[1:] != ids[:-1]]
            if not keep.any():
                continue
            text = "".join(self.keys[i] for i in ids[keep]).strip(" 　-—＿·、©|#*◇◆■□[]~:：,，…")
            text = re.sub(r"(?<=[\u3400-\u9fff])\s+|\s+(?=[\u3400-\u9fff])", "", text)
            if not norm(text) or len(text) > 56:
                continue
            confidence = float(y[keep].max(1).mean())
            results[text] = max(confidence, results.get(text, 0))
        if not results:
            return "", 0
        def score(text):
            score = results[text]
            for alt in results:
                if len(text) == len(alt)+1 and any(text.replace(k, "", 1) == alt for k in "不没无别未非的"):
                    score += 0.095
            return score
        winner = max(results, key=score)
        return (winner, round(results[winner], 4)) if results[winner] >= 0.59 else ("", 0)

    def __call__(self, image):
        mode = self.hits.most_common(1)
        expected = mode[0][0]/40 if mode and mode[0][1] >= 7 else None
        pos = locate(image, expected)
        if not pos:
            return "", 0, 1.0
        box, cy = pos
        text, confidence = self.read(image.crop(box))
        if not text:
            return "", 0, 1.0
        self.hits[round(cy*40)] += 1
        return text, confidence, round(box[1]/image.height, 4)


def fuse(samples, step, duration, voice=()):
    groups = []
    for s in samples:
        if not s.caption:
            continue
        if groups and s.time - groups[-1][-1].time <= step*2.05:
            prev = groups[-1][-1].caption
            if prev == s.caption or SequenceMatcher(None, norm(prev), norm(s.caption)).ratio() >= 0.78:
                groups[-1].append(s)
                continue
        groups.append([s])
    result, wi = [], 0
    for group in groups:
        a, b = max(0, group[0].time-step/2), min(duration, group[-1].time+step/2)
        while wi < len(voice) and voice[wi].end < a-0.5:
            wi += 1
        local = []
        for word in voice[wi:wi+60]:
            if word.start > b+0.45:
                break
            local.append(word)
        spoken = norm("".join(t.text for t in local))
        best = {}
        counts = Counter(s.caption for s in group)
        for s in group:
            k = norm(s.caption)
            if spoken and k:
                sim = (1 if k in spoken else
                       SequenceMatcher(None, k, spoken).ratio())
            else:
                sim = 0
            score = s.confidence + (counts[s.caption]/len(group))*0.23 + 0.64*sim
            if any(s.caption.replace(c, "", 1) in counts and c in s.caption for c in "不无没未非别"):
                score += 0.15
            if s.caption not in best or best[s.caption][0] < score:
                best[s.caption] = (score, s.confidence, sim)
        text = max(best, key=lambda t: best[t][0])
        _, conf, sim = best[text]
        if len(group) == 1 and ((conf < 0.9 and sim < 0.5) or len(norm(text)) == 1):
            continue
        if b-a > 16 and sim < 0.4:
            continue
        if len(group) < 2 and voice and sim < 0.25 and conf < 0.96:
            continue
        if len(text) < 2 and conf < 0.82:
            continue
        if result and norm(text) == norm(result[-1].text) and a-result[-1].end <= 0.65:
            result[-1].end = round(b, 3)
            continue
        if sim >= 0.75:
            conf = min(1, conf + 0.04)
        # Keep characters from the picture. Use an aligned voice ending
        # only as a hint about where to end a sentence.
        boundary = ""
        for idx, token in enumerate(local):
            if abs(token.end-b) > .65 or token.text[-1:] not in "。？！？，":
                continue
            tail = norm("".join(t.text for t in local[max(0,idx-7):idx+1]))
            if len(tail) >= 3 and norm(text).endswith(tail[-3:]):
                boundary = token.text[-1]
        result.append(Cue(round(a, 3), round(b, 3), text, source="画面＋语音" if sim >= 0.5 else "画面",
                          confidence=round(conf, 4), boundary=boundary))
    return result
