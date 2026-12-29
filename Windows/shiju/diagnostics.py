"""Offline smoke test for an extracted Windows build. No user video required."""

from pathlib import Path
import sys
import tempfile

from . import FRAMES, HOST, Problem, WIDTH, HEIGHT


def sample(video, width=640, height=360, still=False, audio=True, count=48):
    """Write a small moving test pattern with an optional silent PCM track."""
    import av
    import numpy as np
    from PIL import Image, ImageDraw
    from .lettering import _font
    with av.open(str(video), "w") as out:
        v = out.add_stream("mpeg4", rate=16)
        v.width, v.height = width, height
        v.pix_fmt = "yuv420p"
        if audio:
            a = out.add_stream("pcm_s16le", rate=16000)
            a.layout = "mono"
        base = Image.new("RGB", (width,height), (36,65,100))
        draw = ImageDraw.Draw(base)
        draw.text((width//2, int(height*.87)), "每一次选择都有意义", font=_font(11),
                  anchor="mm", fill="white", stroke_width=2, stroke_fill="black")
        for i in range(count):
            visual = base.copy()
            x = width//4 if still else int(width * (.18+.63*i/count))
            y = height//3
            ImageDraw.Draw(visual).ellipse((x-28, y-28, x+28, y+28), fill=(242,183,91))
            f = av.VideoFrame.from_image(visual)
            f.pts = i
            for packet in v.encode(f):
                out.mux(packet)
            if audio:
                data = av.AudioFrame.from_ndarray(np.zeros((1, 1000), dtype=np.int16), format="s16", layout="mono")
                data.sample_rate, data.pts = 16000, i*1000
                for packet in a.encode(data):
                    out.mux(packet)
        for stream in ([v,a] if audio else [v]):
            for packet in stream.encode():
                out.mux(packet)


def require(ok, message):
    if not ok:
        raise Problem(message)


def check():
    print("拾句正在检查本地环境。此过程不需要提供视频。", flush=True)
    import av
    import numpy
    import onnxruntime
    from PIL import Image, ImageChops, __version__ as pillow_version
    from PySide6.QtWidgets import QApplication
    from PySide6.QtGui import QMovie
    from . import engine, listen, lettering, media, vision
    app = QApplication.instance() or QApplication([])
    lettering.check_font()
    print(f"✓ 桌面与字体    {app.platformName()} / 阿里巴巴普惠 Medium", flush=True)
    print(f"✓ 已载入组件    Python {sys.version.split()[0]}   PyAV {av.__version__}   "
          f"NumPy {numpy.__version__}   Pillow {pillow_version}   ONNX {onnxruntime.__version__}", flush=True)
    with tempfile.TemporaryDirectory(prefix="拾句 自检 ") as work:
        video = Path(work)/"中文 路径.avi"
        sample(video)
        movie = media.inspect(video)
        require(movie.audio and abs(movie.duration-3) < .1, "测试视频读写异常。")
        first = next(media.frames(video, movie, [0]))
        reader = vision.Captions()
        caption = reader(first)[0]
        require("选择" in caption, f"画面文字检测异常，识别结果为「{caption}」。")
        print(f"✓ 视频读写与画面识别    {caption}", flush=True)
        require(not listen.words(video, movie.duration), "静音视频产生了意外的听写结果。")
        print("✓ 已载入 SenseVoiceSmall，静音片段检查通过", flush=True)
        video.with_suffix(".srt").write_text(
            "1\n00:00:00,000 --> 00:00:03,000\n主持人：每一次选择都有意义。\n", "utf-8")
        project = engine.prepare(video)
        path, meta = engine.export(project, project.candidates[0])
        rows = meta["rendered"]["rows"]
        require(rows[0].startswith(HOST+"："), "主持人署名检查失败。")
        with Image.open(path) as result:
            a = result.convert("RGB")
            result.seek(FRAMES//2)
            b = result.convert("RGB")
            require(a.size == (WIDTH,HEIGHT) and ImageChops.difference(a,b).getbbox(), "动图缺少画面变化。")
        player = QMovie(str(path))
        require(player.isValid() and player.jumpToFrame(1), "桌面 GIF 播放组件未能读取成品。")
        player.stop()
        player.setFileName("")
        del player
        print(f"✓ 自动导出与播放    {WIDTH}×{HEIGHT} / {FRAMES} 帧 / 60 毫秒 / {HOST}", flush=True)
    print("全部检查通过。请双击「启动拾句.cmd」选择自己的视频。")
    return 0
