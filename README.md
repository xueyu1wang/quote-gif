# 拾句 QuoteGIF

从本地视频中找出金句，选取人物镜头，自动生成带字幕的循环 GIF。字幕使用 **阿里巴巴普惠 Medium**，主持人默认署名 **@我就是老任**。Windows 和 Mac 共用这一个仓库。

| 使用的电脑 | 如何启动 | 操作说明 |
| --- | --- | --- |
| Windows 10（1809 起）或 11，Intel / AMD 64 位 | 更新到最新 main 分支，双击根目录的 **启动拾句.cmd** | [Windows 图文说明](Windows使用说明.md) |
| Apple 芯片 Mac，macOS 26 或更高 | 打开 **拾句.app**。首次从 Git 检出后，执行 `./Scripts/build.sh` 生成应用 | [Mac 图文说明](使用说明.md) |

## Windows 快速开始

使用 GitHub Desktop 的同事可以点 **Fetch origin → Pull origin → Repository → Show in Explorer**。已用命令行检出的同事可在项目根目录运行 `git pull --ff-only`。双击 **启动拾句.cmd**，等待首页出现，再拖入视频。程序自动保存首张动图，点击 **显示成品** 打开输出文件夹。

首次启动会下载并校验约 348 MB 的应用组件和模型，只写入本目录的 `.runtime`。不需要自行安装 Python、FFmpeg 或字体。以后可离线使用。收到完整离线包时，整包解压即可启动。遇到问题可双击 **检查环境.cmd** 做本机自检。

```powershell
.\quote-gif.cmd "D:\视频\访谈.mp4" --count 3
.\quote-gif.cmd "D:\视频\访谈.mp4" --list
.\quote-gif.cmd --self-test
```

Windows 版采用 PySide6、PyAV、PP-OCRv4 和 SenseVoiceSmall，在本机进行识别和合成。两端支持同名字幕、自动选句、手动选段、署名编辑、取景调整和批量输出。识别模型不同，结果可能有差异。Windows 版使用项目自带的普惠体，手札体和苹方选项保留在 Mac 版。详见 [Windows 使用说明](Windows使用说明.md) 和 [组件来源](Windows/第三方组件.md)。

### Windows 开发和验证

Windows 首次启动后，可在项目根目录运行完整回归测试。测试会自行生成临时素材。

```powershell
.\.runtime\python-3.14.11\python.exe -X utf8 -B Tests\windows\run.py
```

维护者也可用 Python 3.11 或更高版本执行 `python Scripts/package_windows.py` 生成 `dist/QuoteGIF-Windows-x64.zip` 和校验文件。脚本从 [固定版本清单](Windows/runtime.json) 取得组件，在干净的临时目录组装，检查原生文件架构、启动入口和压缩包完整性。有完整下载缓存时可传入 `--offline --cache 缓存目录`。离线包不包含用户素材、成品、使用偏好或 Git 历史。

## macOS 命令行

`quote-gif` 和图形界面共用同一个可执行文件。所有相对路径按调用者的当前目录解析。

```zsh
# 默认分析并导出首选
./quote-gif "测试视频/测试视频.mp4"

# 只看候选，或导出多条
./quote-gif "测试视频/测试视频.mp4" --list
./quote-gif "测试视频/测试视频.mp4" --count 3
./quote-gif "测试视频/测试视频.mp4" --pick 2 --strict

# 按生成的「资料/逐句字幕.srt」中的编号选取连续原话
./quote-gif "测试视频/测试视频.mp4" --cues 292-298

# 手动指定文字、署名、字体和镜头。换行用 zsh 的 $'…' 语法
./quote-gif "测试视频/测试视频.mp4" --speaker "@我就是老任" --font alibaba --start 04:32.76 \
  --text $'高档旅行车当然可以有很强的性能，\n但没有必要每一个喜欢旅行车造型的用户\n都为这个性能去买单'

# 批量处理。标准输出写入 JSON，进度和报错发往标准错误
./quote-gif "访谈一.mp4" "访谈二.mov" --output "成品" --json > "结果.json"
./quote-gif --help
```

