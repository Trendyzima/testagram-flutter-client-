#!/usr/bin/env python3
"""Capture a real Testagram verification email from an isolated staging mailbox.

The script uses only Python's standard library. It never prints message bodies,
OTP values, verification tokens, mailbox credentials, or authentication headers.
"""
from __future__ import annotations

import argparse
import email
import email.policy
import email.utils
import html
import imaplib
import json
import os
import re
import ssl
import sys
import time
from pathlib import Path


def fail(message: str) -> "NoReturn":
    print(f"::error::{message}", file=sys.stderr)
    raise SystemExit(1)


def mailbox_settings() -> tuple[str, int, str, str, str]:
    host = os.environ.get("TESTAGRAM_STAGING_IMAP_HOST", "").strip()
    username = os.environ.get("TESTAGRAM_STAGING_IMAP_USERNAME", "").strip()
    password = os.environ.get("TESTAGRAM_STAGING_IMAP_PASSWORD", "")
    folder = os.environ.get("TESTAGRAM_STAGING_IMAP_FOLDER", "INBOX").strip() or "INBOX"
    port_raw = os.environ.get("TESTAGRAM_STAGING_IMAP_PORT", "993").strip()
    if not host or not username or not password:
        fail("Configure the staging IMAP host, username and password secrets.")
    if any(c in folder for c in "\r\n") or not folder:
        fail("The staging IMAP folder name is invalid.")
    try:
        port = int(port_raw)
    except ValueError:
        fail("TESTAGRAM_STAGING_IMAP_PORT must be an integer.")
    if not 1 <= port <= 65535:
        fail("TESTAGRAM_STAGING_IMAP_PORT is outside the valid range.")
    return host, port, username, password, folder


def connect_mailbox() -> imaplib.IMAP4_SSL:
    host, port, username, password, folder = mailbox_settings()
    try:
        client = imaplib.IMAP4_SSL(
            host,
            port,
            ssl_context=ssl.create_default_context(),
            timeout=20,
        )
        client.login(username, password)
        status, _ = client.select(folder, readonly=True)
        if status != "OK":
            client.logout()
            fail("Unable to select the configured controlled staging mailbox folder.")
        return client
    except SystemExit:
        raise
    except Exception as exc:
        fail(f"Unable to connect securely to the controlled staging mailbox ({type(exc).__name__}).")


def current_uidnext(client: imaplib.IMAP4_SSL) -> int:
    try:
        _, values = client.response("UIDNEXT")
        if values:
            match = re.search(rb"(\d+)", values[0])
            if match:
                return int(match.group(1))
    except Exception:
        pass
    fail("The IMAP server did not expose UIDNEXT; refusing to scan older mailbox messages.")


def write_github_output(name: str, value: str) -> None:
    output = os.environ.get("GITHUB_OUTPUT", "").strip()
    if output:
        with open(output, "a", encoding="utf-8") as stream:
            stream.write(f"{name}={value}\n")
    else:
        print(f"{name}={value}")


def message_bodies(message: email.message.Message) -> str:
    bodies: list[str] = []
    parts = message.walk() if message.is_multipart() else [message]
    for part in parts:
        if part.get_content_maintype() == "multipart":
            continue
        if part.get_content_type().lower() not in {"text/plain", "text/html"}:
            continue
        payload = part.get_payload(decode=True)
        if payload is None:
            continue
        charset = part.get_content_charset() or "utf-8"
        try:
            bodies.append(payload.decode(charset, errors="replace"))
        except LookupError:
            bodies.append(payload.decode("utf-8", errors="replace"))
    return "\n".join(bodies)


