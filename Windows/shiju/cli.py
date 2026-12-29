"""Command line for Windows. Keep stdout usable by batch jobs."""

import argparse
import json
from pathlib import Path
import re
import sys
import time

from . import MODES, Problem, clock, seconds


def _range(value):
    match = re.fullmatch(r"([1-9]\d*)(?:[-–]([1-9]\d*))?", value)
    if not match or int(match[2] or match[1]) < int(match[1]):
        raise argparse.ArgumentTypeError("请填写连续的字幕编号，例如 12-17。")
    return int(match[1]), int(match[2] or match[1])


def _time(value):
    try:
        return seconds(value)
    except Problem as exc:
        raise argparse.ArgumentTypeError(str(exc)) from exc


def parser():
    p = argparse.ArgumentParser(prog="quote-gif.cmd", description="拾句 · 从本地视频提取金句，生成循环 GIF。")
    action = p.add_mutually_exclusive_group()
    action.add_argument("--self-test", action="store_true", help="使用内置测试片检查本机环境")
    action.add_argument("--gui", action="store_true", help="打开桌面界面")
    p.add_argument("videos", nargs="*", type=Path, help="一个或多个本地视频")
    p.add_argument("--output", type=Path, help="成品的父目录")
    p.add_argument("--subtitle", type=Path, help="指定一份 SRT 或 VTT 字幕")
    p.add_argument("--mode", choices=MODES, default="auto", help="自动、只读画面或只听原声")
    p.add_argument("--strict", action="store_true", help="取景限于原话时间内")
    p.add_argument("--refresh", action="store_true", help="重新分析并另建项目")
    group = p.add_mutually_exclusive_group()
    group.add_argument("--list", action="store_true", help="只列出候选金句")
    group.add_argument("--count", type=int, choices=range(1,13), help="从首选起依次导出的数量")
    group.add_argument("--pick", type=int, choices=range(1,13), help="导出指定编号的候选")
    group.add_argument("--cues", type=_range, metavar="A-B", help="指定逐句字幕中的连续编号")
    p.add_argument("--text", help="手动修改金句文字")
    p.add_argument("--start", type=_time, help="固定取景起点，接受秒数或分:秒")
    p.add_argument("--speaker", help="修改署名，传空字符串可隐藏主持人署名")
    p.add_argument("--font", choices=["alibaba"], default="alibaba", help="内置阿里巴巴普惠 Medium")
    p.add_argument("--json", action="store_true", help="将结果写到标准输出，进度发往标准错误")
    return p


class Progress:
    def __init__(self):
        self.last = 0

    def __call__(self, percent, message):
        now = time.monotonic()
        if now - self.last >= 2 or percent >= 1:
            print(f"{min(100,int(percent*100)):3}%  {message}", file=sys.stderr, flush=True)
            self.last = now


def _process(video, args):
    from . import engine
    project = engine.prepare(video, args.output, args.mode, args.subtitle, args.strict,
                             args.refresh, report=Progress())
    result = dict(project.summary(), files=[])
    if not args.json:
        for note in project.notes:
            print(note, file=sys.stderr)
        for c in project.candidates:
            print(f"{c.id:02}   {clock(c.start)}–{clock(c.end)}   {c.reason}   字幕 {c.first+1}–{c.last+1}\n{c.text}")
    if args.list:
        return result
    if args.cues:
        choices = [project.selection(*args.cues)]
    elif args.pick:
        if args.pick > len(project.candidates):
            raise Problem(f"本片有 {len(project.candidates)} 条候选，没有第 {args.pick} 条。")
        choices = [project.candidates[args.pick-1]]
    else:
        choices = project.candidates[:args.count or 1]
    for c in choices:
        path, meta = engine.export(project, c, args.text, args.speaker, args.start, report=Progress())
        result["files"].append(dict(file=str(path), **meta))
        if not args.json:
            print(f"已保存  {path}")
    return result


def run(argv):
    p = parser()
    args = p.parse_args(argv)
    if args.self_test:
        from .diagnostics import check
        return check()
    if args.gui or not argv:
        if len(args.videos) > 1:
            p.error("桌面界面每次打开一份视频。批量处理请去掉 --gui。")
        from .ui import open_app
        return open_app(args.videos[0] if args.videos else None)
    if not args.videos:
        p.error("请提供一份本地视频。")
    if args.subtitle and len(args.videos) != 1:
        p.error("--subtitle 只接受一份视频，批量处理请用同名字幕。")
    if (args.count or 1) > 1 and (args.text is not None or args.start is not None):
        p.error("手动文字或取景起点仅适用于一次导出一条。")
    if args.list and any(x is not None for x in (args.text, args.start, args.speaker)):
        p.error("只列出候选时不需要指定文字、取景或署名。")
    results, failed = [], False
    for video in args.videos:
        try:
            results.append(_process(video, args))
        except Exception as exc:
            print(f"未能处理「{video.name}」。{exc}", file=sys.stderr)
            failed = True
            results.append(dict(video=str(video), error=str(exc)))
    if args.json:
        print(json.dumps(results, ensure_ascii=False, indent=2, allow_nan=False))
    return 1 if failed else 0
