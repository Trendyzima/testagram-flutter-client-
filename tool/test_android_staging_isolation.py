import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


class AndroidStagingIsolationTests(unittest.TestCase):
    def test_both_live_staging_workflows_require_distinct_d1_databases(self):
        paths = (
            ROOT / ".github/workflows/android-staging-integration.yml",
            ROOT / ".github/workflows/android-staging-signup.yml",
        )
        for path in paths:
            workflow = path.read_text(encoding="utf-8")
            self.assertIn("TESTAGRAM_STAGING_D1_DATABASE_ID: ${{ vars.TESTAGRAM_STAGING_D1_DATABASE_ID }}", workflow)
            self.assertIn("TESTAGRAM_PRODUCTION_D1_DATABASE_ID: ${{ vars.TESTAGRAM_PRODUCTION_D1_DATABASE_ID }}", workflow)
            self.assertIn("staging_d1.casefold() == production_d1.casefold()", workflow)
            self.assertIn('host.startswith("blueski-api.") and host.endswith(".workers.dev")', workflow)
            self.assertIn("Refusing the blueski-api staging Worker", workflow)

    def test_staging_workflows_still_reject_production_hosts(self):
        for name in ("android-staging-integration.yml", "android-staging-signup.yml"):
            workflow = (ROOT / ".github/workflows" / name).read_text(encoding="utf-8")
            self.assertIn('"api.blueski.top"', workflow)
            self.assertIn("canonical production host", workflow)


if __name__ == "__main__":
    unittest.main()
