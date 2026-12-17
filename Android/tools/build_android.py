#!/usr/bin/env python3
"""Offline Java verification / unsigned APK packaging. Never installs, signs or starts devices."""
from __future__ import annotations

import argparse
import datetime
import hashlib
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import time
import uuid
import zipfile

from qa_process import now, release_owned_lock, run_owned_command, write_json
from candidate_manifest import prepare_manifest, resource_namespace_args, verify_badging

ROOT = Path(__file__).resolve().parents[1]
WORKSPACE = "5e2ff0092f08"
RELEASE_APPLICATION_ID = "com.salehalayed.orbitatelier.dev"
RESOURCE_NAMESPACE = "com.salehalayed.orbitatelier.dev"
LOCK = Path("/tmp/dot-ios-build.lock")
JAVA_PACKAGE = "com/salehalayed/orbitatelier"
CORE_NAMES = ("OrbitCore.java", "Stages.java", "GameModel.java", "SaveCodec.java", "SaveStore.java",
              "ViewportSizing.java", "RewardedCosmetic.java", "LocalRewardInventory.java")


def arguments():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("core-tests", "unsigned-apk"))
    parser.add_argument("--jdk-home", type=Path, help="Path to a JDK. Host checks also accept JAVA_HOME.")
    parser.add_argument("--sdk-root", type=Path, default=Path("/opt/homebrew/share/android-commandlinetools"))
    parser.add_argument("--slot-receipt", "--slot-ack", dest="slot_receipt", type=Path,
                        help="Required JSON file recording a real current coordinator acknowledgment; a note or template is insufficient.")
    parser.add_argument("--debug-candidate", action="store_true", help="Generate a separately identified, debuggable unsigned TEST candidate.")
    args = parser.parse_args()
    if args.jdk_home is None:
        home = os.environ.get("JAVA_HOME") if args.mode == "core-tests" else None
        args.jdk_home = Path(home or "/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home")
    args.jdk_home = args.jdk_home.resolve()
    return args


