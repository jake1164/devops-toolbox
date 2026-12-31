"""Check the legacy policy with native Linux tools inside a fresh network namespace."""
import ctypes
import os
from pathlib import Path
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from isolate import legacy_policies


def namespace():
    return os.readlink("/proc/self/ns/net")


def main():
    original = namespace()
    host = os.readlink("/proc/1/ns/net")
    libc = ctypes.CDLL(None, use_errno=True)
    if libc.unshare(0x40000000) != 0:  # CLONE_NEWNET
        raise SystemExit("Cannot create private network: " + os.strerror(ctypes.get_errno()))
    if namespace() in (original, host):
        raise SystemExit("Refusing to touch an existing network namespace")
    print("Private network:", namespace(), flush=True)
    for command, policy in legacy_policies("192.0.2.10"):
        binary = Path(command[0]).name
        for name in (binary, binary.replace("-legacy", "")):
            tool = next((p for p in (Path("/usr/sbin") / name, Path("/sbin") / name)
                         if os.access(p, os.X_OK)), None)
            if tool:
                break
        if not tool:
            raise SystemExit("Missing " + binary)
        listing = str(tool)[:-len("-restore")]
        version = subprocess.check_output([listing, "--version"])
        if b"nf_tables" in version:
            raise SystemExit("Need legacy tools, found " + version.decode())
        for flags in (["--test"], []):
            subprocess.run([str(tool)] + flags, input=policy.encode(), check=True)
        subprocess.run([listing, "-nvL"], check=True)
    print("Both native filter tables installed. Container traffic remains untested.")


if __name__ == "__main__":
    main()
