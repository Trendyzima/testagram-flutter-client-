#!/usr/bin/env python3
"""Configure a generated Runner target for App Store distribution signing."""
from pathlib import Path
import argparse
import plistlib
import re
import sys

MARKER = "TESTAGRAM_APP_STORE_SIGNING"


def configure(root: Path, team_id: str, bundle_id: str, profile_name: str) -> None:
    if not re.fullmatch(r"[A-Z0-9]{10}", team_id):
        raise ValueError("Apple Team ID must be exactly 10 uppercase letters or digits.")
    if not re.fullmatch(r"[A-Za-z0-9.-]+", bundle_id) or "." not in bundle_id:
        raise ValueError("Bundle ID is not a valid reverse-DNS identifier.")
    if not profile_name or any(c in profile_name for c in "\r\n"):
        raise ValueError("Provisioning profile name is invalid.")

    project = root / "ios/Runner.xcodeproj/project.pbxproj"
    if not project.is_file():
        raise FileNotFoundError("Generated iOS Runner project is missing.")
    source = project.read_text(encoding="utf-8")
    if MARKER in source:
        raise ValueError("iOS App Store signing settings are already present.")

    pattern = re.compile(
        r"(/\* Release \*/ = \{\s*isa = XCBuildConfiguration;.*?buildSettings = \{)"
        r"(.*?)"
        r"(\n\s*\};\s*name = Release;)",
        re.DOTALL,
    )
    changed = 0

    def patch(match: re.Match[str]) -> str:
        nonlocal changed
        body = match.group(2)
        if not re.search(r"PRODUCT_BUNDLE_IDENTIFIER\s*=\s*" + re.escape(bundle_id) + r";", body):
            return match.group(0)
        values = {
            "CODE_SIGN_STYLE": "Manual",
            "DEVELOPMENT_TEAM": team_id,
            "CODE_SIGN_IDENTITY": '"Apple Distribution"',
            "PROVISIONING_PROFILE_SPECIFIER": '"' + profile_name.replace('"', "") + '"',
        }
        for key, value in values.items():
            assignment = f"{key} = {value};"
            if re.search(rf"\b{key}\s*=", body):
                body = re.sub(rf"\b{key}\s*=\s*[^;]+;", assignment, body, count=1)
            else:
                body = body.rstrip() + "\n\t\t\t\t" + assignment + "\n\t\t\t"
        body = body.rstrip() + f"\n\t\t\t\t// {MARKER}\n\t\t\t"
        changed += 1
        return match.group(1) + body + match.group(3)

    updated = pattern.sub(patch, source)
    if changed != 1:
        raise ValueError(f"Expected exactly one Runner Release configuration for {bundle_id}; found {changed}.")
    project.write_text(updated, encoding="utf-8")

    options = {
        "method": "app-store-connect",
        "signingStyle": "manual",
        "teamID": team_id,
        "provisioningProfiles": {bundle_id: profile_name},
        "uploadSymbols": True,
        "stripSwiftSymbols": True,
    }
    with (root / "ios/ExportOptions.plist").open("wb") as stream:
        plistlib.dump(options, stream, fmt=plistlib.FMT_XML, sort_keys=True)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--team-id", required=True)
    parser.add_argument("--bundle-id", required=True)
    parser.add_argument("--profile-name", required=True)
    args = parser.parse_args()
    try:
        configure(Path.cwd(), args.team_id, args.bundle_id, args.profile_name)
    except Exception as error:
        print(f"::error::iOS signing configuration failed: {error}")
        return 1
    print("Configured manual Apple Distribution signing and App Store export options.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
