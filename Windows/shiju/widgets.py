"""Widgets for the desktop editor. No browser, web service or Qt multimedia plugins."""

from PySide6.QtCore import Qt, QRectF, QPointF, QSize, QTimer, QItemSelectionModel
from PySide6.QtGui import (QBrush, QColor, QFont, QIcon, QLinearGradient, QMovie,
                           QPainter, QPainterPath, QPen, QPixmap, QRadialGradient)
from PySide6.QtWidgets import (QAbstractItemView, QComboBox, QDialog, QFrame, QHBoxLayout, QLabel,
                               QLineEdit, QListWidget, QListWidgetItem, QPushButton,
                               QSizePolicy, QSpinBox, QStyle, QStyledItemDelegate,
                               QVBoxLayout, QWidget)

from . import clock

ORANGE = "#e45619"
INK = "#1c2526"
PAPER = "#f8f7f4"
MUTED = "#606b6d"
STYLE = """
QWidget { color:#1c2526; font-size:14px; }
QMainWindow, QWidget#paper {background:#f8f7f4;}
QDialog, QWidget#white {background:white;}
QLabel {background:transparent;}
QLabel#muted {color:#637073;font-size:13px;}
QLabel#brand {font-size:22px;font-weight:750;}
QLabel#section {font-size:18px;font-weight:700;}
QLabel#success {color:#12684c;font-weight:700;}
QLabel#warning {color:#bd4515;}
QLabel#title {font-size:31px;font-weight:700;color:white;}
QLabel#sub {font-size:15px;color:#d5dcdd;}
QLabel#note {font-size:13px;color:#b5bfc0;}
QFrame#line {background:#dededb;}
QPushButton {background:white;border:1px solid #dbddda;border-radius:8px;padding:7px 14px;font-weight:600;}
QPushButton:hover {background:#f2f4f2;border-color:#b9bfbd;}
QPushButton:pressed {background:#e6e9e7;}
QPushButton:disabled {background:#eee;color:#969d9e;border-color:#e4e6e5;}
QPushButton#primary {background:#d44b12;color:white;border:1px solid #d44b12;}
QPushButton#primary:hover {background:#ec5a1b;}
QPushButton#hero {background:#df5017;color:white;border:0;border-radius:11px;padding:13px 25px;font-size:16px;}
QPushButton#hero:hover {background:#f06428;}
QPushButton#dark {background:#1c2627;color:white;border:1px solid #1c2627;}
QPushButton#dark:hover {background:#344546;}
QPushButton#plain {background:transparent;border:0;color:#596668;padding:5px 8px;font-size:13px;}
QPushButton#plain:hover, QPushButton#plain:checked {background:#ffede4;color:#c64611;}
QLineEdit, QPlainTextEdit, QSpinBox, QComboBox {background:white;border:1px solid #dcdfdb;border-radius:7px;padding:6px 9px;selection-background-color:#f5be9d;selection-color:#1c2526;}
QLineEdit:focus, QPlainTextEdit:focus, QComboBox:focus, QSpinBox:focus {border-color:#ea895e;}
QPlainTextEdit {background:#f9f8f5;font-size:15px;padding:9px;}
QComboBox {padding-right:19px;}
QComboBox::drop-down {border:0;width:24px;}
QComboBox QAbstractItemView {background:white;selection-background-color:#ffe8dc;selection-color:#1c2526;}
QListWidget {border:0;background:transparent;outline:none;}
QListWidget#cues::item {padding:7px;border-radius:5px;}
QListWidget#cues::item:selected {background:#ffede4;color:#a73000;}
QScrollBar:vertical {background:transparent;width:8px;margin:0;}
QScrollBar::handle:vertical {background:#c6cbc8;min-height:28px;border-radius:4px;}
QScrollBar::add-line:vertical, QScrollBar::sub-line:vertical {height:0px;}
QProgressBar {border:0;background:#e6e7e3;border-radius:5px;max-height:10px;}
QProgressBar::chunk {background:#de5018;border-radius:5px;}
QToolTip {background:#263233;color:white;padding:5px;border:0;}
"""


