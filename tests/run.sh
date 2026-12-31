#!/bin/bash
# shellcheck disable=SC2016 # single-quoted commands expand inside the container
# Container test suite. Needs Bash, Docker Compose and OpenSSH.
#   tests/run.sh                 build a throwaway image and test it
#   IMAGE=name tests/run.sh      test an existing image without building
#   tests/run.sh auth isolation  run selected groups
# Everything created is named after this run and removed on exit.
set -euo pipefail
cd "$(dirname "$0")/.."

export MSYS_NO_PATHCONV=1 # Git Bash must not rewrite container paths
native() { if command -v cygpath >/dev/null; then cygpath -m "$1"; else echo "$1"; fi; }

run_id="toolbox-test-$$-$RANDOM"
work=$(native "$(mktemp -d)")
built=
projects=()

compose() { docker compose --env-file "$work/empty.env" -f compose.yaml "${extra_files[@]}" -p "$project" "$@"; }
extra_files=()

cleanup() {
  for project in "${projects[@]}"; do compose down -v --timeout 2 >/dev/null 2>&1 || true; done
  if [ -n "$built" ]; then docker image rm "$built" >/dev/null 2>&1 || true; fi
  rm -rf "$work"
}
trap cleanup EXIT

# shellcheck source=tests/lib.sh
. tests/lib.sh

health() { docker inspect --format '{{.State.Health.Status}}' "$(compose ps -aq toolbox)"; }
wait_health() { # STATUS SECONDS  what Docker itself reports
  local state=
  for _ in $(seq "$2"); do
    state=$(health)
    [ "$state" != "$1" ] || return 0
    sleep 1
  done
  echo "wanted $1, still $state"; compose logs --no-color; return 1
}
# Runs the probe directly. Docker schedules its first one only after an interval.
wait_ready() {
  for _ in {1..60}; do
    if compose exec -T toolbox healthcheck >/dev/null 2>&1; then return 0; fi
    sleep 0.5
  done
  echo "not ready"; compose logs --no-color; return 1
}
find_port() { port=$(compose port toolbox 2222); port=${port##*:}; }
start_toolbox() {
  compose up -d --no-build >/dev/null 2>&1 || { compose logs --no-color; return 1; }
  wait_ready && find_port
}

ssh_opts=(-F none -o BatchMode=yes -o IdentitiesOnly=yes -o IdentityAgent=none -o ConnectTimeout=10
  -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR)
as() { local key=$1; shift; ssh "${ssh_opts[@]}" -p "$port" -i "$work/$key" devops@127.0.0.1 "$@"; }
in_toolbox() { as good "$@"; }

make_cert() { # NAME CA [ssh-keygen options]
  local name=$1 ca=$2; shift 2
  cp "$work/client" "$work/$name"; cp "$work/client.pub" "$work/$name.pub"
  ssh-keygen -q -s "$work/$ca" -I "$name" "$@" "$work/$name.pub" 2>/dev/null
}

# A refused connection must not count as a rejected login: the client has to
# report an authentication failure and sshd has to log the matching reason.
rejected() { # DESCRIPTION KEY USER REASON
  local since out logs
  since=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  if out=$(ssh "${ssh_opts[@]}" -p "$port" -i "$work/$2" "$3@127.0.0.1" true 2>&1); then
    bad "$1" "login succeeded"; return
  fi
  if ! grep -q 'Permission denied (publickey)' <<<"$out"; then bad "$1" "not an auth failure: $out"; return; fi
  for _ in {1..10}; do
    logs=$(compose logs --no-color --since "$since" 2>&1)
    if grep -qE "$4" <<<"$logs"; then ok "$1"; return; fi
    sleep 0.3
  done
  bad "$1" "no log entry matching: $4
$logs"
}

test_auth() {
  start_toolbox || { bad "startup"; return; }
  expect "valid certificate logs in as devops" devops in_toolbox id -un
  rejected "unsigned key" client devops 'Failed publickey|Connection closed by authenticating user devops'
  rejected "wrong certificate authority" wrong_ca devops 'CA .* is not trusted|not listed in|Failed publickey'
  rejected "wrong principal" wrong_principal devops 'not a listed principal'
  rejected "missing principal" no_principal devops 'lacks principal'
  rejected "expired certificate" expired devops 'Certificate invalid: expired'
  rejected "root, even with a root principal" wrong_principal root 'root from .* not allowed'
  rejected "unknown user" good nobody 'nobody from .* not allowed'
  local methods
  methods=$(ssh "${ssh_opts[@]}" -o PreferredAuthentications=none -p "$port" devops@127.0.0.1 true 2>&1) || true
  case $methods in
    *'Permission denied (publickey).'*) ok "publickey is the only method offered" ;;
    *) bad "publickey is the only method offered" "$methods" ;;
  esac
  make_cert short ca -n devops -V "-5m:+3s"; sleep 4
  rejected "certificate that expired moments ago" short devops 'Certificate invalid: expired'
  for _ in {1..12}; do as client true 2>/dev/null || true; done
  expect "repeated failures do not lock out the shared address" ok in_toolbox echo ok
}

