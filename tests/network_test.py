"""Exercise validation and simulated firewall failures without touching a firewall."""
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


    def test_legacy_policy(self):
        v6, v4 = isolate.legacy_policies("192.0.2.10,198.51.100.0/28")
        for command, policy in (v6, v4):
            self.assertTrue(policy.startswith("*filter\n"))
            self.assertTrue(policy.endswith("COMMIT\n"))
            self.assertNotIn("*nat", policy)
            for chain in ("INPUT", "OUTPUT", "FORWARD"):
                self.assertIn(f":{chain} DROP", policy)
        self.assertNotIn("ACCEPT", v6[1])
        self.assertEqual(v4[1].count("ACCEPT"), 6)
        self.assertEqual(v4[1].count("--ctstate ESTABLISHED --ctdir REPLY"), 2)
        self.assertIn("-s 192.0.2.10/32 -p tcp --dport 2222", v4[1])
        self.assertIn("-d 198.51.100.0/28 -p tcp --sport 2222", v4[1])
        with self.assertRaises(ValueError):
            isolate.legacy_policies("192.0.2.1\nCOMMIT")

    @patch.dict(os.environ, TOOLBOX_NETWORK_ISOLATION="true",
                TOOLBOX_FIREWALL_BACKEND="iptables-legacy",
                TOOLBOX_SSH_ALLOWED_SOURCES="192.0.2.1")
    @patch("builtins.open", mock_open(read_data="CapEff: 3100\n"))
    @patch("isolate.subprocess.run")
    def test_legacy_fail_closed(self, run):
        for index in (0, 1):
            run.reset_mock()
            run.side_effect = [None] * index + [subprocess.CalledProcessError(1, "restore")]
            with self.assertRaisesRegex(SystemExit, "refusing SSH"):
                isolate.main()
            self.assertEqual(run.call_count, index + 1)
            for call in run.call_args_list:
                self.assertTrue(call.kwargs["check"])
        run.reset_mock()
        run.side_effect = None
        isolate.main()
        self.assertEqual([call.args[0][0] for call in run.call_args_list],
                         ["/usr/sbin/ip6tables-legacy-restore", "/usr/sbin/iptables-legacy-restore"])
        run.reset_mock()
        with patch("builtins.open", mock_open(read_data="CapEff: 1100\n")):
            with self.assertRaisesRegex(SystemExit, "NET_RAW"):
                isolate.main()
        os.environ["TOOLBOX_NETWORK_ISOLATION"] = "false"
        with self.assertRaisesRegex(SystemExit, "requires isolation"):
            isolate.main()
        os.environ["TOOLBOX_FIREWALL_BACKEND"] = "auto"
        with self.assertRaisesRegex(SystemExit, "unknown"):
            isolate.main()
        run.assert_not_called()


if __name__ == "__main__":
    unittest.main()
