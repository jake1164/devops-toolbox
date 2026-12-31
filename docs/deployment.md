# Deployment

## Requirements

| | Minimum | Notes |
|---|---|---|
| **To run** the published image | Docker Engine 24.0.2, Compose 2.14.2, amd64 | Older Compose versions may start the container but ignore the CPU limit without a warning. Versions 2.5.1 to 2.12.2 did in our tests |
| **To build** the image | The same, with BuildKit (`docker buildx`) | The legacy builder fails on `COPY --chmod`. Building is not needed to deploy |

CI runs the full container test suite on the current engine and on Engine 24.0.2 with Compose 2.14.2. The suite has also been run by hand on Engine 24.0.2 with Compose 2.19.1 and on Engine 28.5.2.

Those tests use the official Docker engine on a current Linux kernel. They do not cover a NAS vendor's own engine build, kernel or user interface.

### Synology and other NAS systems

**The legacy backend still needs validation on Synology hardware.** Check these points on the device:

- **CPU limit.** Users report that some Synology kernels reject CPU limits with `NanoCPUs can not be set`, and the container is not created. If you see that, set `TOOLBOX_CPUS=0`. The memory and process limits stay in place.
- **Fewer than four CPUs.** Docker refuses a limit above the host's CPU count (`Range of CPUs is from...`). Set `TOOLBOX_CPUS` to the number of CPUs or lower.
- **Process limit.** Read the warnings from `docker compose up`. If the kernel does not support `pids_limit`, only `TOOLBOX_USER_PROCS` limits processes.
- **Image only.** To make sure the NAS never tries to build, delete the `build: .` line from your private copy of `compose.yaml` and set `TOOLBOX_IMAGE`.
- **Confirm the result** with `docker inspect CONTAINER`: look at `NanoCpus`, `Memory`, `PidsLimit`, `CapDrop`, `ReadonlyRootfs` and `SecurityOpt` under `HostConfig`.

A new container takes about 30 seconds to show `healthy` on Engine 24, because older engines wait a full interval before the first check. SSH is ready sooner.

## Legacy firewall on older NAS kernels

Optional host check from a trusted checkout on Linux with Python 3.6+ and native legacy tools:
`sudo python3 -I -B scripts/preflight.py`. This creates a temporary network namespace, verifies separation, then validates and installs synthetic rules inside it. The namespace disappears on exit. This checks native kernel support only. The container suite separately tests real SSH traffic.

For an nftables netlink startup failure, stop the existing project in its
manager. Keep the dedicated private bridge, CA, published port and named
volumes. Never run this backend with host or shared networking. It replaces
the entire IPv4 and IPv6 filter tables in its network namespace.

1. Set the image to the published v0.4.0 or newer release with its verified digest.
2. Keep isolation enabled, the existing source allowlist, NET_ADMIN and SETPCAP.
   Add `TOOLBOX_FIREWALL_BACKEND: "iptables-legacy"` under environment and
   `NET_RAW` under cap_add for legacy control sockets. For multi-file Compose
   append `-f compose.legacy.yaml` after `-f compose.isolated.yaml`.
3. Recreate the service in the same project. Both legacy restore tools must
   succeed before SSH starts. IPv6 drops all traffic. IPv4 permits only the
   same loopback and gateway flows described below. Kernel support for both
   filter tables and IPv4 conntrack is required. There is no automatic fallback.
4. Look for `network isolation enabled (iptables-legacy)`. Verify both tables
   with `docker exec CONTAINER iptables-legacy -nvL` and
   `docker exec CONTAINER ip6tables-legacy -nvL`. Check the SSH daemon's
   CapBnd in /proc/1/status is 00000000200400c1. Independent Docker root exec
   processes retain startup capabilities including NET_RAW.
5. Check gateway login, negative direct access, DNS and egress after recreation.
   A gateway on another Docker bridge can arrive via NAT. Do not allow an
   entire subnet or a shared proxy address to make a failed login work.
   If unsupported, stop the project. Roll back the image and Compose together,
   removing the legacy selector and NET_RAW together. Keep isolation enabled.

## Network isolation

Isolation is opt-in. Use the matching image and both Compose files from the same revision. Older images ignore these settings and would retain extra capabilities. Keep the default private bridge. **Never use host networking or share another service's network namespace.** Rules affect the entire namespace.

