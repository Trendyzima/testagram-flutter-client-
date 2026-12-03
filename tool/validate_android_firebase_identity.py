#!/usr/bin/env python3
"""Validate that the Android Firebase app ID belongs to the configured sender project."""
from __future__ import annotations

import os
import re
import sys


def validate(project_id: str, sender_id: str, app_id: str) -> None:
    if not project_id or project_id.strip() != project_id or any(ch.isspace() for ch in project_id):
        raise ValueError("Firebase project ID must be a non-empty, whitespace-free value.")
    if not re.fullmatch(r"[0-9]{5,20}", sender_id):
        raise ValueError("Firebase messaging sender ID must be the numeric Google Cloud project number.")
    match = re.fullmatch(r"1:([0-9]{5,20}):android:([A-Za-z0-9_-]+)", app_id)
    if match is None:
        raise ValueError("Firebase Android app ID must use the 1:<project-number>:android:<app-hash> format.")
    if match.group(1) != sender_id:
        raise ValueError("Firebase Android app ID project number does not match the messaging sender ID.")


def main() -> int:
    project_id = os.getenv("TESTAGRAM_FIREBASE_PROJECT_ID") or os.getenv("FIREBASE_PROJECT_ID", "")
    sender_id = os.getenv("TESTAGRAM_FIREBASE_MESSAGING_SENDER_ID") or os.getenv("FIREBASE_SENDER_ID", "")
    app_id = (os.getenv("TESTAGRAM_FIREBASE_ANDROID_APP_ID") or os.getenv("FIREBASE_ANDROID_APP_ID") or os.getenv("FIREBASE_APP_ID", ""))
    try:
        validate(project_id, sender_id, app_id)
    except ValueError as error:
        print(f"::error::Android Firebase identity configuration is inconsistent: {error}")
        return 1
    print("Firebase Android app ID and messaging sender project number agree.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
