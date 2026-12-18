import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


class ProductionApiDomainTests(unittest.TestCase):
    def test_signed_production_builds_use_blueski_api(self):
        workflow = (ROOT / ".github/workflows/native-store-release.yml").read_text(encoding="utf-8")
        validate = workflow.split("  validate:\n", 1)[1].split("\n  android:\n", 1)[0]
        android = workflow.split("  android:\n", 1)[1].split("\n  android-internal-qa:\n", 1)[0]

        for job in (validate, android):
            self.assertIn("TESTAGRAM_API_URL: https://api.blueski.top", job)
            self.assertNotIn("https://api.flixnet.testagram.site", job)

        self.assertIn('[[ "$TESTAGRAM_API_URL" == "https://api.blueski.top" ]]', validate)
        self.assertIn('[[ "$TESTAGRAM_API_URL" == "https://api.blueski.top" ]]', android)


if __name__ == "__main__":
    unittest.main()
