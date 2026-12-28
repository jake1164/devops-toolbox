#!/bin/bash
# Release guards used by the workflow. Every check fails closed.
#   release.sh check-tag TAG
#   release.sh check-ancestry COMMIT MAIN_REF
#   release.sh check-unpublished OWNER/IMAGE TAG   (reads GHCR_USER and GHCR_TOKEN)
set -euo pipefail

die() { echo "release: $*" >&2; exit 1; }

check_tag() {
  local n='(0|[1-9][0-9]*)'
  [[ $1 =~ ^v$n\.$n\.$n$ ]] || die "'$1' is not a stable vMAJOR.MINOR.PATCH version"
}

check_ancestry() {
  git merge-base --is-ancestor "$1" "$2" || die "$1 is not part of $2"
}

# Credentials go through stdin so that they never appear in a process list.
request() { curl -sS --max-time 20 --retry 3 --retry-delay 2 -K - "$@"; }

check_unpublished() {
  local image=${1,,} tag=$2 token status
  token=$(printf 'user = "%s:%s"\n' "${GHCR_USER:?}" "${GHCR_TOKEN:?}" |
    request -f "https://ghcr.io/token?service=ghcr.io&scope=repository:$image:pull" |
    sed -nE 's/.*"token" *: *"([^"]+)".*/\1/p') || die "could not get a GHCR token, so $tag may already exist"
  [ -n "$token" ] || die "GHCR returned no token, so $tag may already exist"
  status=$(printf 'header = "Authorization: Bearer %s"\n' "$token" |
    request -I -o /dev/null -w '%{http_code}' \
      -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.docker.distribution.manifest.v2+json' \
      "https://ghcr.io/v2/$image/manifests/$tag") || die "GHCR is unreachable, so $tag may already exist"
  # Only an explicit "not found" is safe. A 401, 403 or 5xx proves nothing.
  case $status in
    404) echo "$image:$tag is not published yet" ;;
    200) die "$image:$tag is already published. Release a new version instead" ;;
    *) die "unexpected GHCR status $status, so $tag may already exist" ;;
  esac
}

case "${1:-} $#" in
  'check-tag 2') check_tag "$2" ;;
  'check-ancestry 3') check_ancestry "$2" "$3" ;;
  'check-unpublished 3') check_unpublished "$2" "$3" ;;
  *) die "usage: check-tag TAG | check-ancestry COMMIT REF | check-unpublished IMAGE TAG" ;;
esac
