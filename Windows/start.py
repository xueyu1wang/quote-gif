"""Entrypoint for the isolated embedded CPython runtime and developer builds."""

from pathlib import Path
import sys

# The Windows embeddable distribution deliberately ignores PYTHONPATH and
# the location of the invoked .py script. Do not change the system PATH.
sys.path.insert(0, str(Path(__file__).resolve().parent))
import runtime


def main():
    try:
        if sys.platform == "win32" and not any(a in sys.argv[1:] for a in ("--help","-h")):
            runtime.install()
        runtime.activate()
        from shiju.cli import run
        return run(sys.argv[1:])
    except KeyboardInterrupt:
        print("已取消。", file=sys.stderr)
        return 130
    except Exception as exc:
        print(f"拾句未能启动。{exc}", file=sys.stderr)
        if "--self-test" in sys.argv:
            import traceback
            traceback.print_exc()
        return 1


if __name__ == "__main__":
    sys.exit(main())
