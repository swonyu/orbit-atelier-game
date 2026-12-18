"""Host-only manifest/recorded-badging regressions; no Android tools or devices."""
from pathlib import Path
import unittest
import xml.etree.ElementTree as ET
from candidate_manifest import ANDROID, CandidateError, prepare_manifest, resource_namespace_args, verify_badging

ROOT = Path(__file__).resolve().parents[1]
IS_AFTERGLOW = (ROOT / "app/src/main/AndroidManifest.xml").is_file()
MANIFEST = ROOT / ("app/src/main/AndroidManifest.xml" if IS_AFTERGLOW else "AndroidManifest.xml")
RELEASE_ID = "com.afterglow.dispatch" if IS_AFTERGLOW else "com.salehalayed.orbitatelier.dev"
ACTIVITY = "com.afterglow.dispatch.app.MainActivity" if IS_AFTERGLOW else "com.salehalayed.orbitatelier.OrbitActivity"
WORKSPACE = "5e2ff0092f08"


class CandidateManifestTests(unittest.TestCase):
    def setUp(self):
        self.source = MANIFEST.read_bytes()

    def candidate(self, debug=True, source=None, **changes):
        settings = dict(release_id=RELEASE_ID, resource_namespace=RELEASE_ID,
                        workspace=WORKSPACE, debug=debug, test_label="Isolated QA")
        settings.update(changes)
        return prepare_manifest(self.source if source is None else source, **settings)

    def altered(self, edit):
        root = ET.fromstring(self.source); edit(root)
        return ET.tostring(root)

    def badging(self, identity):
        return ("package: name='" + identity["application_id"] + "' versionCode='1'\n"
                "sdkVersion:'26'\ntargetSdkVersion:'36'\n"
                "launchable-activity: name='" + identity["launcher_activity"] + "' label='QA' icon=''\n"
                + ("application-debuggable\n" if identity["debuggable"] else ""))

    def test_debug_has_distinct_workspace_identity_and_label(self):
        tree, identity = self.candidate()
        self.assertEqual(identity["application_id"], RELEASE_ID + ".qa.w" + WORKSPACE)
        self.assertNotEqual(identity["application_id"], RELEASE_ID)
        self.assertEqual(tree.getroot().get("package"), identity["application_id"])
        self.assertEqual(tree.getroot().find("application").get(ANDROID + "debuggable"), "true")
        self.assertEqual(tree.getroot().find("application").get(ANDROID + "label"), "Isolated QA")
        self.assertEqual(identity["launcher_activity"], ACTIVITY)

    def test_release_keeps_source_identity_label_and_launcher(self):
        tree, identity = self.candidate(False)
        original = ET.fromstring(self.source)
        self.assertEqual(tree.getroot().get("package"), RELEASE_ID)
        self.assertEqual(tree.getroot().find("application").get(ANDROID + "label"),
                         original.find("application").get(ANDROID + "label"))
        self.assertEqual(tree.getroot().find("application").get(ANDROID + "debuggable"), "false")
        self.assertEqual(identity["launcher_activity"], ACTIVITY)

    def test_resource_namespace_stays_compatible_for_both_variants(self):
        for debug in (True, False):
            _, identity = self.candidate(debug)
            self.assertEqual(resource_namespace_args(identity), ["--custom-package", RELEASE_ID])
            self.assertNotIn("--rename-manifest-package", resource_namespace_args(identity))

    def test_debug_preparation_cannot_mutate_release_or_source(self):
        first, _ = self.candidate(True)
        first.getroot().find("application").set(ANDROID + "label", "Changed only this tree")
        second, _ = self.candidate(False)
        self.assertNotEqual(second.getroot().find("application").get(ANDROID + "label"), "Changed only this tree")
        self.assertEqual(MANIFEST.read_bytes(), self.source)

    def test_relative_classes_are_resolved_before_renaming(self):
        def edit(root):
            app = root.find("application"); app.set(ANDROID + "name", "LocalApplication")
            app.find("activity").set(ANDROID + "name", ".Launch")
            app.find("activity").set(ANDROID + "parentActivityName", "Parent")
        tree, identity = self.candidate(source=self.altered(edit))
        app = tree.getroot().find("application")
        self.assertEqual(identity["launcher_activity"], RELEASE_ID + ".Launch")
        self.assertEqual(app.get(ANDROID + "name"), RELEASE_ID + ".LocalApplication")
        self.assertEqual(app.find("activity").get(ANDROID + "parentActivityName"), RELEASE_ID + ".Parent")

    def test_wrong_release_identity_is_rejected(self):
        with self.assertRaises(CandidateError): self.candidate(release_id="com.foreign.application")

    def test_invalid_resource_namespace_is_rejected(self):
        for value in ("com.4bad", "one", "com.a-b", "com.foo/elsewhere", ""):
            with self.subTest(value=value), self.assertRaises(CandidateError):
                self.candidate(resource_namespace=value)

    def test_invalid_workspace_or_ambiguous_debug_selection_is_rejected(self):
        for value in ("", "pending", "5e2ff0092f08.extra", "../foreign"):
            with self.subTest(value=value), self.assertRaises(CandidateError): self.candidate(workspace=value)
        for value in ("false", 0, None):
            with self.subTest(value=value), self.assertRaises(CandidateError): self.candidate(value)

    def test_permissions_are_rejected_before_packaging(self):
        for tag in ("uses-permission", "uses-permission-sdk-23"):
            source = self.altered(lambda root, tag=tag: ET.SubElement(root, tag, {ANDROID + "name": "android.permission.INTERNET"}))
            with self.subTest(tag=tag), self.assertRaises(CandidateError): self.candidate(source=source)

    def test_shared_uid_and_unreviewed_provider_are_rejected(self):
        source = self.altered(lambda root: root.set(ANDROID + "sharedUserId", "com.shared.uid"))
        with self.assertRaises(CandidateError): self.candidate(source=source)
        source = self.altered(lambda root: ET.SubElement(root.find("application"), "provider", {
            ANDROID + "name": "com.example.Provider", ANDROID + "authorities": RELEASE_ID + ".data"}))
        with self.assertRaises(CandidateError): self.candidate(source=source)

    def test_instrumentation_target_requires_separate_review(self):
        source = self.altered(lambda root: ET.SubElement(root, "instrumentation", {ANDROID + "targetPackage": RELEASE_ID}))
        with self.assertRaises(CandidateError): self.candidate(source=source)

    def test_changed_sdk_contract_is_rejected(self):
        source = self.altered(lambda root: root.find("uses-sdk").set(ANDROID + "minSdkVersion", "25"))
        with self.assertRaises(CandidateError): self.candidate(source=source)

    def test_missing_or_duplicate_launcher_is_rejected(self):
        source = self.altered(lambda root: root.find("application/activity").remove(root.find("application/activity/intent-filter")))
        with self.assertRaises(CandidateError): self.candidate(source=source)
        source = self.altered(lambda root: root.find("application").append(ET.fromstring(ET.tostring(root.find("application/activity")))))
        with self.assertRaises(CandidateError): self.candidate(source=source)

    def test_recorded_debug_badging_is_accepted(self):
        _, identity = self.candidate()
        result = verify_badging(self.badging(identity), identity)
        self.assertTrue(result["debuggable"])
        self.assertEqual(result["application_id"], RELEASE_ID + ".qa.w" + WORKSPACE)

    def test_recorded_release_badging_is_accepted(self):
        _, identity = self.candidate(False)
        self.assertFalse(verify_badging(self.badging(identity), identity)["debuggable"])

    def test_release_identity_cannot_pass_as_debug(self):
        _, identity = self.candidate()
        badging = self.badging(identity).replace(identity["application_id"], RELEASE_ID, 1)
        with self.assertRaises(CandidateError): verify_badging(badging, identity)

    def test_wrong_debuggability_is_rejected_in_both_directions(self):
        for debug in (True, False):
            _, identity = self.candidate(debug)
            text = self.badging(identity)
            text = text.replace("application-debuggable\n", "") if debug else text + "application-debuggable\n"
            with self.subTest(debug=debug), self.assertRaises(CandidateError): verify_badging(text, identity)

    def test_packaged_launcher_change_is_rejected(self):
        _, identity = self.candidate()
        text = self.badging(identity).replace(ACTIVITY, "com.foreign.Launch")
        with self.assertRaises(CandidateError): verify_badging(text, identity)

    def test_packaged_permissions_are_rejected(self):
        _, identity = self.candidate()
        for tag in ("uses-permission", "uses-permission-sdk-23"):
            with self.subTest(tag=tag), self.assertRaises(CandidateError):
                verify_badging(self.badging(identity) + tag + ": name='android.permission.INTERNET'\n", identity)

    def test_missing_changed_or_duplicate_packaged_fields_are_rejected(self):
        _, identity = self.candidate()
        text = self.badging(identity)
        for altered in ("", text.replace("sdkVersion:'26'", "sdkVersion:'25'"),
                        text.replace("targetSdkVersion:'36'\n", ""), text + text.splitlines()[0] + "\n"):
            with self.subTest(text=altered), self.assertRaises(CandidateError): verify_badging(altered, identity)


if __name__ == "__main__":
    unittest.main()
