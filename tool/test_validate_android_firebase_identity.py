import unittest

from tool.validate_android_firebase_identity import validate


class AndroidFirebaseIdentityTests(unittest.TestCase):
    def test_accepts_matching_android_app_and_sender_project_number(self):
        validate("testagram-prod", "123456789012", "1:123456789012:android:abcdef123456")

    def test_rejects_sender_project_number_mismatch(self):
        with self.assertRaisesRegex(ValueError, "does not match"):
            validate("testagram-prod", "123456789012", "1:987654321098:android:abcdef123456")

    def test_rejects_ios_app_id(self):
        with self.assertRaisesRegex(ValueError, "Android app ID"):
            validate("testagram-prod", "123456789012", "1:123456789012:ios:abcdef123456")

    def test_rejects_non_numeric_sender_id(self):
        with self.assertRaisesRegex(ValueError, "numeric"):
            validate("testagram-prod", "project-number", "1:123456789012:android:abcdef123456")

    def test_rejects_missing_project_id(self):
        with self.assertRaisesRegex(ValueError, "project ID"):
            validate("", "123456789012", "1:123456789012:android:abcdef123456")


if __name__ == "__main__":
    unittest.main()