def main():
    args = arguments()
    slot = None
    if args.mode == "unsigned-apk":
        # Validate before creating output, acquiring locks or invoking native tools.
        sys.path.insert(0, str(ROOT.parent / "tools"))
        from qa_slot import SlotError, validate_slot_receipt
        try:
            slot = validate_slot_receipt(args.slot_receipt, workspace=WORKSPACE, project_root=ROOT.parent,
                                         modes=["android-debug-apk" if args.debug_candidate else "android-release-apk"])
        except SlotError as error:
            raise SystemExit("APK work blocked: " + str(error)) from error
    if args.mode == "core-tests" and args.debug_candidate:
        raise SystemExit("--debug-candidate applies only to unsigned-apk")
    stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S") + "-" + uuid.uuid4().hex[:6]
    out = ROOT / "Evidence" / "AndroidQA" / (stamp + "-" + args.mode)
    out.mkdir(parents=True, exist_ok=False)
    owner = "task-5/orbitatelier\nandroid-" + WORKSPACE + "-" + str(os.getpid()) + "-" + stamp
    report = {"mode": args.mode, "started": now(), "status": "preflight", "commands": [], "source_sha256": {},
              "coordinator_receipt_path": str(args.slot_receipt) if args.slot_receipt else None,
              "coordinator_slot": slot, "debug_candidate": args.debug_candidate,
              "limits": "Desktop Java tests or unsigned packaging only. No installation, Android runtime, physical-device, accessibility or frame-rate acceptance."}
    held = False
    clean = True
    sdk = args.sdk_root
    build_tools = sdk / "build-tools/36.0.0"
    android_jar = sdk / "platforms/android-36/android.jar"
    lambda_stubs = build_tools / "core-lambda-stubs.jar"
    java = args.jdk_home / "bin/java"
    javac = args.jdk_home / "bin/javac"
    env = os.environ.copy()
    # Tool-scoped Java configuration; no shell profile or system setting is changed.
    env["JAVA_HOME"] = str(args.jdk_home)

    def save():
        write_json(out / "report.json", report)

    def run(label, command, timeout=30):
        nonlocal clean
        if slot is not None:
            remaining = slot["deadline_monotonic"] - time.monotonic() - slot["cleanup_reserve_seconds"]
            if remaining <= 0:
                raise RuntimeError("Acknowledged native work budget ended; cleanup reserve retained.")
            timeout = min(timeout, remaining)
        log = out / (label + ".log")

        def started(receipt):
            report["active_command"] = dict(receipt, label=label)
            save()

        def finished(receipt):
            nonlocal clean
            receipt.update(label=label, log=str(log))
            report["commands"].append(receipt)
            clean = clean and receipt["cleanup"]["clean"]
            if receipt["cleanup"]["clean"]:
                report["active_command"] = None
            save()

        receipt = run_owned_command([str(x) for x in command], cwd=ROOT, log=log, timeout=timeout,
                                    env=env, on_start=started, on_finish=finished, term_grace=3, kill_grace=2)
        if receipt["exit_code"] != 0 or not receipt["cleanup"]["clean"]:
            raise RuntimeError(label + " failed; inspect " + str(log))
        print("PASSED", label, flush=True)
        return log.read_text(errors="replace")

    def interrupted(signum, frame):
        raise KeyboardInterrupt("Interrupted by signal " + str(signum))

    try:
        for sig in (signal.SIGINT, signal.SIGTERM):
            signal.signal(sig, interrupted)
        for tool in (java, javac):
            if not tool.is_file():
                raise RuntimeError("Required local Java tool missing: " + str(tool))
        if args.mode == "unsigned-apk":
            for tool in (android_jar, lambda_stubs, build_tools / "aapt2", build_tools / "d8", build_tools / "zipalign"):
                if not tool.is_file():
                    raise RuntimeError("Required installed Android tool missing: " + str(tool))
            # Immediate atomic acquisition only; never starts a waiter or assumes queue order.
            if slot["deadline_monotonic"] - time.monotonic() <= slot["cleanup_reserve_seconds"]:
                raise RuntimeError("No acknowledged work time remains before cleanup.")
            LOCK.mkdir()
            held = True
            (LOCK / "owner").write_text(owner)
            report["lock_owner"] = owner
        else:
            rows = subprocess.run(["ps", "-axo", "pid=,comm="], capture_output=True, text=True, timeout=3, check=True).stdout.splitlines()
            names = {"xcodebuild", "swift-frontend", "swiftc", "clang", "clang++", "javac", "gradle", "kotlinc"}
            busy = [row for row in rows if row.split(None, 1) and Path(row.split(None, 1)[-1]).name in names]
            if busy:
                raise RuntimeError("Another compiler/build is active; lightweight verification deferred.")
            os.nice(10)
        sources = sorted(p for p in (ROOT / "src").rglob("*.java"))
        tracked = sources + sorted((ROOT / "res").rglob("*")) + [ROOT / "AndroidManifest.xml"]
        tracked += sorted((ROOT / "tests").rglob("*.java")) + sorted((ROOT / "tools").glob("*.py"))
        report["source_sha256"] = {str(p.relative_to(ROOT)): hashlib.sha256(p.read_bytes()).hexdigest()
                                   for p in tracked if p.is_file()}
        report["status"] = "running"
        save()
        run("java-version", [java, "-version"], 5)
        classes = out / "classes"
        classes.mkdir()
        if args.mode == "core-tests":
            core = [ROOT / "src" / JAVA_PACKAGE / name for name in CORE_NAMES]
            tests = [ROOT / "tests" / JAVA_PACKAGE / name for name in ("CoreTests.java", "CandidateTests.java")]
            # Newer JDKs warn about the Java 8 target. Keep source warnings fatal.
            run("core-compile", [javac, "--release", "8", "-Xlint:all,-options", "-Werror", "-d", classes, *core, *tests], 15)
            result = run("core-tests", [java, "-cp", classes, "com.salehalayed.orbitatelier.CoreTests"], 10)
            final = [line for line in result.splitlines() if line.startswith("RESULT ")]
            if len(final) != 1:
                raise RuntimeError("Core regression suite did not emit exactly one terminal result")
            report["test_result"] = final[0]
            candidate = run("candidate-tests", [java, "-cp", classes, "com.salehalayed.orbitatelier.CandidateTests"], 10)
            final_candidate = [line for line in candidate.splitlines() if line.startswith("RESULT ")]
            if len(final_candidate) != 1:
                raise RuntimeError("Candidate suite did not emit exactly one terminal result")
            report["candidate_test_result"] = final_candidate[0]
        else:
            manifest_tree, identity = prepare_manifest((ROOT / "AndroidManifest.xml").read_bytes(),
                release_id=RELEASE_APPLICATION_ID, resource_namespace=RESOURCE_NAMESPACE,
                workspace=WORKSPACE, debug=args.debug_candidate, test_label="Orbit (Isolated Test)")
            report["candidate_identity"] = identity
            compiled_manifest = out / "AndroidManifest.xml"
            manifest_tree.write(compiled_manifest, encoding="utf-8", xml_declaration=True)
            report["packaged_manifest_sha256"] = hashlib.sha256(compiled_manifest.read_bytes()).hexdigest()
            generated = out / "generated"
            generated.mkdir()
            resources = out / "resources.zip"
            package = out / "resources.ap_"
            run("resources-compile", [build_tools / "aapt2", "compile", "--dir", ROOT / "res", "-o", resources], 30)
            run("resources-link", [build_tools / "aapt2", "link", "--manifest", compiled_manifest,
                "-I", android_jar, "--java", generated, *resource_namespace_args(identity),
                "--min-sdk-version", "26", "--target-sdk-version", "36",
                "-o", package, resources], 30)
            run("app-compile", [javac, "-source", "8", "-target", "8", "-Xlint:all,-options", "-bootclasspath", str(lambda_stubs) + os.pathsep + str(android_jar),
                "-d", classes, *sources, *sorted(generated.rglob("*.java"))], 45)
            class_jar = out / "classes.jar"
            with zipfile.ZipFile(class_jar, "w", zipfile.ZIP_DEFLATED) as archive:
                for path in sorted(classes.rglob("*.class")):
                    archive.writestr(str(path.relative_to(classes)), path.read_bytes())
            dex = out / "dex"
            dex.mkdir()
            run("dex", [build_tools / "d8", "--lib", android_jar, "--min-api", "26", "--output", dex, class_jar], 45)
            unaligned = out / "OrbitAtelier-unaligned-unsigned.apk"
            with zipfile.ZipFile(package) as base, zipfile.ZipFile(unaligned, "w", zipfile.ZIP_DEFLATED) as result:
                for entry in base.infolist():
                    result.writestr(entry, base.read(entry))
                for path in sorted(dex.glob("*.dex")):
                    result.writestr(path.name, path.read_bytes())
            apk = out / ("OrbitAtelier-test-unsigned.apk" if args.debug_candidate else "OrbitAtelier-release-unsigned.apk")
            run("zipalign", [build_tools / "zipalign", "-P", "16", "-f", "4", unaligned, apk], 15)
            run("alignment-verify", [build_tools / "zipalign", "-c", "-P", "16", "4", apk], 10)
            badging = run("manifest-verify", [build_tools / "aapt2", "dump", "badging", apk], 10)
            report["verified_package_identity"] = verify_badging(badging, identity)
            report["unsigned_apk"] = {"path": str(apk), "sha256": hashlib.sha256(apk.read_bytes()).hexdigest(),
                                      "bytes": apk.stat().st_size, "application_id": identity["application_id"]}
            report["installed"] = False
            report["signed"] = False
        after = {name: hashlib.sha256((ROOT / name).read_bytes()).hexdigest() for name in report["source_sha256"]}
        if after != report["source_sha256"]:
            raise RuntimeError("Source changed during validation; candidate is not accepted")
        report["status"] = "passed"
    except BaseException as error:
        report["status"] = "failed"
        report["error"] = repr(error)
    finally:
        if held:
            report["lock_release"] = release_owned_lock(LOCK, owner, safe_to_release=clean)
            if not report["lock_release"]["released"]:
                report["status"] = "cleanup-unresolved"
        report["finished"] = now()
        save()
        print(json.dumps({"status": report["status"], "report": str(out / "report.json")}), flush=True)
    return 0 if report["status"] == "passed" else 1


if __name__ == "__main__":
    raise SystemExit(main())
