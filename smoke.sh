#!/bin/bash
set -euo pipefail
# Disposable CI checkout only
mkdir local
mkdir -p local/exports/logs
echo ready > local/exports/logs/demo.log
d=$(mktemp -d)
export COMPOSE_PROJECT_NAME="toolbox-test-$$"
trap 'docker compose down -v; rm -rf "$d" local' EXIT
for k in ca client; do ssh-keygen -qt ed25519 -N '' -f "$d/$k"; done
cp "$d/ca.pub" local/
chmod 755 local/exports local/exports/logs
chmod 644 local/exports/logs/demo.log local/ca.pub
docker compose up --build -d
for i in {1..15}; do
  ssh-keyscan -T 1 -p 2222 -t ed25519 127.0.0.1 > "$d/hosts" 2>/dev/null && break
  sleep 1
done
client=(ssh -o BatchMode=yes -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile="$d/hosts" -p 2222 -i "$d/client" devops@127.0.0.1)
if "${client[@]}" true; then exit 1; fi
ssh-keygen -q -s "$d/ca" -I smoke -n devops -V -1m:+5m "$d/client.pub"
"${client[@]}" 'test "$(id -un)" = devops && test ! -S /var/run/docker.sock && test ! -w /etc/ssh/sshd_config && test ! -r /keys/host && test ! -w /diagnostics && test "$(/usr/local/bin/diag logs demo)" = ready'
