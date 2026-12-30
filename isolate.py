"""Install the toolbox policy before sshd starts. Requires a private netns."""
import ipaddress
import os
import subprocess
import sys


def sources(value):
    networks = []
    for item in value.split(","):
        try:
            net = ipaddress.IPv4Network(item.strip(), strict=True)
        except ValueError:
            raise ValueError("expected comma-separated IPv4 addresses or CIDRs") from None
        if net.prefixlen == 0:
            raise ValueError("an unrestricted source is not allowed")
        networks.append(str(net))
    return ", ".join(networks)


def rules(value):
    # Only canonical addresses reach nft. Replace only our table in a single
    # transaction, including when a daemon restart reuses the network namespace.
    allowed = sources(value)
    return f"""
add table inet toolbox_filter
delete table inet toolbox_filter
table inet toolbox_filter {{
    chain input {{
        type filter hook input priority filter; policy drop;
        iifname "lo" ip saddr 127.0.0.1 ip daddr 127.0.0.1 accept
        ip saddr {{ {allowed} }} tcp dport 2222 ct state {{ new, established }} counter accept
        counter drop
    }}
    chain output {{
        type filter hook output priority filter; policy drop;
        oifname "lo" ip saddr 127.0.0.1 ip daddr 127.0.0.1 accept
        ip daddr {{ {allowed} }} tcp sport 2222 ct state established ct direction reply counter accept
        counter drop
    }}
    chain forward {{
        type filter hook forward priority filter; policy drop;
    }}
}}
"""


def main():
    mode = os.environ.get("TOOLBOX_NETWORK_ISOLATION", "false")
    value = os.environ.get("TOOLBOX_SSH_ALLOWED_SOURCES", "")
    with open("/proc/self/status") as status:
        caps = int(next(line.split()[1] for line in status if line.startswith("CapEff:")), 16)
    if mode == "false":
        if value or caps & (1 << 12):
            sys.exit("start: NET_ADMIN or allowed sources require TOOLBOX_NETWORK_ISOLATION=true")
        return
    if mode != "true":
        sys.exit("start: TOOLBOX_NETWORK_ISOLATION must be true or false")
    try:
        policy = rules(value)
    except ValueError as error:
        sys.exit(f"start: TOOLBOX_SSH_ALLOWED_SOURCES: {error}")
    for bit, name in ((12, "NET_ADMIN"), (8, "SETPCAP")):
        if not caps & (1 << bit):
            sys.exit(f"start: isolation requires {name}")
    try:
        subprocess.run(["/usr/sbin/nft", "-f", "-"], input=policy, text=True, check=True)
    except (OSError, subprocess.CalledProcessError):
        sys.exit("start: firewall installation failed, refusing SSH")
    print("start: network isolation enabled", file=sys.stderr)


if __name__ == "__main__":
    main()
