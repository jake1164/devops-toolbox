# DevOps Toolbox

A small Debian container that gives people and AI agents an SSH workspace for reading diagnostic data, without giving them access to the host or to Docker.

[Install workstation SSH shortcuts](docs/pam-sync.md) with Infisical PAM.

**It reads files that you supply. It does not collect anything.** You export logs and snapshots to a directory, and the container mounts that directory read-only. There is no live view of your containers.

```mermaid
flowchart LR
  A[Person or agent] -->|SSH certificate| T[Toolbox: diag, rg, jq, lnav]
  E[Your export job] -->|sanitized files| D[(Export directory)]
  D -->|read-only mount| T
```

| Document | Contents |
|---|---|
| [Deployment](docs/deployment.md) | Infisical, network rules, security boundaries, upgrades, troubleshooting |
| [Releasing](docs/releasing.md) | Release steps, verification, scan policy, GitHub settings |
| [Agent guide](docs/runtime-agent.md) | Instructions for agents inside the container |
| [Changelog](CHANGELOG.md) | Changes by version |

**Gateway deployments:** [Enable network isolation](docs/deployment.md#network-isolation) to restrict SSH sources and block outbound connections. The local quick start leaves networking unrestricted.

## Quick start

You need Docker Engine 24.0.2 or newer with Compose 2.14.2 or newer ([details](docs/deployment.md#requirements)) and an SSH user CA. To make a CA for a local trial:

```sh
mkdir -p local/exports/logs
ssh-keygen -t ed25519 -N '' -C trial-ca -f ~/toolbox-trial-ca
ssh-keygen -t ed25519 -N '' -f ~/toolbox-trial
ssh-keygen -s ~/toolbox-trial-ca -I trial -n devops -V +1h ~/toolbox-trial.pub
cp ~/toolbox-trial-ca.pub local/ca.pub
echo "hello from the demo log" > local/exports/logs/demo.log
chmod -R a+rX local
```

Start the container and note the host key fingerprint, so you can compare it on first connection:

```sh
docker compose up -d --build
docker compose exec toolbox ssh-keygen -lf /keys/host.pub
ssh -p 2222 -i ~/toolbox-trial devops@127.0.0.1 diag logs demo
```

`docker compose down` stops it and keeps the host key. Adding `-v` deletes the host key too.

## Diagnostic commands

| Command | Reads |
|---|---|
| `diag status`, `containers`, `stats`, `disk`, `health`, `mounts` | `/diagnostics/NAME.txt` |
| `diag logs` | Lists the logs in `/diagnostics/logs` |
| `diag logs SERVICE [--tail N]` | `/diagnostics/logs/SERVICE.log` |
| `diag guide` | The agent guide |

```console
$ diag logs web --tail 2
# source: /diagnostics/logs/web.log
# modified: 2026-01-01T12:00:00Z
# age_seconds: 42
# max_age_seconds: 900
# stale: false
# truncated: true
---
GET /health 200
GET / 200
```

- Data older than 15 minutes is marked stale. Change that with `--max-age SECONDS`.
- Stale data still exits 0, with a warning on stderr. Other exit codes are 2 for usage, 3 for missing data, and 4 for refused or unreadable files.
- `--json` returns one JSON object, including for errors.
- `--since` is not supported and returns an error.
- Symbolic links are refused, so export regular files.

## Included tools

- **Search and text:** ripgrep, fd, jq, yq, gawk, lnav, less, tree, file
- **Network:** curl, dig, ip, ss, nc, traceroute, openssl
- **Databases:** psql, mariadb, sqlite3
- **System:** ps, htop, lsof, iostat (these see the container or the kernel, not other containers)
- **Workspace:** python3, git, tmux, nano, vi, rsync, zip, unzip

`yq` is Debian's package of [kislyuk/yq](https://github.com/kislyuk/yq), which uses jq syntax. It is not mikefarah/yq. `pip` and `venv` are left out because sessions have no lasting writable space; to add Python packages, build your own image on top of this one.

## Configuration

Set these in a `.env` file next to `compose.yaml`, or use `compose.override.yaml` for anything else. Git ignores both.

| Variable | Default | Purpose |
|---|---|---|
| `TOOLBOX_IMAGE` | `devops-toolbox:local` | Image to run |
| `TOOLBOX_BIND`, `TOOLBOX_PORT` | `127.0.0.1`, `2222` | Listening address and port |
| `TOOLBOX_CA_FILE` | `./local/ca.pub` | SSH user CA **public** key, readable by everyone |
| `TOOLBOX_DIAGNOSTICS` | `./local/exports` | Exported data, readable by UID 20000 |
| `TOOLBOX_CPUS`, `TOOLBOX_MEMORY` | `4`, `2g` | CPU and memory limits. The CPU value cannot exceed the host's CPU count; `0` turns that limit off |
| `TOOLBOX_TMP_SIZE` | `1g` | Size of `/tmp`, which counts towards memory |
| `TOOLBOX_PIDS` | `512` | Process limit for the container |
| `TOOLBOX_USER_PROCS` | `384` | Process limit shared by all shell sessions; keep it below `TOOLBOX_PIDS` ([details](docs/deployment.md#process-limits)) |
| `TOOLBOX_RESTART` | `unless-stopped` | Restart policy |

The limits are ceilings, not reservations. The image is about 550 MB and is built for amd64 only.

## Development

```sh
docker compose build     # build
tests/repo.sh            # line endings and release rules
tests/run.sh             # build a throwaway image and test it
tests/run.sh auth diag   # run selected groups
IMAGE=devops-toolbox:local tests/engine24.sh  # same tests on Docker Engine 24
```

The tests use temporary keys, a random port and uniquely named resources, and remove only what they created. They are written for Linux, macOS and Git Bash on Windows, and have been run on Linux and Windows. `tests/engine24.sh` starts a privileged container to run the old engine, and needs an amd64 machine.

If you cloned on Windows before `.gitattributes` was added, clone again, so that your files have LF line endings.

## License

[MIT](LICENSE)
