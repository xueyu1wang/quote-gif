"""Score adjacent transcript cues. No generative rewriting or remote services."""

from difflib import SequenceMatcher
import re

from . import Choice, Problem, noop
from .media import select_shot
from .vision import norm

STOP = ("。", "？", "！", "?", "!", "；", ".", "…")
TURNS = ("但", "反而", "却", "而是", "而非", "不是", "只是", "不过", "其实", "可是", "所以",
         "甚至", "相反", "然而", "并不", "换句话说", "结果", "最终", "另一方面")
ORDINALS = ("第一", "第二", "第三", "第四", "第五", "首先", "其次", "最后")
DEPENDENT = ("但", "而是", "而且", "却", "然后", "以及", "也", "又", "都", "更", "才", "和", "或者",
             "让那些", "既", "就", "这个", "这一", "这就", "那就", "这里", "这些", "那种", "他们",
             "它", "因此", "再加", "还有", "仍然", "甚至", "因为", "同时", "并且", "相匹配", "那么",
             "还是", "是因为", "这样", "这其实", "肯定要", "能否", "比如", "至于", "越来越", "需要")
TRAILING = ("的", "是", "跟", "都", "有一个", "就", "到", "得", "了一个", "在", "对于", "能够", "还有",
            "可以", "之后", "如果", "可能", "而是", "时候", "来说", "而言", "当中", "来讲", "因此", "所以",
            "因为", "其实", "不仅", "但是", "为什么", "虽然", "之所以", "里面", "想要", "需要", "没有必要",
            "发现", "主要", "为了", "其中", "之前", "看起来", "带来", "是因为", "更大的", "让", "那些",
            "这件事", "我们认为", "我们觉得", "以下两类", "接下来", "一种", "当然可以", "很多人", "从",
            "以及", "还是", "也就是", "去", "一个", "部分", "非常", "比如", "那就是", "的原因", "的问题")
SKIP = re.compile("关注我|点赞|转发|一键三连|订阅|本期|欢迎|大家好|下期|评论区|扫码|点击链接|好久不见|"
                  "我们就来|打个广告|本视频|谢谢大家|[©�←→□■]")
NEGATIVE = re.compile("不是|没有必要|不需要|并不|用不着|绝不|不代表|无需|却没有|反而|从来不|不会|不等于|"
                      "未必|根本|不可能|不值|不一定|不用|没必要|不意味着")


def question(text):
    return text.endswith(("吗", "吗？", "么呢", "呢？", "?", "？")) or (
        re.search("什么|为什么|怎么|如何|多大|有没有|到底|谁|会不会|能不能|是不是|凭什么|究竟|要不要|多少", text)
        and not re.search("无论|不知道|不管|发现|要看|没有多少|我们关心|不在乎|都要|这就是|好像", text))


def _punct(left, right, gap):
    if left.endswith(STOP + ("，", ",", "、", "：", "—", "”")):
        return ""
    if left[-1].isascii() and right[0].isascii() and left[-1].isalpha() and right[0].isalpha():
        return " "
    if question(left) and (left.endswith(("吗", "呢")) or right.startswith(
            ("我", "就", "这", "那", "答案", "因为", "是", "其实", "当然", "并", "可能"))):
        return "？"
    if right.startswith(TURNS + ("无论", "即便", "既然", "要是", "如果", "这种", "我们认为", "这可能",
                                "这才", "我觉得", "这就是", "咱们", "最后", "实际上", "总之", "而传统")):
        return "，"
    if left.endswith(("没有变", "不会变", "不一样", "了", "没变", "终结", "不够用", "有意思",
                      "不在意", "买单", "档次")) and not right.startswith(("吗", "吧", "呢", "嘛")):
        return "。"
    if left.endswith(("时候", "而言", "来说", "的话", "之后", "之前", "市场里", "路线上", "一起",
                      "时代", "情况下", "问题", "才发现", "开始时", "认为")):
        return "，"
    if left.endswith(("的", "想", "得", "让", "要", "该", "是", "过", "一个", "些", "这", "到", "必要",
                      "有", "跟", "从", "把", "覆盖", "所谓", "那个")):
        return ""
    if right.startswith(("就能", "就会", "就要", "都会", "才会", "才能")) and len(left) >= 6:
        return "，"
    if gap >= .58:
        return "。"
    if (gap > .20 and not right.startswith(("都", "和", "也", "是", "才")) or
            len(left) >= 2 and left[-2:] == right[:2] or
            len(left) >= 7 and right.startswith(("就能", "就会", "都会", "也", "我们", "用户", "大家"))):
        return "，"
    return ""


