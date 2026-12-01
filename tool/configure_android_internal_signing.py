#!/usr/bin/env python3
"""Attach an ephemeral Android internal-QA signing key to generated Gradle scaffolding.

This configuration is deliberately separate from the permanent Play Store upload-key
configuration in configure_android_signing.py.
"""
from pathlib import Path
import sys

MARKER = "// TESTAGRAM_INTERNAL_QA_SIGNING_CONFIG"
PRODUCTION_MARKER = "// TESTAGRAM_PRODUCTION_SIGNING_CONFIG"

KOTLIN = r"""
// TESTAGRAM_INTERNAL_QA_SIGNING_CONFIG
val testagramInternalQaProperties = Properties()
val testagramInternalQaPropertiesFile = rootProject.file("internal-qa-key.properties")
if (!testagramInternalQaPropertiesFile.isFile) {
    throw GradleException("Temporary Android internal-QA signing properties are missing.")
}
testagramInternalQaProperties.load(FileInputStream(testagramInternalQaPropertiesFile))
android {
    signingConfigs {
        create("testagramInternalQa") {
            keyAlias = testagramInternalQaProperties["keyAlias"] as String
            keyPassword = testagramInternalQaProperties["keyPassword"] as String
            storeFile = rootProject.file(testagramInternalQaProperties["storeFile"] as String)
            storePassword = testagramInternalQaProperties["storePassword"] as String
        }
    }
    buildTypes {
        getByName("release") {
            signingConfig = signingConfigs.getByName("testagramInternalQa")
        }
    }
}
"""

GROOVY = r"""
// TESTAGRAM_INTERNAL_QA_SIGNING_CONFIG
def testagramInternalQaProperties = new Properties()
def testagramInternalQaPropertiesFile = rootProject.file("internal-qa-key.properties")
if (!testagramInternalQaPropertiesFile.isFile()) {
    throw new GradleException("Temporary Android internal-QA signing properties are missing.")
}
testagramInternalQaProperties.load(new FileInputStream(testagramInternalQaPropertiesFile))
android {
    signingConfigs {
        testagramInternalQa {
            keyAlias testagramInternalQaProperties['keyAlias']
            keyPassword testagramInternalQaProperties['keyPassword']
            storeFile rootProject.file(testagramInternalQaProperties['storeFile'])
            storePassword testagramInternalQaProperties['storePassword']
        }
    }
    buildTypes {
        release {
            signingConfig signingConfigs.testagramInternalQa
        }
    }
}
"""


def configure(root: Path) -> Path:
    app = root / "android" / "app"
    candidates = [app / "build.gradle.kts", app / "build.gradle"]
    gradle = next((path for path in candidates if path.is_file()), None)
    if gradle is None:
        raise FileNotFoundError("Flutter-generated Android app Gradle file is missing.")

    source = gradle.read_text(encoding="utf-8")
    if MARKER in source:
        raise ValueError("Temporary Android internal-QA signing configuration is already present.")
    if PRODUCTION_MARKER in source:
        raise ValueError(
            "Refusing to combine temporary internal-QA signing with production signing."
        )
    if "android {" not in source:
        raise ValueError("Generated Android Gradle file has no android configuration block.")

    block = KOTLIN if gradle.name.endswith(".kts") else GROOVY
    if gradle.name.endswith(".kts"):
        source = "import java.io.FileInputStream\nimport java.util.Properties\n\n" + source
    gradle.write_text(source.rstrip() + "\n\n" + block.lstrip(), encoding="utf-8")
    return gradle


def main() -> int:
    try:
        print(f"Configured temporary internal-QA signing in {configure(Path.cwd())}")
    except Exception as error:
        print(f"::error::Internal-QA Android signing configuration failed: {error}")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
