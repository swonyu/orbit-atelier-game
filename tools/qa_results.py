"""Pure acceptance checks for recorded test output; this module starts no tools."""
import re


class ResultError(ValueError):
    pass


def focus_method_catalog(project_root):
    """Match each current UI method to its XCTest class, excluding archived duplicates."""
    files = {"OrbitAtelierUITests.swift": "OrbitAtelierUITests",
             "OrbitAtelierLayoutTests.swift": "OrbitAtelierUITests",
             "OrbitAtelierRewardedUITests.swift": "OrbitAtelierRewardedUITests"}
    catalog = {}
    for filename, test_class in files.items():
        source = (project_root / "UITests" / filename).read_text()
        for method in re.findall(r"^\s*func (test\w+)\(", source, re.MULTILINE):
            if method in catalog:
                raise ResultError("Ambiguous focused UI test method: " + method)
            catalog[method] = "OrbitAtelierUITests/" + test_class + "/" + method
    return catalog


def validate_xcresult_summary(summary, expected):
    """A successful command alone does not prove that its selected tests ran."""
    if not isinstance(summary, dict) or type(expected) is not int or expected <= 0:
        raise ResultError("A nonempty expected selection and JSON test summary are required")
    keys = ("totalTestCount", "passedTests", "failedTests", "skippedTests")
    counts = {key: summary.get(key) for key in keys}
    if any(type(value) is not int or value < 0 for value in counts.values()):
        raise ResultError("Test summary is missing explicit nonnegative test counts")
    required = dict(totalTestCount=expected, passedTests=expected, failedTests=0, skippedTests=0)
    if counts != required:
        raise ResultError("Selected tests did not all pass without skips: " + str(counts)
                          + "; expected " + str(required))
    return counts


def validate_swift_test_log(log, expected):
    totals = re.findall(r"Executed (\d+) tests?, with (\d+) failures?", log)
    if not totals or tuple(map(int, totals[-1])) != (expected, 0):
        raise ResultError("Swift test output did not confirm all " + str(expected)
                          + " expected tests with zero failures")
    if re.search(r"\b[1-9]\d* (?:test[s]? )?skipped\b|Test Case .* skipped", log,
                 flags=re.IGNORECASE):
        raise ResultError("Swift test output includes skipped tests")
    return {"executed": expected, "failures": 0, "skipped": 0}


def validate_focus_methods(methods, known_methods):
    if not methods or len(set(methods)) != len(methods):
        raise ResultError("Focus selection must contain distinct test method names")
    unknown = sorted(set(methods) - set(known_methods))
    if unknown:
        raise ResultError("Focus selection contains unknown UI test methods: " + ", ".join(unknown))
    return len(methods)
