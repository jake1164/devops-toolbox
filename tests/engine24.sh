#!/bin/bash
# Runs the container suite on the oldest supported Docker Engine and Compose.
#   IMAGE=name tests/engine24.sh [group...]
# The engine runs in a privileged, disposable container. It shares this machine's
# kernel, so it cannot show how a NAS vendor's kernel behaves.
set -euo pipefail
cd "$(dirname "$0")/.."
export MSYS_NO_PATHCONV=1
: "${IMAGE:?set IMAGE to the image to test}"
ENGINE=${ENGINE:-docker:24.0.2-dind@sha256:1d148deae16a6bb4c89224c636e1fd1799a4d5925f545861ce0d7bea3a527b5d}
COMPOSE=${COMPOSE-2.14.2} # empty keeps the version bundled with ENGINE
COMPOSE_SHA256=${COMPOSE_SHA256-d056a8330a01f22c249b9fa03ad0d5be889b79b648cad43c8549eb4c3f8ff0ba}

name="toolbox-engine-$$-$RANDOM"
trap 'docker rm -f -v "$name" >/dev/null 2>&1 || true' EXIT
# This engine image defaults to legacy iptables, which newer kernels may not load.
docker run -d --privileged --name "$name" -e DOCKER_TLS_CERTDIR= --entrypoint sh "$ENGINE" -c '
  if ! iptables -t nat -L -n >/dev/null 2>&1; then
    echo "legacy iptables unavailable, using nftables"
    for t in iptables ip6tables; do ln -sf "$(command -v $t-nft)" "$(command -v $t)"; done
  fi
  exec dockerd-entrypoint.sh dockerd' >/dev/null
ready=
for _ in {1..60}; do
  if docker exec "$name" docker info >/dev/null 2>&1; then ready=1; break; fi
  sleep 1
done
if [ -z "$ready" ]; then
  echo "the old engine did not start:" >&2
  docker logs --tail 40 "$name" >&2
  exit 1
fi
docker logs "$name" 2>&1 | grep '^legacy iptables' || true
docker exec "$name" apk add -q bash coreutils curl openssh-client
if [ -n "$COMPOSE" ]; then
  docker exec "$name" sh -euc '
    plugin=/usr/local/libexec/docker/cli-plugins/docker-compose
    curl -fsSL --retry 3 -o "$plugin" "https://github.com/docker/compose/releases/download/v$1/docker-compose-linux-x86_64"
    echo "$2  $plugin" | sha256sum -c - >/dev/null
    chmod +x "$plugin"' sh "$COMPOSE" "$COMPOSE_SHA256"
fi
docker exec "$name" sh -c 'echo "engine $(docker version --format "{{.Server.Version}}"), compose $(docker compose version --short)"'
docker save "$IMAGE" | docker exec -i "$name" docker load
tar -cf - compose.yaml compose.isolated.yaml compose.legacy.yaml pam-sync.py tests | docker exec -i "$name" sh -c 'mkdir /src && tar -xf - -C /src'
docker exec -e IMAGE="$IMAGE" "$name" bash /src/tests/run.sh "$@"
