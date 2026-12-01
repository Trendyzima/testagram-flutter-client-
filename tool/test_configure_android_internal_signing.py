import tempfile
import unittest
from pathlib import Path

from tool.configure_android_internal_signing import configure


class AndroidInternalQaSigningTests(unittest.TestCase):
    def test_configures_kotlin_release_signing_without_production_properties(self):
        with tempfile.TemporaryDirectory() as directory:
            app = Path(directory) / "android/app"
            app.mkdir(parents=True)
            gradle = app / "build.gradle.kts"
            gradle.write_text("plugins {}\nandroid { defaultConfig {} }\n", encoding="utf-8")

            configure(Path(directory))
            content = gradle.read_text(encoding="utf-8")
            self.assertIn('create("testagramInternalQa")', content)
            self.assertIn('getByName("release")', content)
            self.assertIn('rootProject.file("internal-qa-key.properties")', content)
            self.assertIn("TESTAGRAM_INTERNAL_QA_SIGNING_CONFIG", content)
            self.assertIn("import java.io.FileInputStream", content)
            self.assertIn("import java.util.Properties", content)
            self.assertNotIn("key.properties", content.replace("internal-qa-key.properties", ""))
            self.assertNotIn("TESTAGRAM_PRODUCTION_SIGNING_CONFIG", content)

    def test_configures_groovy_release_signing(self):
        with tempfile.TemporaryDirectory() as directory:
            app = Path(directory) / "android/app"
            app.mkdir(parents=True)
            gradle = app / "build.gradle"
            gradle.write_text("plugins {}\nandroid { defaultConfig {} }\n", encoding="utf-8")

            configure(Path(directory))
            content = gradle.read_text(encoding="utf-8")
            self.assertIn("testagramInternalQa {", content)
            self.assertIn("signingConfig signingConfigs.testagramInternalQa", content)
            self.assertIn("internal-qa-key.properties", content)

    def test_refuses_production_signing_and_duplicate_configuration(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            with self.assertRaises(FileNotFoundError):
                configure(root)

            app = root / "android/app"
            app.mkdir(parents=True)
            gradle = app / "build.gradle.kts"
            gradle.write_text(
                "plugins {}\nandroid {}\n// TESTAGRAM_PRODUCTION_SIGNING_CONFIG\n",
                encoding="utf-8",
            )
            with self.assertRaises(ValueError):
                configure(root)

            gradle.write_text("plugins {}\nandroid {}\n", encoding="utf-8")
            configure(root)
            with self.assertRaises(ValueError):
                configure(root)


if __name__ == "__main__":
    unittest.main()
