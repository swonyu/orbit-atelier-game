"""Bounded process-group cleanup and exact-owner lock handling for Orbit QA.

These helpers never search for or terminate another task's process. Callers may
pass only process groups they created with start_new_session=True.
"""
from __future__ import annotations

import datetime
import json
import os
from pathlib import Path
import signal
import subprocess
import time


def now():
    return datetime.datetime.now().astimezone().isoformat()


def write_json(path, value):
    path = Path(path)
    temporary = path.with_name(path.name + ".tmp-" + str(os.getpid()))
    temporary.write_text(json.dumps(value, indent=2) + "\n")
    temporary.replace(path)


def live_group_members(pgid):
    """Return runnable/sleeping members; a zombie cannot do native build work."""
    if not isinstance(pgid, int) or pgid <= 1 or pgid == os.getpgrp():
        raise ValueError("Only a distinct, explicitly owned process group is allowed")
    result = subprocess.run(["ps", "-axo", "pid=,pgid=,stat="],
                            capture_output=True, text=True, timeout=3, check=True)
    members = []
    for row in result.stdout.splitlines():
        fields = row.split()
        if len(fields) >= 3 and int(fields[1]) == pgid and not fields[2].startswith("Z"):
            members.append(int(fields[0]))
    return members


def stop_group(pgid, process=None, term_grace=5, kill_grace=3):
    """Clean an owned group even when its leader has already exited."""
    receipt = {"pgid": pgid, "started": now(), "signals": [], "clean": False}
    try:
        if process is not None:
            process.poll()  # Reap a finished direct child before inspecting ps.
        members = live_group_members(pgid)
        receipt["initial_live_pids"] = members
        for sig, grace in ((signal.SIGTERM, term_grace), (signal.SIGKILL, kill_grace)):
            if not members:
                break
            try:
                os.killpg(pgid, sig)
                receipt["signals"].append(sig.name)
            except ProcessLookupError:
                pass
            deadline = time.monotonic() + grace
            while True:
                if process is not None:
                    process.poll()
                members = live_group_members(pgid)
                if not members or time.monotonic() >= deadline:
                    break
                time.sleep(0.05)
        receipt["remaining_live_pids"] = members
        receipt["clean"] = not members
        if process is not None and receipt["clean"]:
            # ps may see the leader as a zombie before poll() reaps it.
            process.wait(timeout=kill_grace)
    except Exception as error:
        receipt["clean"] = False
        receipt["error"] = repr(error)
    receipt["finished"] = now()
    return receipt


def run_owned_command(args, *, cwd, log, timeout, env=None,
                      on_start=None, on_finish=None, term_grace=5, kill_grace=3):
    """Run one isolated group; report cleanup before returning or rethrowing.

    on_start persists PID/PGID so an interrupted matrix can clean this exact
    command group. The command is always cleaned, including if a receipt write
    or cancellation interrupts waiting. Callers must check cleanup.clean.
    """
    start = time.monotonic()
    receipt = {"command": list(args), "started": now(), "exit_code": None,
               "timed_out": False, "cleanup": {"clean": True}}
    process = None
    try:
        with Path(log).open("w") as stream:
            process = subprocess.Popen(args, cwd=cwd, env=env, stdout=stream,
                                       stderr=subprocess.STDOUT, start_new_session=True)
            receipt.update(pid=process.pid, pgid=process.pid)
            if on_start is not None:
                on_start(dict(receipt))
            try:
                receipt["exit_code"] = process.wait(timeout=timeout)
            except subprocess.TimeoutExpired:
                receipt["exit_code"] = 124
                receipt["timed_out"] = True
                stream.write("\nQA command exceeded its bounded timeout.\n")
            finally:
                receipt["cleanup"] = stop_group(process.pid, process,
                                                 term_grace, kill_grace)
    except BaseException as error:
        receipt["error"] = repr(error)
        if process is not None and not receipt.get("cleanup", {}).get("finished"):
            receipt["cleanup"] = stop_group(process.pid, process, term_grace, kill_grace)
        raise
    finally:
        receipt["seconds"] = round(time.monotonic() - start, 2)
        receipt["finished"] = now()
        if on_finish is not None:
            on_finish(dict(receipt))
    return receipt


def release_owned_lock(lock, owner, *, safe_to_release):
    """Never remove an owner.json holder, an unexpected file, or another owner."""
    lock = Path(lock)
    receipt = {"released": False, "checked": now()}
    if not safe_to_release:
        receipt["reason"] = "Owned work cleanup was not established; lock retained"
        return receipt
    try:
        marker = lock / "owner"
        if not marker.is_file() or marker.read_text() != owner:
            receipt["reason"] = "Exact ownership not present; lock untouched"
            return receipt
        if {entry.name for entry in lock.iterdir()} != {"owner"}:
            receipt["reason"] = "Unexpected lock contents; lock untouched"
            return receipt
        marker.unlink()
        lock.rmdir()
        receipt.update(released=True, finished=now())
    except OSError as error:
        receipt["error"] = repr(error)
    return receipt


def unrun_modes(modes, phases):
    started = {phase["mode"] for phase in phases if phase.get("started")}
    return [mode for mode in modes if mode not in started]