def join(section):
    lines = []
    prev = None
    for c in section:
        phrase = c.text.strip()
        if not phrase:
            continue
        if not prev and c.source != "字幕":
            if phrase.startswith(ORDINALS) and len(phrase) >= 4 and not re.match(
                    r"^第.[台个款种位次名步年类代届件天点批部辆家张组期季项轮站手只排眼笔人]|^第.(印象|时间|原则|反应|阶段)", phrase):
                phrase = re.sub(r"^..[、： ，,]*(?:就是)?", "", phrase)
            if phrase.startswith("所以") and len(phrase) >= 6:
                phrase = phrase[2:].lstrip("，,")
        if not prev or c.speaker != prev.speaker:
            lines.append((c.speaker+"：" if c.speaker else "") + phrase)
        else:
            mark = _punct(prev.text, phrase, c.start-prev.end)
            if not prev.text.endswith(STOP) and prev.boundary:
                if not mark or (prev.boundary in STOP and mark != "？" and not phrase.startswith(TURNS)):
                    mark = prev.boundary
            lines[-1] += mark + phrase
        prev = c
    text = "\n".join(lines).strip("，,、 ")
    if text and not text.endswith(STOP) and (prev.boundary == "？" or question(re.split("[。？！]", text)[-1])) and not re.search(
            "不在意|不关注|我觉得|并不|有没有必要|为的是|还是不够|而是|都没|有一个|都为|去买单", text):
        text += "？"
    return text