def label(text="", role=""):
    w = QLabel()
    w.setTextFormat(Qt.TextFormat.PlainText)
    w.setText(text)
    if role:
        w.setObjectName(role)
    return w


def button(text, slot, role=""):
    w = QPushButton(text)
    w.setCursor(Qt.CursorShape.PointingHandCursor)
    w.setObjectName(role)
    w.clicked.connect(slot)
    return w


def line(vertical=False):
    w = QFrame()
    w.setObjectName("line")
    if vertical:
        w.setFixedWidth(1)
    else:
        w.setFixedHeight(1)
    return w


def box(parent=None, horizontal=False, margins=(0,0,0,0), gap=8):
    layout = (QHBoxLayout if horizontal else QVBoxLayout)(parent)
    layout.setContentsMargins(*margins)
    layout.setSpacing(gap)
    return layout


class Dropdown(QComboBox):
    def paintEvent(self, event):
        super().paintEvent(event)
        p = QPainter(self)
        p.setRenderHint(QPainter.RenderHint.Antialiasing)
        p.setPen(QPen(QColor(MUTED), 1.6, Qt.PenStyle.SolidLine, Qt.PenCapStyle.RoundCap))
        x, y = self.width()-15, self.height()//2
        p.drawLine(x-4,y-2,x,y+2)
        p.drawLine(x,y+2,x+4,y-2)
        p.end()


def _mark(p, color):
    p.setPen(Qt.PenStyle.NoPen)
    p.setBrush(QColor(color))
    for x in (-15, 15):
        p.drawEllipse(QPointF(x, -6), 12, 12)
        path = QPainterPath(QPointF(x+8, -10))
        path.cubicTo(x+18, -2, x+8, 17, x-5, 17)
        path.cubicTo(x-10, 17, x-10, 13, x-5, 12)
        path.cubicTo(x+2, 10, x+8, 2, x+6, -3)
        p.drawPath(path)


def logo():
    icon = QPixmap(128, 128)
    icon.fill(Qt.GlobalColor.transparent)
    p = QPainter(icon)
    p.setRenderHint(QPainter.RenderHint.Antialiasing)
    p.setPen(Qt.PenStyle.NoPen)
    p.setBrush(QColor(INK))
    p.drawRoundedRect(QRectF(0,0,128,128), 33,33)
    p.translate(64,64)
    p.scale(1.75,1.75)
    _mark(p, "#ff7234")
    p.end()
    return QIcon(icon)


class Film(QWidget):
    def __init__(self):
        super().__init__()
        self.setFixedSize(324,148)

    def paintEvent(self, _):
        p = QPainter(self)
        p.setRenderHint(QPainter.RenderHint.Antialiasing)
        p.translate(162, 73)
        for x, y, angle, bright, dark in ((-70,11,-13,"#a4c3bf","#5b8d89"),
                                           (70,11,13,"#ffda91","#e3ac47"),
                                           (0,0,0,"#ff9765","#fe6427")):
            p.save()
            p.translate(x,y)
            p.rotate(angle)
            p.setPen(QPen(QColor("#718082"), 1))
            p.setBrush(QColor("#1c2122"))
            p.drawRoundedRect(QRectF(-75,-54,150,108), 11,11)
            gradient = QLinearGradient(0,-48,0,48)
            gradient.setColorAt(0,QColor(bright))
            gradient.setColorAt(1,QColor(dark))
            p.setPen(Qt.PenStyle.NoPen)
            p.setBrush(QBrush(gradient))
            p.drawRoundedRect(QRectF(-57,-48,114,96),4,4)
            p.setBrush(QColor("#c1c5c5"))
            for side in [-66,66]:
                for k in range(-3,4):
                    p.drawRoundedRect(QRectF(side-3,k*14-3.5,6,7),1,1)
            p.restore()
        p.translate(0,-6)
        _mark(p, "#ffffff")
        for length,y in [(64,30),(44,36)]:
            p.drawRoundedRect(QRectF(-length/2,y,length,3),1.5,1.5)
        p.end()


