#!/usr/bin/env python3
"""Compare actually executed source-hashed Swift and Java trajectory CSVs. No fixture synthesis."""
from __future__ import annotations

import argparse
import csv
import datetime
import hashlib
import json
import math
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
FIELDS = ["stage", "step", "status", "x", "y", "vx", "vy", "elapsed", "sparkMask", "medal"]
FLOATS = ("x", "y", "vx", "vy", "elapsed")
INTEGERS = ("stage", "step", "sparkMask", "medal")
SCHEMA = "orbit-trajectory-csv-v1"


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def metadata(path, csv_path, implementation, expected_core, expected_stages=None):
    data = json.loads(Path(path).read_text())
    if data.get("schema") != SCHEMA or data.get("implementation") != implementation:
        raise ValueError("Wrong trajectory metadata schema or implementation: " + str(path))
    if data.get("csv_sha256") != sha(csv_path) or data.get("core_sha256") != expected_core:
        raise ValueError("CSV/core source hash mismatch: " + str(path))
    if expected_stages is not None and data.get("stages_sha256") != expected_stages:
        raise ValueError("Java stage source hash mismatch")
    if not isinstance(data.get("compiler"), str) or not data["compiler"].strip():
        raise ValueError("An actual compiler identity is required")
    if not isinstance(data.get("command"), list) or not data["command"] or not all(isinstance(x, str) for x in data["command"]):
        raise ValueError("An actual execution command is required")
    when = datetime.datetime.fromisoformat(str(data.get("executed_utc", "")).replace("Z", "+00:00"))
    if when.utcoffset() is None:
        raise ValueError("Execution timestamp must include timezone")
    return data


def read_rows(path):
    rows = []
    with Path(path).open(newline="") as stream:
        reader = csv.DictReader(stream)
        if reader.fieldnames != FIELDS:
            raise ValueError("Unexpected CSV columns: " + str(path))
        for row in reader:
            if set(row) != set(FIELDS) or any(value is None for value in row.values()):
                raise ValueError("Malformed CSV row")
            for key in INTEGERS:
                row[key] = int(row[key])
            for key in FLOATS:
                row[key] = float(row[key])
                if not math.isfinite(row[key]):
                    raise ValueError("Nonfinite numeric value in " + str(path))
            if row["status"] not in ("flying", "docked", "lost"):
                raise ValueError("Unknown flight status")
            rows.append(row)
    groups = {}
    order = []
    for row in rows:
        stage = row["stage"]
        if not 0 <= stage < 24 or not 0 <= row["sparkMask"] <= 7 or not 0 <= row["medal"] <= 3:
            raise ValueError("Out-of-range discrete trajectory field")
        if not order or order[-1] != stage:
            order.append(stage)
        groups.setdefault(stage, []).append(row)
    if order != list(range(24)):
        raise ValueError("Expected all 24 stages exactly once and in order")
    for stage, values in groups.items():
        if len(values) < 2 or values[0]["step"] != 0 or values[0]["status"] != "flying":
            raise ValueError("Missing initial sample for stage " + str(stage))
        if values[-1]["status"] != "docked" or values[-1]["sparkMask"] != 7 or values[-1]["medal"] != 3:
            raise ValueError("Missing complete authored solution for stage " + str(stage))
        for index, row in enumerate(values[1:], 1):
            increment = row["step"] - values[index - 1]["step"]
            if index < len(values) - 1:
                if increment != 6 or row["status"] != "flying":
                    raise ValueError("Unexpected intermediate sample cadence")
            elif not 1 <= increment <= 6:
                raise ValueError("Invalid exact terminal sample")
    return rows


def compare(swift_rows, java_rows, tolerance):
    failures = []
    maxima = {field: 0.0 for field in FLOATS}
    if len(swift_rows) != len(java_rows):
        failures.append({"field": "row_count", "swift": len(swift_rows), "java": len(java_rows)})
    for index in range(min(len(swift_rows), len(java_rows))):
        swift, java = swift_rows[index], java_rows[index]
        for key in INTEGERS + ("status",):
            if swift[key] != java[key]:
                if len(failures) < 30:
                    failures.append({"row": index, "stage": swift["stage"], "step": swift["step"], "field": key,
                                     "swift": swift[key], "java": java[key]})
        for key in FLOATS:
            difference = abs(swift[key] - java[key])
            maxima[key] = max(maxima[key], difference)
            if difference > tolerance and len(failures) < 30:
                failures.append({"row": index, "stage": swift["stage"], "step": swift["step"], "field": key,
                                 "swift": swift[key], "java": java[key], "absolute_error": difference})
    return failures, maxima


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--swift-csv", type=Path, required=True)
    parser.add_argument("--swift-metadata", type=Path, required=True)
    parser.add_argument("--java-csv", type=Path, required=True)
    parser.add_argument("--java-metadata", type=Path, required=True)
    parser.add_argument("--expected-swift-core-sha256", default=sha(ROOT / "provenance/Core/OrbitCore.swift"))
    parser.add_argument("--absolute-tolerance", type=float, default=1e-8)
    parser.add_argument("--report", type=Path)
    args = parser.parse_args()
    if not re.fullmatch(r"[0-9a-f]{64}", args.expected_swift_core_sha256):
        parser.error("Expected a lower-case 64-digit source SHA-256")
    if not math.isfinite(args.absolute_tolerance) or not 0 <= args.absolute_tolerance <= 1e-6:
        parser.error("Absolute tolerance must be finite and in 0...1e-6; default is 1e-8")
    report = {"schema": "orbit-trajectory-comparison-v1", "checked_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
              "absolute_tolerance": args.absolute_tolerance, "relative_tolerance": 0,
              "status": "failed", "limits": "Authored-route numerical parity only; not UI, Android runtime or device/performance acceptance."}
    try:
        source = ROOT / "src/com/salehalayed/orbitatelier"
        swift_meta = metadata(args.swift_metadata, args.swift_csv, "swift", args.expected_swift_core_sha256)
        java_meta = metadata(args.java_metadata, args.java_csv, "java", sha(source / "OrbitCore.java"), sha(source / "Stages.java"))
        swift_rows, java_rows = read_rows(args.swift_csv), read_rows(args.java_csv)
        failures, maxima = compare(swift_rows, java_rows, args.absolute_tolerance)
        report.update(status="passed" if not failures else "failed", swift_rows=len(swift_rows), java_rows=len(java_rows),
                      stages=24, discrete_fields="exact", max_absolute_error=maxima, failures=failures,
                      swift_metadata=swift_meta, java_metadata=java_meta,
                      comparator_sha256=sha(Path(__file__)))
    except (OSError, ValueError, KeyError) as error:
        report["error"] = str(error)
    if args.report:
        with args.report.open("x") as out:
            json.dump(report, out, indent=2); out.write("\n")
    print(json.dumps(report, indent=2))
    return 0 if report["status"] == "passed" else 1


if __name__ == "__main__":
    raise SystemExit(main())
