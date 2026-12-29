"""Offline regression tests using a generated local test card, never a private video."""

import hashlib
from io import StringIO
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import zipfile

from PIL import Image, ImageChops

import runtime
from shiju import (Cancelled, Cue, DELAY, FONT_PS, FRAMES, HEIGHT, HOST, LOOP, Movie, Problem,
                   Sample, Shot, WIDTH, clock, seconds)
from shiju import captions, cli, diagnostics, engine, lettering, listen, media, ranking, render, vision


class Transcript(unittest.TestCase):
    def test_time_formats(self):
        self.assertEqual(seconds("01:03:25,125"),3805.125)
        self.assertEqual(seconds("1:22.5"),82.5)
        self.assertEqual(clock(3827.5),"1:03:47")
        for value in ("-1","48:60", "NaN", "Inf", "a", "3::2", "01:002:03:04"):
            with self.subTest(value=value), self.assertRaises(Problem):
                seconds(value)

    def test_srt_encoding_and_guest(self):
        text = "1\r\n00:00:00,000 --> 00:00:02,500\r\n【主持人（老任）】我问老任一个问题。\r\n小周：请讲。\n"
        for encoding in ("utf-8-sig","utf-16","gb18030"):
            result = captions.parse(text.encode(encoding),2)
            self.assertEqual([c.speaker for c in result],[HOST,"小周"])
            self.assertEqual(result[0].end,2)
            self.assertEqual(result[0].text,"我问老任一个问题。")
            self.assertEqual(captions.default_speaker(result),"")
            self.assertEqual(captions.parse(captions.srt(result),2),result)

    def test_vtt(self):
        result = captions.parse("WEBVTT\n\n00:00.25 --> 00:04.50 align:center\n<v Host>你怎么看？</v>\n",5)
        self.assertEqual(result[0],Cue(.25,4.5,"你怎么看？",HOST))
        self.assertEqual(captions.separate("问题是：你想要什么？"),("","问题是：你想要什么？"))
        for name in ("主播","@我就是老任","老任","Host","主持","主持人老任"):
            self.assertEqual(captions.label(name),HOST)
        self.assertEqual(captions.label("任先生"),"任先生")

    def test_empty_or_expired_subtitles(self):
        for value in ("","abc","00:07.00 --> 00:09.00\n无效", "00:01.00 --> 00:00.50\n顺序"):
            with self.assertRaises(Problem):
                captions.parse(value,5)

    def test_punctuation_and_list_prefixes(self):
        section = [Cue(0,1,"第一辆车",source="画面"),Cue(1,2,"为什么要换"),Cue(2,3,"因为动力不够")]
        self.assertIn("第一辆车",ranking.join(section))
        self.assertIn("为什么要换？",ranking.join(section))
        self.assertEqual(ranking.join([Cue(0,1,"第三电动车",source="画面")]),"电动车")
        self.assertEqual(ranking.join([Cue(0,1,"第三电动车")]),"第三电动车")

    def test_fusion_preserves_negation(self):
        samples = [Sample(t,3,120,2,None,0,.84,text,.99)
                   for t,text in [(0,"这并是因为很贵"),(.4,"这并不是因为很贵"),(.8,"这并是因为很贵")]]
        spoken = [Cue(i*.1,i*.1+.1,ch) for i,ch in enumerate("这并不是因为很贵")]
        spoken[-1].text += "。"
        result = vision.fuse(samples,.4,2,spoken)
        self.assertEqual(len(result),1)
        self.assertEqual(result[0].text,"这并不是因为很贵")
        self.assertEqual(result[0].boundary,"。")

    def test_speech_gap_without_duplicates(self):
        a = [Cue(0,1,"明天出发"), Cue(4,6,"后天回来")]
        b = [Cue(0,1,"明天出发"),Cue(1.5,3,"中间还有一站"),Cue(4,6,"后天回来")]
        self.assertEqual(engine._combine(a,b,7),[a[0],b[1],a[1]])
        self.assertEqual([c.text for c in listen.phrases([Cue(0,.2,"你好，"),Cue(.2,.9,"朋友。")])],["你好，","朋友。"])

    def test_rank_nonoverlapping_and_offline(self):
        a = [Cue(0,2,"欢迎大家关注我"), Cue(4,7,"旅行当然可以很远"), Cue(7,10,"但没有必要把时间全花在路上"),
             Cue(14,17,"真正的进步不是忙得更久"),Cue(17,20,"而是懂得如何选择。")]
        items = ranking.ranked(a,[],Movie(22,1280,720,True,0,25))
        self.assertEqual(len(items),2)
        self.assertTrue(all("关注我" not in c.text for c in items))
        self.assertTrue(items[0].end <= items[1].start or items[1].end <= items[0].start)
        self.assertTrue(all(c.text == ranking.join(a[c.first:c.last+1]) for c in items))

    def test_layout_and_names(self):
        text = "主持人：第一行\n小李：第二行\n老任：第三行\n小周：第四行"
        cfg = lettering.layout(text)
        self.assertEqual([r[0] for r in cfg.rows],[HOST+"：","小李：",HOST+"：","小周："])
        self.assertEqual(cfg.still,518)
        self.assertEqual(lettering.layout("第一行\n第二行").still,612)
        self.assertEqual(lettering.layout("第一行\n第二行\n第三行").still,556)
        self.assertEqual(lettering.layout(text,"").rows[0][0],"")
        self.assertEqual(lettering.layout("今天").rows[0][0],HOST+"：")
        self.assertEqual(lettering.layout("我在台词里说老任","").rows[0][1],"我在台词里说老任")
        self.assertEqual(lettering._font(36).getname(),("Alibaba PuHuiTi 3.0", "65 Medium"))

    def test_layout_no_dangling_punctuation_or_split_identifiers(self):
        cfg = lettering.layout("我们在讨论家用车的时候，为什么一次会看中ET5T和A6两种车型？因为各有优势。")
        self.assertTrue(any("ET5T" in row[1] for row in cfg.rows))
        self.assertTrue(all(not row[1].startswith(("，","。","？")) for row in cfg.rows))
        for bad in ("","。！！","一\n二\n三\n四\n五","车"*221):
            with self.assertRaises(Problem):
                lettering.layout(bad)

    def test_strict_short_shot_and_framing(self):
        movie = Movie(4,1920,1080,True,0,60)
        shot = media.select_shot([],movie,1.22,1.62,True)
        self.assertGreaterEqual(shot.start,1.22-.0001)
        self.assertLessEqual(shot.start+shot.duration,1.621)
        settings = lettering.layout("第一行\n第二行\n第三行")
        for w,h in [(360,640),(1920,1080),(800,800)]:
            scale,x,y = render.framing((w,h),settings,(.4,.35,.15,.23),.81)
            self.assertLessEqual(y+settings.still,h*scale*.81)
            self.assertLessEqual(x,w*scale/2)


