"""Before sync, retry idle sessions registered by the wiki's start hook."""

import os
from pathlib import Path
import re
import subprocess
import sys
import time


def catch_up(vault):
    pending = vault / ".audit/pending-sessions"
    state = Path(os.getenv("LLM_WIKI_SESSION_STATE_ROOT", Path.home() / ".copilot/session-state"))
    now = time.time()
    failed = False
    for marker in pending.glob("*"):
        if not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_-]*", marker.name):
            continue
        session = state / marker.name
        try:
            if marker.is_symlink() or session.is_symlink() or not marker.is_file():
                continue
            registered = marker.stat().st_mtime
            sources = [session / "events.jsonl", *session.glob("checkpoints/[0-9]*.md")]
            latest = max((p.stat().st_mtime for p in sources if p.is_file()), default=0)
            idle = now - max(registered, latest)
            if idle < 3600:
                continue
            if not latest or not (session / "workspace.yaml").is_file():
                if idle > 7 * 86400:
                    marker.unlink(missing_ok=True)
                continue
            result = subprocess.run(
                [vault / ".scripts/autosave_copilot_session.sh", session],
                env=dict(os.environ, VAULT=str(vault), WIKI_CATCHUP="1"),
                timeout=60,
            )
            # Short sessions may still grow. Expire abandoned ones after a week.
            if result.returncode == 2 and idle <= 7 * 86400:
                continue
            if result.returncode not in (0, 2):
                raise RuntimeError(f"autosave exited {result.returncode}")
            if marker.exists() and marker.stat().st_mtime == registered:
                marker.unlink()
        except (OSError, RuntimeError, subprocess.TimeoutExpired) as exc:
            print(f"[catchup] {marker.name}: {exc}", file=sys.stderr)
            failed = True
    return int(failed)


if __name__ == "__main__":
    sys.exit(catch_up(Path(sys.argv[1]).resolve()))
