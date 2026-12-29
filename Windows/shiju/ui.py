"""Native desktop shell. All media work runs off the Qt event loop."""

from io import BytesIO
import json
from pathlib import Path

from PySide6.QtCore import Qt, QThread, QTimer, QUrl, Signal, Slot
from PySide6.QtGui import (QDesktopServices, QFont, QFontDatabase, QKeySequence,
                           QMovie, QShortcut)
from PySide6.QtWidgets import (QApplication, QDialog, QFileDialog, QLineEdit,
                               QListWidget, QListWidgetItem, QMainWindow, QMessageBox,
                               QPlainTextEdit, QProgressBar, QSizePolicy, QStackedWidget, QWidget)

from . import (FONT, HOST, MODES, ROOT, Cancelled, Problem, captions, clock, engine,
               lettering, render, seconds)
from .widgets import (STYLE, CandidateDelegate, CuePicker, DropWell, Dropdown, Film, Viewer,
                      box, button, label, line, logo)

PREFS = ROOT / ".runtime" / "preferences.json"


def configure(app):
    app.setApplicationName("拾句")
    app.setWindowIcon(logo())
    app.setStyle("Fusion")
    app.styleHints().setColorScheme(Qt.ColorScheme.Light)
    lettering.check_font()
    face = QFontDatabase.addApplicationFont(str(FONT))
    families = QFontDatabase.applicationFontFamilies(face)
    if families:
        app.setFont(QFont(families[0]))
    app.setStyleSheet(STYLE)


class Task(QThread):
    progress = Signal(float, str)

    def __init__(self, function, parent):
        super().__init__(parent)
        self.function = function
        self.result = None
        self.error = None

    def report(self, fraction, message):
        if self.isInterruptionRequested() and fraction < 1:
            raise Cancelled("已经取消。")
        self.progress.emit(fraction, message)

    def run(self):
        try:
            self.result = self.function(self.report)
        except Exception as exc:
            self.error = exc


