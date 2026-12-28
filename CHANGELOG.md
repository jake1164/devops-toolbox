# Changelog

## Unreleased

### Added

- Debian diagnostic workspace with SSH certificate login for the unprivileged devops user.
- Preinstalled tools for searching logs, querying databases, and inspecting media.
- The `diag` command reads operator-provided snapshots and application logs from a read-only mount.
- A loopback-only Compose example with persistent host keys, temporary storage, and CPU, memory, and process limits.
- Automated tests for certificate login, unsigned key rejection, and diagnostic access.

### Changed

- Restricted GHCR publishing to stable version tags. Pull requests and main branch builds run tests with read-only repository permissions.