def _evaluate(cues, i, j, taste):
    section = cues[i:j+1]
    text = join(section)
    key = norm(text)
    n = len(key)
    if not 10 <= n <= 96 or text.count("\n") > 3 or SKIP.search(text):
        return
    low = min(c.confidence for c in section)
    if low < .54:
        return
    conf = sum(c.confidence for c in section)/len(section)
    a, b = section[0].text, section[-1].text
    start, end = section[0].start, max(c.end for c in section)
    prev, after = cues[i-1] if i else None, cues[j+1] if j+1 < len(cues) else None
    score = 8 - abs(n-47)/7 + (conf-.90)*26 + (low-.8)*9
    if prev is None or start-prev.end >= .24 or prev.text.endswith(STOP) or prev.boundary in STOP:
        score += 4
    elif prev.text.endswith(("的", "想", "没有必要", "如果", "虽然", "但", "发现", "认为", "包括",
                              "想要", "可以", "需要", "就", "而", "让", "还有", "把", "所谓", "都是", "其实", "一个")):
        score -= 6
    elif prev.text.endswith(("了", "吧", "呢", "嘛", "啊")) and not a.startswith(DEPENDENT):
        score += 3
    if after is None or after.start-end >= .24 or b.endswith(STOP) or section[-1].boundary in STOP:
        score += 5
    elif after.text.startswith(("但", "而是", "也就是说", "或者", "都", "需要", "而且", "还有", "也能", "又能")):
        score -= 9
    elif after.text.startswith(ORDINALS+("所以", "我们", "比如", "无论", "这是", "如果", "至于", "今天", "这就是", "当然")):
        score += 3.5
    if a.startswith(DEPENDENT):
        score -= 13
    if a.startswith(("而", "这", "那", "就是", "现在", "只是", "已经", "在这", "有些", "都", "就", "在如今",
                     "你会", "只会", "可以", "让", "会", "还", "再", "能", "当时", "可是", "才", "是", "看起来",
                     "正在", "其实就是", "需要", "通过")):
        score -= 8
    if a.startswith(ORDINALS+("如果", "即便", "一般", "无论", "我们认为", "传统", "你以为", "我认为", "有人说",
                             "问题是", "许多", "很多", "大家以为", "对于", "所有", "没有", "与其", "所以")):
        score += 5
    if a.startswith("所以"):
        score -= 2
    if b.endswith(("买单", "档次", "终结", "价值", "意义", "了")):
        score += 3
    if after and after.start-end < .22 and section[-1].boundary not in STOP and not b.endswith(STOP):
        if after.text.startswith(("到底", "完全", "为什么", "怎么", "怎么样", "能不能", "有哪些", "究竟")):
            score -= 14
        elif section[-1].boundary == "，":
            score -= 4
    if len(section) <= 3 and 12 <= n <= 26 and section[-1].boundary in STOP and NEGATIVE.search(text):
        score += 6
    if b.endswith(("的时代", "时代", "路线上", "方面", "层面", "出发点", "情况下", "的基础上")) and after:
        score -= 10
    if re.search("[？?].{1,10}$", text) and not text.endswith(STOP):
        score -= 9
    if "。" in text and text.split("。", 1)[1].startswith(("我当", "我自己", "我在", "比如", "例如")):
        score -= 9
    if after and after.text.startswith(("就能", "就会", "和它", "才能", "才会")) and after.start-end <= .6:
        score -= 9
    complete = b.endswith("的") and re.search("不是|就是|才是|是用|来的|一样|自己|重要|正确", b)
    if b.endswith(TRAILING+("，", ",")) and not complete:
        score -= 14
    if any(c.text.startswith(ORDINALS) for c in section[1:]):
        score -= 16
    if n < 17 and not complete:
        score -= 4
    if sum(ch.isdigit() for ch in key) > 6 or len(re.findall("[a-z]", key)) > 11:
        score -= 6
    score -= max(0, n-76)*.45 + max(0, len(section)-7)*1.4
    signals = []
    if len({x.speaker for x in section if x.speaker}) > 1:
        signals.append((9, "对话"))
    turn = re.search("[，,。]([但却]|可是|然而|而是|反而|相反|不过|只是|而非|并不)", text)
    contrast = NEGATIVE.search(text)
    if turn:
        signals.append((8, "观点转折"))
        if contrast:
            signals.append((6, "反差"))
    if re.search("不是|并不|不在于", text) and re.search("而是|而在于|相反", text):
        signals.append((10, "对比"))
    if contrast and re.search("从来|一直|曾经|以为|表面|往往|看似|明明", text):
        signals.append((9, "反常识"))
    if re.search("没有必要|不等于|没必要|不代表|不一定|不是所有|未必|不能说明|不需要|不要为了", text):
        signals.append((6, "鲜明观点"))
    if re.search("但没有必要|却不需要|但不代表|但不等于|但没必要|并不意味着|但不意味着", text) and re.search(
            "可以|当然|的确|确实|虽然|能够|足够|本来|可能|完全", text):
        signals.append((9, "取舍"))
    if re.search("走向|改变了|正在|终结|归根结底|真正的|本质|代价|关键|意味着|决定了|永远|往往|绝不是|将会|代表了|"
                 "最重要|注定|打破|一旦|根本|最大的|核心|唯一|时代|只有|取决于|仍然|才是", text):
        signals.append((5, "判断"))
    if re.search("只要|既然|因为|之所以|如果|一旦|多一|少一", text) and re.search("就能|就会|所以|才能|才会|就要", text):
        signals.append((7, "因果"))
    if (re.search("[？?].{5}", text) and not text.endswith(("?", "？")) and
            (not after or b.endswith(STOP) or section[-1].boundary in STOP or
             after.start-end >= .24 or b.endswith(("了", "的", "吗", "吧", "呢")))):
        signals.append((9, "自问自答"))
        if re.search(r"(.{4,}).*?\1", key):
            signals.append((6, "前后呼应"))
    elif re.search("[？?]", text):
        signals.append((2, "设问"))
    if re.search("如果|只要|既然|无论|不仅|不但|虽然|即便|之所以|即使", text):
        if not re.search("都|就|也|所以|因为|还|但|却|才|那么|仍|依然|只会", text):
            score -= 12
        elif 54 <= n <= 84 and "。" in text and re.search("无论|不管|一旦|即便|既然|虽然", text):
            signals.append((9.3, "完整论述"))
    if any(len(x.text) >= 3 and len(y.text) >= 3 and x.text[-2:] == y.text[:2]
           for x, y in zip(section, section[1:])):
        signals.append((10, "前后呼应"))
    score += sum(points for points, _ in signals)
    reason = " · ".join(label for _, label in sorted(signals, reverse=True)[:2]) or "完整陈述"
    score += min(6, sum(taste.get(t, 0) for t in reason.split(" · ")) * 1.5)
    return Choice(0, start, end, text, reason, i, j, score)


