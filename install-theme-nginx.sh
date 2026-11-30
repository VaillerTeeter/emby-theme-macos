#!/usr/bin/env bash
# shellcheck shell=bash
# shellcheck disable=SC2034
# =============================================================================
#  install-theme-nginx.sh — inject the theme into an existing nginx site
#  Usage: ./install-theme-nginx.sh <site.conf> [options]
# =============================================================================
set -u

VES_ROOT="$(
  cd "$(dirname "${BASH_SOURCE[0]}")" || exit 1
  pwd
)"

# shellcheck source=/dev/null
. "${VES_ROOT}/lib/util.sh"
# shellcheck source=/dev/null
. "${VES_ROOT}/lib/detect.sh"
# shellcheck source=/dev/null
. "${VES_ROOT}/lib/deploy.sh"
# shellcheck source=/dev/null
. "${VES_ROOT}/lib/verify.sh"

ARG_CONF=''
MODULES=''
ENTRY_PATH='/web/index.html'
VERIFY_URL=''
DRY_RUN=0
NO_RELOAD=0
UNINSTALL=0
SKIP_VERIFY=0
VERIFY_BASE=''

usage() {
  cat << 'EOF'
Usage: ./install-theme-nginx.sh <site.conf> [options]

Arguments:
  <site.conf>         existing nginx site configuration for Emby

Options:
  --modules <a,b>     comma-separated module ids (default: none)
  --entry <path>      entry path to inject into (default: /web/index.html)
  --url <base>        verification base URL (default: https://<server_name>)
  --dry-run           print the plan and snippet, write nothing
  --uninstall         remove the include line, snippet and assets
  --no-reload         run nginx -t but do not reload
  --skip-verify       skip the GET-based checks
  --list              list available modules
  --help              show this help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --modules)
      MODULES="${2:-}"
      shift 2
      ;;
    --entry)
      ENTRY_PATH="${2:-}"
      shift 2
      ;;
    --url)
      VERIFY_URL="${2:-}"
      shift 2
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --uninstall)
      UNINSTALL=1
      shift
      ;;
    --no-reload)
      NO_RELOAD=1
      shift
      ;;
    --skip-verify)
      SKIP_VERIFY=1
      shift
      ;;
    --list)
      load_modules
      found="$(list_modules)"
      printf 'available modules: %s\n' "${found:-<none>}"
      exit 0
      ;;
    --help | -h)
      usage
      exit 0
      ;;
    --)
      shift
      [[ $# -gt 0 ]] && ARG_CONF="$1" && shift
      ;;
    -*)
      die "unknown option: $1 (see --help)"
      ;;
    *)
      [[ -z ${ARG_CONF} ]] || die "unexpected argument: $1"
      ARG_CONF="$1"
      shift
      ;;
  esac
done

[[ -n ${ARG_CONF} ]] || {
  usage
  exit 1
}

detect_all

if [[ -z ${VERIFY_URL} ]] && [[ -n ${SITE_DOMAIN} ]]; then
  VERIFY_URL="https://${SITE_DOMAIN}"
fi
VERIFY_BASE="${VERIFY_URL%/}"

stage_init
load_modules

if [[ ${UNINSTALL} == '1' ]]; then
  do_uninstall
  exit 0
fi

if [[ -z ${MODULES} ]]; then
  warn 'no modules selected (use --modules <a,b> or --list)'
fi
collect_modules
deploy_apply
