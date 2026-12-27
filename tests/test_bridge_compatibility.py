import re
import subprocess
import unittest
from pathlib import Path


class BridgeCompatibilityTests(unittest.TestCase):

    def test_previous_releases_supported(self):
        source = Path("build/Passerelle.ps1").read_text(
            encoding="utf-8-sig"
        )

        for version in ("4.12.5", "4.12.6", "4.12.7"):
            with self.subTest(version=version):
                commit = subprocess.check_output(
                    ["git", "rev-list", "-n", "1", "v" + version],
                    text=True
                ).strip()

                self.assertIn(
                    "$oldLeaf='" + version + "-" + commit[:12] + "'",
                    source
                )

                self.assertRegex(
                    source,
                    re.escape("'" + commit + "'") + r"\s*\{"
                )

                normalization = next(
                    line for line in source.splitlines()
                    if "if($boot.commit -cin" in line
                )

                self.assertIn("'" + commit + "'", normalization)


if __name__ == "__main__":
    unittest.main()