def extract_verification(message_bytes: bytes, expected_recipient: str) -> dict[str, str] | None:
    message = email.message_from_bytes(message_bytes, policy=email.policy.default)
    headers = []
    for header in ("To", "Delivered-To", "X-Original-To", "Envelope-To"):
        headers.extend(message.get_all(header, []))
    recipients = {
        address.strip().casefold()
        for _, address in email.utils.getaddresses(headers)
        if address and "@" in address
    }
    if expected_recipient.strip().casefold() not in recipients:
        return None

    senders = {
        address.strip().casefold()
        for _, address in email.utils.getaddresses(message.get_all("From", []))
        if address and "@" in address
    }
    if "no-reply@testagram.site" not in senders:
        return None

    subject = str(message.get("Subject", ""))
    if subject.strip().casefold() != "your testagram verification code":
        return None

    # Require the receiving mailbox's own authentication result to confirm
    # SPF, DKIM and DMARC alignment for Testagram. Do not trust a sender-
    # supplied header copied from the original message; receivers prepend theirs.
    auth_results = message.get_all("Authentication-Results", [])
    trusted_authserv = os.environ.get("TESTAGRAM_STAGING_AUTH_SERV_ID", "mx.google.com").strip()
    if not trusted_authserv or any(char in trusted_authserv for char in "\r\n;"):
        fail("TESTAGRAM_STAGING_AUTH_SERV_ID is invalid.")
    recipient_auth_result = str(auth_results[0]).strip() if auth_results else ""
    if not recipient_auth_result.casefold().startswith(trusted_authserv.casefold() + ";"):
        return None
    for mechanism in ("spf", "dkim", "dmarc"):
        if not re.search(rf"\b{mechanism}\s*=\s*pass\b", recipient_auth_result, re.IGNORECASE):
            return None

    body = html.unescape(message_bodies(message))
    readable = re.sub(r"<[^>]*>", "\n", body)
    readable = re.sub(r"[ \t]+", " ", readable)
    otp_match = re.search(
        r"Enter\s+this\s+verification\s+code\s+in\s+Testagram:\s*(\d{6})",
        readable,
        re.IGNORECASE,
    )
    link_match = re.search(
        r"https://(?:www\.)?testagram\.site/verify-email\?token=([A-Za-z0-9_-]{32,128})",
        body,
        re.IGNORECASE,
    )
    if not otp_match or not link_match:
        return None
    return {"otp": otp_match.group(1), "link_token": link_match.group(1)}


def fetch_message(client: imaplib.IMAP4_SSL, uid: int) -> bytes | None:
    status, response = client.uid("fetch", str(uid), "(RFC822)")
    if status != "OK":
        return None
    for item in response or []:
        if isinstance(item, tuple) and len(item) >= 2 and isinstance(item[1], bytes):
            return item[1]
    return None


def wait_for_verification(
    client: imaplib.IMAP4_SSL,
    *,
    after_uid: int,
    recipient: str,
    timeout_seconds: int,
) -> dict[str, str]:
    deadline = time.monotonic() + timeout_seconds
    seen: set[int] = set()
    while time.monotonic() < deadline:
        try:
            status, data = client.uid("search", None, "ALL")
            if status != "OK":
                fail("The controlled mailbox search failed.")
            raw_uids = data[0].split() if data and data[0] else []
            for raw_uid in raw_uids:
                uid = int(raw_uid)
                if uid < after_uid or uid in seen:
                    continue
                raw_message = fetch_message(client, uid)
                if raw_message is None:
                    continue
                seen.add(uid)
                extracted = extract_verification(raw_message, recipient)
                if extracted is not None:
                    return extracted
        except SystemExit:
            raise
        except Exception as exc:
            fail(f"Controlled mailbox polling failed ({type(exc).__name__}).")
        time.sleep(5)
    fail("Timed out waiting for the actual Testagram verification email in the controlled staging mailbox.")


