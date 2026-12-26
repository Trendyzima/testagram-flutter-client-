from pathlib import Path
import plistlib
import re
import sys


MIN_ANDROID_SDK = 24
ANDROID_APPLICATION_ID = "com.testagram.app"
MIN_IOS_VERSION = "15.0"


def configure_android_application_id(source: str) -> str:
    # Preserve the installed Android package identity so existing users receive
    # an in-place upgrade. The generated namespace may remain Testagram-owned.
    updated, count = re.subn(
        r"(\bapplicationId\s*(?:=\s*)?)([\"'])([^\"']+)(\2)",
        rf"\g<1>\g<2>{ANDROID_APPLICATION_ID}\g<4>",
        source,
        count=1,
    )
    if count != 1:
        raise ValueError("Could not safely set Android applicationId to the Testagram-owned package.")
    return updated


def configure_android(root: Path) -> None:
    candidates = [
        root / "android" / "app" / "build.gradle.kts",
        root / "android" / "app" / "build.gradle",
    ]
    gradle = next((path for path in candidates if path.is_file()), None)
    if gradle is None:
        raise FileNotFoundError("Generated Android app Gradle file was not found.")

    source = configure_android_application_id(gradle.read_text(encoding="utf-8"))
    updated, count = re.subn(
        r"(\bminSdk\s*=\s*)flutter\.minSdkVersion\b",
        rf"\g<1>{MIN_ANDROID_SDK}",
        source,
    )
    if count == 0:
        existing = re.search(r"\bminSdk\s*=\s*(\d+)", source)
        if existing is not None:
            if int(existing.group(1)) < MIN_ANDROID_SDK:
                updated = re.sub(
                    r"(\bminSdk\s*=\s*)\d+",
                    rf"\g<1>{MIN_ANDROID_SDK}",
                    source,
                    count=1,
                )
            else:
                updated = source
            count = 1
    if count == 0:
        updated, count = re.subn(
            r"(\bminSdkVersion\s+)(?:flutter\.minSdkVersion|\d+)",
            rf"\g<1>{MIN_ANDROID_SDK}",
            source,
        )
    if count == 0:
        raise ValueError("Could not safely set the generated Android minSdk to 24.")
    gradle.write_text(updated, encoding="utf-8")

    manifest = root / "android" / "app" / "src" / "main" / "AndroidManifest.xml"
    if not manifest.is_file():
        raise FileNotFoundError("Generated Android app manifest was not found.")
    manifest_source = manifest.read_text(encoding="utf-8")
    manifest_tag = re.search(r"<manifest\b[^>]*>", manifest_source)
    if manifest_tag is None:
        raise ValueError("Generated Android manifest root element was not found.")
    for permission in (
        "android.permission.INTERNET",
        "android.permission.POST_NOTIFICATIONS",
        "android.permission.RECORD_AUDIO",
        "android.permission.CAMERA",
        "android.permission.MODIFY_AUDIO_SETTINGS",
    ):
        declaration = f'<uses-permission android:name="{permission}" />'
        if declaration not in manifest_source:
            manifest_source = manifest_source.replace(
                manifest_tag.group(0),
                manifest_tag.group(0) + "\n    " + declaration,
                1,
            )
            manifest_tag = re.search(r"<manifest\b[^>]*>", manifest_source)
    activity_pattern = re.compile(
        r'(<activity(?=\s)(?=[^>]*android:name="[^"]*MainActivity")[^>]*>)(.*?)(</activity>)',
        re.DOTALL,
    )
    for callback_path in ("/callback", "/blogger/callback"):
        data_declaration = (
            f'<data android:scheme="testagram" android:host="oauth" '
            f'android:path="{callback_path}" />'
        )
        if data_declaration in manifest_source:
            continue
        intent_filter = f"""
            <intent-filter>
                <action android:name="android.intent.action.VIEW" />
                <category android:name="android.intent.category.DEFAULT" />
                <category android:name="android.intent.category.BROWSABLE" />
                {data_declaration}
            </intent-filter>
        """
        updated, activity_count = activity_pattern.subn(
            lambda match: match.group(1) + match.group(2) + intent_filter + match.group(3),
            manifest_source,
            count=1,
        )
        if activity_count != 1:
            raise ValueError(
                f"Generated Android MainActivity was not found for Testagram OAuth callback {callback_path}."
            )
        manifest_source = updated
    app_link_filter = """
            <intent-filter android:autoVerify="true">
                <action android:name="android.intent.action.VIEW" />
                <category android:name="android.intent.category.DEFAULT" />
                <category android:name="android.intent.category.BROWSABLE" />
                <data android:scheme="https" android:host="blueski.top" android:pathPrefix="/" />
                <data android:scheme="https" android:host="www.blueski.top" android:pathPrefix="/" />
            </intent-filter>
        """
    if 'android:autoVerify="true"' not in manifest_source:
        updated, activity_count = activity_pattern.subn(
            lambda match: match.group(1) + match.group(2) + app_link_filter + match.group(3),
            manifest_source,
            count=1,
        )
        if activity_count != 1:
            raise ValueError("Generated Android MainActivity was not found for Blueski HTTPS App Links.")
        manifest_source = updated
    manifest.write_text(manifest_source, encoding="utf-8")