test_isolation() {
  start_toolbox || { bad "startup"; return; }
  expect "uid and gid" "20000 20000" in_toolbox 'echo $(id -u) $(id -G)'
  expect "PAM client bytes over SSH" "$(cat pam-sync.py)" in_toolbox "cat /usr/local/share/devops-toolbox/pam-sync.py"
  expect "no effective or permitted capabilities" "0000000000000000 0000000000000000" \
    in_toolbox "echo \$(awk '/CapEff|CapPrm/{print \$2}' /proc/self/status)"
  # CHOWN, SETGID, SETUID, SYS_CHROOT and AUDIT_WRITE only
  expect "capability bounding set" 00000000200400c1 in_toolbox "awk '/CapBnd/{print \$2}' /proc/self/status"
  expect "no-new-privileges and seccomp" "1 2" \
    in_toolbox "echo \$(awk '/^NoNewPrivs|^Seccomp:/{print \$2}' /proc/self/status)"
  expect "no sudo, doas or docker" "" in_toolbox 'for c in sudo doas docker; do if command -v $c; then :; fi; done'
  # find exits 1 for directories this user cannot enter
  expect "no setuid or setgid files" "" in_toolbox 'find / -xdev -type f -perm /6000 2>/dev/null; [ $? -le 1 ]'
  expect "no Docker socket" "" in_toolbox 'for s in /var/run/docker.sock /run/docker.sock; do if [ -e $s ]; then echo $s; fi; done'
  expect "only /tmp is writable" "/tmp" \
    in_toolbox 'for d in / /etc /etc/ssh /home/devops /usr/local/bin /run /keys /trust /diagnostics /var/tmp /tmp; do if touch $d/.w 2>/dev/null; then echo $d; rm $d/.w; fi; done'
  expect "SSH policy, CA and diagnostics cannot be changed" "" \
    in_toolbox 'for f in /etc/ssh/sshd_config /trust/ca.pub /diagnostics/logs/demo.log /run/toolbox-user-procs; do if { : >> $f; } 2>/dev/null; then echo $f; fi; done'
  expect "root filesystem is mounted read-only" ro in_toolbox "awk '\$2==\"/\"{split(\$4,o,\",\"); print o[1]}' /proc/mounts"
  expect_fail "host private key is unreadable" 1 '/keys/host: Permission denied' in_toolbox cat /keys/host
  expect "container environment is not passed to sessions" "" in_toolbox 'env | awk /TOOLBOX/'
  expect_fail "sshd environment is unreadable" 1 '/proc/1/environ: Permission denied' in_toolbox cat /proc/1/environ
  expect "/tmp runs scripts through an interpreter only" "ran blocked" \
    in_toolbox 'd=$(mktemp -d); printf "#!/bin/sh\necho ran\n" > $d/s; chmod +x $d/s; echo $(sh $d/s; $d/s 2>/dev/null || echo blocked); rm -r $d'

  expect_fail "local TCP forwarding refused" 255 'stdio forwarding failed' \
    ssh "${ssh_opts[@]}" -W 127.0.0.1:2222 -p "$port" -i "$work/good" devops@127.0.0.1
  expect_fail "remote TCP forwarding refused" 255 'remote port forwarding failed' \
    ssh "${ssh_opts[@]}" -o ExitOnForwardFailure=yes -R 0:127.0.0.1:9 -p "$port" -i "$work/good" devops@127.0.0.1 true
  local config
  config=$(compose exec -T toolbox /usr/sbin/sshd -T)
  local setting
  for setting in 'disableforwarding yes' 'permittunnel no' 'permitrootlogin no' 'passwordauthentication no' \
    'kbdinteractiveauthentication no' 'authorizedkeysfile none' 'authorizedkeyscommand none' \
    'permituserenvironment no' 'permituserrc no' 'usepam no'; do
    if grep -qix "$setting" <<<"$config"; then ok "sshd: $setting"; else bad "sshd: $setting"; fi
  done
}

