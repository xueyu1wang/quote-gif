"""Install pinned, application-local components. Requires only the embedded stdlib."""

import concurrent.futures
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import shutil
import sys
import tarfile
import tempfile
import time
import urllib.request
import zipfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
RUNTIME = ROOT / ".runtime"
PY_DIR = "python-3.14.11"
PACKAGES = RUNTIME / "packages"
LOCK = json.loads((HERE / "runtime.json").read_text("utf-8"))
REVISION = hashlib.sha256(("widgets-2:" + json.dumps(LOCK, sort_keys=True)).encode()).hexdigest()
OCR = "ch_PP-OCRv4_rec_infer.onnx"
ESSENTIALS = ("models/face.onnx", "models/" + OCR, "models/sense/model.int8.onnx",
              "models/sense/tokens.txt", "av/__init__.py", "numpy/__init__.py", "PIL/Image.py",
              "PySide6/plugins/platforms/qwindows.dll", "PySide6/plugins/imageformats/qgif.dll",
              "PySide6/QtCore.pyd", "PySide6/QtGui.pyd", "PySide6/QtWidgets.pyd", "PySide6/msvcp140.dll",
              "shiboken6/__init__.py", "onnxruntime/capi/onnxruntime.dll",
              "sherpa_onnx/lib/onnxruntime.dll", "sherpa_onnx/__init__.py")
_handles = []


def activate(speech=False):
    if sys.platform != "win32":
        return
    os.environ.pop("SHIJU_RUNTIME", None)
    sys.path.insert(0, str(PACKAGES))
    for rel in ["PySide6", "shiboken6", "av.libs", "numpy.libs", "pillow.libs",
                "sherpa_onnx/lib" if speech else "onnxruntime/capi"]:
        loc = PACKAGES / rel
        if loc.is_dir():
            _handles.append(os.add_dll_directory(str(loc)))
    if not speech:
        os.environ["QT_PLUGIN_PATH"] = str(PACKAGES / "PySide6" / "plugins")
        os.environ["QT_QPA_PLATFORM_PLUGIN_PATH"] = str(PACKAGES / "PySide6" / "plugins" / "platforms")


def valid(path, item):
    if not path.is_file() or path.stat().st_size != item["bytes"]:
        return False
    with path.open("rb") as fp:
        return hashlib.file_digest(fp, "sha256").hexdigest() == item["sha256"]


def download(item, cache, offline=False):
    name = item["name"]
    path = cache / name
    if valid(path, item):
        return path
    if offline:
        raise RuntimeError(f"组件缺失或不完整，请重新获取 {name}")
    print(f"正在下载 {name}  ({item['bytes']/1e6:.1f} MB)", file=sys.stderr, flush=True)
    cache.mkdir(parents=True, exist_ok=True)
    req = urllib.request.Request(item["url"], headers={"User-Agent": "QuoteGIF-Windows/1.0"})
    for attempt in range(3):
        with tempfile.TemporaryDirectory(dir=cache) as work:
            tmp = Path(work) / "part"
            try:
                with urllib.request.urlopen(req, timeout=65) as src, tmp.open("wb") as out:
                    if not src.geturl().startswith("https://"):
                        raise ValueError("下载链接无效")
                    while data := src.read(256 * 1024):
                        out.write(data)
                        if out.tell() > item["bytes"]:
                            raise ValueError("文件大小异常")
                if not valid(tmp, item):
                    raise ValueError("文件校验不符")
                tmp.replace(path)
                print(f"校验通过  {name}", file=sys.stderr, flush=True)
                return path
            except (OSError, ValueError) as exc:
                if attempt == 2:
                    raise RuntimeError(f"未能获取 {name}。请确认网络可用后重试，或使用完整离线包。\n{exc}") from exc
                time.sleep(attempt+1)


def _copy(src, root, relative):
    parts = PurePosixPath(relative)
    if parts.is_absolute() or ".." in parts.parts or "\\" in relative or ":" in relative:
        raise ValueError("压缩包包含无效路径")
    output = root.joinpath(*parts.parts)
    output.parent.mkdir(parents=True, exist_ok=True)
    with output.open("xb") as target:
        shutil.copyfileobj(src, target, 1024*1024)


