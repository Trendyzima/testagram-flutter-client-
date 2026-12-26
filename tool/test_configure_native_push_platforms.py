import plistlib
import tempfile
import unittest
from pathlib import Path

from tool.configure_native_push_platforms import configure


class NativePushPlatformConfigurationTests(unittest.TestCase):
    def _fixture(self, root: Path) -> None:
        android = root / "android" / "app"
        android.mkdir(parents=True)
        (android / "build.gradle.kts").write_text(
            "android {\n    namespace = \"com.testagram.app\"\n    defaultConfig {\n        applicationId = \"com.example.app\"\n        minSdk = flutter.minSdkVersion\n    }\n}\n",
            encoding="utf-8",
        )
        (root / "android/app/src/main").mkdir(parents=True)
        (root / "android/app/src/main/AndroidManifest.xml").write_text(
            '<manifest xmlns:android="http://schemas.android.com/apk/res/android"><application><activity android:name=".MainActivity" android:exported="true"></activity></application></manifest>',
            encoding="utf-8",
        )

        runner = root / "ios" / "Runner"
        runner.mkdir(parents=True)
        project = root / "ios" / "Runner.xcodeproj"
        project.mkdir(parents=True)
        (project / "project.pbxproj").write_text(
            """
A00000000000000000000001 /* Debug */ = {
  isa = XCBuildConfiguration;
  buildSettings = {
    IPHONEOS_DEPLOYMENT_TARGET = 13.0;
    PRODUCT_BUNDLE_IDENTIFIER = com.testagram.app;
  };
  name = Debug;
};
A00000000000000000000002 /* Release */ = {
  isa = XCBuildConfiguration;
  buildSettings = {
    IPHONEOS_DEPLOYMENT_TARGET = 13.0;
    PRODUCT_BUNDLE_IDENTIFIER = com.testagram.app;
  };
  name = Release;
};
A00000000000000000000003 /* Profile */ = {
  isa = XCBuildConfiguration;
  buildSettings = {
    IPHONEOS_DEPLOYMENT_TARGET = 13.0;
    PRODUCT_BUNDLE_IDENTIFIER = com.testagram.app;
  };
  name = Profile;
};
""",
            encoding="utf-8",
        )
        with (runner / "Info.plist").open("wb") as stream:
            plistlib.dump({"CFBundleIdentifier": "com.testagram.app"}, stream)

    def test_configures_android_and_platform_specific_ios_entitlements(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self._fixture(root)
            configure(root)

            gradle = (root / "android/app/build.gradle.kts").read_text(encoding="utf-8")
            self.assertIn("minSdk = 24", gradle)
            self.assertIn('applicationId = "com.testagram.app"', gradle)
            self.assertIn("com.testagram.app", gradle)
            manifest = (root / "android/app/src/main/AndroidManifest.xml").read_text(encoding="utf-8")
            self.assertIn('android:scheme="testagram"', manifest)
            self.assertIn('android:host="oauth"', manifest)
            self.assertIn('android:path="/callback"', manifest)
            self.assertIn('android:path="/blogger/callback"', manifest)
            self.assertIn('android.intent.action.VIEW', manifest)
            self.assertIn('android:autoVerify="true"', manifest)
            self.assertIn('android:host="blueski.top"', manifest)
            self.assertIn('android:host="www.blueski.top"', manifest)
            self.assertIn('namespace = "com.testagram.app"', gradle)

            manifest = (root / "android/app/src/main/AndroidManifest.xml").read_text(encoding="utf-8")
            for permission in (
                "android.permission.INTERNET",
                "android.permission.POST_NOTIFICATIONS",
                "android.permission.RECORD_AUDIO",
                "android.permission.CAMERA",
                "android.permission.MODIFY_AUDIO_SETTINGS",
            ):
                self.assertIn(permission, manifest)

            project = (root / "ios/Runner.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
            self.assertEqual(project.count("IPHONEOS_DEPLOYMENT_TARGET = 15.0;"), 3)
            self.assertIn("CODE_SIGN_ENTITLEMENTS = Runner/RunnerDebug.entitlements;", project)
            self.assertIn("CODE_SIGN_ENTITLEMENTS = Runner/RunnerRelease.entitlements;", project)
            self.assertIn("CODE_SIGN_ENTITLEMENTS = Runner/RunnerProfile.entitlements;", project)

            for name, expected in (
                ("RunnerDebug.entitlements", "development"),
                ("RunnerRelease.entitlements", "production"),
                ("RunnerProfile.entitlements", "development"),
            ):
                with (root / "ios/Runner" / name).open("rb") as stream:
                    entitlement = plistlib.load(stream)
                    self.assertEqual(entitlement["aps-environment"], expected)
                    self.assertEqual(
                        entitlement["com.apple.developer.associated-domains"],
                        ["applinks:blueski.top", "applinks:www.blueski.top"],
                    )

            with (root / "ios/Runner/Info.plist").open("rb") as stream:

                info = plistlib.load(stream)
                self.assertIn("remote-notification", info["UIBackgroundModes"])
                self.assertIn("microphone", info["NSMicrophoneUsageDescription"].lower())
                self.assertIn("camera", info["NSCameraUsageDescription"].lower())


    def test_configures_android_without_generating_ios(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self._fixture(root)
            import shutil
            shutil.rmtree(root / "ios")
            configure(root)
            gradle = (root / "android/app/build.gradle.kts").read_text(encoding="utf-8")
            self.assertIn('applicationId = "com.testagram.app"', gradle)
            self.assertTrue((root / "android/app/src/main/AndroidManifest.xml").is_file())
            self.assertFalse((root / "ios").exists())

    def test_is_idempotent(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self._fixture(root)
            configure(root)
            first_manifest = (root / "android/app/src/main/AndroidManifest.xml").read_text(encoding="utf-8")
            first = (root / "ios/Runner.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
            configure(root)
            second = (root / "ios/Runner.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
            self.assertEqual(first, second)
            second_manifest = (root / "android/app/src/main/AndroidManifest.xml").read_text(encoding="utf-8")
            self.assertEqual(first_manifest, second_manifest)


if __name__ == "__main__":
    unittest.main()