test_sessions() {
  start_toolbox || { bad "startup"; return; }
  local out n
  out=$(printf 'tty; stty size; echo "user=$(id -un) procs=$(ulimit -u)"; exit\n' | ssh -tt "${ssh_opts[@]}" -p "$port" -i "$work/good" devops@127.0.0.1 2>&1) || true
  if grep -q '/dev/pts/' <<<"$out" && grep -q 'user=devops procs=64' <<<"$out"; then ok "interactive login shell with a PTY"; else bad "interactive login shell with a PTY" "$out"; fi
  expect_fail "exit status is passed through" 7 '^$' in_toolbox exit 7
  expect "tmux" ok in_toolbox 'tmux new -d "sleep 1" && tmux ls >/dev/null && echo ok'

  : > "$work/many"
  local pids=()
  for n in {1..8}; do
    in_toolbox 'touch /tmp/s.$$; for i in $(seq 50); do [ $(ls /tmp/s.* | wc -l) -ge 8 ] && echo together && exit; sleep .2; done' >> "$work/many" 2>&1 & pids+=($!)
  done
  wait "${pids[@]}" || true
  expect "eight sessions open at the same time" 8 grep -c together "$work/many"

  echo payload > "$work/upload"
  upload() { scp "${ssh_opts[@]}" -P "$port" -i "$work/good" "$work/upload" "devops@127.0.0.1:$1"; }
  check "scp in SFTP mode" upload /tmp/up
  expect "scp delivered the file" payload in_toolbox cat /tmp/up
  expect_fail "sftp cannot write outside /tmp" 1 'dest open .*/home/devops/up' upload /home/devops/up

  # This group sets the limit to 64. The kernel counts every process of the user,
  # whichever session started it, so two sessions of 45 cannot both fit.
  expect "limit applies to commands" 64 in_toolbox 'ulimit -Hu'
  expect_fail "limit cannot be raised" 1 'cannot modify limit' in_toolbox 'ulimit -u 500'
  local hogs=()
  for n in 1 2; do
    in_toolbox 'for i in $(seq 45); do sleep 60 & done; wait' >/dev/null 2>&1 & hogs+=($!)
  done
  sleep 3
  n=$(compose exec -T toolbox sh -c 'ps -u devops --no-headers | wc -l')
  if [ "$n" -ge 60 ] && [ "$n" -le 66 ]; then ok "sessions share one process limit"; else bad "sessions share one process limit" "$n processes"; fi
  check "the health probe still works at the limit" compose exec -T toolbox healthcheck
  check "a new single-command login can clean up" in_toolbox 'pkill -x sleep'
  wait "${hogs[@]}" 2>/dev/null || true
  expect "sessions work again afterwards" ok in_toolbox 'echo $(echo ok)'
  expect "no zombie processes" 0 in_toolbox 'ps -eo stat --no-headers | awk "/^Z/{n++} END{print n+0}"'
}

