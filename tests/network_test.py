"""Exercise validation and simulated nft failures without touching a firewall."""
import os
import subprocess
import sys
import unittest
from pathlib import Path
from unittest.mock import patch, mock_open

if __file__ != "<stdin>":
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import isolate


class NetworkPolicy(unittest.TestCase):
    def test_canonical_sources(self):
        self.assertEqual(isolate.sources("192.0.2.1, 198.51.100.0/28"),
                         "192.0.2.1/32, 198.51.100.0/28")

    def test_invalid_sources(self):
        for item in ("", "*", "0.0.0.0/0", "::/0", "host", "192.0.2.1/24",
                     "192.0.2.1,", "192.0.2.1; flush ruleset"):
            with self.subTest(item=item), self.assertRaises(ValueError):
                isolate.rules(item)

    @patch.dict(os.environ, TOOLBOX_NETWORK_ISOLATION="true",
                TOOLBOX_SSH_ALLOWED_SOURCES="192.0.2.1")
    @patch("builtins.open", mock_open(read_data="CapEff: 1100\n"))
    @patch("isolate.subprocess.run")
    def test_install_failure_aborts_start(self, run):
        run.side_effect = subprocess.CalledProcessError(1, "nft")
        with self.assertRaisesRegex(SystemExit, "refusing SSH"):
            isolate.main()
        self.assertTrue(run.call_args.kwargs["check"])


if __name__ == "__main__":
    unittest.main()
