import os
import subprocess
import tempfile
import unittest
from pathlib import Path


SCRIPT = Path(__file__).with_name("run_flutter_gradle_build_with_retry.sh")


class FlutterGradleRetryTests(unittest.TestCase):
    def _fake_command(self, root: Path, name: str, body: str) -> Path:
        command = root / name
        command.write_text("#!/usr/bin/env bash\nset -euo pipefail\n" + body, encoding="utf-8")
        command.chmod(0o755)
        return command

    def _run(self, root: Path, command: Path, counter: Path):
        env = os.environ.copy()
        env["PATH"] = str(root) + os.pathsep + env.get("PATH", "")
        env["COUNT_FILE"] = str(counter)
        env["RETRY_BASE_DELAY_SECONDS"] = "0"
        return subprocess.run(
            ["bash", str(SCRIPT), command.name],
            cwd=root,
            env=env,
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            check=False,
        )

    def test_retries_transient_gradle_plugin_resolution_once(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            counter = root / "count"
            command = self._fake_command(
                root,
                "flaky-gradle",
                'count=$(cat "$COUNT_FILE" 2>/dev/null || echo 0)\n'
                'count=$((count + 1))\n'
                'echo "$count" > "$COUNT_FILE"\n'
                'if [[ "$count" -eq 1 ]]; then echo "Plugin [id: \'org.gradle.kotlin.kotlin-dsl\', version: \'6.5.7\'] was not found"; exit 1; fi\n'
                'echo "BUILD SUCCESSFUL"\n',
            )
            result = self._run(root, command, counter)
            self.assertEqual(result.returncode, 0, result.stdout)
            self.assertEqual(counter.read_text(encoding="utf-8").strip(), "2")
            self.assertIn("retrying", result.stdout.lower())

    def test_does_not_retry_non_network_compile_failures(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            counter = root / "count"
            command = self._fake_command(
                root,
                "compile-failure",
                'echo "1" >> "$COUNT_FILE"\n'
                'echo "Dart compilation failed: type mismatch"\n'
                'exit 23\n',
            )
            result = self._run(root, command, counter)
            self.assertEqual(result.returncode, 23)
            self.assertEqual(len(counter.read_text(encoding="utf-8").splitlines()), 1)
            self.assertIn("non-retryable", result.stdout.lower())

    def test_caps_transient_retries_at_three_attempts(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            counter = root / "count"
            command = self._fake_command(
                root,
                "persistent-plugin-outage",
                'count=$(cat "$COUNT_FILE" 2>/dev/null || echo 0)\n'
                'count=$((count + 1))\n'
                'echo "$count" > "$COUNT_FILE"\n'
                'echo "Could not resolve plugin artifact \'org.gradle.kotlin.kotlin-dsl:6.5.7\'"\n'
                'exit 1\n',
            )
            result = self._run(root, command, counter)
            self.assertEqual(result.returncode, 1)
            self.assertEqual(counter.read_text(encoding="utf-8").strip(), "3")
            self.assertIn("after three bounded attempts", result.stdout.lower())


if __name__ == "__main__":
    unittest.main()