test_lifecycle() {
  start_toolbox || { bad "startup"; return; }
  # Engines before 25 run the first probe only after a full interval.
  check "Docker reports healthy with the default schedule" wait_health healthy 45
  local id before started
  id=$(compose ps -q toolbox)
  expect "default limits and restart policy" "4000000000 2147483648 512 unless-stopped" \
    docker inspect --format '{{.HostConfig.NanoCpus}} {{.HostConfig.Memory}} {{.HostConfig.PidsLimit}} {{.HostConfig.RestartPolicy.Name}}' "$id"
  expect "default /tmp size" 1024M in_toolbox "df -BM --output=size /tmp | tail -1 | tr -d ' '"
  expect "limits are enforced by the kernel" "2147483648 512" compose exec -T toolbox sh -c \
    'if [ -f /sys/fs/cgroup/pids.max ]; then echo $(cat /sys/fs/cgroup/memory.max /sys/fs/cgroup/pids.max); else echo $(cat /sys/fs/cgroup/memory/memory.limit_in_bytes /sys/fs/cgroup/pids/pids.max); fi'
  before=$(compose exec -T toolbox cat /keys/host.pub)
  case $before in 'ssh-ed25519 '*) ok "host key exists" ;; *) bad "host key exists" "$before" ;; esac
  expect "host key permissions" "700 root 600 root" compose exec -T toolbox sh -c 'echo $(stat -c "%a %U" /keys /keys/host)'
  check "write a marker to /tmp" in_toolbox touch /tmp/marker
  check "restart" compose restart -t 5
  check "ready after restart" wait_ready; find_port
  expect "host key survives restart" "$before" compose exec -T toolbox cat /keys/host.pub
  check "/tmp is cleared by restart" in_toolbox '[ ! -e /tmp/marker ]'

  started=$(docker inspect --format '{{.State.StartedAt}}' "$id")
  compose exec -T toolbox sh -c 'kill 1' >/dev/null 2>&1 || true # the exec may die with the container
  for _ in {1..40}; do
    [ "$(docker inspect --format '{{.State.StartedAt}}' "$id")" = "$started" ] || break
    sleep 0.5
  done
  if [ "$(docker inspect --format '{{.State.StartedAt}}' "$id")" != "$started" ]; then ok "Docker restarts the container after sshd dies"
  else bad "Docker restarts the container after sshd dies"; fi
  check "ready after the automatic restart" wait_ready

  check "remove the container" compose down
  # Same probe on a fast schedule, to see Docker report failure and recovery.
  printf 'services: {toolbox: {healthcheck: {interval: 2s, start_period: 1s}}}\n' > "$work/fast.yaml"
  compose() { docker compose --env-file "$work/empty.env" -f compose.yaml -f "$work/fast.yaml" --project-directory . -p "$project" "$@"; }
  start_toolbox || { bad "recreate"; return; }
  expect "host key survives recreation" "$before" compose exec -T toolbox cat /keys/host.pub
  check "healthy on a fast schedule" wait_health healthy 20
  check "break the probe" compose exec -T toolbox mv /keys/host.pub /keys/saved
  check "Docker reports unhealthy" wait_health unhealthy 30
  check "repair the probe" compose exec -T toolbox mv /keys/saved /keys/host.pub
  check "Docker reports recovery" wait_health healthy 20
}

refuses_start() { # DESCRIPTION MESSAGE [docker options]
  local name=$1 message=$2 out; shift 2
  if out=$(docker run --rm --name "$run_id-bad" --read-only --tmpfs /run --tmpfs /keys "$@" "$IMAGE" 2>&1); then
    bad "$name" "started"
  elif grep -q "$message" <<<"$out"; then ok "$name"; else bad "$name" "$out"; fi
}

