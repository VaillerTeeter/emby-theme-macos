#!/usr/bin/env bash
# shellcheck shell=bash
# shellcheck disable=SC2088
# =============================================================================
#  deploy-remote.sh — sync this repository to the nginx host and run the installer
#  Usage: ./scripts/deploy-remote.sh --host user@server <remote-site.conf> [options]
# =============================================================================
set -u

HOST=''
REMOTE_DIR='~/emby-theme-macos'
CONF=''
SYNC=1
ARGS=()

usage() {
  cat << 'EOF'
Usage: ./scripts/deploy-remote.sh --host user@server <site.conf> [options]

Options:
  --host <user@host>  SSH target that runs nginx
  --dir <path>        remote checkout directory (default: ~/emby-theme-macos)
  --conf <path>       remote site config path (alternative to the positional arg)
  --no-sync           skip rsync, run the installer only
  --help              show this help

Any other flags are passed through to install-theme-nginx.sh.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --host)
      HOST="${2:-}"
      shift 2
      ;;
    --dir)
      REMOTE_DIR="${2:-}"
      shift 2
      ;;
    --conf)
      CONF="${2:-}"
      shift 2
      ;;
    --no-sync)
      SYNC=0
      shift
      ;;
    --help | -h)
      usage
      exit 0
      ;;
    --)
      shift
      while [[ $# -gt 0 ]]; do
        ARGS+=("$1")
        shift
      done
      ;;
    -*)
      ARGS+=("$1")
      shift
      ;;
    *)
      if [[ -z ${CONF} ]]; then
        CONF="$1"
      else
        ARGS+=("$1")
      fi
      shift
      ;;
  esac
done

[[ -n ${HOST} ]] || {
  usage
  exit 1
}
[[ -n ${CONF} ]] || {
  echo 'missing remote site config path' >&2
  exit 1
}

ROOT="$(
  cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1
  pwd
)"

if [[ ${SYNC} == '1' ]]; then
  rsync -az --delete --exclude .git --exclude .DS_Store "${ROOT}/" "${HOST}:${REMOTE_DIR}/" || exit 1
fi

REMOTE_ARGS=''
for arg in "${ARGS[@]:-}"; do
  [[ -n ${arg} ]] || continue
  REMOTE_ARGS="${REMOTE_ARGS} $(printf '%q' "${arg}")"
done

# shellcheck disable=SC2029
ssh "${HOST}" "cd ${REMOTE_DIR} && ./install-theme-nginx.sh $(printf '%q' "${CONF}")${REMOTE_ARGS}"
