"""Validate a real, bounded coordination receipt before any shared native work.

This module performs no build, device, process or lock action. The receipt must
record an actual coordinator acknowledgment; writing a template is not consent.
"""
from __future__ import annotations

import datetime as dt
import json
from pathlib import Path
import time


class SlotError(ValueError):
    pass


def _reference(value, field):
    if not isinstance(value, str) or not value.strip():
        raise SlotError(field + " requires a factual coordination reference")
    if value.strip().lower() in {"pending", "tbd", "requested", "example", "none"}:
        raise SlotError(field + " is a placeholder, not an acknowledgment")
    return value.strip()


def _instant(value, field):
    try:
        instant = dt.datetime.fromisoformat(value.replace("Z", "+00:00"))
    except (AttributeError, TypeError, ValueError) as error:
        raise SlotError(field + " requires an ISO timestamp with timezone") from error
    if instant.tzinfo is None:
        raise SlotError(field + " requires a timezone")
    return instant.astimezone(dt.timezone.utc)


def validate_slot_receipt(path, *, workspace, project_root, modes, at=None):
    if not path:
        raise SlotError("A current coordinator acknowledgment is required; no lock will be acquired")
    try:
        raw = Path(path).read_bytes()
        if len(raw) > 65536:
            raise SlotError("Coordination receipt is unexpectedly large")
        receipt = json.loads(raw)
    except (OSError, ValueError) as error:
        raise SlotError("Cannot read a valid coordination receipt: " + str(error)) from error
    if not isinstance(receipt, dict) or receipt.get("schema_version") != 1:
        raise SlotError("Unsupported coordination receipt schema")
    if receipt.get("status") != "acknowledged":
        raise SlotError("The build slot has not been acknowledged")
    if receipt.get("workspace") != workspace:
        raise SlotError("The slot belongs to a different continuation")
    if receipt.get("project_root") != str(Path(project_root).resolve()):
        raise SlotError("The slot does not cover this isolated project root")
    allowed = receipt.get("allowed_modes")
    if not isinstance(allowed, list) or not modes or any(mode not in allowed for mode in modes):
        raise SlotError("Requested phases are outside the acknowledged slot")
    prior = receipt.get("prior_reservation", {})
    if not isinstance(prior, dict) or prior.get("status") not in {"completed", "cancelled", "yielded", "superseded"}:
        raise SlotError("The previous shared reservation is unresolved")
    for field in ("slot_id", "coordinator", "acknowledgment_reference"):
        _reference(receipt.get(field), field)
    _reference(prior.get("reference"), "prior_reservation.reference")
    current = at or dt.datetime.now(dt.timezone.utc)
    if current.tzinfo is None:
        raise SlotError("Current time must be timezone-aware")
    start = _instant(receipt.get("window_start_utc"), "window_start_utc")
    end = _instant(receipt.get("window_end_utc"), "window_end_utc")
    if not start <= current < end:
        raise SlotError("The acknowledged build window is not currently open")
    maximum = receipt.get("max_seconds")
    if type(maximum) is not int or not 180 <= maximum <= 2700:
        raise SlotError("The entire batch must have a 180–2700 second maximum including cleanup")
    if (end - start).total_seconds() > maximum:
        raise SlotError("The acknowledged window exceeds the entire-batch maximum")
    seconds = min(maximum, (end - current).total_seconds())
    if seconds < 180:
        raise SlotError("Insufficient time remains for bounded work and cleanup")
    return {"receipt": receipt, "effective_seconds": seconds,
            "cleanup_reserve_seconds": 120,
            "deadline_monotonic": time.monotonic() + seconds,
            "admitted_at_utc": current.isoformat()}