class DropWell(QWidget):
    def __init__(self):
        super().__init__()
        self.highlight = False

    def paintEvent(self, _):
        p = QPainter(self)
        p.setRenderHint(QPainter.RenderHint.Antialiasing)
        area = QRectF(self.rect())
        background = QRadialGradient(area.width()*.48,area.height()*.18,area.width()*.58)
        background.setColorAt(0,QColor("#354f53"))
        background.setColorAt(.7,QColor("#1d292c"))
        background.setColorAt(1,QColor("#192124"))
        p.setPen(Qt.PenStyle.NoPen)
        p.setBrush(background)
        p.drawRoundedRect(area,22,22)
        pen = QPen(QColor("#ff8853" if self.highlight else "#455254"),2 if self.highlight else 1)
        pen.setDashPattern([5,6])
        p.setPen(pen)
        p.setBrush(Qt.BrushStyle.NoBrush)
        p.drawRoundedRect(area.adjusted(12,12,-12,-12),17,17)
        p.end()


class CandidateDelegate(QStyledItemDelegate):
    """Draw time and wrapped text with native selection and keyboard support."""
    def sizeHint(self, option, index):
        return QSize(100, 116)

    def paint(self, p, option, index):
        c = index.data(Qt.ItemDataRole.UserRole)
        if not c:
            return
        active = bool(option.state & QStyle.StateFlag.State_Selected)
        highlight = bool(option.state & QStyle.StateFlag.State_MouseOver)
        p.save()
        p.setRenderHint(QPainter.RenderHint.Antialiasing)
        bounds = option.rect.adjusted(2,3,-3,-3)
        p.setPen(QPen(QColor("#ed8158" if active else "#f8f7f4")))
        p.setBrush(QColor("#ffffff" if active else "#f0efec" if highlight else PAPER))
        p.drawRoundedRect(bounds,11,11)
        rect = bounds.adjusted(12,10,-12,-8)
        badge = rect.adjusted(0,0,0,0)
        badge.setSize(QSize(27,21))
        p.setPen(Qt.PenStyle.NoPen)
        p.setBrush(QColor("#d84b12" if active else "#e9e9e6"))
        p.drawRoundedRect(badge,5,5)
        font = QFont(option.font)
        font.setPixelSize(13)
        font.setBold(True)
        p.setFont(font)
        p.setPen(QColor("white" if active else MUTED))
        p.drawText(badge, Qt.AlignmentFlag.AlignCenter, f"{c.id:02}" if c.id else "选")
        p.setPen(QColor(MUTED))
        p.drawText(rect.left()+35,rect.top()+16,f"{clock(c.start)}   –   {clock(c.end)}")
        if index.data(Qt.ItemDataRole.UserRole+1):
            p.setPen(QColor("#147257"))
            p.drawText(rect.right()-29,rect.top()+16,"已存")
        font.setPixelSize(14)
        font.setBold(False)
        p.setFont(font)
        p.setPen(QColor(INK))
        rest = c.text.replace("\n","  ")
        metrics = p.fontMetrics()
        for i in range(3):
            if not rest:
                break
            chars = len(rest)
            if i == 2:
                row = metrics.elidedText(rest, Qt.TextElideMode.ElideRight, rect.width())
            else:
                while chars > 1 and metrics.horizontalAdvance(rest[:chars]) > rect.width():
                    chars -= 1
                if 1 < chars < len(rest) and rest[chars] in "，。！？；：、）》”’":
                    chars -= 1
                row = rest[:chars]
            p.drawText(rect.left(),rect.top()+42+i*21,row)
            rest = rest[chars:]
        p.restore()