test_config() {
  local ca_mount="$work/ca.pub:/trust/ca.pub:ro"
  refuses_start "unknown isolation mode" "must be true or false" -v "$ca_mount" -e TOOLBOX_NETWORK_ISOLATION=typo
  refuses_start "missing sources" "TOOLBOX_SSH_ALLOWED_SOURCES" -v "$ca_mount" -e TOOLBOX_NETWORK_ISOLATION=true
  refuses_start "missing network capability" "requires NET_ADMIN" -v "$ca_mount" -e TOOLBOX_NETWORK_ISOLATION=true -e TOOLBOX_SSH_ALLOWED_SOURCES=192.0.2.1
  refuses_start "missing drop capability" "requires SETPCAP" -v "$ca_mount" --cap-add NET_ADMIN --cap-drop SETPCAP -e TOOLBOX_NETWORK_ISOLATION=true -e TOOLBOX_SSH_ALLOWED_SOURCES=192.0.2.1
  mkdir -p "$work/dir"; echo garbage > "$work/garbage"; : > "$work/none"
  refuses_start "missing CA" 'is missing'
  refuses_start "CA path is a directory" 'is missing or not a file' -v "$work/dir:/trust/ca.pub:ro"
  refuses_start "empty CA" 'not a valid' -v "$work/none:/trust/ca.pub:ro"
  refuses_start "malformed CA" 'not a valid' -v "$work/garbage:/trust/ca.pub:ro"
  refuses_start "private key mounted as CA" 'PRIVATE key' -v "$work/ca:/trust/ca.pub:ro"
  refuses_start "invalid process limit" 'positive whole number' -v "$work/ca.pub:/trust/ca.pub:ro" -e TOOLBOX_USER_PROCS=lots
  expect "no keys baked into the image" "" docker run --rm --entrypoint sh "$IMAGE" -c \
    'find /keys /trust /diagnostics /etc/ssh -type f ! -name "*config" ! -name moduli && ! grep -rlE "BEGIN [A-Z ]*PRIVATE KEY" /etc /home /root /keys /trust /usr/local'
  expect "documented tools are installed" "" docker run --rm --entrypoint bash "$IMAGE" -c \
    'for t in rg fd jq yq gawk lnav git python3 curl rsync zip unzip dig ip ss nc traceroute htop ps lsof iostat sqlite3 psql mariadb tmux less nano vi tree file openssl; do command -v $t >/dev/null || echo $t; done'
  local labels
  labels=$(docker image inspect --format '{{json .Config.Labels}}' "$IMAGE")
  if grep -q com.docker.compose <<<"$labels"; then bad "no Compose labels on the image" "$labels"; else ok "no Compose labels on the image"; fi
  local label
  for label in title description source version revision licenses created; do
    if grep -q "org.opencontainers.image.$label\":\"[^\"]" <<<"$labels"; then ok "label $label"; else bad "label $label" "$labels"; fi
  done
}

test_diag() {
  # Fixtures live in a tmpfs, so symlinks and FIFOs work on any host OS.
  # Older engines ignore the tmpfs mode, so set it before dropping to devops.
  if docker run --rm -i --read-only --tmpfs /diagnostics --entrypoint sh "$IMAGE" -c \
    'chmod 1777 /diagnostics && exec setpriv --reuid=devops --regid=devops --clear-groups python3 -' \
    < tests/diag_test.py > "$work/diag.out" 2>&1; then ok "$(grep '^Ran' "$work/diag.out")"
  else bad "diag" "$(cat "$work/diag.out")"; fi
  start_toolbox || { bad "startup"; return; }
  expect "diag over SSH" ready in_toolbox "diag logs demo | sed '1,/^---\$/d'"
}

test_network() {
  check "policy validation and fail-closed installation" docker run --rm -i -e PYTHONPATH=/usr/local/share/devops-toolbox --entrypoint python3 "$IMAGE" - < tests/network_test.py
  local source network target
  start_toolbox || { bad "baseline startup"; return; }
  # Learn the source as observed through this engine's published port.
  source=$(in_toolbox 'echo "${SSH_CONNECTION%% *}"') || { bad "baseline SSH"; return; }
  network="${project}_default"
  peer() {
    docker run --rm --network "$network" --entrypoint nc "$IMAGE" -vz -w 3 "$target" 2222
  }
  address() {
    docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$(compose ps -q toolbox)"
  }
  target=$(address) || { bad "baseline address"; return; }
  check "peer can connect before isolation" peer
  export TOOLBOX_SSH_ALLOWED_SOURCES="192.0.2.0/28,$source"
  extra_files=(-f compose.isolated.yaml)
  if [ "${legacy:-no}" = yes ]; then
    extra_files+=(-f compose.legacy.yaml)
  fi
  start_toolbox || { bad "isolated startup"; return; }
  target=$(address) || { bad "isolated address"; return; }
  expect "allowed source authenticates" devops in_toolbox whoami
  expect_fail "other source blocked" 1 'timed out|Timeout' peer
  expect "daemon lost initialization capabilities" '00000000200400c1' compose exec -T toolbox \
    awk '/CapBnd/{print $2}' /proc/1/status
  expect "session bounding set after isolation" '00000000200400c1' in_toolbox \
    "awk '/CapBnd/{print \$2}' /proc/self/status"
  expect_fail "Docker DNS blocked" 9 'no servers could be reached' in_toolbox \
    'dig @127.0.0.11 +time=1 +tries=1 toolbox A'
  expect_fail "new outbound TCP blocked" 1 'timed out|Timeout' in_toolbox \
    'nc -vz -w 2 "${SSH_CONNECTION%% *}" 2222'
  check "restart isolated toolbox" compose restart -t 2 toolbox
  wait_ready && find_port || { bad "restart readiness"; return; }
  expect "SSH restored" devops in_toolbox whoami
  check "recreate isolated toolbox" compose up -d --force-recreate --no-build
  wait_ready && find_port || { bad "recreated startup"; return; }
  target=$(address) || { bad "recreated address"; return; }
  expect "SSH after recreation" devops in_toolbox whoami
  expect_fail "peer still blocked after recreation" 1 'timed out|Timeout' peer
}

