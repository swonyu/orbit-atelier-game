#!/usr/bin/env python3
"""Run selected Orbit QA phases serially in one exactly owned Mac build slot."""
import datetime
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import time

from qa_process import now, release_owned_lock, run_owned_command, stop_group, unrun_modes, write_json
from qa_slot import validate_slot_receipt

ROOT = Path(__file__).resolve().parents[1]
BUILD = "4"
WORKSPACE = "5e2ff0092f08"
SIMULATOR_PREFIX = "OrbitAtelier-Continuation-" + WORKSPACE + "-"
MODES = sys.argv[1:]
if not MODES:
    raise SystemExit("Specify only the explicitly acknowledged QA phases; no automatic full matrix")
ALLOWED = {"full", "small", "large-text-small", "large-text", "medium",
           "large-text-medium", "release"}
if any(mode not in ALLOWED for mode in MODES) or len(set(MODES)) != len(MODES):
    raise SystemExit("Specify each known QA mode at most once")
STAMP = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
OUT = ROOT / "Evidence/ContinuationQA" / (STAMP + "-build" + BUILD + "-matrix")
OUT.mkdir(parents=True, exist_ok=False)
LOCK = Path("/tmp/dot-ios-build.lock")
OWNER = "task-5/orbitatelier\nmatrix-" + WORKSPACE + "-" + str(os.getpid())
report = {"status": "preflight", "started": now(), "build": BUILD, "pid": os.getpid(),
          "workspace": WORKSPACE,
          "scope": "Selected modes from the compact/medium/large iPhone simulator text-size matrix "
                   "and unsigned Release artifact checks. Physical-device acceptance remains separate.",
          "owner": OWNER, "wait_timeout_seconds": 0,
          "phase_timeout_seconds": 1500, "modes": MODES, "phases": [], "cleanup": []}
reserved = False
active = None
active_phase = None
baseline_source = None
cleanup_safe = True
slot_deadline = None
cleanup_reserve = 120


def save():
    write_json(OUT / "report.json", report)


def interrupted(signum, frame):
    raise KeyboardInterrupt("Matrix interrupted by signal " + str(signum))


def phase_report(phase):
    log = Path(phase["log"])
    line = next((line for line in log.read_text().splitlines() if line.startswith("QA_OUTPUT ")), None)
    if line is None:
        raise RuntimeError("Child report path was not established")
    path = Path(line.removeprefix("QA_OUTPUT ")).resolve() / "report.json"
    if not path.is_relative_to((ROOT / "Evidence/ContinuationQA").resolve()):
        raise RuntimeError("Child report escaped this project's evidence directory")
    child = json.loads(path.read_text())
    if child.get("parent_reservation") != OWNER or child.get("pid") != phase.get("pid"):
        raise RuntimeError("Child receipt does not prove this reservation and process")
    phase["report"] = str(path)
    return child


def cleanup_command(label, args, timeout):
    global cleanup_safe
    if slot_deadline is None:
        raise RuntimeError("No admitted native slot for cleanup")
    remaining = slot_deadline - time.monotonic() - 12
    if remaining <= 0:
        raise RuntimeError("Slot cleanup budget exhausted; lock retained for investigation")
    timeout = min(timeout, remaining)
    log = OUT / (label + ".log")

    def started(item):
        report["active_cleanup_command"] = dict(item, label=label)
        save()

    def finished(item):
        global cleanup_safe
        report["cleanup"].append(dict(item, label=label, log=str(log)))
        if item["cleanup"]["clean"]:
            report.pop("active_cleanup_command", None)
        else:
            cleanup_safe = False
        save()

    item = run_owned_command(args, cwd=ROOT, log=log, timeout=timeout,
                             on_start=started, on_finish=finished)
    if not item["cleanup"]["clean"]:
        raise RuntimeError(label + " cleanup group remains unresolved")
    return log.read_text(errors="replace"), item["exit_code"]


