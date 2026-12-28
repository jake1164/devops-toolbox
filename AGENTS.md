# Working on this repository

These instructions are for changing the project. Instructions for agents working inside the container are in [docs/runtime-agent.md](docs/runtime-agent.md), which ships in the image.

- `Dockerfile`, `start`, `healthcheck`, `sshd_config` and `diag` make up the image. `compose.yaml` holds the runtime restrictions, and both halves matter.
- Run `tests/repo.sh` (Bash and Git) and `tests/run.sh` (Docker) before proposing a change. Add a test for each behavior you change.
- Do not widen access (capabilities, mounts, forwarding, writable paths, authentication) without a test that shows the need and an entry in the changelog.
- Enforce restrictions technically. Instructions to agents are guidance, not a control.
- `.dockerignore` is an allowlist. New image files must be added to it.
- Pin GitHub Actions to a commit SHA with a version comment.
- This repository is public. Use synthetic data and generic names. Never commit keys, certificates, hostnames, addresses or exported logs. Private configuration belongs in `local/`, `.env` or `compose.override.yaml`, which Git ignores.
- Record user-visible changes under **Unreleased** in `CHANGELOG.md`. Do not tag or publish unless asked.