def self_test() -> None:
    from email.message import EmailMessage

    sample = EmailMessage()
    sample["From"] = "Testagram <no-reply@testagram.site>"
    sample["To"] = "Test User <qa+stage@example.test>"
    sample["Subject"] = "Your Testagram verification code"
    sample["Authentication-Results"] = "mx.google.com; dkim=pass header.i=@testagram.site; spf=pass; dmarc=pass"
    sample.set_content("Enter this verification code in Testagram:\n482615\nVerify email")
    sample.add_alternative(
        '<p>Enter this verification code in Testagram:</p>'
        '<p style="font-size:28px">482615</p>'
        '<a href="https://www.testagram.site/verify-email?token='
        + "a" * 43
        + '">Verify email</a>',
        subtype="html",
    )
    result = extract_verification(sample.as_bytes(), "qa+stage@example.test")
    if result != {"otp": "482615", "link_token": "a" * 43}:
        fail("Verification email parser self-test failed.")
    if extract_verification(sample.as_bytes(), "other@example.test") is not None:
        fail("Verification email parser accepted the wrong recipient.")
    forged = email.message_from_bytes(sample.as_bytes(), policy=email.policy.default)
    del forged["Authentication-Results"]
    forged["Authentication-Results"] = "untrusted.example; dkim=pass"
    if extract_verification(forged.as_bytes(), "qa+stage@example.test") is not None:
        fail("Verification email parser trusted a sender-supplied authentication result.")
    failed_dkim = email.message_from_bytes(sample.as_bytes(), policy=email.policy.default)
    failed_dkim.replace_header("Authentication-Results", "mx.google.com; dkim=fail; spf=pass; dmarc=pass")
    if extract_verification(failed_dkim.as_bytes(), "qa+stage@example.test") is not None:
        fail("Verification email parser accepted a failed DKIM result.")
    failed_dmarc = email.message_from_bytes(sample.as_bytes(), policy=email.policy.default)
    failed_dmarc.replace_header("Authentication-Results", "mx.google.com; dkim=pass; spf=pass; dmarc=fail")
    if extract_verification(failed_dmarc.as_bytes(), "qa+stage@example.test") is not None:
        fail("Verification email parser accepted a failed DMARC alignment result.")
    print("PASS: controlled-mailbox parser checks recipient, sender, trusted SPF/DKIM/DMARC, OTP and link without logging capabilities.")


def main() -> None:
    parser = argparse.ArgumentParser()
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--snapshot", action="store_true", help="Capture the current IMAP UIDNEXT boundary.")
    mode.add_argument("--collect", action="store_true", help="Wait for a new verification message.")
    mode.add_argument("--self-test", action="store_true", help="Run the offline parser regression test.")
    parser.add_argument("--after-uid", type=int)
    parser.add_argument("--recipient")
    parser.add_argument("--output")
    args = parser.parse_args()

    if args.self_test:
        self_test()
        return

    client = connect_mailbox()
    try:
        if args.snapshot:
            start_uid = current_uidnext(client)
            write_github_output("start_uid", str(start_uid))
            print("PASS: captured a read-only mailbox UID boundary before account creation.")
            return

        if args.after_uid is None or args.after_uid < 1 or not args.recipient:
            fail("--collect requires a positive --after-uid and the exact generated --recipient.")
        timeout_raw = os.environ.get("TESTAGRAM_STAGING_MAIL_TIMEOUT_SECONDS", "360")
        try:
            timeout_seconds = int(timeout_raw)
        except ValueError:
            fail("TESTAGRAM_STAGING_MAIL_TIMEOUT_SECONDS must be an integer.")
        if not 30 <= timeout_seconds <= 900:
            fail("The staging mailbox timeout must be between 30 and 900 seconds.")

        result = wait_for_verification(
            client,
            after_uid=args.after_uid,
            recipient=args.recipient,
            timeout_seconds=timeout_seconds,
        )
        if not args.output:
            fail("--collect requires a private --output file path.")
        destination = Path(args.output)
        destination.parent.mkdir(parents=True, exist_ok=True)
        destination.write_text(json.dumps(result), encoding="utf-8")
        destination.chmod(0o600)
        for value in result.values():
            print(f"::add-mask::{value}")
        print("PASS: a new verification email addressed to the generated staging account reached the controlled mailbox and contains both capabilities.")
    finally:
        try:
            client.logout()
        except Exception:
            pass


if __name__ == "__main__":
    main()
