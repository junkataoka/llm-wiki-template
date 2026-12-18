"""Exercise the real start hook and pre-sync recovery in a throwaway wiki."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
import unittest


class CatchupTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.vault = self.root / "wiki"
        self.queue = self.vault / ".audit/pending-sessions"
        self.sessions = self.vault / "sessions"
        self.sessions.mkdir(parents=True)
        src = Path(__file__).resolve().parent.parent
        shutil.copytree(src / ".scripts", self.vault / ".scripts")
        shutil.copy(src / "AGENTS.md", self.vault)
        (self.vault / "templates").mkdir()
        shutil.copy(src / "templates/session.md", self.vault / "templates")
        self.env = dict(os.environ, HOME=str(self.root), LLM_WIKI_ROOT=str(self.vault),
                        LLM_WIKI_SESSION_STATE_ROOT=str(self.root / "state"),
                        LLM_WIKI_HOOKS_OFF="", LLM_WIKI_HOOK_DEBUG="0",
                        LLM_WIKI_HOOK_LOG=str(self.root / "hooks.log"),
                        GIT_AUTHOR_NAME="fixture", GIT_AUTHOR_EMAIL="f@x",
                        GIT_COMMITTER_NAME="fixture", GIT_COMMITTER_EMAIL="f@x",
                        GIT_CEILING_DIRECTORIES=str(self.root), MIN_PROMPTS="3")
        subprocess.run(["git", "init", "-q"], cwd=self.vault, env=self.env, check=True)

    def script(self, name, *args, sid="", **env):
        return subprocess.run([self.vault / ".scripts" / name, *args], cwd=self.root,
                              input=json.dumps({"sessionId": sid, "cwd": str(self.root)}),
                              env={**self.env, **env}, text=True, capture_output=True, check=True)

    def register(self, sid, count=3, active=False, **env):
        folder = self.root / "state" / sid
        folder.mkdir(parents=True)
        (folder / "workspace.yaml").write_text(f"id: {sid}\nname: {sid}\nrepository: org/other\n")
        events = folder / "events.jsonl"
        events.write_text('{"type":"user.message","data":{"content":"question"}}\n' * count)
        self.script("hook_session_start.sh", sid=sid, **env)
        old = time.time() - 7200
        for path in (self.queue / sid, events):
            if path.exists() and not (active and path == events):
                os.utime(path, (old, old))
        return folder

    def test_close_clears_only_its_own_marker(self):
        self.register("closing")
        self.register("other")
        self.script("hook_session_end.sh", sid="closing")
        deadline = time.monotonic() + 5
        while (self.queue / "closing").exists() and time.monotonic() < deadline:
            time.sleep(0.05)
        self.assertEqual([p.name for p in self.queue.iterdir()], ["other"])
        self.assertIn('session_id: "closing"', next(self.sessions.glob("*copilot*")).read_text())

    def test_sync(self):
        self.register("idle")
        self.register("active", active=True)
        self.register("short", count=2)
        self.register("disabled", LLM_WIKI_HOOKS_OFF="1")
        self.register("curated")
        (self.sessions / "manual.md").write_text('---\nsession_id: "curated"\n---\nKeep me\n')
        self.script("wiki_autocommit.sh", "--dry-run")
        self.assertEqual(list(self.sessions.glob("*copilot*")), [])
        self.script("wiki_autocommit.sh", "--no-push")
        notes = list(self.sessions.glob("*copilot*"))
        self.assertEqual(len(notes), 1)
        self.assertIn('session_id: "idle"', notes[0].read_text())
        self.assertIn('repo: "other"', notes[0].read_text())
        self.assertEqual({p.name for p in self.queue.iterdir()}, {"short", "active"})
        tracked = subprocess.check_output(["git", "ls-tree", "-r", "--name-only", "HEAD"],
                                          cwd=self.vault, env=self.env, text=True)
        self.assertIn(notes[0].name, tracked)
        self.script("wiki_autocommit.sh", "--no-push")
        self.assertEqual(list(self.sessions.glob("*copilot*")), notes)

    def test_failed_save_retries_checkpoint(self):
        folder = self.register("retry", count=0)
        checkpoint = folder / "checkpoints/001-example.md"
        checkpoint.parent.mkdir()
        checkpoint.write_text("Recovered decision")
        old = time.time() - 7200
        os.utime(checkpoint, (old, old))
        template = self.vault / "templates/session.md"
        template.rename(self.root / "saved")
        self.script("wiki_autocommit.sh", "--no-push")
        self.assertTrue((self.queue / "retry").exists())
        (self.root / "saved").rename(template)
        self.script("wiki_autocommit.sh", "--no-push")
        self.assertIn("Recovered decision", next(self.sessions.glob("*copilot*")).read_text())
        self.assertFalse((self.queue / "retry").exists())


if __name__ == "__main__":
    unittest.main()