class Integration(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory(prefix="拾句 测试 & ")
        self.addCleanup(work.cleanup)
        self.folder = Path(work.name)
        self.video = self.folder/"测试 (剪辑) 中文.avi"
        diagnostics.sample(self.video, count=48)
        self.sub = self.video.with_suffix(".srt")
        self.sub.write_text("1\n00:00:00,000 --> 00:00:01,500\n主持人：值得记录的不是结果，\n\n"
                            "2\n00:00:01,500 --> 00:00:03,000\n老任：而是我们一起走过的路。\n", "utf-8")

    def test_cache_and_subtitle_invalidation(self):
        first = engine.prepare(self.video)
        self.assertFalse(first.cached)
        self.assertTrue(engine.prepare(self.video).cached)
        with self.sub.open("a",encoding="utf-8") as f:
            f.write("\n")
        newer = engine.prepare(self.video)
        self.assertNotEqual(newer.folder,first.folder)
        again = engine.prepare(self.video,refresh=True)
        self.assertNotEqual(again.folder,newer.folder)
        self.assertEqual(again.folder,engine.prepare(self.video).folder)
        self.assertNotEqual(again.folder,engine.prepare(self.video,strict=True).folder)
        self.assertTrue((first.folder/"资料"/"识别.json").is_file())
        with self.assertRaises(Problem):
            first.selection(1,4)
        with self.assertRaises(Problem):
            first.shot(first.candidates[0],3.)

    def test_bad_subtitle_auto_fallback_and_forced_failure(self):
        self.sub.write_text("无时间码","utf-8")
        with self.assertRaises(Problem):
            engine.prepare(self.video,subtitle=self.sub)
        project = engine.prepare(self.video)
        self.assertIn("选择",project.cues[0].text)
        self.assertTrue(project.notes)

    def test_silent_movie_ocr_and_voice(self):
        v = self.folder/"无音轨.avi"
        diagnostics.sample(v,audio=False)
        with self.assertRaises(Problem):
            engine.prepare(v,mode="speech")
        out = engine.prepare(v)
        self.assertEqual(out.cues[0].text,"每一次选择都有意义")
        self.assertIsNotNone(out.band)
        with self.assertRaises(Problem):
            engine.prepare(self.video,mode="speech")

    def test_export_loop_protect_original_and_reuse(self):
        original = self.video.read_bytes()
        project = engine.prepare(self.video)
        choice = project.selection(1,2)
        path, meta = engine.export(project,choice)
        self.assertEqual(meta["rendered"]["font"],FONT_PS)
        self.assertTrue(meta["rendered"]["rows"][0].startswith(HOST+"："))
        self.assertEqual(meta["speaker"],HOST)
        self.assertEqual(meta["checksum"], hashlib.sha256(path.read_bytes()).hexdigest())
        self.assertEqual(engine.export(project,choice)[0],path)
        with Image.open(path) as gif:
            self.assertEqual(gif.n_frames,FRAMES)
            self.assertEqual(gif.info["loop"],0)
            first = gif.convert("RGB")
            with Image.open(project.folder/"资料"/(path.stem+".png")) as poster:
                self.assertIsNone(ImageChops.difference(first,poster).getbbox())
            for i in range(FRAMES):
                gif.seek(i)
                self.assertEqual(gif.size,(WIDTH,HEIGHT))
                self.assertEqual(gif.info["duration"],DELAY)
            self.assertAlmostEqual(FRAMES*DELAY/1000,LOOP)
            last = gif.convert("RGB")
            changed = ImageChops.difference(first,last).getbbox()
            self.assertIsNotNone(changed)
            self.assertLessEqual(changed[3],lettering.layout(choice.text).still)
        path.write_bytes(b"existing file")
        new, _ = engine.export(project,choice)
        self.assertNotEqual(new,path)
        self.assertEqual(path.read_bytes(), b"existing file")
        self.assertEqual(self.video.read_bytes(),original)

    def test_identical_frames_and_portrait(self):
        portrait = self.folder/"竖屏.avi"
        diagnostics.sample(portrait,width=360,height=640,still=True,audio=False,count=4)
        project = engine.prepare(portrait,subtitle=self.sub)
        frame = Image.new("RGB",(360,640),(30,90,110))
        with patch("shiju.render.frames",side_effect=lambda v,m,t: iter([frame]*len(t))):
            path, _ = engine.export(project,project.candidates[0],start=0)
        with Image.open(path) as gif:
            self.assertEqual(gif.n_frames,47)
            a = gif.convert("RGB")
            gif.seek(46)
            self.assertIsNone(ImageChops.difference(a,gif.convert("RGB")).getbbox())

    def test_cancel_does_not_publish_fragments(self):
        project = engine.prepare(self.video)
        def cancel(p,_):
            if p > .2:
                raise Cancelled()
        with self.assertRaises(Cancelled):
            engine.export(project,project.candidates[0],report=cancel)
        self.assertFalse(list(project.folder.glob("*.gif")))
        self.assertFalse(list((project.folder/"资料").glob(".render-*")))

    def test_batch_survives_bad_path(self):
        result = StringIO()
        argv = [str(self.folder/"不存在.mp4"), str(self.video),"--list","--json"]
        with patch("sys.stdout",result), patch("sys.stderr",StringIO()):
            status = cli.run(argv)
        parsed = json.loads(result.getvalue())
        self.assertEqual(status,1)
        self.assertIn("error",parsed[0])
        self.assertEqual(len(parsed[1]["candidates"]),1)


class Runtime(unittest.TestCase):
    def test_pins(self):
        rows = [runtime.LOCK["python"]]+runtime.LOCK["packages"]
        self.assertEqual(len(rows),len({x["name"] for x in rows}))
        for item in rows:
            self.assertTrue(item["url"].startswith("https://"))
            self.assertRegex(item["sha256"],r"^[0-9a-f]{64}$")
            self.assertGreater(item["bytes"],0)
            self.assertEqual(item["name"],Path(item["name"]).name)
            self.assertNotIn("arm64",item["name"])
        self.assertIn(runtime.PY_DIR,(runtime.ROOT/"quote-gif.cmd").read_text("utf-8"))

    def test_offline_wrong_archive_rejected(self):
        with tempfile.TemporaryDirectory() as work:
            src = Path(work)/"test"
            src.write_bytes(b"data")
            item = {"name":"test","bytes":4,"sha256":hashlib.sha256(b"data").hexdigest()}
            self.assertEqual(runtime.download(item,Path(work),True),src)
            src.write_bytes(b"oops")
            with self.assertRaises(RuntimeError):
                runtime.download(item,Path(work),True)

    def test_bad_archive_path(self):
        with tempfile.TemporaryDirectory() as work:
            folder = Path(work)
            for edge in ("../escape","/escape",r"..\escape","c:/escape"):
                with zipfile.ZipFile(folder/"bad.zip","w") as z:
                    z.writestr(edge,b"no")
                with self.assertRaises(ValueError):
                    runtime.unpack(folder/"bad.zip",{"kind":"wheel"},folder/"out")
            self.assertFalse((folder/"escape").exists())


if __name__ == "__main__":
    unittest.main()
