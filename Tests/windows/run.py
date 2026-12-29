"""Run from the repository root after the first Windows launch."""

import os
from pathlib import Path
import sys
import unittest

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[1]/"Windows"))
os.environ["QT_QPA_PLATFORM"] = "offscreen"
import runtime

if __name__ == "__main__":
    if sys.platform == "win32":
        runtime.install()
    runtime.activate()
    tests = unittest.defaultTestLoader.discover(str(HERE))
    result = unittest.TextTestRunner(verbosity=2).run(tests)
    sys.exit(not result.wasSuccessful())
