# Changelog

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project uses [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added

- SSH workspace that accepts only certificates, for the unprivileged `devops` user.
- Tools for searching logs, querying databases and inspecting a network.
- `diag` command that reads operator-supplied snapshots and logs from a read-only mount. It reports the source, modification time, age and staleness of the data, supports `--tail`, `--max-age` and `--json`, and returns distinct exit codes.
- `diag guide`, which prints instructions for AI agents.
- Container health check that verifies the SSH host key.
- Process limit for the `devops` user (`TOOLBOX_USER_PROCS`), shared by all shell sessions, so that a runaway session cannot stop others from logging in.
- Support for Docker Engine 24.0.2 and Compose 2.14.2, tested in CI.
- SFTP, so that current `scp` clients work.
- `fd` command name for Debian's `fdfind`.
- Settings for limits, ports, paths and restart policy through `.env`.
- OCI image labels, an SBOM and signed build provenance for releases.
- Vulnerability scanning on every build and weekly.
- Test suites for the container, `diag`, line endings and release rules.
- Dependabot updates for the base image and GitHub Actions.

### Changed

- Moved the base image from Debian 12 to Debian 13, pinned by digest.
- The container restarts automatically unless stopped, and its logs are rotated.
- `diag` prints a header before the data and escapes control characters. Unknown arguments are errors.
- Releases are refused when the version is already published, when the commit is not on `main`, or when GHCR gives an unclear answer. The published image is the exact image that passed the tests.
- Separated the instructions for repository development from those for agents inside the container.

### Removed

- FFmpeg, `wget`, `pip` and `venv`.

### Fixed

- Images built from a Windows checkout failed to start because of CRLF line endings.

### Security

- The container drops all Linux capabilities except the five that `sshd` needs.
- Removed setuid and setgid bits from every file in the image.
- Startup fails with a clear message when the CA file is missing, malformed or a private key.
- `diag` does not follow symbolic links and refuses anything but regular files.
- Turned off OpenSSH's per-source penalties, which would let one client behind a gateway lock out all the others.

[Unreleased]: https://github.com/jake1164/devops-toolbox/commits/main