def unpack(path, item, dest):
    kind = item["kind"]
    if kind == "face":
        with path.open("rb") as f:
            _copy(f, dest, "models/face.onnx")
    elif kind == "speech":
        permitted = {"model.int8.onnx", "tokens.txt", "LICENSE", "README.md"}
        # Only read these four regular files. Never follow archive links or
        # run the sample code from a model distribution.
        with tarfile.open(path, "r|bz2", bufsize=1024*1024) as tar:
            for entry in tar:
                name = PurePosixPath(entry.name).name
                if entry.isfile() and name in permitted:
                    with tar.extractfile(entry) as source:
                        _copy(source, dest, "models/sense/" + name)
    elif kind in ("python", "wheel", "ocr"):
        with zipfile.ZipFile(path) as z:
            for entry in z.infolist():
                name = entry.filename
                if entry.is_dir() or ".data/data/Scripts/" in name:
                    continue
                if kind == "ocr":
                    if name != "rapidocr_onnxruntime/models/" + OCR:
                        continue
                    name = "models/" + OCR
                if kind == "wheel" and _omit(name):
                    continue
                with z.open(entry) as source:
                    _copy(source, dest, name)
    else:
        raise ValueError(f"未知组件类型 {kind}")


def _omit(name):
    # Qt Widgets, the GIF plugin and the Windows platform are used by the
    # application. There is no browser, QML runtime or compiler in this app.
    if name.startswith(("PySide6/qml/", "PySide6/include/", "PySide6/typesystems/", "PySide6/resources/",
                        "PySide6/scripts/", "PySide6/glue/", "PySide6/doc/",
                        "PySide6/metatypes/")):
        return True
    if name.startswith("PySide6/translations/"):
        return not name.endswith("/qtbase_zh_CN.qm")
    if name.startswith("PySide6/plugins/"):
        return name.split("/")[-1] not in {"qgif.dll", "qjpeg.dll", "qico.dll", "qsvg.dll",
                                         "qwindows.dll", "qoffscreen.dll", "qmodernwindowsstyle.dll"}
    if name.startswith("PySide6/Qt") and name.endswith((".dll", ".pyd")):
        return Path(name).stem not in {"QtCore", "QtGui", "QtWidgets", "QtNetwork", "Qt6Core",
                                      "Qt6Gui", "Qt6Widgets", "Qt6Svg", "Qt6Network"}
    if name in {"PySide6/pyside6qml.abi3.dll", "PySide6/opengl32sw.dll"}:
        return True
    if name.startswith("PySide6/") and name.endswith((".exe", ".lib", ".pyi")):
        return True
    if name.startswith("numpy/") and ("/tests/" in name or "/_core/include/" in name):
        return True
    return False


def installed(dest):
    marker = dest / ".ready"
    return (marker.is_file() and marker.read_text("ascii").strip() == REVISION
            and all((dest / rel).is_file() for rel in ESSENTIALS))


def install(dest=PACKAGES, cache=RUNTIME/"downloads", offline=False):
    if installed(dest):
        return
    dest.parent.mkdir(exist_ok=True, parents=True)
    print("首次启动正在准备组件，视频始终留在本机。准备好后可断网使用。", file=sys.stderr, flush=True)
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        archives = list(pool.map(lambda item: download(item, cache, offline), LOCK["packages"]))
    if installed(dest):
        return
    with tempfile.TemporaryDirectory(prefix="init-", dir=dest.parent) as work:
        folder = Path(work) / "packages"
        folder.mkdir()
        for path, item in zip(archives, LOCK["packages"]):
            print(f"正在解压  {item['name']}", file=sys.stderr, flush=True)
            unpack(path, item, folder)
        (folder/".ready").write_text(REVISION, "ascii")
        if not installed(folder):
            raise RuntimeError("组件不完整，请确认有足够的磁盘空间，然后再次启动。")
        if installed(dest):
            return
        # Never merge an updated installation with an older set of DLLs.
        old = Path(work) / "previous"
        if dest.exists():
            dest.rename(old)
        try:
            folder.rename(dest)
        except OSError:
            if old.exists() and not dest.exists():
                old.rename(dest)
            raise
    print("组件已就绪。", file=sys.stderr, flush=True)