1. Confirm the gateway address as seen by SSH (first field of `echo "$SSH_CONNECTION"`). A shared NAT address allows every client behind it. Use a dedicated gateway and retain certificate authentication.
2. Set `TOOLBOX_SSH_ALLOWED_SOURCES` in a private `.env` to comma-separated IPv4 addresses or CIDRs, for example `192.0.2.10/32,198.51.100.8/32`. Prefer individual addresses. Set `TOOLBOX_BIND` to the host interface reachable by the gateway. Set `TOOLBOX_NETWORK_ISOLATION=true` in that file too so omitting the overlay causes startup to fail.
3. Run `docker compose -f compose.yaml -f compose.isolated.yaml up -d --build` for a local build. Include both files on subsequent updates.
4. For a single-file NAS project, append `NET_ADMIN` and `SETPCAP` to the existing five entries in `cap_add`. Under the existing service environment set `TOOLBOX_NETWORK_ISOLATION: "true"` and `TOOLBOX_SSH_ALLOWED_SOURCES: "192.0.2.10/32"` with your actual gateway. Recreate through the project manager (Build on FygoOS), preserving the host key volume. For vendor ACL issues use `diagnostics:/diagnostics:ro` and declare `diagnostics:` beside `hostkeys:` under top-level volumes. Supply exports separately.

With the default nftables backend, the entrypoint installs an inet filter in one transaction, replacing only its own `toolbox_filter` table. It permits IPv4 SSH on 2222 from the configured sources, replies to those connections, and local traffic between 127.0.0.1 endpoints for health checks and local tools. It drops other IP traffic including IPv6, forwarding and Docker DNS at 127.0.0.11. Collect network diagnostics outside this container. SSH can still carry data in either direction.

The entrypoint drops NET_ADMIN and SETPCAP from the bounding set and clears inheritable and ambient capabilities before executing sshd. Docker still grants startup capabilities to independent root exec processes, including health probes. Restrict Docker administration. Never mount its socket. A host administrator can change these rules. Health measures SSH readiness, not continuous firewall enforcement.

Verify a fresh gateway login, a denied direct connection and blocked outbound traffic after each deployment. Check `docker exec CONTAINER nft list table inet toolbox_filter` for counters. The default isolation backend requires kernel nftables inet and connection tracking support. Engine version alone does not establish support on Synology or FygoOS. If setup fails, inspect startup logs from the NAS manager. Keep the service stopped until corrected. To revert in a trusted environment, restore the original Compose configuration and image together and recreate without deleting volumes.

## SSH certificates

The server accepts a login only when all of these are true:

- The certificate is signed by a CA in `/trust/ca.pub`.
- It lists the principal `devops`. Certificates without principals are rejected.
- It is within its validity period.
- The login user is `devops`.

There are no passwords and no `authorized_keys`. Use a different CA for each host. A certificate for one host then does not work on another.

The CA file must be readable by everyone (`chmod 644`), because the container's root user cannot bypass file permissions. Restart the container after replacing the file.

## Infisical PAM

This follows Infisical's documentation and was tested with locally generated certificates. It has not been tested against a live Infisical installation.

