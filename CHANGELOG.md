# Changelog

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project uses [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.4.1] - 2026-12-30

### Fixed

- Use the same Ubuntu runner version for building and publishing. Pull requests now verify the saved image on a separate read-only runner before release. The v0.4.0 tag failed verification before publication. This patch includes its legacy firewall support.

## [0.4.0] - 2026-12-30

### Added

- Explicit iptables-legacy isolation for private bridge deployments on older kernels. Requires NET_RAW during startup for legacy control sockets. SSH starts only after both filter tables are installed and drops NET_RAW alongside NET_ADMIN and SETPCAP. The default backend remains nftables.
- The optional scripts/preflight.py checks native rule installation in a temporary namespace. The container suite now exercises both firewall backends. See docs/deployment.md for in-place upgrades and rollback.

## [0.3.1] - 2026-12-30

### Fixed

- Migrate legacy Zsh shortcuts with optional parentheses alongside plain functions while preserving unrelated profile settings. Reinstall with the new digest in docs/pam-sync.md after upgrading the serving image.

## [0.3.0] - 2026-12-30

### Added

- Optional workstation shortcut sync over Infisical PAM for PowerShell 7 and Zsh. The image supplies a read-only Python installer. Initial setup and digest changes require a successful MFA-protected PAM session.

## [0.2.0] - 2026-12-30

### Added

- Optional gateway-only IPv4 SSH and outbound filtering via `compose.isolated.yaml`. Startup requires NET_ADMIN to install nftables rules and SETPCAP to remove both capabilities before SSH. The base deployment retains its original capabilities.
- Network tests cover rejection of invalid settings, gateway access, denied peers, DNS, outbound TCP, restart and recreation.

## [0.1.0] - 2026-12-28

First public release: a restricted SSH workspace for reading diagnostic files that you supply. It does not collect data from the host or from Docker. See the [known limitations](docs/deployment.md#known-limitations).

### Added

- SSH access for the unprivileged `devops` user, using certificates only. SFTP and current `scp` clients work.
- `diag` command that reads operator-supplied snapshots and logs from a read-only mount. It reports the source, modification time, age and staleness of the data, supports `--tail`, `--max-age` and `--json`, and returns distinct exit codes.
- `diag guide`, which prints instructions for AI agents.
- Tools for searching logs, querying databases and inspecting a network, on a Debian 13 base image pinned by digest.
- Compose file with a loopback-only port, persistent host keys, automatic restart and log rotation. Limits, ports, paths and the restart policy can be set in `.env`.
- Container health check that verifies the SSH host key.
- Support for Docker Engine 24.0.2 and Compose 2.14.2 or newer, on amd64.
- OCI image labels, and signed build provenance and SBOM attestations for each release.

### Security

- Read-only root filesystem, `no-new-privileges`, no setuid or setgid files, and only the five Linux capabilities that `sshd` needs.
- No root login, passwords, `authorized_keys`, forwarding or tunnels.
- Limits on CPU, memory, temporary storage and processes. A separate process limit for the `devops` user, shared by all shell sessions, keeps a runaway session from blocking new logins.
- Startup fails with a clear message when the CA file is missing, malformed or a private key.
- `diag` does not follow symbolic links, refuses anything but regular files, and escapes control characters.
- OpenSSH's per-source penalties are off, because they would let one client behind a gateway lock out all the others.
- Only a new stable version tag on `main` can publish. The published image is the exact image that passed the tests, and existing versions are never replaced.

[Unreleased]: https://github.com/jake1164/devops-toolbox/compare/v0.2.0...HEAD
[0.2.0]: https://github.com/jake1164/devops-toolbox/releases/tag/v0.2.0
[0.1.0]: https://github.com/jake1164/devops-toolbox/releases/tag/v0.1.0