class Viewer(QWidget):
    def __init__(self):
        super().__init__()
        self.player = None
        self.picture = QPixmap()
        self.setSizePolicy(QSizePolicy.Policy.Expanding,QSizePolicy.Policy.Expanding)
        self.setMinimumSize(240,155)

    def clear(self):
        if self.player:
            self.player.stop()
            self.player.setFileName("")
            self.player.deleteLater()
            self.player = None
        self.picture = QPixmap()
        self.update()

    def play(self, path):
        self.clear()
        self.player = QMovie(str(path), parent=self)
        if not self.player.isValid():
            self.clear()
            return False
        self.player.frameChanged.connect(self._frame)
        self.player.start()
        return True

    def _frame(self):
        if self.player:
            self.picture = self.player.currentPixmap()
            self.update()

    def show_still(self, data):
        self.clear()
        self.picture.loadFromData(data, "PNG")
        self.update()

    def paintEvent(self, _):
        p = QPainter(self)
        p.setRenderHints(QPainter.RenderHint.SmoothPixmapTransform | QPainter.RenderHint.Antialiasing)
        size = QSize(1080,680).scaled(self.size(),Qt.AspectRatioMode.KeepAspectRatio)
        rect = QRectF((self.width()-size.width())/2,(self.height()-size.height())/2,size.width(),size.height())
        clip = QPainterPath()
        clip.addRoundedRect(rect,13,13)
        p.setClipPath(clip)
        p.fillRect(rect,QColor("#1d282b"))
        if self.picture.isNull():
            p.setPen(QColor("#e3eae8"))
            p.drawText(rect,Qt.AlignmentFlag.AlignCenter,"正在准备画面…")
        else:
            p.drawPixmap(rect,self.picture,QRectF(self.picture.rect()))
        p.end()


class CuePicker(QDialog):
    def __init__(self, project, choice, parent):
        super().__init__(parent)
        self.project = project
        self.setWindowTitle("逐句选段  ·  拾句")
        self.resize(720,570)
        body = box(self, margins=(22,20,22,20), gap=12)
        body.addWidget(label("逐句选段", "section"))
        search = QLineEdit()
        search.setPlaceholderText("输入关键词查找原话，按回车跳到下一处")
        body.addWidget(search)
        self.list = QListWidget()
        self.list.setObjectName("cues")
        self.list.setSelectionMode(QAbstractItemView.SelectionMode.ContiguousSelection)
        self.list.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        for i,c in enumerate(project.cues,1):
            name = c.speaker+"：" if c.speaker else ""
            item = QListWidgetItem(f"{i:>4}     {clock(c.start)}     {name}{c.text}")
            item.setToolTip(c.text)
            self.list.addItem(item)
        body.addWidget(self.list,1)
        row = box(horizontal=True)
        row.addWidget(label("从第"))
        self.a, self.b = QSpinBox(), QSpinBox()
        for field, val, text in [(self.a,choice.first+1,"句  至第"),(self.b,choice.last+1,"句")]:
            field.setRange(1,len(project.cues))
            field.setValue(val)
            field.setMinimumWidth(87)
            row.addWidget(field)
            row.addWidget(label(text))
        row.addStretch()
        row.addWidget(button("取消", self.reject))
        yes = button("使用选段", self.accept, "primary")
        yes.setAutoDefault(False)
        row.addWidget(yes)
        body.addLayout(row)
        body.addWidget(label("可以拖选连续字幕，或直接输入起止编号。之后可修改文字和取景。", "muted"))
        self.a.valueChanged.connect(lambda n: self.b.setMinimum(n))
        self.b.setMinimum(self.a.value())
        self.list.itemSelectionChanged.connect(self._selection)
        search.returnPressed.connect(lambda: self.find(search.text()))
        search.textEdited.connect(lambda s: self.find(s, True))
        self.list.scrollToItem(self.list.item(choice.first), QAbstractItemView.ScrollHint.PositionAtCenter)
        self.list.blockSignals(True)
        for i in range(choice.first, choice.last+1):
            self.list.item(i).setSelected(True)
        self.list.blockSignals(False)
        for control in self.findChildren(QPushButton):
            control.setAutoDefault(False)
        QTimer.singleShot(0, search.setFocus)

    def find(self, text, reset=False):
        text = text.strip().lower()
        if not text:
            return
        start = 0 if reset else self.list.currentRow()+1
        for j in range(self.list.count()):
            row = (start+j) % self.list.count()
            if text in self.project.cues[row].text.lower():
                self.list.setCurrentRow(row, QItemSelectionModel.SelectionFlag.ClearAndSelect)
                self.a.setValue(row+1)
                self.b.setValue(row+1)
                self.list.scrollToItem(self.list.item(row), QAbstractItemView.ScrollHint.PositionAtCenter)
                return

    def _selection(self):
        rows = [i.row()+1 for i in self.list.selectedIndexes()]
        if rows:
            self.a.setValue(min(rows))
            self.b.setValue(max(rows))
