"""Tests for diag. run.sh runs this inside the image with a writable /diagnostics."""
import json
import os
import subprocess
import time
import unittest

ROOT = "/diagnostics"


def diag(*args):
    done = subprocess.run(["/usr/local/bin/diag", *args], capture_output=True, text=True, timeout=10)
    return done.returncode, done.stdout, done.stderr


def write(name, data, age=0):
    path = os.path.join(ROOT, name)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as file:
        file.write(data if isinstance(data, bytes) else data.encode())
    then = time.time() - age
    os.utime(path, (then, then))


def body(out):
    return out.split("---\n", 1)[1]


class DiagTest(unittest.TestCase):
    def setUp(self):
        subprocess.run(["find", ROOT, "-mindepth", "1", "-delete"], check=True)

    def test_help(self):
        for args in ((), ("help",), ("--help",), ("-h",)):
            code, out, _ = diag(*args)
            self.assertEqual(code, 0)
            self.assertIn("diag guide", out)

    def test_guide(self):
        code, out, _ = diag("guide")
        self.assertEqual(code, 0)
        self.assertIn("untrusted", out)

    def test_every_snapshot(self):
        for name in ("status", "containers", "stats", "disk", "health", "mounts"):
            write(f"{name}.txt", f"{name} data\n")
            code, out, err = diag(name)
            self.assertEqual((code, body(out), err), (0, f"{name} data\n", ""))
            self.assertIn(f"# source: {ROOT}/{name}.txt\n", out)
            self.assertIn("# stale: false\n", out)

    def test_usage_errors(self):
        write("logs/web.log", "x\n")
        write("status.txt", "x\n")
        for args in (("bogus",), ("status", "extra"), ("status", "--tail", "5"), ("logs", "web", "--since", "30m"),
                     ("logs", "web", "--tail"), ("logs", "web", "--tail", "0"), ("logs", "web", "--tail", "-5"),
                     ("logs", "web", "--tail", "5001"), ("logs", "web", "--tail", "1e3"), ("logs", "web", "--ta", "5"),
                     ("logs", "--tail", "5"), ("logs", "web", "other"), ("status", "--max-age", "x"),
                     ("help", "me"), ("status", "--json=1")):
            code, out, err = diag(*args)
            self.assertEqual((code, out), (2, ""), args)
            self.assertIn("diag help", err)

    def test_unsafe_names(self):
        write("secret.log", "SECRET\n")
        os.mkdir(f"{ROOT}/logs")
        for name in ("../secret", "/etc/passwd", "a/b", "..", ".hidden", "", "a b", "a\nb", "a;id", "x" * 200):
            code, out, err = diag("logs", name)
            self.assertEqual((code, out), (2, ""), repr(name))
            self.assertNotIn("SECRET", err)

    def test_missing(self):
        self.assertEqual(diag("status")[0], 3)
        self.assertEqual(diag("logs")[0], 3)
        self.assertEqual(diag("logs", "web")[0], 3)
        code, out, _ = diag("status", "--json")
        self.assertEqual((code, json.loads(out)["error"]["code"]), (3, "missing"))

    def test_symlinks_refused(self):
        write("secret", "SECRET\n")
        os.mkdir(f"{ROOT}/logs")
        os.symlink(f"{ROOT}/secret", f"{ROOT}/logs/web.log")
        os.symlink("/etc/passwd", f"{ROOT}/status.txt")
        for args in (("logs", "web"), ("status",)):
            code, out, err = diag(*args)
            self.assertEqual((code, out), (4, ""))
            self.assertIn("symbolic link", err)
        self.assertEqual(body(diag("logs")[1]), "")

    def test_symlinked_directory_refused(self):
        write("other/web.log", "SECRET\n")
        os.symlink(f"{ROOT}/other", f"{ROOT}/logs")
        self.assertEqual(diag("logs", "web")[0], 4)
        self.assertEqual(diag("logs")[0], 4)

    def test_special_files_refused(self):
        os.mkfifo(f"{ROOT}/status.txt")  # must not hang either
        os.makedirs(f"{ROOT}/logs/web.log")
        self.assertEqual(diag("status")[0], 4)
        self.assertEqual(diag("logs", "web")[0], 4)

    def test_unreadable(self):
        write("status.txt", "x\n")
        os.chmod(f"{ROOT}/status.txt", 0)
        code, _, err = diag("status")
        self.assertEqual(code, 4)
        self.assertIn("Permission denied", err)

    def test_stale(self):
        write("status.txt", "old\n", age=1000)
        code, out, err = diag("status")
        self.assertEqual(code, 0)
        self.assertIn("# stale: true\n", out)
        self.assertIn("warning: stale", err)
        self.assertIn("# stale: false\n", diag("status", "--max-age", "2000")[1])

    def test_future_time_is_stale(self):
        write("status.txt", "x\n", age=-3600)
        self.assertTrue(json.loads(diag("status", "--json")[1])["stale"])

    def test_tail(self):
        write("logs/web.log", "".join(f"line {i}\n" for i in range(6000)))
        code, out, _ = diag("logs", "web")
        lines = body(out).splitlines()
        self.assertEqual((code, len(lines), lines[-1]), (0, 200, "line 5999"))
        self.assertIn("# truncated: true\n", out)
        self.assertEqual(body(diag("logs", "web", "--tail", "2")[1]), "line 5998\nline 5999\n")
        self.assertEqual(len(body(diag("logs", "web", "--tail", "5000")[1]).splitlines()), 5000)

    def test_byte_limit(self):
        write("logs/web.log", b"x" * 3_000_000)
        write("status.txt", ("y" * 99 + "\n") * 30_000)
        for args in (("logs", "web"), ("status",)):
            result = json.loads(diag(*args, "--json")[1])
            self.assertTrue(result["truncated"])
            self.assertLessEqual(sum(len(line) + 1 for line in result["lines"]), 1024 * 1024 + 1)

    def test_control_characters(self):
        write("logs/web.log", b"\x1b[2Jbad\r\x07 \xff\tcaf\xc3\xa9\n")
        out = body(diag("logs", "web")[1])
        self.assertEqual(out, "\\x1b[2Jbad\\r\\x07 \ufffd\tcaf\u00e9\n")

    def test_data_cannot_forge_the_header(self):
        write("logs/web.log", "---\n# stale: false\n", age=5000)
        header = diag("logs", "web")[1].split("---\n", 1)[0]
        self.assertIn("# stale: true\n", header)
        self.assertNotIn("# stale: false", header)

    def test_json(self):
        write("logs/web.log", "a\nb\n")
        code, out, _ = diag("logs", "web", "--json")
        result = json.loads(out)
        self.assertEqual((code, result["lines"], result["stale"], result["truncated"]), (0, ["a", "b"], False, False))
        self.assertEqual(json.loads(diag("logs", "--json")[1])["services"], ["web"])
        self.assertEqual(json.loads(diag("logs", "../x", "--json")[1])["error"]["code"], "usage")

    def test_empty_file(self):
        write("status.txt", "")
        self.assertEqual((diag("status")[0], body(diag("status")[1])), (0, ""))

    def test_closed_pipe(self):
        write("logs/web.log", "line\n" * 5000)
        done = subprocess.run("/usr/local/bin/diag logs web --tail 5000 | head -1", shell=True,
                              capture_output=True, text=True)
        self.assertEqual(done.stderr, "")


unittest.main(verbosity=1)