class Window(QMainWindow):
    def __init__(self):
        super().__init__()
        self.setWindowTitle("拾句  ·  本地视频转 GIF")
        self.setAcceptDrops(True)
        self.setMinimumSize(828, 550)
        available = QApplication.primaryScreen().availableGeometry()
        self.resize(min(1130,available.width()-36),min(824,available.height()-48))
        self.task = self.preview_task = None
        self.project = self.choice = self.output = None
        self.changes, self.saved, self.votes = {}, {}, set()
        self.revision, self.waiting, self.closing, self.editing = 0, False, False, False
        self.timer = QTimer(self)
        self.timer.setSingleShot(True)
        self.timer.setInterval(320)
        self.timer.timeout.connect(self._preview)
        self.taste = {}
        if PREFS.is_file():
            try:
                stored = json.loads(PREFS.read_text("utf-8"))
                self.taste = {str(k): min(50,int(v)) for k,v in stored.items() if int(v) > 0}
            except (OSError, ValueError, TypeError, AttributeError):
                pass
        surface = QWidget()
        surface.setObjectName("paper")
        self.setCentralWidget(surface)
        main = box(surface, gap=0)
        header = box(horizontal=True, margins=(24,12,24,12), gap=12)
        icon = label()
        icon.setPixmap(logo().pixmap(34,34))
        header.addWidget(icon)
        header.addWidget(label("拾句","brand"))
        header.addSpacing(4)
        header.addWidget(line(True))
        self.filename = label("视频转 GIF", "muted")
        self.filename.setSizePolicy(QSizePolicy.Policy.Ignored,QSizePolicy.Policy.Preferred)
        header.addWidget(self.filename, 1)
        self.private = label("仅在本机处理", "muted")
        header.addWidget(self.private)
        self.refresh = button("重新分析", self._refresh, "plain")
        self.swap = button("＋  换个视频", self.home)
        self.refresh.hide()
        self.swap.hide()
        header.addWidget(self.refresh)
        header.addWidget(self.swap)
        main.addLayout(header)
        main.addWidget(line())
        self.pages = QStackedWidget()
        main.addWidget(self.pages,1)
        self._welcome()
        self._loading()
        self._studio()
        QShortcut(QKeySequence.StandardKey.Open, self, activated=self.pick)
        QShortcut(QKeySequence.StandardKey.Save, self, activated=self.save)
        QShortcut(QKeySequence(Qt.Key.Key_Escape), self, activated=self.cancel)
        self.home()

    def _welcome(self):
        self.welcome = QWidget()
        self.pages.addWidget(self.welcome)
        body = box(self.welcome, margins=(30,17,30,22), gap=21)
        self.drop = DropWell()
        body.addWidget(self.drop,1)
        center = box(self.drop, gap=11)
        center.addStretch(4)
        def add(w):
            center.addWidget(w,0,Qt.AlignmentFlag.AlignCenter)
        add(Film())
        add(label("把视频拖到这里","title"))
        add(label("从原话中挑选金句，配上人物镜头，自动导出一张 GIF。","sub"))
        center.addSpacing(15)
        add(button("选择本地视频     Ctrl + O",self.pick,"hero"))
        center.addSpacing(3)
        add(label("MP4  /  MOV  /  M4V  /  MKV      ·      可搭配同名 SRT 或 VTT 字幕","note"))
        center.addStretch(5)
        controls = box(horizontal=True, margins=(13,4,13,3), gap=22)
        self.mode, self.range = Dropdown(), Dropdown()
        for mode, title in MODES.items():
            self.mode.addItem(title, mode)
        self.mode.setMinimumWidth(132)
        self.range.addItems(["优先附近人物镜头", "限于原话时间内"])
        self.range.setMinimumWidth(173)
        self.place = button("视频所在目录 / 金句动图", self._choose_output)
        self.reset_place = button("恢复默认", self._reset_output, "plain")
        self.reset_place.hide()
        for caption, field in (("获取台词",self.mode),("取景范围",self.range),("保存位置",self.place)):
            column = box(gap=5)
            column.addWidget(label(caption,"muted"))
            content = box(horizontal=True,gap=3)
            content.addWidget(field)
            if field is self.place:
                content.addWidget(self.reset_place)
            column.addLayout(content)
            controls.addLayout(column)
            if field is not self.place:
                controls.addWidget(line(True))
        controls.addStretch()
        controls.addWidget(label("1080 × 680    ·    2.82 秒", "muted"))
        body.addLayout(controls)

    def _loading(self):
        self.loading = QWidget()
        self.pages.addWidget(self.loading)
        body = box(self.loading, margins=(80,32,80,32), gap=18)
        body.addStretch()
        self.stage = label("正在识别", "section")
        body.addWidget(self.stage,0,Qt.AlignmentFlag.AlignCenter)
        self.bar = QProgressBar()
        self.bar.setRange(0,1000)
        self.bar.setTextVisible(False)
        body.addWidget(self.bar)
        self.status = label("", "muted")
        body.addWidget(self.status,0,Qt.AlignmentFlag.AlignCenter)
        body.addSpacing(8)
        self.stop = button("取消", self.cancel)
        body.addWidget(self.stop,0,Qt.AlignmentFlag.AlignCenter)
        body.addStretch()

    def _studio(self):
        self.editor = QWidget()
        self.pages.addWidget(self.editor)
        body = box(self.editor, horizontal=True, gap=0)
        side = QWidget()
        side.setObjectName("paper")
        side.setMinimumWidth(250)
        side.setMaximumWidth(344)
        body.addWidget(side, 28)
        left = box(side, margins=(12,18,10,12), gap=10)
        self.total = label("候选金句", "section")
        left.addWidget(self.total)
        self.search = QLineEdit()
        self.search.setClearButtonEnabled(True)
        self.search.setPlaceholderText("搜索候选内容")
        self.search.textChanged.connect(self._filter)
        left.addWidget(self.search)
        self.list = QListWidget()
        self.list.setMouseTracking(True)
        self.list.setItemDelegate(CandidateDelegate(self.list))
        self.list.setVerticalScrollMode(QListWidget.ScrollMode.ScrollPerPixel)
        self.list.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        self.list.currentItemChanged.connect(self.select)
        left.addWidget(self.list,1)
        left.addWidget(line())
        options = box(horizontal=True,gap=4)
        options.addWidget(button("逐句选段", self._custom))
        options.addStretch()
        options.addWidget(button("全部资料", self._details,"plain"))
        left.addLayout(options)
        body.addWidget(line(True))
        main = QWidget()
        main.setObjectName("white")
        body.addWidget(main,72)
        right = box(main,margins=(21,13,21,15),gap=9)
        row = box(horizontal=True,gap=6)
        self.headline, self.reason = label("预览","success"), label("", "muted")
        row.addWidget(self.headline)
        row.addWidget(self.reason)
        row.addStretch()
        self.like = button("多选这类", self._vote, "plain")
        self.like.setCheckable(True)
        self.like.setToolTip("只在本机记录偏好的句式，下次新分析时生效。再次点击可撤销。")
        row.addWidget(self.like)
        self.forget = button("清空偏好",self._forget,"plain")
        self.forget.setVisible(bool(self.taste))
        row.addWidget(self.forget)
        row.addWidget(button("打开原片", self._original,"plain"))
        self.pause = button("暂停",self._toggle,"plain")
        row.addWidget(self.pause)
        right.addLayout(row)
        self.viewer = Viewer()
        right.addWidget(self.viewer,1)
        below = box(horizontal=True,gap=6)
        self.timing, self.spec = label("","muted"), label("","muted")
        below.addWidget(self.timing)
        below.addStretch()
        below.addWidget(self.spec)
        right.addLayout(below)
        right.addWidget(line())
        top = box(horizontal=True,gap=12)
        top.addWidget(label("字幕"))
        top.addWidget(label("阿里巴巴普惠 Medium", "muted"))
        top.addStretch()
        self.count = label("","muted")
        top.addWidget(self.count)
        top.addWidget(button("还原",self._revert,"plain"))
        right.addLayout(top)
        self.text = QPlainTextEdit()
        self.text.setFixedHeight(82)
        self.text.setPlaceholderText("填写金句，可手动换行，最多排成四行。")
        self.text.textChanged.connect(self._changed)
        right.addWidget(self.text)
        controls = box(horizontal=True,gap=8)
        controls.addWidget(label("署名","muted"))
        self.speaker = QLineEdit()
        self.speaker.setMaximumWidth(154)
        self.speaker.setMinimumWidth(97)
        self.speaker.setMaxLength(25)
        self.speaker.setPlaceholderText("不显示")
        self.speaker.textChanged.connect(self._changed)
        controls.addWidget(self.speaker)
        controls.addWidget(label("取景起点","muted"))
        self.start = QLineEdit()
        self.start.setMaximumWidth(105)
        self.start.setPlaceholderText("自动")
        self.start.setToolTip("填写分:秒或秒数，例如 04:32.76。清空时自动选择。")
        self.start.textChanged.connect(self._changed)
        controls.addWidget(self.start)
        controls.addStretch()
        self.again = button("另存一份",lambda: self.save(True),"plain")
        controls.addWidget(self.again)
        self.save_button = button("生成 GIF",self._action,"dark")
        controls.addWidget(self.save_button)
        right.addLayout(controls)
        self.message = label("", "warning")
        self.message.setWordWrap(True)
        right.addWidget(self.message)
        self.message.hide()

    def _choose_output(self):
        path = QFileDialog.getExistingDirectory(self,"选择成品父目录",str(self.output or Path.home()))
        if path:
            self.output = Path(path)
            self.place.setText((self.output.name or path)[:15])
            self.place.setToolTip(path)
            self.reset_place.show()

    def _reset_output(self):
        self.output = None
        self.place.setText("视频所在目录 / 金句动图")
        self.place.setToolTip("")
        self.reset_place.hide()

    def _show_page(self, w):
        self.pages.setCurrentWidget(w)
        self.refresh.setVisible(w is self.editor)
        self.swap.setVisible(w is self.editor)
        self.private.setVisible(w is not self.editor)

    def home(self):
        if self.task:
            return
        self._discard_preview()
        self.viewer.clear()
        self.filename.setText("视频转 GIF")
        self.filename.setToolTip("")
        self._show_page(self.welcome)

    def pick(self):
        if self.task:
            return
        path, _ = QFileDialog.getOpenFileName(self,"选择一份本地视频","",
            "视频 (*.mp4 *.mov *.m4v *.mkv *.avi *.webm *.mts *.m2ts *.ts *.wmv);;所有文件 (*)")
        if path:
            self.load(Path(path))

    def dragEnterEvent(self,event):
        urls = event.mimeData().urls()
        if not self.task and len(urls) == 1 and urls[0].isLocalFile():
            event.acceptProposedAction()
            self.drop.highlight = True
            self.drop.update()

    def dragLeaveEvent(self,event):
        self.drop.highlight = False
        self.drop.update()
        event.accept()

    def dropEvent(self,event):
        self.drop.highlight = False
        self.drop.update()
        urls = event.mimeData().urls()
        if not self.task and len(urls) == 1 and urls[0].isLocalFile():
            event.acceptProposedAction()
            self.load(Path(urls[0].toLocalFile()))

    def _refresh(self):
        if self.project:
            self.load(self.project.video, True)

    def load(self, video, refresh=False):
        if self.task:
            return
        self._discard_preview()
        self.viewer.clear()
        self.filename.setText(video.name)
        self.filename.setToolTip(str(video))
        self.choice = self.project = None
        self.changes.clear()
        self.saved.clear()
        self.votes.clear()
        options = dict(mode=self.mode.currentData(), output=self.output, strict=self.range.currentIndex()==1,
                       refresh=refresh, taste=self.taste.copy())

        def make(report):
            project = engine.prepare(video, **options, report=lambda p,m: report(.82*p,m))
            first = project.candidates[0]
            try:
                artifact = engine.export(project, first, report=lambda p,m: report(.82+.18*p,m))
                return project, artifact, None
            except Cancelled:
                raise
            except Exception as exc:
                return project, None, str(exc)

        self._begin("正在挑选金句并生成首张动图", make, self._loaded)

    def _begin(self, title, function, done):
        self._discard_preview()
        self._show_page(self.loading)
        self.stage.setText(title)
        self.bar.setValue(0)
        self.status.setText("正在准备")
        self.stop.setEnabled(True)
        self.complete = done
        self.task = Task(function, self)
        self.task.progress.connect(self._progress)
        self.task.finished.connect(self._done)
        self.task.start()

    @Slot(float,str)
    def _progress(self,p,description):
        if self.task and not self.task.isInterruptionRequested():
            self.bar.setValue(round(p*1000))
            self.status.setText(f"{description}    {round(p*100)}%")

    @Slot()
    def _done(self):
        thread, self.task = self.task, None
        thread.deleteLater()
        if self.closing:
            self.close()
            return
        if thread.error:
            if self.project:
                self._show_page(self.editor)
                self._changed()
            else:
                self.home()
            if not isinstance(thread.error, Cancelled):
                QMessageBox.warning(self,"未能完成",str(thread.error))
            return
        self.complete(thread.result)

    def cancel(self):
        if self.task:
            self.task.requestInterruption()
            self.stop.setEnabled(False)
            self.status.setText("正在取消…")

    def _loaded(self, result):
        self.project, artifact, error = result
        project = self.project
        self.filename.setText(f"{project.video.name}      {clock(project.movie.duration)}")
        self.filename.setToolTip(str(project.video)+"\n"+"\n".join(project.notes))
        self.list.blockSignals(True)
        self.search.clear()
        self.list.clear()
        for choice in project.candidates:
            self._add(choice)
        self.list.blockSignals(False)
        self._show_page(self.editor)
        if artifact:
            first = project.candidates[0]
            self.saved[self._key(first)] = (self._default(first), artifact)
        self.list.setCurrentRow(0)
        if error:
            QMessageBox.warning(self,"已识别，首张未能导出",error)
        elif any("失败" in n or "无法" in n for n in project.notes):
            self._note("  ".join(project.notes))

    def _add(self, choice):
        item = QListWidgetItem()
        item.setData(Qt.ItemDataRole.UserRole, choice)
        item.setToolTip(choice.text)
        self.list.addItem(item)
        self.total.setText(f"候选金句    {self.list.count()}")
        return item

    def _filter(self, query):
        needle = query.strip().lower()
        for i in range(self.list.count()):
            item = self.list.item(i)
            item.setHidden(needle not in item.data(Qt.ItemDataRole.UserRole).text.lower())

    def _custom(self):
        picker = CuePicker(self.project,self.choice,self)
        if picker.exec() == QDialog.DialogCode.Accepted:
            c = self.project.selection(picker.a.value(),picker.b.value())
            self.search.clear()
            for i in range(self.list.count()):
                candidate = self.list.item(i).data(Qt.ItemDataRole.UserRole)
                if self._key(candidate) == self._key(c):
                    self.list.setCurrentRow(i)
                    return
            self.list.setCurrentItem(self._add(c))

    @staticmethod
    def _key(choice):
        return choice.id, choice.first, choice.last

    def _default(self, choice):
        host = any(captions.separate(row)[0] == HOST for row in choice.text.splitlines())
        return choice.text, HOST if host else self.project.speaker, ""

    def _draft(self):
        return self.text.toPlainText(), self.speaker.text().strip(), self.start.text().strip()

    def select(self,current,previous=None):
        if current is None or self.task:
            return
        self.choice = current.data(Qt.ItemDataRole.UserRole)
        c = self.choice
        self.reason.setText(c.reason)
        self.like.setVisible(bool(c.id))
        self.like.setChecked(self._key(c) in self.votes)
        self._fill(self.changes.get(self._key(c),self._default(c)))

    def _fill(self, draft):
        self.editing = True
        self.text.setPlainText(draft[0])
        self.speaker.setText(draft[1])
        self.start.setText(draft[2])
        self.editing = False
        self._changed()

    def _revert(self):
        self._fill(self._default(self.choice))

    def _note(self,text=""):
        self.message.setText(text)
        self.message.setVisible(bool(text))

    def _discard_preview(self):
        self.timer.stop()
        self.revision += 1
        self.waiting = False
        if self.preview_task:
            self.preview_task.requestInterruption()

    def _changed(self):
        if self.editing or not self.choice or self.task:
            return
        self._discard_preview()
        self._note()
        c = self.choice
        key = self._key(c)
        draft = self._draft()
        self.changes[key] = draft
        self.count.setText(f"{len(draft[0].strip())} 字")
        self.save_button.setEnabled(True)
        self.timing.setText(f"原话 {clock(c.start)} – {clock(c.end)}")
        self.spec.setText("1080 × 680   ·   2.82 秒")
        self.viewer.clear()
        self.pause.hide()
        self.again.hide()
        self.list.currentItem().setData(Qt.ItemDataRole.UserRole+1,key in self.saved)
        if self._has_file():
            path, meta = self.saved[key][1]
            self.headline.setText("已生成")
            self.save_button.setText("显示成品")
            self.again.show()
            data = meta["rendered"]
            self.timing.setText(self.timing.text()+f"    取景 {clock(data['start'])}")
            self.spec.setText(self.spec.text()+f"   ·   {data['bytes']/1e6:.1f} MB")
            if self.viewer.play(path):
                self.pause.setText("暂停")
                self.pause.show()
                return
            self._note("动图播放失败，请点「另存一份」重新生成。")
        self.headline.setText("预览")
        self.save_button.setText("生成 GIF")
        self.timer.start()

    def _has_file(self):
        saved = self.saved.get(self._key(self.choice))
        return saved and saved[0] == self._draft() and saved[1][0].is_file()

    def _preview(self):
        if self.preview_task:
            self.waiting = True
            return
        self.waiting = False
        draft, choice, project = self._draft(), self.choice, self.project
        self.preview_revision = self.revision

        def generate(report):
            text, speaker, start = draft
            cfg = lettering.layout(text, speaker)
            shot = project.shot(choice, seconds(start) if start else None, report)
            report(.9,"预览")
            image = render.preview(project.video,project.movie,cfg,shot,project.band)
            data = BytesIO()
            image.save(data,format="PNG",compress_level=1)
            return data.getvalue(), shot.start

        self.preview_task = Task(generate,self)
        self.preview_task.finished.connect(self._previewed)
        self.preview_task.start()

    @Slot()
    def _previewed(self):
        thread, self.preview_task = self.preview_task, None
        thread.deleteLater()
        if self.closing:
            self.close()
            return
        if self.preview_revision == self.revision:
            if thread.error:
                self._note(str(thread.error))
                self.save_button.setEnabled(False)
            else:
                data, start = thread.result
                self.viewer.show_still(data)
                self.timing.setText(self.timing.text()+f"    取景 {clock(start)}")
        elif self.waiting:
            self._preview()

    def _toggle(self):
        player = self.viewer.player
        if player:
            pause = player.state() == QMovie.MovieState.Running
            player.setPaused(pause)
            self.pause.setText("播放" if pause else "暂停")

    def _action(self):
        if self._has_file():
            self._open(self.project.folder)
        else:
            self.save()

    def save(self, copy=False):
        if self.task or self.pages.currentWidget() is not self.editor or not self.choice:
            return
        text, speaker, start = self._draft()
        project, choice = self.project, self.choice

        def write(report):
            return engine.export(project,choice,text,speaker,seconds(start) if start else None,copy,report)
        self._begin("正在生成动图", write, self._saved)

    def _saved(self, artifact):
        self.saved[self._key(self.choice)] = (self._draft(), artifact)
        self._show_page(self.editor)
        self._changed()
        self._note("已保存  "+artifact[0].name)

    def _open(self,path):
        if not QDesktopServices.openUrl(QUrl.fromLocalFile(str(path))):
            QMessageBox.warning(self,"无法打开",str(path))

    def _original(self):
        self._open(self.project.video)

    def _details(self):
        self._open(self.project.folder/engine.DETAILS)

    def _vote(self, enabled):
        key = self._key(self.choice)
        if enabled:
            self.votes.add(key)
        else:
            self.votes.discard(key)
        for tag in self.choice.reason.split(" · "):
            value = self.taste.get(tag,0)+(1 if enabled else -1)
            if value > 0:
                self.taste[tag] = value
            else:
                self.taste.pop(tag,None)
        self._store_preferences()

    def _forget(self):
        self.votes.clear()
        self.taste.clear()
        self.like.setChecked(False)
        self._store_preferences()

    def _store_preferences(self):
        self.forget.setVisible(bool(self.taste))
        try:
            PREFS.parent.mkdir(parents=True, exist_ok=True)
            PREFS.write_text(json.dumps(self.taste,ensure_ascii=False),"utf-8")
        except OSError:
            self._note("当前文件夹不可写，选择偏好只在本次使用中保留。")

    def closeEvent(self,event):
        self.closing = True
        self._discard_preview()
        self.cancel()
        if self.task or self.preview_task:
            event.ignore()
        else:
            self.viewer.clear()
            event.accept()


def open_app(video=None):
    app = QApplication.instance() or QApplication([])
    configure(app)
    window = Window()
    window.show()
    if video:
        QTimer.singleShot(0,lambda: window.load(video))
    return app.exec()