test_legacy() {
  expect_fail "legacy control socket needs NET_RAW" 1 "PermissionError" docker run --rm --network none --cap-drop ALL --cap-add NET_ADMIN --entrypoint python3 "$IMAGE" -c 'import socket; socket.socket(socket.AF_INET, socket.SOCK_RAW, socket.IPPROTO_RAW)'
  local legacy=yes
  test_network
}

groups=("$@")
[ $# -gt 0 ] || groups=(auth isolation sessions lifecycle config diag network legacy)
for group in "${groups[@]}"; do
  declare -F "test_$group" >/dev/null || { echo "unknown group: $group" >&2; exit 2; }
done

: > "$work/empty.env"
failures="$work/failed"
: > "$failures"
mkdir -p "$work/exports/logs"
echo ready > "$work/exports/logs/demo.log"
for key in ca other_ca client; do ssh-keygen -qt ed25519 -N '' -C test -f "$work/$key"; done
make_cert good ca -n devops -V -5m:+1h
make_cert wrong_ca other_ca -n devops -V -5m:+1h
make_cert wrong_principal ca -n root -V -5m:+1h
make_cert no_principal ca -V -5m:+1h
make_cert expired ca -n devops -V -2h:-1h
chmod 755 "$work" "$work/exports" "$work/exports/logs"
chmod 644 "$work/exports/logs/demo.log" "$work/ca.pub"

if [ -z "${IMAGE:-}" ]; then
  IMAGE="$run_id:local"; built=$IMAGE
  echo "building $IMAGE"
  docker build -q --provenance=false -t "$IMAGE" . >/dev/null
fi
export TOOLBOX_IMAGE=$IMAGE TOOLBOX_BIND=127.0.0.1 TOOLBOX_PORT=0
export TOOLBOX_CA_FILE="$work/ca.pub" TOOLBOX_DIAGNOSTICS="$work/exports"
unset TOOLBOX_RESTART TOOLBOX_CPUS TOOLBOX_MEMORY TOOLBOX_PIDS TOOLBOX_TMP_SIZE TOOLBOX_USER_PROCS
unset TOOLBOX_NETWORK_ISOLATION TOOLBOX_SSH_ALLOWED_SOURCES

pids=()
for group in "${groups[@]}"; do
  project="$run_id-$group"; projects+=("$project")
  (
    trap - EXIT
    set +e
    [ "$group" != sessions ] || export TOOLBOX_USER_PROCS=64
    "test_$group"
    : > "$work/$group.done"
  ) > "$work/$group.log" 2>&1 &
  pids+=($!)
done
wait "${pids[@]}" || true

for group in "${groups[@]}"; do
  echo "== $group"; cat "$work/$group.log"
  [ -f "$work/$group.done" ] || { bad "group did not finish"; }
done
passed=$(cat "$work"/*.log | grep -c '^  ok' || true)
failed=$(wc -l < "$failures")
echo "passed: $passed, failed: $((failed))"
[ "$failed" -eq 0 ]
