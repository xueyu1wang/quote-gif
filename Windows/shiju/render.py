"""Compose the 1080×680 quote card and encode a fixed 47-frame forward loop."""

import math

import numpy as np
from PIL import GifImagePlugin, Image, ImageChops, ImageFilter, ImageOps

from . import DELAY, FRAMES, HEIGHT, WIDTH, Problem, noop
from .lettering import COLORS, overlay
from .media import frames


def framing(size, settings, face, band):
    w, h = size
    top = settings.still
    safe = max(.48, min(1., band-.012)) if band else 1.
    if w/h < 1.13:
        base = max(min(WIDTH/w, HEIGHT/(h*safe)), min(530/w, 870/(h*safe)))
    else:
        base = max(WIDTH/w, top/(h*safe))
    scale, center = base, .5
    if face and .065 < face[3] < .68:
        center, y, _, height = face
        scale = max(base, min(top*.365/(h*height), 1.82*base))
        hair = max(0., (y-1.04*height)*h*scale-46)
        dy = min(hair, max(0., y*h*scale-top*.397))
    else:
        dy = max(0., (h*scale*safe-top)*.3)
    left = (w*scale-WIDTH)/2 if w*scale < WIDTH else min(w*scale-WIDTH, max(0., center*w*scale-WIDTH/2))
    return scale, round(left), round(min(dy, max(0., h*scale*safe-top)))


class Composer:
    def __init__(self, first, settings, face, band):
        self.settings = settings
        self.mark = overlay(settings)
        self.scale, self.left, self.dy = framing(first.size, settings, face, band)
        self.width = min(WIDTH, round(first.width*self.scale))
        self.canvas = Image.new("RGB", (WIDTH, HEIGHT))
        if self.width < WIDTH:
            wings = ImageOps.fit(first, (270, 170)).filter(ImageFilter.GaussianBlur(16))
            wings = Image.blend(wings, Image.new("RGB", wings.size, (20,20,20)), .36)
            self.canvas.paste(wings.resize((WIDTH, HEIGHT)))
        if settings.still < HEIGHT:
            # Draw the first frame behind the fixed strips, lifted above the
            # source captions. This region never changes again.
            shift = min(self.dy, math.floor((band-.016 if band else 1)*first.height*self.scale-HEIGHT))
            self._paste(self.canvas, first, shift, settings.still, HEIGHT)

    def _paste(self, target, source, shift, y0, y1):
        scale = self.scale
        sx = max(0., self.left/scale)
        sy = max(0., (shift+y0)/scale)
        sx2 = min(source.width, sx+self.width/scale)
        sy2 = min(source.height, (shift+y1)/scale)
        if sy2 <= sy:
            return
        rect = source.resize((self.width, y1-y0), Image.Resampling.BICUBIC, box=(sx, sy, sx2, sy2))
        target.paste(rect, (max(0, -self.left), y0))

    def __call__(self, frame):
        target = self.canvas.copy()
        self._paste(target, frame, self.dy, 0, self.settings.still)
        target.paste(self.mark, (0, HEIGHT-self.mark.height), self.mark)
        return target


def preview(video, movie, settings, shot, band):
    first = next(frames(video, movie, [shot.start]))
    return Composer(first, settings, shot.face, band)(first)


def _palette(pictures):
    # Build one palette from multiple points in the clip to avoid flicker.
    # Index 255 is reserved for "keep the last pixel".
    sheet = Image.new("RGB", (270, 170*len(pictures)))
    for i, image in enumerate(pictures):
        sheet.paste(image.resize((270, 170), Image.Resampling.BOX), (0, 170*i))
    fixed = [(0,0,0), (4,4,4), (255,255,255), *COLORS, (220,220,220), (145,145,145), (60,60,60)]
    n = 255 - len(fixed)
    palette = sheet.quantize(colors=n, method=Image.Quantize.MEDIANCUT, kmeans=24, dither=Image.Dither.NONE)
    values = palette.getpalette()[:3*n]
    values += [0]*(n*3-len(values))
    values += [v for rgb in fixed for v in rgb]
    palette.putpalette(values+values[-3:])
    return palette


