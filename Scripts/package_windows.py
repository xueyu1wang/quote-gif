#!/usr/bin/env python3
"""Build a portable x64 ZIP from the same pinned, verified Windows dependencies.

Run on Windows, Linux or macOS with Python 3.11+. No Windows toolchain, pip
installation or working-tree binaries required. Never copy a project checkout,
an existing runtime, preferences, user media or analysis data into the ZIP.
"""

import argparse
import hashlib
from pathlib import Path
import shutil
import struct
import sys
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT/"Windows"))
import runtime
from shiju import FONT

TOP = "QuoteGIF"
COMMANDS = ["启动拾句.cmd", "检查环境.cmd", "quote-gif.cmd"]
CONTENTS = COMMANDS + ["Windows使用说明.md", "说明/Windows首页.png", "Windows/第三方组件.md",
                       "Windows/runtime.json", "Windows/start.py", "Windows/speech_worker.py",
                       "Windows/runtime.py", str(FONT.relative_to(ROOT))]
README = """拾句 · Windows 10 / 11 x64 离线版

1. 先将整个压缩包解压到有写入权限的本机文件夹。请不要单独移动启动文件。
2. 双击「启动拾句.cmd」，把视频拖入窗口。无需另装软件，也不用联网下载模型。
3. 识别完成后，点击「显示成品」。默认生成在视频旁的「金句动图」文件夹。

遇到问题时双击「检查环境.cmd」，将最后的错误提示发给维护者。
更多操作请阅读「Windows使用说明.md」。第三方组件信息见「Windows\\第三方组件.md」。
"""


def machine(file):
    with file.open("rb") as source:
        if source.read(2) != b"MZ":
            raise ValueError(f"缺少 Windows 文件标记 {file.name}")
        source.seek(60)
        source.seek(struct.unpack("<I", source.read(4))[0])
        if source.read(6) != b"PE\0\0\x64\x86":
            raise ValueError(f"不是 Windows x64 文件 {file.name}")


def _entry(name):
    info = zipfile.ZipInfo(TOP+"/"+name, (2026,12,29,0,0,0))
    info.compress_type = zipfile.ZIP_DEFLATED
    info.create_system = 0
    info.external_attr = 0x20
    return info


def windows_text(text):
    return text.replace("\r\n","\n").replace("\n","\r\n")


def package(output, cache, offline=False):
    output = output.resolve()
    output.parent.mkdir(parents=True, exist_ok=True)
    archive = runtime.download(runtime.LOCK["python"],cache,offline)
    with tempfile.TemporaryDirectory(dir=output.parent, prefix="pack-") as tmp:
        dest = Path(tmp)
        local = dest/".runtime"
        runtime.unpack(archive,runtime.LOCK["python"],local/runtime.PY_DIR)
        runtime.install(local/"packages", cache, offline)
        payload = [ROOT/path for path in CONTENTS]
        payload.extend(sorted((ROOT/"Windows/shiju").glob("*.py")))
        payload.extend(sorted((ROOT/"Windows/licenses").glob("*.txt")))
        native = 0
        scratch = dest/"shiju.zip"
        with zipfile.ZipFile(scratch,"w",compression=zipfile.ZIP_DEFLATED) as z:
            z.writestr(_entry("开始使用.txt"),windows_text(README).encode("utf-8-sig"))
            for file in payload:
                rel = file.relative_to(ROOT).as_posix()
                data = (windows_text(file.read_text("utf-8")).encode("utf-8")
                        if rel in COMMANDS else file.read_bytes())
                z.writestr(_entry(rel),data)
            for file in sorted(local.rglob("*")):
                if file.is_symlink():
                    raise ValueError(f"安装目录不应有符号链接 {file}")
                if not file.is_file():
                    continue
                if file.suffix.lower() in (".dll",".pyd",".exe"):
                    machine(file)
                    native += 1
                name = file.relative_to(dest).as_posix()
                with z.open(_entry(name),"w") as target, file.open("rb") as src:
                    shutil.copyfileobj(src,target,1024*1024)
        with zipfile.ZipFile(scratch) as z:
            failed = z.testzip()
            if failed:
                raise ValueError(f"成品压缩包中有无法读取的文件 {failed}")
            names = z.namelist()
            if len({p.casefold() for p in names}) != len(names):
                raise ValueError("存在 Windows 同名文件")
            for path in COMMANDS + [f".runtime/{runtime.PY_DIR}/python.exe", ".runtime/packages/.ready"]:
                z.getinfo(TOP+"/"+path)
        scratch.replace(output)
    with output.open("rb") as data:
        digest = hashlib.file_digest(data,"sha256").hexdigest()
    output.with_suffix(".zip.sha256").write_text(f"{digest}  {output.name}\n","ascii")
    print(f"已校验 {len(names)} 个文件、{native} 个 Windows x64 组件。")
    print(f"{output}  {output.stat().st_size / 1e6:.1f} MB\nSHA-256  {digest}")


if __name__ == "__main__":
    p = argparse.ArgumentParser(description="使用固定版本的运行库组装 Windows x64 离线包。")
    p.add_argument("--offline",action="store_true",help="仅使用缓存中已校验的组件")
    p.add_argument("--cache",type=Path,default=runtime.RUNTIME/"downloads")
    p.add_argument("--output",type=Path,default=ROOT/"dist"/"QuoteGIF-Windows-x64.zip")
    args = p.parse_args()
    package(args.output,args.cache,args.offline)
