"""Entry point for the `r2-sync` console script.

The actual implementation lives in the bundled `run.sh`; this module only locates
it, points it at the `aws` executable installed alongside this package, and execs
bash. Keeping it this thin means `bash run.sh ...` from a checkout and the
installed `r2-sync` command run identical code.
"""

from __future__ import annotations

import os
import shutil
import signal
import sys
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent / "run.sh"


def main() -> int:
    bash = shutil.which("bash")
    if bash is None:
        print("Error: bash is required but was not found on PATH.", file=sys.stderr)
        return 1

    if not SCRIPT.is_file():
        print(f"Error: bundled script is missing: {SCRIPT}", file=sys.stderr)
        return 1

    env = dict(os.environ)
    # awscli is a dependency of this package, so `aws` lives in the same
    # environment we are running from. Hand the path to the script so it does not
    # have to fall back to `uv run` (which would require a project checkout).
    # Note: sys.prefix, not sys.executable — the latter is a symlink into the
    # real interpreter's directory, which is not where the scripts are.
    for candidate in (Path(sys.prefix) / "bin" / "aws", Path(sys.executable).parent / "aws"):
        if os.access(candidate, os.X_OK):
            env.setdefault("R2_SYNC_AWS", str(candidate))
            break

    # CPython ignores SIGPIPE and exec inherits that, which would turn
    # `r2-sync ls | head` into "write error: Broken pipe" noise from bash and
    # aws. Restore the default so we behave like any other shell command.
    signal.signal(signal.SIGPIPE, signal.SIG_DFL)

    os.execve(bash, [bash, str(SCRIPT), *sys.argv[1:]], env)


if __name__ == "__main__":
    raise SystemExit(main())
