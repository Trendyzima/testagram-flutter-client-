#!/usr/bin/env python3
"""Attach the protected Android upload-key configuration to Flutter-generated Gradle scaffolding."""
from pathlib import Path
import sys

MARKER = "// TESTAGRAM_PRODUCTION_SIGNING_CONFIG"

KOTLIN = r'''
// TESTAGRAM_PRODUCTION_SIGNING_CONFIG
val testagramSigningProperties = java.util.Properties()
val testagramSigningPropertiesFile = rootProject.file("key.properties")
if (!testagramSigningPropertiesFile.isFile) {
    throw GradleException("Android production signing key.properties is missing.")
}
testagramSigningProperties.load(java.io.FileInputStream(testagramSigningPropertiesFile))
android {
    signingConfigs {
        create("testagramRelease") {
            keyAlias = testagramSigningProperties["keyAlias"] as String
            keyPassword = testagramSigningProperties["keyPassword"] as String
            storeFile = rootProject.file(testagramSigningProperties["storeFile"] as String)
            storePassword = testagramSigningProperties["storePassword"] as String
        }
    }
    buildTypes {
        getByName("release") {
            signingConfig = signingConfigs.getByName("testagramRelease")
        }
    }
}
'''

GROOVY = r'''
// TESTAGRAM_PRODUCTION_SIGNING_CONFIG
def testagramSigningProperties = new Properties()
def testagramSigningPropertiesFile = rootProject.file("key.properties")
if (!testagramSigningPropertiesFile.isFile()) {
    throw new GradleException("Android production signing key.properties is missing.")
}
testagramSigningProperties.load(new FileInputStream(testagramSigningPropertiesFile))
android {
    signingConfigs {
        testagramRelease {
            keyAlias testagramSigningProperties['keyAlias']
            keyPassword testagramSigningProperties['keyPassword']
            storeFile rootProject.file(testagramSigningProperties['storeFile'])
            storePassword testagramSigningProperties['storePassword']
        }
    }
    buildTypes {
        release {
            signingConfig signingConfigs.testagramRelease
        }
    }
}
'''


def configure(root: Path) -> Path:
    app = root / "android" / "app"
    candidates = [app / "build.gradle.kts", app / "build.gradle"]
    gradle = next((p for p in candidates if p.is_file()), None)
    if gradle is None:
        raise FileNotFoundError("Flutter-generated Android app Gradle file is missing.")
    source = gradle.read_text(encoding="utf-8")
    if MARKER in source:
        raise ValueError("Android production signing configuration is already present.")
    if "android {" not in source:
        raise ValueError("Generated Android Gradle file has no android configuration block.")
    block = KOTLIN if gradle.name.endswith(".kts") else GROOVY
    gradle.write_text(source.rstrip() + "\n\n" + block.lstrip(), encoding="utf-8")
    return gradle


def main() -> int:
    try:
        print(f"Configured release signing in {configure(Path.cwd())}")
    except Exception as error:
        print(f"::error::Android signing configuration failed: {error}")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
