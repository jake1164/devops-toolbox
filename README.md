# DevOps Toolbox

A Debian SSH workspace for reviewing selected logs and snapshots. Includes ripgrep, jq, Python, lnav, tmux, database clients and ffprobe. No Docker daemon access is needed.

## Local pilot

1. Create local/exports/logs and put a sanitized demo.log there. The container user (20000:20000) needs read access.
2. Copy a trusted SSH user CA **public** key to local/ca.pub. Keep all private keys outside the project.
3. Run `docker compose up -d --build`. Verify the host fingerprint with `docker compose exec toolbox ssh-keygen -lf /keys/host.pub`.
4. Connect with `ssh -p 2222 -i /path/to/client devops@127.0.0.1` using a matching client-cert.pub signed for principal devops. Run `diag logs demo`.
5. Stop with `docker compose down`. Retain the hostkeys volume for subsequent starts.

## Boundaries

The sample listens on loopback. Before remote use, configure gateway-only ingress and outbound firewall rules separately. The sample allows outbound connections. Disable direct access if session recording through a PAM gateway is required. Verify the gateway CA and principal before use. Host SSH remains independent.

Every session shares the devops UID and temporary storage. Keep admin credentials out. The daemon starts as root to switch identities. The login has no sudo. Only export sanitized regular files from a trusted producer. Everything under /diagnostics is visible. No collector is bundled. Supply status.txt, stats.txt, containers.txt, disk.txt, health.txt or mounts.txt for the corresponding diag commands. Logs show the last 200 lines of logs/SERVICE.log.

## Releases

Track changes in [CHANGELOG.md](CHANGELOG.md) under **Unreleased**. Before tagging, move those entries under a dated heading such as `## v0.1.0 - YYYY-MM-DD`, add a fresh Unreleased section, and commit the change.

Pull requests and pushes to main run the Docker smoke test without publishing. Run `bash smoke.sh` locally only in a disposable checkout with Docker Compose and port 2222 available.

To release a tested commit, create and push a new stable version tag. For example, for the first release:

```sh
git tag -a v0.1.0 -m "Release v0.1.0"
git push origin refs/tags/v0.1.0
```

The release job builds and tests the tagged revision, then pushes that same amd64 image as `ghcr.io/jake1164/devops-toolbox:v0.1.0`. Only new vMAJOR.MINOR.PATCH tags qualify. No latest, branch, prerelease, or SHA tags are published. Use a new version for fixes.

Check GHCR package visibility after the first release. Keep deployment overrides private and pin production images by digest.
