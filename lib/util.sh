#!/usr/bin/env bash
# shellcheck shell=bash
# =============================================================================
#  util.sh — output helpers, hashing, atomic writes, template rendering
#  Compatible with bash 3.2 (macOS default) and bash 5 (Linux).
# =============================================================================

STAMP="$(date +%Y%m%d-%H%M%S)"

if [[ -t 1 ]] && [[ -z ${NO_COLOR:-} ]]; then
  C_RESET=$'\033[0m'
  C_OK=$'\033[32m'
  C_WARN=$'\033[33m'
  C_ERR=$'\033[31m'
  C_ASK=$'\033[36m'
  C_DIM=$'\033[2m'
else
  C_RESET=''
  C_OK=''
  C_WARN=''
  C_ERR=''
  C_ASK=''
  C_DIM=''
fi

ok() { printf '%s[OK]%s %s\n' "${C_OK}" "${C_RESET}" "$*"; }
warn() { printf '%s[!]%s %s\n' "${C_WARN}" "${C_RESET}" "$*" >&2; }
err() { printf '%s[X]%s %s\n' "${C_ERR}" "${C_RESET}" "$*" >&2; }
info() { printf '%s[i]%s %s\n' "${C_ASK}" "${C_RESET}" "$*"; }
dim() { printf '%s%s%s\n' "${C_DIM}" "$*" "${C_RESET}"; }
die() {
  err "$*"
  exit 1
}

have() { command -v "$1" > /dev/null 2>&1; }
have_fn() { type "$1" > /dev/null 2>&1; }
to_lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

hash8() {
  local file="$1"
  local out=''
  if have shasum; then
    out="$(shasum -a 256 "${file}" 2> /dev/null | cut -c1-8)"
  elif have sha256sum; then
    out="$(sha256sum "${file}" 2> /dev/null | cut -c1-8)"
  elif have md5sum; then
    out="$(md5sum "${file}" 2> /dev/null | cut -c1-8)"
  fi
  if [[ -z ${out} ]]; then
    out="$(cksum "${file}" 2> /dev/null | cut -d' ' -f1)"
  fi
  printf '%s' "${out:-0}"
}

ensure_dir() {
  local dir="$1"
  [[ -d ${dir} ]] || mkdir -p "${dir}" || return 1
}

backup_file() {
  local file="$1"
  local dest="${file}.bak-ves.${STAMP}"
  cp -p "${file}" "${dest}" 2> /dev/null || return 1
  printf '%s' "${dest}"
}

atomic_write() {
  local dest="$1"
  local tmp="${dest}.tmp.$$"
  cat > "${tmp}" || {
    rm -f "${tmp}"
    return 1
  }
  mv -f "${tmp}" "${dest}" || {
    rm -f "${tmp}"
    return 1
  }
}

# render_template <template> <output>
# Replaces @@KEY@@ with the value of environment variable TMPL_KEY.
render_template() {
  local tmpl="$1"
  local out="$2"
  [[ -f ${tmpl} ]] || die "template not found: ${tmpl}"
  have perl || die 'perl is required to render templates'
  perl -pe 's/\@\@([A-Z0-9_]+)\@\@/exists $ENV{"TMPL_".$1} ? $ENV{"TMPL_".$1} : "\@\@".$1."\@\@"/ge' \
    "${tmpl}" > "${out}"
}
