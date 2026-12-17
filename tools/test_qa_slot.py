"""Host-only regressions for native-slot admission; never launches native tools."""
import copy
import datetime as dt
import json
from pathlib import Path
import tempfile
import unittest

from qa_slot import SlotError, validate_slot_receipt


class SlotAdmissionTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name).resolve()
        self.path = self.root / "slot.json"
        self.now = dt.datetime(2026, 11, 15, 12, 0, tzinfo=dt.timezone.utc)
        self.receipt = {
            "schema_version": 1, "status": "acknowledged", "workspace": "fixture-owner",
            "project_root": str(self.root), "allowed_modes": ["focus"],
            "slot_id": "fixture-slot", "coordinator": "unit-test-fixture",
            "acknowledgment_reference": "Synthetic unit-test input; never a real scheduling receipt",
            "prior_reservation": {"status": "yielded", "reference": "Synthetic fixture only"},
            "window_start_utc": "2026-11-15T11:59:00Z",
            "window_end_utc": "2026-11-15T12:09:00Z", "max_seconds": 600,
        }

    def check(self, value=None, **overrides):
        self.path.write_text(json.dumps(value if value is not None else self.receipt))
        arguments = dict(workspace="fixture-owner", project_root=self.root, modes=["focus"], at=self.now)
        arguments.update(overrides)
        return validate_slot_receipt(self.path, **arguments)

    def test_valid_slot_keeps_remaining_window_and_cleanup_budget(self):
        result = self.check()
        self.assertEqual(result["effective_seconds"], 540)
        self.assertEqual(result["cleanup_reserve_seconds"], 120)

    def test_missing_receipt_is_not_permission(self):
        with self.assertRaises(SlotError):
            validate_slot_receipt(None, workspace="fixture-owner", project_root=self.root, modes=["focus"])

    def test_request_and_placeholder_are_not_acknowledgments(self):
        for field, value in (("status", "requested_not_acknowledged"), ("acknowledgment_reference", "pending")):
            candidate = copy.deepcopy(self.receipt); candidate[field] = value
            with self.subTest(field=field), self.assertRaises(SlotError): self.check(candidate)

    def test_wrong_owner_or_project_cannot_use_the_slot(self):
        for changes in ({"workspace": "old-editor"}, {"project_root": self.root / "another-copy"}):
            with self.subTest(changes=changes), self.assertRaises(SlotError): self.check(**changes)

    def test_unacknowledged_phase_cannot_expand_a_batch(self):
        with self.assertRaises(SlotError): self.check(modes=["focus", "release"])

    def test_unresolved_previous_reservation_stays_blocked(self):
        self.receipt["prior_reservation"] = {"status": "absent_lock", "reference": "No process found"}
        with self.assertRaises(SlotError): self.check()

    def test_future_expired_or_insufficient_window_stays_blocked(self):
        for current in (self.now - dt.timedelta(minutes=2), self.now + dt.timedelta(minutes=10),
                        self.now + dt.timedelta(minutes=8)):
            with self.subTest(current=current), self.assertRaises(SlotError): self.check(at=current)

    def test_timezone_is_required(self):
        self.receipt["window_end_utc"] = "2026-11-15T12:09:00"
        with self.assertRaises(SlotError): self.check()

    def test_long_window_cannot_reset_whole_batch_budget(self):
        self.receipt["window_end_utc"] = "2026-11-15T13:00:00Z"
        with self.assertRaises(SlotError): self.check()

    def test_noninteger_and_excessive_budgets_are_rejected(self):
        for maximum in (True, 600.0, 179, 2701):
            candidate = copy.deepcopy(self.receipt); candidate["max_seconds"] = maximum
            with self.subTest(maximum=maximum), self.assertRaises(SlotError): self.check(candidate)

    def test_malformed_json_is_rejected(self):
        self.path.write_text("{")
        with self.assertRaises(SlotError):
            validate_slot_receipt(self.path, workspace="fixture-owner", project_root=self.root, modes=["focus"])


if __name__ == "__main__":
    unittest.main()
