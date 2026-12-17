"""Host CLI rejection checks on byte-identical runner copies; no SDK is present."""
from pathlib import Path
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
IS_AFTERGLOW = (ROOT / "app/src/main/AndroidManifest.xml").is_file()


class PackagingAdmissionTests(unittest.TestCase):
    def reject(self, requested_receipt):
        with tempfile.TemporaryDirectory(prefix="android-admission-host-") as folder:
            project = Path(folder) / "Candidate"
            android = project / "Android"
            scripts = android / "tools"; scripts.mkdir(parents=True)
            gate_dir = project / ("Tools" if IS_AFTERGLOW else "tools"); gate_dir.mkdir()
            for name in ("build_android.py", "candidate_manifest.py", "qa_process.py"):
                source = ROOT / "tools" / name
                shutil.copyfile(source, scripts / name)
                self.assertEqual((scripts / name).read_bytes(), source.read_bytes())
            shutil.copyfile(ROOT.parent / gate_dir.name / "qa_slot.py", gate_dir / "qa_slot.py")
            command = [sys.executable, "-B", str(scripts / "build_android.py")]
            if IS_AFTERGLOW:
                command += ["--output", str(android / "forbidden-output")]
            else:
                command += ["unsigned-apk"]
            command += ["--debug-candidate", "--jdk-home", str(project / "no-jdk"),
                        "--sdk-root", str(project / "no-sdk")]
            if requested_receipt:
                receipt = project / "request.json"
                receipt.write_text('{"schema_version":1,"status":"requested_not_acknowledged"}')
                command += ["--slot-receipt", str(receipt)]
            env = os.environ.copy(); env["PYTHONDONTWRITEBYTECODE"] = "1"
            env["PATH"] = ""  # Only the absolute host Python executable is used.
            lock = Path("/tmp/dot-ios-build.lock")
            before_lock = lock.stat() if lock.exists() else None
            before_files = sorted(str(p.relative_to(project)) for p in project.rglob("*") if p.is_file())
            result = subprocess.run(command, cwd=android, env=env, capture_output=True, text=True, timeout=10)
            self.assertNotEqual(result.returncode, 0)
            required_message = "slot" if IS_AFTERGLOW and not requested_receipt else "acknowledg"
            self.assertIn(required_message, (result.stdout + result.stderr).lower())
            self.assertEqual(before_files, sorted(str(p.relative_to(project)) for p in project.rglob("*") if p.is_file()))
            self.assertFalse((android / "forbidden-output").exists())
            self.assertFalse((android / "Evidence").exists())
            after_lock = lock.stat() if lock.exists() else None
            self.assertEqual(None if before_lock is None else (before_lock.st_dev, before_lock.st_ino, before_lock.st_mtime_ns),
                             None if after_lock is None else (after_lock.st_dev, after_lock.st_ino, after_lock.st_mtime_ns))

    def test_missing_acknowledgment_rejects_before_output_or_tools(self):
        self.reject(False)

    def test_staged_request_is_not_a_native_acknowledgment(self):
        self.reject(True)


if __name__ == "__main__":
    unittest.main()
