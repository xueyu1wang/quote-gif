"""Exercise the real Qt event loop, worker cancellation and cue selection."""

import os
from pathlib import Path
import tempfile
import time
import unittest
from unittest.mock import patch

os.environ.setdefault("QT_QPA_PLATFORM","offscreen")
from PySide6.QtWidgets import QApplication, QMessageBox
from PySide6.QtGui import QMovie
from shiju import HOST, diagnostics, ui


class Desktop(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.app = QApplication.instance() or QApplication([])
        ui.configure(cls.app)
        cls.app.setQuitOnLastWindowClosed(False)

    def spin(self, condition, timeout=30):
        deadline = time.monotonic()+timeout
        while time.monotonic() < deadline:
            self.app.processEvents()
            if condition():
                return
            time.sleep(.01)
        self.fail("等待桌面操作超时")

    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="拾句 界面 ")
        self.addCleanup(temp.cleanup)
        folder = Path(temp.name)
        self.video = folder/"原片 1.avi"
        diagnostics.sample(self.video)
        self.video.with_suffix(".srt").write_text(
            "1\n00:00:00,000 --> 00:00:01,000\n你怎么看待变化？\n\n"
            "2\n00:00:01,000 --> 00:00:02,000\n我认为选择不是终点，\n\n"
            "3\n00:00:02,000 --> 00:00:03,000\n而是行动的开始。\n","utf-8")
        prefs = patch.object(ui,"PREFS",folder/"preferences.json")
        prefs.start()
        self.addCleanup(prefs.stop)
        warnings = patch.object(QMessageBox,"warning")
        self.warnings = warnings.start()
        self.addCleanup(warnings.stop)
        self.win = ui.Window()
        self.win.resize(880,620)
        self.win.show()
        self.app.processEvents()

    def tearDown(self):
        self.win.close()
        self.spin(lambda: not self.win.isVisible())
        self.app.processEvents()

    def test_desktop_edit_and_cue_picker(self):
        w = self.win
        w.load(self.video)
        self.spin(lambda: not w.task)
        self.warnings.assert_not_called()
        self.assertIs(w.pages.currentWidget(),w.editor)
        self.assertTrue(w._has_file())
        self.assertEqual(w.speaker.text(),HOST)
        self.assertTrue(w.viewer.player.isValid())
        w._toggle()
        self.assertEqual(w.viewer.player.state(),QMovie.MovieState.Paused)
        w._vote(True)
        self.assertTrue(w.taste)
        w._forget()
        self.assertFalse(w.taste)
        picker = ui.CuePicker(w.project,w.project.selection(2,3),w)
        picker.find("你怎么看待",True)
        self.assertEqual((picker.a.value(),picker.b.value()),(1,1))
        self.assertEqual([i.row() for i in picker.list.selectedIndexes()],[0])
        picker.close()
        w.start.setText("66:99")
        self.spin(lambda: w.message.isVisible())
        self.assertFalse(w.save_button.isEnabled())
        w._revert()
        self.assertTrue(w._has_file())
        w.text.setPlainText("第一行\n第二行\n第三行\n第四行")
        self.spin(lambda: not w.viewer.picture.isNull())
        self.assertIsNone(w.viewer.player)
        w.save()
        self.spin(lambda: not w.task)
        self.assertTrue(w._has_file())
        self.assertEqual(len(list(w.project.folder.glob("*.gif"))),2)
        self.assertEqual(len(w.saved[w._key(w.choice)][1][1]["rendered"]["rows"]),4)
        w.home()
        self.assertIs(w.pages.currentWidget(),w.welcome)
        self.warnings.assert_not_called()

    def test_close_during_analysis(self):
        w = self.win
        w.load(self.video)
        w.close()
        self.spin(lambda: not w.isVisible())
        self.warnings.assert_not_called()
        self.assertFalse(list(self.video.parent.rglob("*.gif")))


if __name__ == "__main__":
    unittest.main()
