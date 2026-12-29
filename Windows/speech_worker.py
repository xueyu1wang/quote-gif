"""Private child entry point for the speech recognizer."""

from dataclasses import asdict
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from runtime import activate

activate(speech=True)
from shiju.listen import listen


if __name__ == "__main__":
    result = listen(Path(sys.argv[1]), float(sys.argv[2]),
                    lambda fraction, _: print(f"%{fraction:.4f}", flush=True))
    sys.stdout.buffer.write(json.dumps([asdict(t) for t in result], ensure_ascii=False).encode("utf-8"))
