import tempfile
import unittest
from pathlib import Path

from tool.configure_android_signing import configure


class AndroidSigningConfigurationTests(unittest.TestCase):
    def test_configures_kotlin_gradle_release_signing(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            app = root / "android/app"
            app.mkdir(parents=True)
            gradle = app / "build.gradle.kts"
            gradle.write_text("plugins {}\nandroid { defaultConfig {} }\n", encoding="utf-8")
            configure(root)
            content = gradle.read_text(encoding="utf-8")
            self.assertIn('create("testagramRelease")', content)
            self.assertIn('getByName("release")', content)
            self.assertIn('rootProject.file("key.properties")', content)
            self.assertIn("TESTAGRAM_PRODUCTION_SIGNING_CONFIG", content)

    def test_configures_groovy_gradle_release_signing(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            app = root / "android/app"
            app.mkdir(parents=True)
            gradle = app / "build.gradle"
            gradle.write_text("plugins {}\nandroid { defaultConfig {} }\n", encoding="utf-8")
            configure(root)
            content = gradle.read_text(encoding="utf-8")
            self.assertIn("testagramRelease {", content)
            self.assertIn("signingConfig signingConfigs.testagramRelease", content)

    def test_refuses_missing_or_duplicate_gradle_scaffolding(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            with self.assertRaises(FileNotFoundError):
                configure(root)
            app = root / "android/app"
            app.mkdir(parents=True)
            gradle = app / "build.gradle.kts"
            gradle.write_text("plugins {}\nandroid {}\n", encoding="utf-8")
            configure(root)
            with self.assertRaises(ValueError):
                configure(root)


if __name__ == "__main__":
    unittest.main()
