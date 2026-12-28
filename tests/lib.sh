# shellcheck shell=bash
# Assertions. Each one states the exit status it needs, so a command that fails
# silently can never pass as "no output". Failures are recorded in $failures.
# shellcheck disable=SC2154 # the script that sources this file sets $failures

ok() { echo "  ok    $1"; }
bad() { echo "  FAIL  $1"; [ -z "${2:-}" ] || printf '%s\n' "$2" | sed 's/^/          /'; echo x >> "$failures"; }

# check DESCRIPTION COMMAND...               exit 0
check() {
  local name=$1 out status=0; shift
  out=$("$@" 2>&1) || status=$?
  if [ "$status" -eq 0 ]; then ok "$name"; else bad "$name" "exit $status: $out"; fi
}
# expect DESCRIPTION OUTPUT COMMAND...       exit 0 and exactly this output
expect() {
  local name=$1 want=$2 out status=0; shift 2
  out=$("$@" 2>&1) || status=$?
  if [ "$status" -eq 0 ] && [ "$out" = "$want" ]; then ok "$name"
  else bad "$name" "wanted exit 0 and [$want], got exit $status and [$out]"; fi
}
# expect_fail DESCRIPTION STATUS REGEX COMMAND...   this exit status and a matching
# message, so that an unrelated error does not count as the intended refusal
expect_fail() {
  local name=$1 want=$2 regex=$3 out status=0; shift 3
  out=$("$@" 2>&1) || status=$?
  if [ "$want" -ne 0 ] && [ "$status" -eq "$want" ] && grep -qE -- "$regex" <<<"$out"; then ok "$name"
  else bad "$name" "wanted exit $want matching /$regex/, got exit $status and [$out]"; fi
}
