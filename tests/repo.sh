#!/bin/bash
# Repository and release-rule tests. Needs only Bash and Git.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failed=0
passes() { local name=$1; shift; if "$@" >"$work/out" 2>&1; then echo "  ok    $name"; else echo "  FAIL  $name"; cat "$work/out"; failed=1; fi; }
fails() { local name=$1 want=$2; shift 2
  if "$@" >"$work/out" 2>&1; then echo "  FAIL  $name (accepted)"; failed=1
  elif grep -q "$want" "$work/out"; then echo "  ok    $name"
  else echo "  FAIL  $name (wrong error)"; cat "$work/out"; failed=1; fi; }
release() { bash "$root/scripts/release.sh" "$@"; }

echo "== line endings and modes"
# Capture first: in `! git ... | grep`, a failing git would look like "nothing found".
no_crlf() { local files; files=$(git ls-files --eol) && [ -n "$files" ] && ! grep -E '(i|w)/(crlf|mixed)' <<<"$files"; }
passes "no CRLF in the index or working tree" no_crlf
windows_checkout() {
  git -c core.autocrlf=true clone -q "$root" "$work/clone" && (cd "$work/clone" && no_crlf)
}
passes "a clone with core.autocrlf=true still gets LF" windows_checkout
executable() { [ "$(git ls-files -s "$@" | awk '$1==100755' | wc -l)" -eq $# ]; }
passes "scripts are executable in Git" executable start diag healthcheck tests/run.sh tests/repo.sh tests/engine24.sh scripts/release.sh
runtime_features() { [ -s Dockerfile ] && [ -s compose.yaml ] && ! grep -nE '^[^#]*(start[-_]interval|COPY.*(--parents|--exclude)|<<)' Dockerfile compose.yaml; }
passes "no features that need a newer engine than 24" runtime_features

echo "== assertion helpers"
assertion() { # STATUS_WANTED HELPER...   runs one helper on its own failure log
  local want=$1 failures="$work/helper"; shift
  : > "$failures"
  (. tests/lib.sh; "$@")
  [ "$(wc -l < "$failures")" -eq "$want" ]
}
silent() { return "$1"; }
passes "expect accepts matching output" assertion 0 expect x hi echo hi
passes "expect rejects a silent failure" assertion 1 expect x "" silent 1
passes "expect rejects a lost connection" assertion 1 expect x "" silent 255
passes "expect rejects matching output with a failure" assertion 1 expect x hi bash -c 'echo hi; exit 3'
passes "expect rejects different output" assertion 1 expect x hi echo ho
passes "check rejects a silent failure" assertion 1 check x silent 1
passes "expect_fail accepts the intended refusal" assertion 0 expect_fail x 4 denied bash -c 'echo denied; exit 4'
passes "expect_fail rejects success" assertion 1 expect_fail x 4 denied echo denied
passes "expect_fail rejects another exit status" assertion 1 expect_fail x 4 denied bash -c 'echo denied; exit 255'
passes "expect_fail rejects another message" assertion 1 expect_fail x 4 denied bash -c 'echo no route; exit 4'
passes "expect_fail cannot be told to expect success" assertion 1 expect_fail x 0 '' true

echo "== version tags"
for tag in v0.1.0 v1.0.0 v1.12.3 v10.20.30; do passes "accepts $tag" release check-tag "$tag"; done
for tag in v1.0 1.0.0 v1.0.0-rc.1 v1.0.0+build v01.0.0 v1.02.3 latest main v1.0.0.0 'v1.0.0 ' V1.0.0 $'v1.0.0\nx' ''; do
  fails "rejects '${tag//$'\n'/\\n}'" 'not a stable' release check-tag "$tag"
done

echo "== release commit must be on main"
git init -q -b main "$work/repo"
cd "$work/repo"
commit() { git -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false commit -q --allow-empty -m "$1"; }
commit one; first=$(git rev-parse HEAD); commit two
git switch -q -c side "$first"; commit side
passes "older main commit" release check-ancestry "$first" main
fails "side branch commit" 'is not part of' release check-ancestry side main
fails "unknown main ref" 'is not part of' release check-ancestry "$first" missing
cd "$root"

echo "== registry answers (stubbed curl)"
mkdir "$work/bin"
cat > "$work/bin/curl" <<'STUB'
#!/bin/bash
cat >/dev/null
case "$*" in
  *ghcr.io/token*) [ "$STUB_TOKEN" != fail ] || exit 22; echo "$STUB_TOKEN" ;;
  *) [ "$STUB_STATUS" != fail ] || exit 28; printf %s "$STUB_STATUS" ;;
esac
STUB
chmod +x "$work/bin/curl"
registry() { # TOKEN_RESPONSE MANIFEST_STATUS
  STUB_TOKEN=$1 STUB_STATUS=$2 GHCR_USER=u GHCR_TOKEN=t PATH="$work/bin:$PATH" release check-unpublished Owner/Image v1.0.0
}
good='{"token":"abc"}'
passes "404 means unpublished" registry "$good" 404
fails "200 means already published" 'already published' registry "$good" 200
for status in 401 403 429 500 503 000; do fails "status $status fails closed" 'may already exist' registry "$good" "$status"; done
fails "registry unreachable fails closed" 'unreachable' registry "$good" fail
fails "token request denied fails closed" 'could not get' registry fail 404
fails "token response without a token fails closed" 'no token' registry '{}' 404

echo "== workflow rules"
workflow=.github/workflows/build.yml
pinned() { local uses; uses=$(grep -E '^ *-? *uses:' "$workflow") && ! grep -vE '@[0-9a-f]{40} # v[0-9]' <<<"$uses"; }
passes "every action is pinned to a commit" pinned
one_push() { [ "$(grep -c 'docker push' "$workflow")" -eq 1 ] && ! grep -qE ':latest|pull_request_target' "$workflow"; }
passes "one push, no latest tag, no pull_request_target" one_push
same_runner() {
  local runners
  runners=$(grep '^    runs-on:' "$workflow") &&
    [ "$(wc -l <<<"$runners")" -eq 3 ] &&
    [ "$(sort -u <<<"$runners" | wc -l)" -eq 1 ] &&
    grep -Eq 'runs-on: ubuntu-[0-9]+[.][0-9]+$' <<<"$runners"
}
passes "build, transfer and publish use the same pinned runner" same_runner
same_check() {
  local verify publish
  verify=$(sed -n '/^  verify-transfer:/,/^  publish:/p' "$workflow" | sed -n '/actions\/download-artifact/,/tested \$TESTED_ID/p') &&
  publish=$(sed -n '/^  publish:/,$p' "$workflow" | sed -n '/actions\/download-artifact/,/tested \$TESTED_ID/p') &&
  grep -Fq '[ "$loaded" = "$TESTED_ID" ]' <<<"$verify" && [ "$verify" = "$publish" ]
}
passes "PR and publish verify the same image identity" same_check
publish_job() { sed -n '/^  publish:/,$p' "$workflow"; }
tag_only() { grep -q "if: github.event_name == 'push' && github.ref_type == 'tag' && github.event.created" <<<"$(publish_job)"; }
passes "publish runs only for newly created tags" tag_only
write_scope() { local rest; rest=$(sed '/^  publish:/,$d' "$workflow") && grep -q '^  build:' <<<"$rest" && ! grep -E ': *write|docker push' <<<"$rest"; }
passes "only the publish job has write access" write_scope

[ "$failed" -eq 0 ] && echo "all repository tests passed"
exit "$failed"
