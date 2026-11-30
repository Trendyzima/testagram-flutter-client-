import tempfile
import unittest
from pathlib import Path
import plistlib

from tool.configure_ios_signing import configure


PROJECT = """A00000000000000000000001 /* Release */ = {
  isa = XCBuildConfiguration;
  buildSettings = {
    IPHONEOS_DEPLOYMENT_TARGET = 15.0;
    PRODUCT_BUNDLE_IDENTIFIER = com.testagram.app;
  };
  name = Release;
};
A00000000000000000000002 /* Debug */ = {
  isa = XCBuildConfiguration;
  buildSettings = {
    PRODUCT_BUNDLE_IDENTIFIER = com.testagram.app;
  };
  name = Debug;
};
"""


class IOSSigningConfigurationTests(unittest.TestCase):
    def test_configures_manual_app_store_signing_and_export_options(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            project = root / "ios/Runner.xcodeproj"
            project.mkdir(parents=True)
            pbx = project / "project.pbxproj"
            pbx.write_text(PROJECT, encoding="utf-8")
            configure(root, "ABCDE12345", "com.testagram.app", "Testagram App Store")
            source = pbx.read_text(encoding="utf-8")
            self.assertIn("CODE_SIGN_STYLE = Manual;", source)
            self.assertIn("DEVELOPMENT_TEAM = ABCDE12345;", source)
            self.assertIn('CODE_SIGN_IDENTITY = "Apple Distribution";', source)
            self.assertIn('PROVISIONING_PROFILE_SPECIFIER = "Testagram App Store";', source)
            self.assertIn("TESTAGRAM_APP_STORE_SIGNING", source)
            with (root / "ios/ExportOptions.plist").open("rb") as stream:
                options = plistlib.load(stream)
            self.assertEqual(options["method"], "app-store-connect")
            self.assertEqual(options["teamID"], "ABCDE12345")
            self.assertEqual(options["provisioningProfiles"]["com.testagram.app"], "Testagram App Store")

    def test_rejects_ambiguous_runner_release_configuration(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            project = root / "ios/Runner.xcodeproj"
            project.mkdir(parents=True)
            (project / "project.pbxproj").write_text("/* Release */ = { isa = XCBuildConfiguration; buildSettings = {}; name = Release; };", encoding="utf-8")
            with self.assertRaises(ValueError):
                configure(root, "ABCDE12345", "com.testagram.app", "Testagram App Store")


if __name__ == "__main__":
    unittest.main()
