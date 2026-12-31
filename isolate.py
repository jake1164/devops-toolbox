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


def legacy_policies(value):
    # Each restore replaces just the filter table in this private namespace.
    # Do not modify Docker's NAT rules. No SSH until both commits succeed.
    base = ["*filter", ":INPUT DROP [0:0]", ":FORWARD DROP [0:0]", ":OUTPUT DROP [0:0]"]
    ipv4 = base + [
        "-A INPUT -i lo -s 127.0.0.1/32 -d 127.0.0.1/32 -j ACCEPT",
        "-A OUTPUT -o lo -s 127.0.0.1/32 -d 127.0.0.1/32 -j ACCEPT",
    ]
    for net in sources(value).split(", "):
        ipv4.extend([
            f"-A INPUT -s {net} -p tcp --dport 2222 -m conntrack --ctstate NEW,ESTABLISHED -j ACCEPT",
            f"-A OUTPUT -d {net} -p tcp --sport 2222 -m conntrack --ctstate ESTABLISHED --ctdir REPLY -j ACCEPT",
        ])
    return [
        (["/usr/sbin/ip6tables-legacy-restore"], "\n".join(base + ["COMMIT", ""])),
        (["/usr/sbin/iptables-legacy-restore"], "\n".join(ipv4 + ["COMMIT", ""])),
    ]


def main():
    mode = os.environ.get("TOOLBOX_NETWORK_ISOLATION", "false")
    value = os.environ.get("TOOLBOX_SSH_ALLOWED_SOURCES", "")
    backend = os.environ.get("TOOLBOX_FIREWALL_BACKEND", "nftables")
    if backend not in ("nftables", "iptables-legacy"):
        sys.exit("start: unknown TOOLBOX_FIREWALL_BACKEND")
    legacy = backend == "iptables-legacy"
    with open("/proc/self/status") as status:
        caps = int(next(line.split()[1] for line in status if line.startswith("CapEff:")), 16)
    if mode == "false":
        if legacy or caps & (1 << 13):
            sys.exit("start: legacy firewall or NET_RAW requires isolation")
        if value or caps & (1 << 12):
            sys.exit("start: NET_ADMIN or allowed sources require TOOLBOX_NETWORK_ISOLATION=true")
        return
    if mode != "true":
        sys.exit("start: TOOLBOX_NETWORK_ISOLATION must be true or false")
    try:
        policies = legacy_policies(value) if legacy else [(["/usr/sbin/nft", "-f", "-"], rules(value))]
    except ValueError as error:
        sys.exit(f"start: TOOLBOX_SSH_ALLOWED_SOURCES: {error}")
    required = [(12, "NET_ADMIN"), (8, "SETPCAP")]
    if legacy:
        required.append((13, "NET_RAW"))
    for bit, name in required:
        if not caps & (1 << bit):
            sys.exit(f"start: isolation requires {name}")
    try:
        for command, policy in policies:
            subprocess.run(command, input=policy, text=True, check=True)
    except (OSError, subprocess.CalledProcessError):
        sys.exit(f"start: {command[0]} firewall installation failed, refusing SSH")
    print(f"start: network isolation enabled ({backend})", file=sys.stderr)


if __name__ == "__main__":
    main()