def chosen(cues, first, last, samples, movie, strict=False):
    if not 0 <= first <= last < len(cues):
        raise Problem(f"字幕编号请填写 1 到 {len(cues)} 之间的连续范围。")
    section = cues[first:last+1]
    choice = Choice(0, section[0].start, max(c.end for c in section), join(section), "自选原话", first, last)
    choice.shot = select_shot(samples, movie, choice.start, choice.end, strict)
    return choice


def ranked(cues, samples, movie, strict=False, taste=None, report=noop):
    from .lettering import layout
    drafts = []
    for i, first in enumerate(cues):
        if i % 80 == 0:
            report(i/(2*len(cues)), "寻找完整观点和对话")
        size = 0
        for j in range(i, min(i+13, len(cues))):
            c = cues[j]
            size += len(c.text)
            if size > 110 or c.end-first.start > 25 or (j > i and c.start-cues[j-1].end > 1.25):
                break
            if size >= 10:
                choice = _evaluate(cues, i, j, taste or {})
                if choice:
                    drafts.append(choice)
    if not drafts and cues:
        for i in sorted(range(len(cues)), key=lambda i: -len(cues[i].text))[:12]:
            item = chosen(cues, i, i, samples, movie, strict)
            item.reason = "短片原句"
            drafts.append(item)
    drafts.sort(key=lambda choice: -choice.score)
    pool = []
    for index, item in enumerate(drafts[:240]):
        if index % 16 == 0:
            report(.5+.5*index/min(240, len(drafts)), "对比金句附近的人物镜头")
        if any(d.first == item.first and abs(d.last-item.last) <= 1 for d in pool):
            continue
        shot = select_shot(samples, movie, item.start, item.end, strict)
        item.shot = shot
        overlap = max(0., min(item.end, shot.start+shot.duration)-max(item.start, shot.start))
        item.score = round(item.score+(3.6 if shot.face else 0)+4.3*overlap/max(.01, shot.duration), 3)
        pool.append(item)
    pool.sort(key=lambda d: -d.score)
    final = []
    for item in pool:
        if len(final) == 12 or (len(final) >= 6 and item.score < final[0].score*.64):
            break
        if any(min(d.end, item.end)-max(d.start, item.start) >= .16 or abs(d.start-item.start) < 5
               or SequenceMatcher(None, norm(item.text), norm(d.text)).ratio() > .65 for d in final):
            continue
        try:
            layout(item.text)
        except Problem:
            continue
        item.id = len(final) + 1
        final.append(item)
    return final