def cleanup_phase(phase, process=None):
    """Prove the phase, its recorded commands, and its owned simulator are idle."""
    clean = True
    if not phase.get("pid"):
        phase["owned_work_clean"] = not phase.get("spawn_pending", False)
        return phase["owned_work_clean"]
    if not phase.get("group_cleanup", {}).get("clean"):
        phase["group_cleanup"] = stop_group(phase["pid"], process, term_grace=15, kill_grace=5)
        clean = phase["group_cleanup"]["clean"]
    try:
        child = phase_report(phase)
        phase["child_cleanup_errors"] = child.get("cleanup_errors", [])
        # pending_command is persisted before spawn. A crash in the narrow
        # spawn-to-PID-receipt interval must retain the lock for investigation.
        if child.get("pending_command"):
            clean = False
            phase.setdefault("cleanup_errors", []).append("Unresolved command launch receipt")
        commands = child.get("unresolved_commands", []) + ([child["active_command"]]
                    if child.get("active_command") else [])
        seen = set()
        for command in commands:
            pgid = command.get("pgid")
            if pgid in seen:
                continue
            if not isinstance(pgid, int) or pgid != command.get("pid"):
                raise RuntimeError("Child command group identity was not established")
            seen.add(pgid)
            result = stop_group(pgid)
            phase.setdefault("command_group_cleanup", []).append(result)
            clean = clean and result["clean"]
        device = child.get("device")
        if device and not child.get("device_shutdown", False):
            if not device.get("name", "").startswith(SIMULATOR_PREFIX):
                raise RuntimeError("Simulator ownership was not established")
            label = "cleanup-" + str(phase["index"])
            original_size = child.get("content_size_before")
            restored = any(c["label"] == "content-size-restore" and c["exit_code"] == 0
                           for c in child.get("commands", []))
            if original_size and not restored and original_size not in ("unknown", "unsupported"):
                _, code = cleanup_command(label + "-text-size", ["xcrun", "simctl", "ui",
                    device["udid"], "content_size", original_size], 30)
                if code:
                    phase.setdefault("cleanup_errors", []).append("Original text size restoration failed")
            _, code = cleanup_command(label + "-shutdown",
                                      ["xcrun", "simctl", "shutdown", device["udid"]], 45)
            shutdown = code == 0
            if not shutdown:
                listing, code = cleanup_command(label + "-device-state",
                    ["xcrun", "simctl", "list", "devices", "-j"], 30)
                if code == 0:
                    matches = [entry for entries in json.loads(listing)["devices"].values()
                               for entry in entries if entry["udid"] == device["udid"]]
                    shutdown = len(matches) == 1 and matches[0]["state"] == "Shutdown"
            phase["fallback_device_shutdown"] = shutdown
            clean = clean and shutdown
        phase["owned_work_clean"] = clean
    except Exception as error:
        phase.setdefault("cleanup_errors", []).append(repr(error))
        clean = False
    return clean