def _write_entitlement(path: Path, environment: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("wb") as stream:
        plistlib.dump(
            {
                "aps-environment": environment,
                "com.apple.developer.associated-domains": [
                    "applinks:blueski.top",
                    "applinks:www.blueski.top",
                ],
            },
            stream,
            fmt=plistlib.FMT_XML,
            sort_keys=True,
        )


def _set_runner_entitlements(project: str) -> str:
    pattern = re.compile(
        r"(/\* (Debug|Release|Profile) \*/ = \{\s*isa = XCBuildConfiguration;.*?buildSettings = \{)"
        r"(.*?)"
        r"(\n\s*\};\s*name = \2;)",
        re.DOTALL,
    )
    changed = set()

    def replace(match: re.Match[str]) -> str:
        name = match.group(2)
        body = match.group(3)
        if not re.search(r"PRODUCT_BUNDLE_IDENTIFIER\s*=\s*com\.testagram\.app;", body):
            return match.group(0)
        entitlement = {
            "Debug": "Runner/RunnerDebug.entitlements",
            "Release": "Runner/RunnerRelease.entitlements",
            "Profile": "Runner/RunnerProfile.entitlements",
        }[name]
        assignment = f"CODE_SIGN_ENTITLEMENTS = {entitlement};"
        if re.search(r"CODE_SIGN_ENTITLEMENTS\s*=", body):
            body = re.sub(r"CODE_SIGN_ENTITLEMENTS\s*=\s*[^;]+;", assignment, body)
        else:
            body = body.rstrip() + "\n\t\t\t\t" + assignment + "\n\t\t\t"
        changed.add(name)
        return match.group(1) + body + match.group(4)

    updated = pattern.sub(replace, project)
    missing = {"Debug", "Release", "Profile"} - changed
    if missing:
        raise ValueError("Could not configure Runner push entitlements for: " + ", ".join(sorted(missing)))
    return updated


def configure_ios(root: Path) -> None:
    ios = root / "ios"
    project_file = ios / "Runner.xcodeproj" / "project.pbxproj"
    info_file = ios / "Runner" / "Info.plist"
    if not project_file.is_file() or not info_file.is_file():
        raise FileNotFoundError("Generated iOS Runner project files were not found.")

    project = project_file.read_text(encoding="utf-8")
    project = re.sub(
        r"IPHONEOS_DEPLOYMENT_TARGET\s*=\s*[0-9.]+;",
        f"IPHONEOS_DEPLOYMENT_TARGET = {MIN_IOS_VERSION};",
        project,
    )
    project = _set_runner_entitlements(project)
    project_file.write_text(project, encoding="utf-8")

    _write_entitlement(ios / "Runner" / "RunnerDebug.entitlements", "development")
    _write_entitlement(ios / "Runner" / "RunnerRelease.entitlements", "production")
    _write_entitlement(ios / "Runner" / "RunnerProfile.entitlements", "development")

    with info_file.open("rb") as stream:
        info = plistlib.load(stream)
    modes = info.get("UIBackgroundModes", [])
    if not isinstance(modes, list):
        raise ValueError("Generated iOS UIBackgroundModes must be an array.")
    if "remote-notification" not in modes:
        modes.append("remote-notification")
    info["UIBackgroundModes"] = modes

    info["NSMicrophoneUsageDescription"] = (
        "Testagram uses your microphone for voice and video calls you choose to join."
    )
    info["NSCameraUsageDescription"] = (
        "Testagram uses your camera when you choose to start or join a video call."
    )
    with info_file.open("wb") as stream:
        plistlib.dump(info, stream, fmt=plistlib.FMT_XML, sort_keys=False)


def configure(root: Path) -> None:
    configure_android(root)
    # Android-only CI and release jobs intentionally do not generate iOS
    # scaffolding. Configure APNs only when an iOS project is explicitly present.
    ios_project = root / "ios" / "Runner.xcodeproj" / "project.pbxproj"
    ios_info = root / "ios" / "Runner" / "Info.plist"
    if ios_project.is_file() and ios_info.is_file():
        configure_ios(root)


def main() -> int:
    try:
        configure(Path.cwd())
    except Exception as error:
        print(f"::error::Native push platform configuration failed: {error}")
        return 1
    print("Configured Android API 24+ and call permissions; configured APNs only when iOS scaffolding is present.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
