#!/usr/bin/env python3
"""Run private Orbit Atelier QA with the shared Mac build reservation."""
import datetime
import hashlib
import json
import os
import signal
from pathlib import Path
import subprocess
import sys
import time
from qa_process import now, release_owned_lock, run_owned_command, write_json
from qa_slot import validate_slot_receipt
from qa_results import focus_method_catalog, validate_focus_methods, validate_swift_test_log, validate_xcresult_summary

ROOT = Path(__file__).resolve().parents[1]
WORKSPACE = "5e2ff0092f08"
SIMULATOR_PREFIX = "OrbitAtelier-Continuation-" + WORKSPACE + "-"
SIMULATOR_DERIVED_DATA = ROOT / "DerivedData" / ("Continuation-" + WORKSPACE)
RELEASE_DERIVED_DATA = ROOT / "DerivedData" / ("ReleaseEvidence-" + WORKSPACE)
MODE = sys.argv[1] if len(sys.argv) > 1 else "full"
SCOPES = {
    "full": "Large iPhone simulator, standard text: Core rules, model tests and UI flows/campaign, "
            "excluding the maximum-text-only touch case.",
    "focus": "Large iPhone simulator, standard text: explicitly selected UI methods.",
    "small": "Compact iPhone simulator, standard text: model tests and selected UI/accessibility flows.",
    "medium": "Medium iPhone simulator, standard text: full campaign, touch, readability, onboarding, "
              "reset, settings persistence and background recovery.",
    "large-text-small": "Compact iPhone simulator, maximum accessibility text: touch/scroll/retry "
                        "and ready/atlas/settings/privacy accessibility.",
    "large-text-medium": "Medium iPhone simulator, maximum accessibility text: touch/scroll/retry "
                         "and ready/atlas/settings/privacy accessibility.",
    "large-text": "Large iPhone simulator, maximum accessibility text: touch/scroll/retry "
                  "and ready/atlas/settings/privacy accessibility.",
    "release": "Unsigned iPhone Release build, artifact policy audit and Mac Core benchmark; "
               "physical-device inventory only, not hardware acceptance.",
}
if MODE not in SCOPES:
    raise SystemExit("Unknown QA mode: " + MODE)
EXPECTED_TESTS = {"full": 65, "small": 61, "medium": 7,
                  "large-text-small": 2, "large-text-medium": 2, "large-text": 2}
if MODE == "focus":
    focus_catalog = focus_method_catalog(ROOT)
    EXPECTED_TESTS[MODE] = validate_focus_methods(sys.argv[3:], focus_catalog)
LABEL = sys.argv[2] if len(sys.argv) > 2 else MODE
STAMP = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
OUT = ROOT / "Evidence" / "ContinuationQA" / (STAMP + "-" + LABEL)
OUT.mkdir(parents=True, exist_ok=False)
LOCK = Path("/tmp/dot-ios-build.lock")
OWNER = "task-5/orbitatelier\ncontinuation-" + WORKSPACE + "-" + str(os.getpid())
report = {"mode": MODE, "started": now(), "pid": os.getpid(), "owner": OWNER,
          "workspace": WORKSPACE, "scope": SCOPES[MODE],
          "status": "preflight", "commands": [], "active_command": None,
          "pending_command": None, "unresolved_commands": []}
device = None
reserved = False
owns_lock = False
content_size = None
owned_commands_clean = True
slot_deadline = None
cleanup_reserve = 120
in_cleanup = False


def save():
    write_json(OUT / "report.json", report)


def run(label, args, timeout=120, check=True, env=None):
    global owned_commands_clean
    if slot_deadline is None:
        raise RuntimeError("No admitted native build slot")
    remaining = slot_deadline - time.monotonic() - (12 if in_cleanup else cleanup_reserve + 12)
    if remaining <= 0:
        raise RuntimeError("Acknowledged slot budget exhausted; no new command launched")
    timeout = min(timeout, remaining)
    log = OUT / (label + ".log")
    print("START", label, flush=True)
    report["pending_command"] = {"label": label, "command": args, "started": now()}
    try:
        save()
    except Exception:
        report["pending_command"] = None  # Spawn has not happened.
        raise

    def started(item):
        report["active_command"] = dict(item, label=label, log=str(log))
        report["pending_command"] = None
        save()

    def finished(item):
        global owned_commands_clean
        item.update(label=label, log=str(log))
        report["commands"].append(item)
        report["pending_command"] = None
        if item["cleanup"]["clean"]:
            report["active_command"] = None
        else:
            owned_commands_clean = False
            report["active_command"] = item
            report["unresolved_commands"].append(item)
        save()
        print(json.dumps(item), flush=True)

    item = run_owned_command(args, cwd=ROOT, log=log, timeout=timeout, env=env,
                             on_start=started, on_finish=finished)
    if not item["cleanup"]["clean"]:
        raise RuntimeError(label + " left an owned process group unresolved")
    code = item["exit_code"]
    if code and check:
        raise RuntimeError(label + " failed with exit " + str(code))
    return log.read_text(errors="replace"), code