try:
    for sig in (signal.SIGINT, signal.SIGTERM):
        signal.signal(sig, interrupted)
    save()
    print("MATRIX_OUTPUT", OUT, flush=True)
    slot = validate_slot_receipt(os.environ.get("ORBIT_QA_SLOT_RECEIPT"),
        workspace=WORKSPACE, project_root=ROOT, modes=MODES)
    slot_deadline = slot["deadline_monotonic"]
    cleanup_reserve = slot["cleanup_reserve_seconds"]
    report["slot_acknowledgment"] = slot
    try:
        LOCK.mkdir()
    except FileExistsError as error:
        raise RuntimeError("Shared build slot occupied; no waiter started") from error
    reserved = True
    (LOCK / "owner").write_text(OWNER)
    report["status"] = "running"
    report["acquired"] = now()
    save()
    print("MATRIX_BUILD_SLOT_ACQUIRED", flush=True)
    for index, mode in enumerate(MODES, 1):
        phase_deadline = slot_deadline - cleanup_reserve
        phase_timeout = min(1500, phase_deadline - time.monotonic())
        if phase_timeout < 180:
            raise RuntimeError("Insufficient acknowledged time remains; further phases stay unrun")
        log = OUT / (str(index) + "-" + mode + ".log")
        env = os.environ.copy()
        env["ORBIT_QA_SHARED_OWNER"] = OWNER
        env["ORBIT_QA_SHARED_PARENT"] = str(os.getpid())
        env["ORBIT_QA_SLOT_DEADLINE_MONOTONIC"] = str(phase_deadline)
        env.pop("ORBIT_QA_REGENERATE", None)
        if index == 1:
            env["ORBIT_QA_REGENERATE"] = "1"
        command = [sys.executable, "-u", str(ROOT / "tools/qa_continuation.py"), mode,
                   "build" + BUILD + "-matrix-" + mode]
        active_phase = {"index": index, "mode": mode, "started": now(), "status": "running",
                        "log": str(log), "command": command, "spawn_pending": True}
        report["phases"].append(active_phase)
        save()
        print("MATRIX_PHASE", mode, flush=True)
        with log.open("w") as stream:
            try:
                active = subprocess.Popen(command, cwd=ROOT, env=env, stdout=stream,
                                          stderr=subprocess.STDOUT, start_new_session=True)
            except OSError:
                active_phase["spawn_pending"] = False
                raise
            active_phase.update(pid=active.pid, pgid=active.pid, spawn_pending=False)
            save()
            try:
                code = active.wait(timeout=phase_timeout)
            except subprocess.TimeoutExpired as exc:
                active_phase["status"] = "timed_out"
                active_phase["finished"] = now()
                raise RuntimeError(mode + " phase exceeded its bounded timeout") from exc
        active_phase["exit_code"] = code
        child = phase_report(active_phase)
        active_phase["scope"] = child.get("scope")
        active_phase["test_selection"] = child.get("test_selection", [])
        active_phase["status"] = child.get("status", "failed")
        active_phase["validation_status"] = child.get("validation_status", active_phase["status"])
        active_phase["finished"] = now()
        phase_clean = cleanup_phase(active_phase, active)
        active = None
        save()
        if not phase_clean:
            raise RuntimeError(mode + " owned work cleanup could not be established")
        if code != 0 or child.get("status") != "passed":
            raise RuntimeError(mode + " failed; further phases remain unrun")
        if not child.get("source_unchanged_during_run"):
            raise RuntimeError("Source changed during " + mode)
        if baseline_source is None:
            baseline_source = child["source_after"]
        elif child.get("source_before") != baseline_source:
            raise RuntimeError("Source changed between QA phases")
        active_phase = None
    report["status"] = "passed"
except KeyboardInterrupt as error:
    report["status"] = "interrupted"
    report["error"] = str(error)
    if active_phase and active_phase["status"] == "running":
        active_phase["status"] = "interrupted"
except Exception as error:
    report["status"] = "failed" if reserved else "blocked"
    report["error"] = str(error)
    if active_phase and active_phase["status"] == "running":
        active_phase["status"] = "failed"
finally:
    # Cleanup is bounded and must reach its exact-owner release decision even
    # if another cancellation arrives while native descendants are stopping.
    for sig in (signal.SIGINT, signal.SIGTERM):
        signal.signal(sig, signal.SIG_IGN)
    report["validation_status"] = report["status"]
    if active_phase and not active_phase.get("owned_work_clean", False):
        try:
            cleanup_phase(active_phase, active)
        except Exception as error:
            cleanup_safe = False
            report.setdefault("cleanup_errors", []).append(repr(error))
    report["owned_work_clean"] = (cleanup_safe and not report.get("active_cleanup_command")
        and all(phase.get("owned_work_clean", False) for phase in report["phases"]))
    report["cleanup_complete"] = (report["owned_work_clean"]
        and not any(phase.get("cleanup_errors") or phase.get("child_cleanup_errors")
                    for phase in report["phases"]))
    if not report["cleanup_complete"]:
        report["status"] = "failed"
    report["finished"] = now()
    report["unrun_modes"] = unrun_modes(MODES, report["phases"])
    report["own_lock_released"] = False
    if reserved:
        release = release_owned_lock(LOCK, OWNER, safe_to_release=report["owned_work_clean"])
        report["lock_release"] = release
        report["own_lock_released"] = release["released"]
        if release["released"]:
            report["released"] = release["finished"]
            print("MATRIX_BUILD_SLOT_RELEASED", flush=True)
        else:
            report["status"] = "failed"
            report.setdefault("error", "Owned lock release was not established")
    try:
        save()
    except OSError as error:
        report["status"] = "failed"
        report["terminal_receipt_error"] = repr(error)
        print("MATRIX_TERMINAL_RECEIPT", json.dumps(report), flush=True)
    print("MATRIX_FINISHED", report["status"], OUT, flush=True)
sys.exit(0 if report["status"] == "passed" else 1)
