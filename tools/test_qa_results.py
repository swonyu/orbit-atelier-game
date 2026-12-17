"""Regression checks preventing zero, partial, failed or skipped test acceptance."""
import unittest
from pathlib import Path
from qa_results import ResultError, focus_method_catalog, validate_focus_methods, validate_swift_test_log, validate_xcresult_summary


class ResultAcceptanceTests(unittest.TestCase):
    def summary(self, total=59, passed=59, failed=0, skipped=0):
        return dict(totalTestCount=total, passedTests=passed, failedTests=failed, skippedTests=skipped)

    def test_complete_selection_is_accepted(self):
        self.assertEqual(validate_xcresult_summary(self.summary(), 59)["passedTests"], 59)

    def test_zero_and_partial_selection_are_rejected(self):
        for count in (0, 50, 58):
            with self.subTest(count=count), self.assertRaises(ResultError):
                validate_xcresult_summary(self.summary(count, count), 59)

    def test_failure_and_skip_are_rejected(self):
        for summary in (self.summary(passed=58, failed=1), self.summary(passed=58, skipped=1)):
            with self.subTest(summary=summary), self.assertRaises(ResultError):
                validate_xcresult_summary(summary, 59)

    def test_missing_and_malformed_counts_are_rejected(self):
        for key in self.summary():
            for bad_value in (None, "59", True, -1):
                value = self.summary(); value[key] = bad_value
                with self.subTest(key=key, value=bad_value), self.assertRaises(ResultError):
                    validate_xcresult_summary(value, 59)

    def test_swift_requires_final_complete_suite(self):
        log = "Executed 22 tests, with 0 failures\nExecuted 41 tests, with 0 failures"
        self.assertEqual(validate_swift_test_log(log, 41)["executed"], 41)
        for log in ("", "Executed 22 tests, with 0 failures", "Executed 41 tests, with 1 failure"):
            with self.subTest(log=log), self.assertRaises(ResultError):
                validate_swift_test_log(log, 41)

    def test_swift_skips_are_rejected(self):
        for prefix in ("1 skipped", "1 test skipped", "Test Case '-[Suite testExample]' skipped"):
            with self.subTest(prefix=prefix), self.assertRaises(ResultError):
                validate_swift_test_log(prefix + "\nExecuted 41 tests, with 0 failures", 41)

    def test_focus_requires_existing_distinct_methods(self):
        known = {"testCampaign", "testSettings"}
        self.assertEqual(validate_focus_methods(["testCampaign", "testSettings"], known), 2)
        for selection in ([], ["testCampaign", "testCampaign"], ["testCamapign"]):
            with self.subTest(selection=selection), self.assertRaises(ResultError):
                validate_focus_methods(selection, known)

    def test_actual_reward_methods_use_their_own_xctest_class(self):
        catalog = focus_method_catalog(Path(__file__).resolve().parents[1])
        self.assertEqual(len(catalog), 10)
        for method in ("testLocalRewardOptInCancelEarnAndRelaunch", "testDeniedAndOfflineLocalOffersDoNotGateOrdinaryPlay"):
            self.assertEqual(catalog[method], "OrbitAtelierUITests/OrbitAtelierRewardedUITests/" + method)
        self.assertEqual(validate_focus_methods(list(catalog), catalog), 10)


if __name__ == "__main__":
    unittest.main()