def interrupted(signum, frame):
    raise KeyboardInterrupt("QA interrupted by signal " + str(signum))


def source_hashes():
    paths = []
    for folder in ("Sources", "Core", "AppTests", "UITests", "Tests", "Assets.xcassets"):
        paths += [p for p in (ROOT / folder).rglob("*") if p.is_file()]
    paths += [ROOT / "project.yml", ROOT / "Package.swift", ROOT / "OrbitAtelier.xcodeproj/project.pbxproj"]
    paths += list((ROOT / "OrbitAtelier.xcodeproj/xcshareddata/xcschemes").glob("*.xcscheme"))
    paths += list((ROOT / "tools").glob("qa_*.py"))
    paths += [ROOT / "tools/benchmark_core.sh", ROOT / "tools/verify.sh"]
    return {str(p.relative_to(ROOT)): hashlib.sha256(p.read_bytes()).hexdigest()
            for p in sorted(paths)}


try:
    for sig in (signal.SIGINT, signal.SIGTERM):
        signal.signal(sig, interrupted)
    save()
    print("QA_OUTPUT", OUT, flush=True)
    slot = validate_slot_receipt(os.environ.get("ORBIT_QA_SLOT_RECEIPT"),
        workspace=WORKSPACE, project_root=ROOT, modes=[MODE])
    slot_deadline = slot["deadline_monotonic"]
    cleanup_reserve = slot["cleanup_reserve_seconds"]
    report["slot_acknowledgment"] = slot
    shared_owner = os.environ.get("ORBIT_QA_SHARED_OWNER")
    shared_parent = os.environ.get("ORBIT_QA_SHARED_PARENT")
    if shared_owner is not None or shared_parent is not None:
        if (shared_parent != str(os.getppid()) or not shared_owner
                or not (LOCK / "owner").exists()
                or (LOCK / "owner").read_text() != shared_owner):
            raise RuntimeError("Parent QA reservation is not valid")
        reserved = True
        report["parent_reservation"] = shared_owner
        inherited_deadline = os.environ.get("ORBIT_QA_SLOT_DEADLINE_MONOTONIC")
        if not inherited_deadline:
            raise RuntimeError("Parent slot deadline missing")
        slot_deadline = min(slot_deadline, float(inherited_deadline))
    else:
        try:
            LOCK.mkdir()
        except FileExistsError as error:
            raise RuntimeError("Shared iOS build slot occupied; no waiter started") from error
        reserved = True
        owns_lock = True
        (LOCK / "owner").write_text(OWNER)
    report["status"] = "running"
    report["acquired"] = now()
    if os.environ.get("ORBIT_QA_REGENERATE") == "1":
        run("xcodegen", ["xcodegen", "generate"], 60)
    report["source_before"] = source_hashes()
    save()
    print("BUILD_SLOT_ACQUIRED", flush=True)

    if MODE == "full":
        env = os.environ.copy()
        env["CLANG_MODULE_CACHE_PATH"] = str(ROOT / (".rules-module-cache-continuation-" + WORKSPACE))
        env["SWIFTPM_MODULECACHE_OVERRIDE"] = env["CLANG_MODULE_CACHE_PATH"]
        rules_log, _ = run("rules", ["swift", "test", "--scratch-path", str(ROOT / (".build-rules-continuation-" + WORKSPACE)),
                      "--cache-path", str(ROOT / (".rules-cache-continuation-" + WORKSPACE))], 180, env=env)
        report["rules_result"] = validate_swift_test_log(rules_log, 45)
        save()

    if MODE == "release":
        report["derived_data"] = str(RELEASE_DERIVED_DATA)
        run("release-device-build", ["xcodebuild", "-project", "OrbitAtelier.xcodeproj",
            "-scheme", "OrbitAtelier", "-configuration", "Release", "-sdk", "iphoneos",
            "-destination", "generic/platform=iOS", "-derivedDataPath", str(RELEASE_DERIVED_DATA),
            "CODE_SIGNING_ALLOWED=NO", "build"], 900)
        run("core-benchmark", ["bash", str(ROOT / "tools/benchmark_core.sh"), str(ROOT),
            str(OUT / "core-benchmark.json"), "200", "10"], 240)
        app = RELEASE_DERIVED_DATA / "Build/Products/Release-iphoneos/OrbitAtelier.app"
        import plistlib
        info = plistlib.loads((app / "Info.plist").read_bytes())
        privacy = plistlib.loads((app / "PrivacyInfo.xcprivacy").read_bytes())
        binary = app / info["CFBundleExecutable"]
        report["binary_audit"] = {"path": str(app), "info": {key: info.get(key) for key in (
            "CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion", "MinimumOSVersion",
            "UIDeviceFamily", "CFBundleIcons", "UISupportedInterfaceOrientations", "ITSAppUsesNonExemptEncryption")},
            "privacy_manifest": privacy,
            "executable_sha256": hashlib.sha256(binary.read_bytes()).hexdigest(),
            "privacy_sha256": hashlib.sha256((app / "PrivacyInfo.xcprivacy").read_bytes()).hexdigest(),
            "embedded_provisioning_profile": (app / "embedded.mobileprovision").exists()}
        assert info.get("UIDeviceFamily") == [1], "Release app must target iPhone only"
        assert privacy.get("NSPrivacyTracking") is False, "Tracking declaration changed"
        assert privacy.get("NSPrivacyTrackingDomains") == [], "Tracking domains changed"
        assert privacy.get("NSPrivacyCollectedDataTypes") == [], "Collected data declaration changed"
        assert privacy.get("NSPrivacyAccessedAPITypes") == [{
            "NSPrivacyAccessedAPIType": "NSPrivacyAccessedAPICategoryUserDefaults",
            "NSPrivacyAccessedAPITypeReasons": ["CA92.1"]
        }], "Required-reason API declaration changed"
        benchmark = json.loads((OUT / "core-benchmark.json").read_text())
        report["benchmark_source_matches"] = (
            benchmark.get("source", {}).get("core_sha256") == report["source_before"]["Core/OrbitCore.swift"])
        assert report["benchmark_source_matches"], "Benchmark must match the captured physics source"
        executable = binary.read_bytes()
        forbidden_markers = [b"ca-app-pub-", b"startLocalRewardedPreview",
                             b"completeLocalRewardedPreview", b"-ui-rewarded-mock"]
        report["production_ad_boundary"] = {
            "google_application_id_absent": "GADApplicationIdentifier" not in info,
            "tracking_purpose_absent": "NSUserTrackingUsageDescription" not in info,
            "live_and_debug_markers_absent": all(marker not in executable for marker in forbidden_markers),
            "scope": "SDK-free, production-disabled candidate; no real AdMob/UMP integration is accepted by this check"
        }
        assert all(value for key, value in report["production_ad_boundary"].items()
                   if key != "scope"), "Production ad boundary changed"
        run("linked-frameworks", ["otool", "-L", str(binary)], 30)
        run("code-signature", ["codesign", "-dvv", str(app)], 30, check=False)
        run("physical-device-inventory", ["xcrun", "devicectl", "list", "devices", "--json-output",
            str(OUT / "physical-devices.json")], 45, check=False)
        report["status"] = "passed"
    else:
        small = MODE in ("small", "large-text-small")
        medium = MODE in ("medium", "large-text-medium")
        suffix = "Small" if small else "Medium" if medium else "Large"
        kind = ("iPhone-SE-3rd-generation" if small else "iPhone-17-Pro" if medium else "iPhone-18-Pro-Max")
        runtime = "iOS-26-5" if small or medium else "iOS-27-0"
        name = SIMULATOR_PREFIX + suffix
        listing, _ = run("simulator-list", ["xcrun", "simctl", "list", "devices", "-j"], 30)
        devices = json.loads(listing)["devices"].get("com.apple.CoreSimulator.SimRuntime." + runtime, [])
        existing = next((d for d in devices if d["name"] == name), None)
        if existing:
            device = existing["udid"]
        else:
            device, _ = run("simulator-create", ["xcrun", "simctl", "create", name,
                             "com.apple.CoreSimulator.SimDeviceType." + kind,
                             "com.apple.CoreSimulator.SimRuntime." + runtime], 60)
            device = device.strip()
        report["device"] = {"udid": device, "name": name, "type": kind, "runtime": runtime,
                            "size_class": suffix.lower(), "environment": "iOS Simulator"}
        report["derived_data"] = str(SIMULATOR_DERIVED_DATA)
        save()
        if not existing or existing.get("state") != "Booted":
            run("simulator-boot", ["xcrun", "simctl", "boot", device], 60)
        run("simulator-bootstatus", ["xcrun", "simctl", "bootstatus", device, "-b"], 300)
    
        original_size, _ = run("content-size-before", ["xcrun", "simctl", "ui", device, "content_size"], 30)
        content_size = original_size.strip()
        report["content_size_before"] = content_size
        save()
        desired_size = "accessibility-extra-extra-extra-large" if MODE.startswith("large-text") else "large"
        report["content_size_requested"] = desired_size
        run("content-size-set", ["xcrun", "simctl", "ui", device, "content_size", desired_size], 30)
        run("content-size-verified", ["xcrun", "simctl", "ui", device, "content_size"], 30)
    
        bundle = OUT / "Tests.xcresult"
        command = ["xcodebuild", "test", "-project", "OrbitAtelier.xcodeproj", "-scheme", "OrbitAtelier",
                   "-destination", "platform=iOS Simulator,id=" + device,
                   "-destination-timeout", "120", "-derivedDataPath", str(SIMULATOR_DERIVED_DATA),
                   "-resultBundlePath", str(bundle), "-parallel-testing-enabled", "NO",
                   "-test-timeouts-enabled", "YES", "-maximum-test-execution-time-allowance", "600",
                   "-default-test-execution-time-allowance", "300", "-collect-test-diagnostics", "never",
                   "CODE_SIGNING_ALLOWED=NO"]
        prefix = "OrbitAtelierUITests/OrbitAtelierUITests/"
        if MODE == "focus":
            if not sys.argv[3:]:
                raise RuntimeError("focus requires one or more test method names")
            command += ["-only-testing:" + focus_catalog[name] for name in sys.argv[3:]]
        elif MODE.startswith("large-text"):
            command += ["-only-testing:" + prefix + "testLargeTextTouchAndOutsideCraftScrolling"]
            command += ["-only-testing:" + prefix + "testReadyAtlasSettingsAndPrivacyReadability"]
        elif MODE == "small":
            command += ["-only-testing:OrbitAtelierTests"]
            command += ["-only-testing:" + prefix + name for name in (
                "testTouchLaunchAndAccessibility", "testBackgroundAutomaticallyPausesAnActiveFlight",
                "testReadyAtlasSettingsAndPrivacyReadability", "testResetRequiresConfirmationAndPreservesPreferences",
                "testOnboardingReadabilityAndBackNavigation")]
        elif MODE == "medium":
            command += ["-only-testing:" + prefix + name for name in (
                "testGuideProgressionAcrossEveryStage", "testTouchLaunchAndAccessibility",
                "testReadyAtlasSettingsAndPrivacyReadability", "testOnboardingReadabilityAndBackNavigation",
                "testResetRequiresConfirmationAndPreservesPreferences",
                "testPauseBackgroundTerminationRetryAndSettingsPersistence",
                "testBackgroundAutomaticallyPausesAnActiveFlight")]
        else:
            command += ["-skip-testing:" + prefix + "testLargeTextTouchAndOutsideCraftScrolling"]
        report["test_selection"] = [arg for arg in command
                                    if arg.startswith(("-only-testing:", "-skip-testing:"))]
        _, test_code = run("xcode-tests", command, 1200, check=False)
        report["test_exit_code"] = test_code
        summary_text = None
        summary_code = None
        if bundle.exists():
            summary_text, summary_code = run("test-summary", ["xcrun", "xcresulttool", "get", "test-results", "summary",
                                "--path", str(bundle), "--format", "json"], 90, check=False)
            run("test-details", ["xcrun", "xcresulttool", "get", "test-results", "tests",
                                "--path", str(bundle)], 90, check=False)
            run("export-attachments", ["xcrun", "xcresulttool", "export", "attachments", "--path", str(bundle),
                                       "--output-path", str(OUT / "attachments")], 120, check=False)
        run("last-screen", ["xcrun", "simctl", "io", device, "screenshot", str(OUT / "last-screen.png")], 45, check=False)
        if test_code != 0:
            raise RuntimeError("xcodebuild test failed with exit " + str(test_code))
        if summary_code != 0 or not summary_text:
            raise RuntimeError("A successful complete xcresult summary is required for acceptance")
        report["test_summary"] = json.loads(summary_text)
        report["expected_test_count"] = EXPECTED_TESTS[MODE]
        report["accepted_test_counts"] = validate_xcresult_summary(report["test_summary"], EXPECTED_TESTS[MODE])
        report["status"] = "passed"
