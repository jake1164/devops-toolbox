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

## Release

Run bash smoke.sh only on a disposable checkout with Docker Compose and port 2222 available. CI tests unsigned key rejection and signed login. Push a vMAJOR.MINOR.PATCH tag to publish the tested amd64 image to GHCR. Check package visibility separately. Keep deployment overrides outside the public repository and pin the deployed image by digest.