def _unchanged(current, previous):
    red, green, blue = ImageChops.difference(current, previous).split()
    peak = ImageChops.lighter(red, ImageChops.lighter(green, blue))
    total = ImageChops.add(red, ImageChops.add(green, blue))
    return ImageChops.darker(peak.point([255]*11+[0]*245), total.point([255]*16+[0]*240))


def _noise():
    # High-pass dither fixed in screen space, so flat backgrounds don't
    # twinkle at the frame rate. Exclude it from the motion detector.
    a = np.random.default_rng(8128).integers(-128, 128, (64, 64), dtype=np.int32)
    field = 4*a - sum(np.roll(a, shift, axis=axis) for shift in (-1,1) for axis in (0,1))
    gray = (128 + np.trunc(field*6/512)).astype(np.uint8)
    return Image.fromarray(np.tile(gray, (11, 17))[:HEIGHT,:WIDTH]).convert("RGB")


def encode(path, poster, video, movie, settings, shot, band, report=noop):
    times = [shot.start + i*shot.duration/FRAMES for i in range(FRAMES)]
    samples = []
    for i, im in enumerate(frames(video, movie, times[::6])):
        if i == 0:
            draw = Composer(im, settings, shot.face, band)
        samples.append(draw(im))
        report(.10*(i+1)/8, "准备循环调色板")
    palette = _palette(samples)
    del samples
    top = (0, 0, WIDTH, settings.still)
    previous = None
    noise = _noise()
    moving_noise = noise.crop(top)
    with path.open("xb") as output:
        for i, raw in enumerate(frames(video, movie, times)):
            image = draw(raw)
            moving = image.crop(top)
            tile = image if i == 0 else moving
            dithered = ImageChops.add(tile, moving_noise if i else noise, offset=-128)
            indexed = dithered.quantize(palette=palette, dither=Image.Dither.NONE)
            indexed = indexed.point(list(range(255))+[254])
            indexed.putpalette(palette.getpalette())
            params = {"duration": DELAY, "disposal": 1}
            origin = (0, 0)
            if i == 0:
                for part in GifImagePlugin._get_global_header(indexed, {"loop": 0}):
                    output.write(part)
                previous = moving
                old_indices = Image.frombytes("L", moving.size, indexed.crop(top).tobytes())
            else:
                same = _unchanged(moving, previous)
                indices = Image.frombytes("L", moving.size, indexed.tobytes())
                same_color = ImageChops.difference(indices, old_indices).point([255]+[0]*255)
                same = ImageChops.lighter(same, same_color)
                # Update against the last emitted pixels. Otherwise a slow
                # pan could accumulate small changes without ever updating.
                moving.paste(previous, (0, 0), same)
                previous = moving
                indices.paste(old_indices, (0, 0), same)
                old_indices = indices
                indexed.paste(255, (0, 0, WIDTH, settings.still), same)
                rect = ImageChops.invert(same).getbbox() or (0, 0, 1, 1)
                origin = rect[:2]
                indexed = indexed.crop(rect)
                params["transparency"] = 255
            # Pillow save_all combines identical frames. Write each 60 ms
            # block explicitly, including identical frames in still footage.
            GifImagePlugin._write_frame_data(output, indexed, origin, params)
            report(.10+.80*(i+1)/FRAMES, f"正在生成动图  {i+1} / {FRAMES}")
        output.write(b";")
    validate(path, poster, report)


def validate(path, poster=None, report=noop):
    with Image.open(path) as gif:
        if gif.format != "GIF" or gif.info.get("loop") != 0 or gif.n_frames != FRAMES:
            raise Problem("动图帧数或循环标记不完整，请重新导出。")
        for i in range(FRAMES):
            gif.seek(i)
            gif.load()
            if gif.size != (WIDTH, HEIGHT) or gif.info.get("duration") != DELAY:
                raise Problem("动图尺寸或播放速度异常，请重新导出。")
            if not i and poster is not None:
                gif.convert("RGB").save(poster, format="PNG")
            if i % 8 == 0:
                report(.90+.10*(i+1)/FRAMES, "逐帧校验动图")
    report(1., "已保存并通过检查")