except KeyboardInterrupt as error:
    report["status"] = "interrupted"
    report["error"] = str(error)
except Exception as error:
    report["status"] = "failed" if reserved else "blocked"
    report["error"] = str(error)
    print("QA_FAILED", str(error), flush=True)
finally:
    in_cleanup = True
    for sig in (signal.SIGINT, signal.SIGTERM):
        signal.signal(sig, signal.SIG_IGN)
    report["validation_status"] = report["status"]
    cleanup_errors = []
    shutdown_ok = device is None
    if device and reserved:
        if content_size and content_size not in ("unknown", "unsupported"):
            try:
                _, code = run("content-size-restore", ["xcrun", "simctl", "ui", device,
                              "content_size", content_size], 30, check=False)
                if code:
                    cleanup_errors.append("content-size-restore exited " + str(code))
            except Exception as error:
                cleanup_errors.append("content-size-restore: " + repr(error))
        try:
            _, code = run("simulator-shutdown", ["xcrun", "simctl", "shutdown", device],
                          60, check=False)
            shutdown_ok = code == 0
            if not shutdown_ok:
                listing, listing_code = run("simulator-state-after-cleanup",
                    ["xcrun", "simctl", "list", "devices", "-j"], 30, check=False)
                if listing_code == 0:
                    matching = [entry for entries in json.loads(listing)["devices"].values()
                                for entry in entries if entry["udid"] == device]
                    shutdown_ok = len(matching) == 1 and matching[0]["state"] == "Shutdown"
            if not shutdown_ok:
                cleanup_errors.append("Owned simulator shutdown was not established")
        except Exception as error:
            cleanup_errors.append("simulator-shutdown: " + repr(error))
    report["device_shutdown"] = shutdown_ok
    try:
        report["source_after"] = source_hashes()
        report["source_unchanged_during_run"] = report.get("source_before") == report["source_after"]
        if report["status"] == "passed" and not report["source_unchanged_during_run"]:
            report["status"] = "failed"
            report["validation_status"] = "failed"
            report["error"] = "Source changed during verification"
    except Exception as error:
        report["source_unchanged_during_run"] = False
        cleanup_errors.append("final-source-hash: " + repr(error))
    safe_to_release = (owned_commands_clean and not report.get("active_command")
                       and not report.get("pending_command") and shutdown_ok)
    report["owned_work_clean"] = safe_to_release
    report["cleanup_errors"] = cleanup_errors
    report["cleanup_complete"] = safe_to_release and not cleanup_errors
    if not report["cleanup_complete"] and report["status"] == "passed":
        report["status"] = "failed"
        report["error"] = "Validation passed but bounded cleanup did not complete"
    report["finished"] = now()
    if owns_lock:
        release = release_owned_lock(LOCK, OWNER, safe_to_release=safe_to_release)
        report["lock_release"] = release
        report["own_lock_released"] = release["released"]
        if release["released"]:
            print("BUILD_SLOT_RELEASED", flush=True)
        else:
            report["status"] = "failed"
            report.setdefault("error", "Owned lock release was not established")
    try:
        save()
    except OSError as error:
        report["status"] = "failed"
        report["terminal_receipt_error"] = repr(error)
        print("QA_TERMINAL_RECEIPT", json.dumps(report), flush=True)
    print("QA_FINISHED", report["status"], OUT, flush=True)
sys.exit(0 if report["status"] == "passed" else 1)
