"""Pure Android candidate identity preparation; never starts tools or touches devices."""
import re
import xml.etree.ElementTree as ET

ANDROID_URI = "http://schemas.android.com/apk/res/android"
ANDROID = "{" + ANDROID_URI + "}"
ET.register_namespace("android", ANDROID_URI)


class CandidateError(ValueError):
    pass


def _package(value):
    if not isinstance(value, str) or not re.fullmatch(r"[A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z][A-Za-z0-9_]*)+", value):
        raise CandidateError("Invalid Android application/resource package")
    return value


def prepare_manifest(source, *, release_id, resource_namespace, workspace, debug, test_label):
    """Return a new XML tree and identity receipt, preserving the input bytes."""
    _package(release_id); _package(resource_namespace)
    if not isinstance(workspace, str) or not re.fullmatch(r"[a-f0-9]{12}", workspace):
        raise CandidateError("A concrete twelve-character continuation identity is required")
    if type(debug) is not bool:
        raise CandidateError("Debug selection must be an explicit boolean")
    manifest = ET.fromstring(source)
    if manifest.tag != "manifest" or manifest.get("package") != release_id:
        raise CandidateError("Source manifest does not match the approved release identity")
    if manifest.get(ANDROID + "sharedUserId") is not None:
        raise CandidateError("Shared user IDs are incompatible with an isolated app sandbox")
    if any(element.tag.startswith("uses-permission") for element in manifest):
        raise CandidateError("The offline candidate unexpectedly requests permissions")
    if manifest.find("instrumentation") is not None:
        raise CandidateError("An instrumentation target needs a separately reviewed manifest")
    applications = manifest.findall("application")
    if len(applications) != 1:
        raise CandidateError("Exactly one application is required")
    application = applications[0]
    if debug and application.find("provider") is not None:
        raise CandidateError("Provider authorities need an explicit isolation review before a debug package rename")
    sdk = manifest.find("uses-sdk")
    if sdk is None or sdk.get(ANDROID + "minSdkVersion") != "26" or sdk.get(ANDROID + "targetSdkVersion") != "36":
        raise CandidateError("The candidate's reviewed min26/target36 SDK contract changed")

    # Resolve relative component class names using the SOURCE namespace before
    # changing installation identity. The current game activities are absolute.
    for element in [application, *application]:
        if element.tag not in {"application", "activity", "activity-alias", "service", "receiver", "provider"}:
            continue
        for attr in ("name", "targetActivity", "parentActivityName", "appComponentFactory"):
            value = element.get(ANDROID + attr)
            if value:
                if value.startswith("."): value = release_id + value
                elif "." not in value: value = release_id + "." + value
                element.set(ANDROID + attr, value)
    launchers = []
    for element in application:
        if element.tag not in {"activity", "activity-alias"}: continue
        for intent in element.findall("intent-filter"):
            actions = {x.get(ANDROID + "name") for x in intent.findall("action")}
            categories = {x.get(ANDROID + "name") for x in intent.findall("category")}
            if "android.intent.action.MAIN" in actions and "android.intent.category.LAUNCHER" in categories:
                launchers.append(element.get(ANDROID + "name"))
    if len(launchers) != 1 or not launchers[0]:
        raise CandidateError("Exactly one named launcher component is required")

    application_id = _package(release_id + ".qa.w" + workspace if debug else release_id)
    manifest.set("package", application_id)
    application.set(ANDROID + "debuggable", "true" if debug else "false")
    if debug:
        if not isinstance(test_label, str) or not test_label.strip():
            raise CandidateError("A visible test application label is required")
        application.set(ANDROID + "label", test_label)
    identity = {"release_application_id": release_id, "application_id": application_id,
                "resource_namespace": resource_namespace, "debuggable": debug,
                "launcher_activity": launchers[0], "min_sdk": 26, "target_sdk": 36,
                "isolated_test_identity": debug}
    return ET.ElementTree(manifest), identity


def resource_namespace_args(identity):
    """AAPT2 --custom-package controls R.java, independent of the manifest ID."""
    return ["--custom-package", _package(identity["resource_namespace"])]


def verify_badging(text, identity):
    """Validate recorded AAPT2 output; invocation remains the guarded runner's job."""
    packages = re.findall(r"^package: name='([^']+)'(?:\s|$)", text, re.MULTILINE)
    launchers = re.findall(r"^launchable-activity: name='([^']+)'(?:\s|$)", text, re.MULTILINE)
    if packages != [identity["application_id"]]:
        raise CandidateError("Packaged application identity does not match the selected candidate")
    if launchers != [identity["launcher_activity"]]:
        raise CandidateError("Packaged launcher class changed or was not established")
    debuggable = any(line.strip() == "application-debuggable" for line in text.splitlines())
    if debuggable != identity["debuggable"]:
        raise CandidateError("Packaged debuggable flag does not match the selected candidate")
    for field, key in (("sdkVersion", "min_sdk"), ("targetSdkVersion", "target_sdk")):
        values = re.findall(r"^" + field + r":'([^']+)'\s*$", text, re.MULTILINE)
        if values != [str(identity[key])]:
            raise CandidateError("Packaged SDK contract mismatch: " + field)
    if any(line.lstrip().startswith("uses-permission") for line in text.splitlines()):
        raise CandidateError("Packaged offline candidate unexpectedly requests permissions")
    return {"application_id": packages[0], "launcher_activity": launchers[0],
            "debuggable": debuggable, "min_sdk": identity["min_sdk"], "target_sdk": identity["target_sdk"],
            "requested_permissions": []}