- 支持 `--mode auto|speech|ocr`。显式指定 `--subtitle 文件.srt` 时优先使用它。自动发现的同名字幕格式无效时，程序会记录提示并尝试从视频识别。
- `--language` 指定已安装的本地听写语言，默认 `zh-CN`。分句、排序和画面识别主要面向简体中文。
- `--font alibaba` 是默认字体，另支持 `hand` 和 `pingfang`。主持人默认署名为 **@我就是老任**。多人台词原有的嘉宾姓名会保留。
- `--start` 接受秒数、`分:秒` 或 `时:分:秒`。手动取景优先于自动选择。姓名可通过 `--speaker ""` 清空，多人字幕的内嵌姓名可直接在文字中改写。
- `--output` 是输出父目录。其下按原视频文件名分项目。每条视频默认生成 1 张，`--count` 最多接受 12，实际产量取决于可用的独立候选。生成好的文件校验一致时可直接复用。修改字幕、另存和 `--refresh` 均会保留之前的输出。
- 文件匹配使用视频和外挂字幕的内容指纹、模式、语言和取景范围。图形界面的主动偏好只影响以后的新分析。命令行新分析使用默认排序。希望重排已有项目时加 `--refresh`。
- 返回码 0 表示完成，1 表示有输入处理失败，2 表示参数有误。批量任务中某个文件失败后，其他输入仍会继续处理。

## macOS 处理过程

1. 用 AVFoundation 读取视频和方向。自动模式下优先使用外挂字幕，缺少字幕时并行执行 SpeechAnalyzer 离线听写与 Vision 扫描。未找到离线语音包时仍可使用画面文字。
2. 每隔约 0.4 秒采样。跟踪居中字幕的高度和位置，比较原图和增强后的白字结果，对近似文本分组，再通过局部序列对齐匹配听写时间。取样点不稳定时，专业词汇、数字和人名仍可能出错。
3. 在连续台词内给候选段落打分。转折、对照、提问与回答、完整度、画面标题重合、识别置信度和人物镜头都会影响结果。按时间与文本去重，不生成原片中没有的新观点。
4. 优先选择原话附近的连续人物画面。根据镜头变化、画面亮度、首帧清晰度和首尾差异选择正向播放的片段。取景和台词区间分别保存。源镜头很短或变化很大时，循环可能仍有跳动。
5. Core Text 生成字体轮廓。动态规划分行，绘制黑色描边、彩色姓名及固定底部字幕。C 编码器使用全局调色板、静止区域复用及 GIF LZW 编码。写出前用 ImageIO 逐帧核对尺寸、帧数、每帧时间与循环标记。

## macOS 构建和验证

本机用 Swift 6.4.4、macOS 27.3 SDK 和 Command Line Tools 构建，目标为 macOS 26 或更高版本的 arm64。使用同等工具链重新构建不需要外部包或云端服务。

Git 保存源码、所需字体、构建脚本、测试和说明。原视频、参考案例、生成的动图、应用包和临时缓存留在本机。重新检出后可直接运行以下构建和回归检查。

```zsh
./Scripts/test.sh
./Scripts/build.sh
codesign --verify --strict "拾句.app"
./quote-gif --help
```

如需复现本机样片和集成测试，请将原测试片放在 `测试视频/测试视频.mp4`，再执行以下命令。

```zsh
./Scripts/test-video.sh
./quote-gif "测试视频/测试视频.mp4" --count 4 --output ".build/集成测试" --refresh --json
```

`Sources/Core` 实现取帧、识别、选句、排版和导出。`Sources/App` 是 SwiftUI 窗口，`Sources/CLI` 是命令行接口，`Sources/GIF` 是 GIF 编码器。`Tests/Regression.swift` 不需要提供视频，覆盖字幕解析、时间对齐、排版、说话人颜色、动图解码、取景边界、文件保护和本机偏好。

字幕使用从[阿里巴巴字体官网](https://www.alibabafonts.com/#/font)下载的普惠体 3.0 65 Medium。构建脚本将 `Resources/AlibabaPuHuiTi-3-65-Medium.ttf` 复制进应用。Core Text 从本机应用资源中加载字体，并检查其 PostScript 名称 `AlibabaPuHuiTi_3_65_Medium`。程序不会安装系统字体，缺失时会明确提示。

`./Scripts/test-video.sh` 读取本目录内的测试视频。若分析记录仍有效，就复用识别结果。它会在独立临时目录中验证自动导出、切换字体、还原、取景、另存和四行选段，完成后移除临时输出，不改动成品。

应用使用本机临时签名。移到其他设备重新分发时需按目标环境处理签名与公证。