1. Create an SSH account with the **Certificate** method, the username `devops`, and the toolbox's address and port. Your Infisical gateway must be able to reach that port.
2. [Each account has its own CA](https://infisical.com/docs/documentation/platform/pam/guides/ssh-certificate-auth). Copy its **public** key to `TOOLBOX_CA_FILE` yourself. Do not run Infisical's install command: it edits `sshd_config` and restarts SSH, which this read-only container does not allow.
3. Run a command: `infisical pam access FOLDER/ACCOUNT -- diag status`.

Confirm these points in your own setup:

- The certificate lists `devops` as a principal. If login fails, `docker compose logs toolbox` shows the reason.
- The session ends when you expect. SSH checks a certificate only at login, so the gateway has to enforce the session length.

### File transfer

SFTP is enabled because it grants nothing that shell access does not: a session can already copy data with `cat` or `scp -O`, and can write only to `/tmp`. Infisical's [output masking](https://infisical.com/docs/documentation/platform/pam/templates/overview), which is on by default in new SSH templates, blocks SFTP and SCP at the gateway. The toolbox does not weaken that, provided the gateway is the only way in. To turn SFTP off, mount your own `sshd_config` without the `Subsystem` line.

## What the container enforces

| Control | Enforced by |
|---|---|
| Certificate-only login, no root, no forwarding or tunnels | `sshd_config`, owned by root |
| Read-only root filesystem, data and CA | `compose.yaml` |
| No privilege gain: no sudo, no setuid files, `no-new-privileges` | Image and `compose.yaml` |
| Five capabilities for `sshd`, none for sessions | `compose.yaml` |
| CPU, memory, process and `/tmp` limits | `compose.yaml` and `start` |

Running the image without the supplied `compose.yaml` loses the controls it sets. `sshd` starts as root because it has to switch users.

## What you must enforce

- **Outbound network access without isolation.** The container can reach the internet, your LAN and services on the Docker host. A misled agent could send data out or probe other services. Use host firewall rules (the `DOCKER-USER` chain, for example) to allow only what you need.
- **Inbound access.** Allow only your PAM gateway to reach the SSH port. A direct connection is not recorded by the gateway. Published Docker ports can bypass host firewall tools such as `ufw`, so test the rule from another machine.
- **Separate identities.** An agent that uses your desktop login can reach everything that login can reach. For Infisical, [an agent can use every account you can](https://infisical.com/docs/documentation/platform/pam/ai-agents/overview), and MFA protects only the accounts that require it. Give agents their own identity, and never put administrative credentials in this container.
- **Sanitized exports.** Everything under `/diagnostics` is visible to every session and may be sent to a cloud model. Remove secrets and personal data before export. Environment variables and full `docker inspect` output often contain secrets.
- **Private configuration.** Keep addresses, hostnames and paths in `.env`, `compose.override.yaml` or `local/`. Git ignores them, and the `.dockerignore` allowlist keeps them out of the image.

## Process limits

Two separate limits apply:

| | `TOOLBOX_PIDS` (512) | `TOOLBOX_USER_PROCS` (384) |
|---|---|---|
| Counts | Every process and thread in the container, including `sshd` | Every process and thread of UID 20000 |
| Enforced by | The container's cgroup | `ulimit -u` (`RLIMIT_NPROC`), set when Bash starts |
| Scope | This container | All sessions together, **not each session** |

The gap between them leaves room for `sshd`, the health check and new logins.

- **Covered:** interactive logins, SSH commands, legacy `scp -O`, and everything started from them. A session cannot raise the limit.
- **Not covered:** SFTP, which runs inside `sshd` and cannot start programs, and `docker exec`. The container limit still applies to both.
- **It depends on Bash.** The limit is set in `/etc/bash.bashrc`. An image that changes the login shell or that file loses it. Setting it on `sshd` instead would cover every path, but would also block new logins once the limit is reached.
- **Other containers count too.** Without user namespaces, the kernel adds up all processes of UID 20000 on the host, including those in a second toolbox.

To recover when the limit is reached, run one command without an interactive shell, for example `ssh ... pkill -x NAME`. An interactive login may hang while Bash waits to start its helpers. Restarting the container always works.

## User and group IDs

Sessions run as UID and GID 20000. This is fixed in the image and cannot be configured. Only `/tmp` is written as this user, so the IDs matter only for **reading** `/diagnostics`.

Give UID 20000 read access to the export directory and nothing else. In order of preference:

1. Have the export job create files that UID or GID 20000 can read.
2. Make a dedicated export directory readable by everyone (`chmod -R a+rX`), if other local users may see the data.
3. On a NAS with vendor-managed permissions, grant read access through the vendor's tools, and then check it with `docker compose exec -u devops toolbox ls -l /diagnostics`.

- Compose's `group_add` does **not** help: `sshd` sets the groups again at login.
- Do not use `user:`. `sshd` has to start as root.
- Check that UID 20000 is not already a real account on the host. The kernel treats equal IDs as the same user for files and process limits.

## Exporting data

- Write regular files, not symbolic links, readable by UID 20000.
- Write to a temporary name and rename it, so that readers never see half a file.
- `diag` uses the file's modification time as its age. Do not refresh the time when collection failed.
- Rotate logs and delete old exports.

## Known limitations

- All sessions share one user and `/tmp`. They can see and stop each other's processes. Run separate containers for agents that must not affect each other.
- Processes started in a session can survive logout, and even the certificate's expiry. Restart the container to end them and clear `/tmp`.
- Docker reports an unhealthy container but does not restart it.
- Instructions in logs can mislead an agent. The container limits what a misled agent can reach; it cannot prevent the mistake.

## Upgrade and roll back

Published images have version tags only. There is no `latest`. Pin the digest as well:

```sh
# .env
TOOLBOX_IMAGE=ghcr.io/jake1164/devops-toolbox:vX.Y.Z@sha256:DIGEST
```

1. Read the changelog and note your current `TOOLBOX_IMAGE` value.
2. Change the value, then run `docker compose pull` and `docker compose up -d --no-build`.
3. Check that `docker compose ps` reports `healthy`, then log in.

To roll back, restore the old value and run `docker compose up -d --no-build`. Host keys are kept in the `hostkeys` volume.

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| Container keeps restarting | `docker compose logs toolbox` shows a `start:` message, usually about the CA file |
| `CA path is missing or not a file` | Docker creates a directory when the file does not exist. Remove the directory, then add the file |
| `Permission denied (publickey)` | See the server log: `not a listed principal`, `expired`, or a failed key when the CA does not match |
| Host key changed | The `hostkeys` volume was deleted. Verify the new fingerprint before accepting it |
| `exec ... no such file or directory` | Old Windows checkout with CRLF line endings. Clone again |
| Commands fail, but interactive login works, or the reverse | A capability is missing. Use the `cap_add` list in `compose.yaml` |
| `fork: Resource temporarily unavailable` | The [process limit](#process-limits) was reached. Run `ssh ... pkill -x NAME` or restart |
| `NanoCPUs can not be set` or `Range of CPUs is from...` | The host does not support the CPU limit. See [Synology and other NAS systems](#synology-and-other-nas-systems) |
| `diag` exits 3 or 4 | 3: the file was not exported. 4: it is a symbolic link, not a regular file, or not readable by UID 20000 |
| `scp` or `sftp` fails through Infisical | Output masking blocks file transfer |
