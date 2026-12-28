# Deployment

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

- **Outbound network access.** The container can reach the internet, your LAN and services on the Docker host. A misled agent could send data out or probe other services. Use host firewall rules (the `DOCKER-USER` chain, for example) to allow only what you need.
- **Inbound access.** Allow only your PAM gateway to reach the SSH port. A direct connection is not recorded by the gateway. Published Docker ports can bypass host firewall tools such as `ufw`, so test the rule from another machine.
- **Separate identities.** An agent that uses your desktop login can reach everything that login can reach. For Infisical, [an agent can use every account you can](https://infisical.com/docs/documentation/platform/pam/ai-agents/overview), and MFA protects only the accounts that require it. Give agents their own identity, and never put administrative credentials in this container.
- **Sanitized exports.** Everything under `/diagnostics` is visible to every session and may be sent to a cloud model. Remove secrets and personal data before export. Environment variables and full `docker inspect` output often contain secrets.
- **Private configuration.** Keep addresses, hostnames and paths in `.env`, `compose.override.yaml` or `local/`. Git ignores them, and the `.dockerignore` allowlist keeps them out of the image.

## Exporting data

- Write regular files, not symbolic links, readable by UID 20000.
- Write to a temporary name and rename it, so that readers never see half a file.
- `diag` uses the file's modification time as its age. Do not refresh the time when collection failed.
- Rotate logs and delete old exports.

## Known limitations

- All sessions share one user and `/tmp`. They can see and stop each other's processes. Run separate containers for agents that must not affect each other.
- Processes started in a session can survive logout, and even the certificate's expiry. Restart the container to end them and clear `/tmp`.
- The kernel counts `TOOLBOX_USER_PROCS` per user ID. Several toolboxes on one Docker host can therefore share the limit.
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
| `fork: Resource temporarily unavailable` | The process limit was reached. Run `ssh ... pkill NAME` or restart |
| `diag` exits 3 or 4 | 3: the file was not exported. 4: it is a symbolic link, not a regular file, or not readable by UID 20000 |
| `scp` or `sftp` fails through Infisical | Output masking blocks file transfer |
