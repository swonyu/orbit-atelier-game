"""Lightweight subprocess/lock regressions. Never starts Xcode or a simulator."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

from qa_process import live_group_members, release_owned_lock, run_owned_command, stop_group, unrun_modes, write_json


class QAProcessTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="orbit-qa-helper-test-")
        self.root = Path(self.temporary.name)
        self.groups = []

    def tearDown(self):
        for pgid in self.groups:
            stop_group(pgid, term_grace=0.1, kill_grace=1)
        self.temporary.cleanup()

    def execute(self, program, timeout=2, on_start=None):
        def started(item):
            self.groups.append(item["pgid"])
            if on_start is not None:
                on_start(item)
        return run_owned_command([sys.executable, "-u", "-c", program],
            cwd=self.root, log=self.root / "command.log", timeout=timeout,
            on_start=started, term_grace=0.1, kill_grace=1)

    def stubborn_grandchild(self, parent_waits):
        child = """import os, signal, time
from pathlib import Path
signal.signal(signal.SIGTERM, signal.SIG_IGN)
Path('ready').write_text(str(os.getpid()))
time.sleep(30)
"""
        return """import subprocess, sys, time
from pathlib import Path
subprocess.Popen([sys.executable, '-u', '-c', %r])
deadline = time.monotonic() + 2
while not Path('ready').exists():
    if time.monotonic() > deadline: raise RuntimeError('child did not start')
    time.sleep(.01)
%s
""" % (child, "time.sleep(30)" if parent_waits else "print('leader exited normally')")

    def test_successful_command_has_a_clean_receipt(self):
        item = self.execute("print('ordinary output')")
        self.assertEqual(item["exit_code"], 0)
        self.assertFalse(item["timed_out"])
        self.assertTrue(item["cleanup"]["clean"])
        self.assertEqual((self.root / "command.log").read_text(), "ordinary output\n")

    def test_timeout_kills_grandchild_even_when_leader_exits_on_term(self):
        item = self.execute(self.stubborn_grandchild(parent_waits=True), timeout=0.5)
        self.assertTrue((self.root / "ready").exists())
        self.assertEqual(item["exit_code"], 124)
        self.assertTrue(item["timed_out"])
        self.assertIn("SIGTERM", item["cleanup"]["signals"])
        self.assertIn("SIGKILL", item["cleanup"]["signals"])
        self.assertEqual(live_group_members(item["pgid"]), [])

    def test_normal_leader_exit_does_not_hide_live_descendant(self):
        item = self.execute(self.stubborn_grandchild(parent_waits=False))
        self.assertEqual(item["exit_code"], 0)
        self.assertIn("SIGKILL", item["cleanup"]["signals"])
        self.assertTrue(item["cleanup"]["clean"])
        self.assertEqual(live_group_members(item["pgid"]), [])

    def test_receipt_failure_after_spawn_still_cleans_the_owned_group(self):
        def fail_after_spawn(item):
            raise OSError("deliberate receipt-write failure")
        with self.assertRaisesRegex(OSError, "receipt-write"):
            self.execute("import time; time.sleep(30)", on_start=fail_after_spawn)
        self.assertEqual(len(self.groups), 1)
        self.assertEqual(live_group_members(self.groups[0]), [])

    def test_cleanup_refuses_the_callers_own_group(self):
        with self.assertRaises(ValueError):
            live_group_members(os.getpgrp())
        result = stop_group(os.getpgrp())
        self.assertFalse(result["clean"])
        self.assertEqual(result["signals"], [])

    def test_reap_error_cannot_report_clean_completion(self):
        class FailedReap:
            def poll(self):
                return None

            def wait(self, timeout):
                raise subprocess.TimeoutExpired("synthetic owned child", timeout)

        with patch("qa_process.live_group_members", return_value=[]):
            result = stop_group(999999, FailedReap(), kill_grace=0.1)
        self.assertFalse(result["clean"])
        self.assertIn("TimeoutExpired", result["error"])

    def test_foreign_owner_and_owner_json_are_untouched(self):
        lock = self.root / "foreign.lock"
        lock.mkdir()
        (lock / "owner").write_text("another task")
        self.assertFalse(release_owned_lock(lock, "orbit", safe_to_release=True)["released"])
        self.assertEqual((lock / "owner").read_text(), "another task")
        (lock / "owner").unlink()
        (lock / "owner.json").write_text('{"owner":"another task"}')
        self.assertFalse(release_owned_lock(lock, "orbit", safe_to_release=True)["released"])
        self.assertTrue((lock / "owner.json").is_file())

    def test_own_lock_requires_clean_work_and_expected_contents(self):
        lock = self.root / "owned.lock"
        lock.mkdir()
        (lock / "owner").write_text("orbit")
        self.assertFalse(release_owned_lock(lock, "orbit", safe_to_release=False)["released"])
        self.assertEqual((lock / "owner").read_text(), "orbit")
        (lock / "unexpected").write_text("preserve")
        self.assertFalse(release_owned_lock(lock, "orbit", safe_to_release=True)["released"])
        (lock / "unexpected").unlink()
        self.assertTrue(release_owned_lock(lock, "orbit", safe_to_release=True)["released"])
        self.assertFalse(lock.exists())

    def test_started_timeout_is_not_reported_as_unrun(self):
        phases = [{"mode": "full", "started": "observed", "status": "timed_out"}]
        self.assertEqual(unrun_modes(["full", "small", "release"], phases), ["small", "release"])
        phases[0]["status"] = "interrupted"
        self.assertEqual(unrun_modes(["full", "small"], phases), ["small"])

    def test_atomic_receipt_replacement_keeps_valid_json(self):
        path = self.root / "report.json"
        write_json(path, {"status": "running"})
        write_json(path, {"status": "failed", "unrun_modes": ["small"]})
        self.assertEqual(json.loads(path.read_text())["status"], "failed")
        self.assertEqual(list(self.root.glob("*.tmp-*")), [])


if __name__ == "__main__":
    unittest.main(verbosity=2)
