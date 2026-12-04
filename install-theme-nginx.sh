#!/usr/bin/env bash
# shellcheck shell=bash
# =============================================================================
#  emby-theme-macos installer
#
#  Interactive, menu driven, accepts no command-line arguments.
#  UI specification: docs/menu.md
# =============================================================================

set -u

VES_ROOT=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
VES_VERSION='0.1.0'

TITLE_RULE='=================================================='
MARK_BEGIN='# >>> ves-theme >>>'
MARK_END='# <<< ves-theme <<<'
SNIPPET_NAME='snippet.conf'
THEME_SUBDIR='theme'
BACKUP_SUBDIR='backup'
ENTRY_DEFAULT='/web/index.html'
ENTRY_ALT='/'
PROBE_MARK='<!--ves:probe-->'

WORKDIR=''

# -----------------------------------------------------------------------------
# 1. Output
# -----------------------------------------------------------------------------
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  C_RESET=$(printf '\033[0m')
  C_BOLD=$(printf '\033[1m')
  C_CYAN=$(printf '\033[36m')
  C_GREEN=$(printf '\033[32m')
  C_YELLOW=$(printf '\033[33m')
  C_RED=$(printf '\033[31m')
else
  C_RESET=''
  C_BOLD=''
  C_CYAN=''
  C_GREEN=''
  C_YELLOW=''
  C_RED=''
fi

tty_clear() {
  if [ -t 1 ]; then
    printf '\033[H\033[2J'
  fi
}

print_title() {
  tty_clear
  printf '%s%s%s\n' "${C_CYAN}${C_BOLD}" "${TITLE_RULE}" "${C_RESET}"
  printf '%s  emby-theme-macos 安装器%s\n' "${C_CYAN}${C_BOLD}" "${C_RESET}"
  printf '%s%s%s\n' "${C_CYAN}${C_BOLD}" "${TITLE_RULE}" "${C_RESET}"
  printf '\n'
}

ok() {
  printf '  %s[OK]%s %s\n' "${C_GREEN}" "${C_RESET}" "$*"
}

fail() {
  printf '  %s[失败]%s %s\n' "${C_RED}" "${C_RESET}" "$*"
}

warn() {
  printf '  %s[!] %s%s\n' "${C_YELLOW}" "$*" "${C_RESET}"
}

err() {
  printf '  %s[X] %s%s\n' "${C_RED}" "$*" "${C_RESET}" >&2
}

info() {
  printf '  %s\n' "$*"
}

section() {
  printf '%s--- %s ---%s\n' "${C_BOLD}" "$1" "${C_RESET}"
}

die() {
  err "$*"
  cleanup
  exit 1
}

cleanup() {
  if [ -n "${WORKDIR}" ] && [ -d "${WORKDIR}" ]; then
    rm -rf "${WORKDIR}"
  fi
  WORKDIR=''
}

pause_return() {
  _msg="${1:-按回车返回菜单}"
  printf '\n%s:' "${_msg}"
  IFS= read -r _dummy || true
}

# -----------------------------------------------------------------------------
# 2. Small helpers
# -----------------------------------------------------------------------------
have() {
  command -v "$1" >/dev/null 2>&1
}

is_root() {
  [ "$(id -u)" = '0' ]
}

trim() {
  # Usage: trimmed=$(printf '%s' "$1" | trim)
  printf '%s' "$1" | tr -d '\r' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//'
}

# sha256 short hash of a file, falls back to cksum
hash8() {
  _f="$1"
  _h=''
  if have sha256sum; then
    _h=$(sha256sum "${_f}" 2>/dev/null | cut -c1-8)
  elif have shasum; then
    _h=$(shasum -a 256 "${_f}" 2>/dev/null | cut -c1-8)
  fi
  if [ -z "${_h}" ]; then
    _h=$(cksum "${_f}" 2>/dev/null | cut -d' ' -f1)
  fi
  printf '%s' "${_h:-00000000}"
}

now_stamp() {
  date '+%Y%m%d-%H%M%S'
}

now_human() {
  date '+%Y-%m-%d %H:%M:%S'
}

# -----------------------------------------------------------------------------
# 3. Modules
# -----------------------------------------------------------------------------
MODULE_IDS='probe loading home detail login trailer'
SELECTED=''

module_label() {
  case "$1" in
    probe) printf '探针' ;;
    loading) printf '加载页' ;;
    home) printf '首页轮播' ;;
    detail) printf '详情页' ;;
    login) printf '登录页' ;;
    trailer) printf '第三方播放器' ;;
    *) printf '%s' "$1" ;;
  esac
}

# Modules that are actually implemented so far.
module_available() {
  case "$1" in
    probe|loading|home|detail) return 0 ;;
  esac
  return 1
}

module_selected() {
  case " ${SELECTED} " in
    *" $1 "*) return 0 ;;
  esac
  return 1
}

module_toggle() {
  _id="$1"
  _out=''
  _found=0
  for _m in ${SELECTED}; do
    if [ "${_m}" = "${_id}" ]; then
      _found=1
      continue
    fi
    _out="${_out} ${_m}"
  done
  if [ "${_found}" = '0' ]; then
    _out="${_out} ${_id}"
  fi
  SELECTED=$(printf '%s' "${_out}" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]][[:space:]]*/ /g' -e 's/[[:space:]]*$//')
}

selected_labels() {
  _out=''
  for _m in ${SELECTED}; do
    if [ -n "${_out}" ]; then
      _out="${_out}, "
    fi
    _out="${_out}${_m}"
  done
  printf '%s' "${_out}"
}

# -----------------------------------------------------------------------------
# 4. Input / filesystem helpers
# -----------------------------------------------------------------------------
READ_Q=0
INPUT=''

# Reads one line into INPUT. Returns 1 on q or EOF (both mean cancel).
read_line() {
  READ_Q=0
  INPUT=''
  if ! IFS= read -r INPUT; then
    READ_Q=1
    return 1
  fi
  case "${INPUT}" in
    q|Q)
      READ_Q=1
      return 1
      ;;
  esac
  return 0
}

resolve_path() {
  _p="$1"
  if have realpath; then
    realpath "${_p}" 2>/dev/null && return 0
  fi
  if have readlink; then
    _r=$(readlink -f "${_p}" 2>/dev/null)
    if [ -n "${_r}" ]; then
      printf '%s' "${_r}"
      return 0
    fi
  fi
  printf '%s' "${_p}"
}

# stdin -> dest, written to a temp file next to dest and renamed
atomic_write() {
  _dest="$1"
  _tmp="${_dest}.tmp.$$"
  if ! cat > "${_tmp}"; then
    rm -f "${_tmp}"
    return 1
  fi
  if [ -e "${_dest}" ]; then
    chmod --reference="${_dest}" "${_tmp}" 2>/dev/null || true
  fi
  mv -f "${_tmp}" "${_dest}" 2>/dev/null || {
    rm -f "${_tmp}"
    return 1
  }
  return 0
}

# backup_file <src> <backup-dir> -> prints backup path
backup_file() {
  _src="$1"
  _dir="$2"
  mkdir -p "${_dir}" 2>/dev/null || return 1
  _dst="${_dir}/$(basename "${_src}").$(now_stamp)"
  cp -p "${_src}" "${_dst}" 2>/dev/null || return 1
  printf '%s' "${_dst}"
}

# -----------------------------------------------------------------------------
# 5. nginx runner
# -----------------------------------------------------------------------------
RUNNER=''          # native | docker
NGX_CONTAINER=''
CONF_IN_NGINX=''   # path as seen by nginx (container path when docker)

NGINX_BIN=''

nginx_test_text() {
  if [ "${RUNNER}" = 'docker' ]; then
    printf 'docker exec %s nginx -t' "${NGX_CONTAINER}"
  elif [ -n "${NGINX_BIN}" ]; then
    printf '%s -t' "${NGINX_BIN}"
  else
    printf 'nginx -t'
  fi
}

nginx_reload_text() {
  if [ "${RUNNER}" = 'docker' ]; then
    printf 'docker exec %s nginx -s reload' "${NGX_CONTAINER}"
  elif have systemctl && systemctl is-active --quiet nginx 2>/dev/null; then
    printf 'systemctl reload nginx'
  elif [ -n "${NGINX_BIN}" ]; then
    printf '%s -s reload' "${NGINX_BIN}"
  else
    printf 'nginx -s reload'
  fi
}

run_nginx_test() {
  if [ "${RUNNER}" = 'docker' ]; then
    docker exec "${NGX_CONTAINER}" nginx -t >"${WORKDIR}/nginx-t.log" 2>&1
    return $?
  fi
  if [ -z "${NGINX_BIN}" ]; then
    printf 'nginx: executable not found on this host\n' >"${WORKDIR}/nginx-t.log" 2>&1
    return 1
  fi
  "${NGINX_BIN}" -t >"${WORKDIR}/nginx-t.log" 2>&1
}

run_nginx_reload() {
  if [ "${RUNNER}" = 'docker' ]; then
    docker exec "${NGX_CONTAINER}" nginx -s reload >"${WORKDIR}/nginx-reload.log" 2>&1
    return $?
  fi
  if have systemctl && systemctl is-active --quiet nginx 2>/dev/null; then
    systemctl reload nginx >"${WORKDIR}/nginx-reload.log" 2>&1
    return $?
  fi
  if [ -z "${NGINX_BIN}" ]; then
    printf 'nginx: executable not found on this host\n' >"${WORKDIR}/nginx-reload.log" 2>&1
    return 1
  fi
  "${NGINX_BIN}" -s reload >"${WORKDIR}/nginx-reload.log" 2>&1
}

# Absolute path of a host nginx binary. Container processes must not count:
# their argv path only exists inside the container image.
resolve_nginx_bin() {
  NGINX_BIN=''
  if have nginx; then
    NGINX_BIN=$(command -v nginx 2>/dev/null)
    if [ -n "${NGINX_BIN}" ]; then
      return 0
    fi
  fi
  _ps=$(ps -eo args= 2>/dev/null | grep 'nginx: master process' | grep -v grep | head -n 5)
  if [ -n "${_ps}" ]; then
    while IFS= read -r _line; do
      _cand=${_line##*master process }
      _cand=${_cand%% *}
      case "${_cand}" in
        /*)
          if [ -x "${_cand}" ]; then
            NGINX_BIN="${_cand}"
            return 0
          fi
          ;;
      esac
    done <<EOF
${_ps}
EOF
  fi
  for _c in /usr/sbin/nginx /usr/local/sbin/nginx /usr/local/nginx/sbin/nginx \
    /opt/nginx/sbin/nginx /usr/bin/nginx /snap/bin/nginx; do
    if [ -x "${_c}" ]; then
      NGINX_BIN="${_c}"
      return 0
    fi
  done
  return 1
}

# Containers that look like nginx: image name match, or a published :443.
nginx_containers() {
  have docker || return 1
  _all=$(docker ps --format '{{.Names}}|{{.Image}}|{{.Ports}}' 2>/dev/null)
  [ -n "${_all}" ] || return 1
  while IFS='|' read -r _cn _ci _cp; do
    [ -n "${_cn}" ] || continue
    case "${_ci}" in
      *nginx*|*Nginx*|*NGINX*)
        printf '%s|%s|%s\n' "${_cn}" "${_ci}" "${_cp}"
        continue
        ;;
    esac
    case "${_cp}" in
      *:443-*|*:443,*)
        printf '%s|%s|%s\n' "${_cn}" "${_ci}" "${_cp}"
        ;;
    esac
  done <<EOF
${_all}
EOF
}

# 0 chosen | 2 several candidates | 1 none
_pick_container() {
  NGX_CONTAINER=''
  _cands=$(nginx_containers)
  [ -n "${_cands}" ] || return 1
  _cnt=$(printf '%s\n' "${_cands}" | wc -l | tr -d ' ')
  if [ "${_cnt}" -eq 1 ]; then
    NGX_CONTAINER=$(printf '%s\n' "${_cands}" | head -n 1 | cut -d'|' -f1)
    return 0
  fi
  _hit=''
  while IFS='|' read -r _cn _ci _cp; do
    case "${_cp}" in
      *:443-*|*:443,*)
        _hit="${_cn}"
        break
        ;;
    esac
  done <<EOF
${_cands}
EOF
  if [ -n "${_hit}" ]; then
    NGX_CONTAINER="${_hit}"
    return 0
  fi
  return 2
}

listening_443() {
  _l=''
  if have ss; then
    _l=$(ss -ltnp 2>/dev/null | grep -E ':443[[:space:]]' | head -n 1)
  fi
  if [ -z "${_l}" ] && have netstat; then
    _l=$(netstat -ltnp 2>/dev/null | grep -E ':443[[:space:]]' | head -n 1)
  fi
  if [ -z "${_l}" ] && have lsof; then
    _l=$(lsof -nP -iTCP:443 -sTCP:LISTEN 2>/dev/null | tail -n +2 | head -n 1)
  fi
  printf '%s' "${_l}"
}

# 0 decided | 1 undecided (ask) | 2 several containers (ask)
detect_runner() {
  RUNNER=''
  NGX_CONTAINER=''
  NGINX_BIN=''
  _l=$(listening_443)

  if [ -n "${_l}" ] && printf '%s' "${_l}" | grep -qE 'docker-proxy|containerd'; then
    _pick_container
    case $? in
      0)
        RUNNER='docker'
        return 0
        ;;
      2) return 2 ;;
    esac
    return 1
  fi

  # A process named nginx owns :443. With host networking that is a container
  # process, so the decision only counts when this host really has the binary.
  if [ -n "${_l}" ] && printf '%s' "${_l}" | grep -q 'nginx'; then
    if resolve_nginx_bin; then
      RUNNER='native'
      return 0
    fi
    _pick_container
    case $? in
      0)
        RUNNER='docker'
        return 0
        ;;
      2) return 2 ;;
    esac
    return 1
  fi

  if resolve_nginx_bin; then
    RUNNER='native'
    return 0
  fi
  _pick_container
  case $? in
    0)
      RUNNER='docker'
      return 0
      ;;
    2) return 2 ;;
  esac
  return 1
}

# host path -> container path, prints nothing when unmapped
container_path_for() {
  _host="$1"
  _out=''
  _mounts=$(docker inspect -f '{{range .Mounts}}{{.Source}}|{{.Destination}}{{"\n"}}{{end}}' "${NGX_CONTAINER}" 2>/dev/null)
  while IFS='|' read -r _src _dst; do
    [ -n "${_src}" ] || continue
    case "${_host}" in
      "${_src}")
        _out="${_dst}"
        break
        ;;
      "${_src}"/*)
        _out="${_dst}${_host#${_src}}"
        break
        ;;
    esac
  done <<EOF
${_mounts}
EOF
  printf '%s' "${_out}"
}

# Paths as nginx sees them (container paths when nginx runs in docker).
HOME_IN_NGINX=''
SNIPPET_IN_NGINX=''

sync_nginx_paths() {
  HOME_IN_NGINX=''
  SNIPPET_IN_NGINX=''
  [ -n "${HOME_DIR}" ] || return 0
  if [ "${RUNNER}" = 'docker' ]; then
    HOME_IN_NGINX=$(container_path_for "${HOME_DIR}")
  else
    HOME_IN_NGINX="${HOME_DIR}"
  fi
  if [ -n "${HOME_IN_NGINX}" ]; then
    SNIPPET_IN_NGINX="${HOME_IN_NGINX}/${SNIPPET_NAME}"
  fi
  return 0
}

# container path -> host path (identity outside docker)
include_to_host() {
  _p="$1"
  if [ "${RUNNER}" = 'docker' ]; then
    _h=$(host_path_for "${_p}")
    if [ -n "${_h}" ]; then
      printf '%s' "${_h}"
      return 0
    fi
  fi
  printf '%s' "${_p}"
}

# -----------------------------------------------------------------------------
# 6. Site configuration parsing
# -----------------------------------------------------------------------------
BLOCK_COUNT=0

parse_conf() {
  _conf="$1"
  unset B_START B_END B_LISTEN B_NAME B_PROXY B_PROXYLOC B_HEADERS
  BLOCK_COUNT=0
  while IFS=$'\t' read -r _tag _idx _v1 _v2; do
    case "${_tag}" in
      B)
        BLOCK_COUNT="${_idx}"
        B_START[${_idx}]="${_v1}"
        ;;
      E) B_END[${_idx}]="${_v1}" ;;
      L) B_LISTEN[${_idx}]="${_v1}" ;;
      S) B_NAME[${_idx}]="${_v1}" ;;
      P)
        B_PROXYLOC[${_idx}]="${_v1}"
        B_PROXY[${_idx}]="${_v2}"
        ;;
      H)
        if [ -n "${B_HEADERS[${_idx}]:-}" ]; then
          B_HEADERS[${_idx}]="${B_HEADERS[${_idx}]}
${_v1}"
        else
          B_HEADERS[${_idx}]="${_v1}"
        fi
        ;;
    esac
  done < <(awk '
    function strip(l) { sub(/#.*/, "", l); return l }
    {
      s = strip($0)
      if (depth == 0 && open == 0) {
        if (s ~ /(^|[ \t])server[ \t]*\{/) {
          n++
          open = 1
          curloc = ""
          pending = 0
          print "B\t" n "\t" NR
        } else if (s ~ /^[ \t]*server[ \t]*$/) {
          pending = NR
        } else if (pending > 0 && s ~ /^[ \t]*\{/) {
          n++
          open = 1
          curloc = ""
          print "B\t" n "\t" pending
          pending = 0
        } else {
          pending = 0
        }
      }
      if (open == 1) {
        if (s ~ /^[ \t]*location[ \t]/) {
          v = s
          sub(/^[ \t]*location[ \t]+/, "", v)
          sub(/[ \t]*\{.*/, "", v)
          curloc = v
        }
        if (s ~ /^[ \t]*listen[ \t]/) {
          v = s
          sub(/^[ \t]*listen[ \t]+/, "", v)
          sub(/;.*/, "", v)
          sub(/[ \t]+$/, "", v)
          if (listens[n] == "") listens[n] = v
          else listens[n] = listens[n] "|" v
        }
        if (s ~ /^[ \t]*server_name[ \t]/ && sname[n] == "") {
          v = s
          sub(/^[ \t]*server_name[ \t]+/, "", v)
          sub(/[ \t;].*/, "", v)
          sname[n] = v
          print "S\t" n "\t" v
        }
        if (s ~ /^[ \t]*proxy_pass[ \t]/) {
          v = s
          sub(/^[ \t]*proxy_pass[ \t]+/, "", v)
          sub(/[ \t;].*/, "", v)
          if (pp[n] == "" || (ploc[n] != "/" && curloc == "/")) {
            pp[n] = v
            ploc[n] = curloc
            print "P\t" n "\t" curloc "\t" v
          }
        }
        if (s ~ /^[ \t]*proxy_set_header[ \t]/) {
          h = s
          sub(/^[ \t]+/, "", h)
          sub(/[ \t]+$/, "", h)
          print "H\t" n "\t" h
        }
        if (s ~ /^[ \t]*proxy_http_version[ \t]/) {
          h = s
          sub(/^[ \t]+/, "", h)
          sub(/[ \t]+$/, "", h)
          print "H\t" n "\t" h
        }
      }
      t = s
      o = gsub(/\{/, "{", t)
      t = s
      c = gsub(/\}/, "}", t)
      depth += o - c
      if (open == 1 && depth == 0) {
        print "E\t" n "\t" NR
        open = 0
      }
    }
    END {
      for (i = 1; i <= n; i++) {
        if (listens[i] != "") print "L\t" i "\t" listens[i]
      }
    }
  ' "${_conf}")
}

# -----------------------------------------------------------------------------
# 7. Derivation
# -----------------------------------------------------------------------------
REAL_CONF=''
ENTRY=''
ENTRY_SCHEME=''
HOME_DIR=''
THEME_DIR=''
BACKUP_DIR=''
SNIPPET_PATH=''
BLOCK_IDX=''
BUILD_ID=''

block_scheme() {
  _i="$1"
  _l="${B_LISTEN[${_i}]:-}"
  case "${_l}" in
    *ssl*) printf 'https'; return 0 ;;
  esac
  case "${_l}" in
    *443*) printf 'https'; return 0 ;;
  esac
  printf 'http'
}

block_host() {
  _i="$1"
  _n="${B_NAME[${_i}]:-}"
  case "${_n}" in
    ''|'_'|'localhost') printf '127.0.0.1' ;;
    *) printf '%s' "${_n}" ;;
  esac
}

# Port taken from the listen directives (joined with |). Prefers an ssl/443
# listen when the block listens on several ports.
block_port() {
  _i="$1"
  _l="${B_LISTEN[${_i}]:-}"
  _first=''
  _pick=''
  while [ -n "${_l}" ]; do
    case "${_l}" in
      *'|'*)
        _tok=${_l%%|*}
        _l=${_l#*|}
        ;;
      *)
        _tok=${_l}
        _l=''
        ;;
    esac
    [ -n "${_first}" ] || _first="${_tok}"
    case "${_tok}" in
      *ssl*|*443*)
        _pick="${_tok}"
        break
        ;;
    esac
  done
  [ -n "${_pick}" ] || _pick="${_first}"
  case "${_pick}" in
    *:*)
      _p=${_pick##*:}
      _p=${_p%%[!0-9]*}
      ;;
    *)
      _p=${_pick%%[!0-9]*}
      ;;
  esac
  printf '%s' "${_p}"
}

# ":port" suffix, omitted for the scheme's default port
port_suffix() {
  _s="$1"
  _p="$2"
  if [ -z "${_p}" ]; then
    printf ''
    return 0
  fi
  if [ "${_s}" = 'https' ] && [ "${_p}" = '443' ]; then
    printf ''
    return 0
  fi
  if [ "${_s}" = 'http' ] && [ "${_p}" = '80' ]; then
    printf ''
    return 0
  fi
  printf ':%s' "${_p}"
}

# First usable server_name: skips empty, "_", localhost and wildcards.
block_name_real() {
  _n="${B_NAME[$1]:-}"
  case "${_n}" in
    ''|'_'|'localhost') printf '' ;;
    \*.*|~*) printf '' ;;
    *) printf '%s' "${_n}" ;;
  esac
}

# Literal public IPv4 mentioned in the listen directives, if any.
block_literal_ip() {
  _l="${B_LISTEN[$1]:-}"
  _rest="${_l}"
  while [ -n "${_rest}" ]; do
    case "${_rest}" in
      *'|'*)
        _tok=${_rest%%|*}
        _rest=${_rest#*|}
        ;;
      *)
        _tok=${_rest}
        _rest=''
        ;;
    esac
    _addr=${_tok%%[!0-9.]*}
    case "${_addr}" in
      ''|'0.0.0.0'|127.*) continue ;;
      *.*.*.*)
        printf '%s' "${_addr}"
        return 0
        ;;
    esac
  done
  return 1
}

# Probe endpoints, best first. Each line is "<base>|<host-header>".
probe_bases() {
  _i="$1"
  _scheme=$(block_scheme "${_i}")
  _port=$(block_port "${_i}")
  _name=$(block_name_real "${_i}")
  _ip=$(block_literal_ip "${_i}") || _ip=''
  _hp=$(port_suffix https "${_port}")
  _tp=$(port_suffix http "${_port}")
  _p=$(port_suffix "${_scheme}" "${_port}")

  if [ -n "${_name}" ]; then
    if [ "${_scheme}" = 'https' ]; then
      printf 'https://%s%s|\n' "${_name}" "${_p}"
      printf 'http://%s|\n' "${_name}"
    else
      printf 'http://%s%s|\n' "${_name}" "${_p}"
      printf 'https://%s|\n' "${_name}"
    fi
  fi
  if [ -n "${_ip}" ]; then
    if [ "${_scheme}" = 'https' ]; then
      printf 'https://%s%s|\n' "${_ip}" "${_p}"
      printf 'http://%s|\n' "${_ip}"
    else
      printf 'http://%s%s|\n' "${_ip}" "${_p}"
      printf 'https://%s|\n' "${_ip}"
    fi
  fi
  if [ -n "${_name}" ]; then
    printf 'https://127.0.0.1%s|%s\n' "${_hp}" "${_name}"
    printf 'http://127.0.0.1%s|%s\n' "${_tp}" "${_name}"
  else
    printf 'https://127.0.0.1%s|\n' "${_hp}"
    printf 'http://127.0.0.1%s|\n' "${_tp}"
  fi
}

# The endpoint that actually answered; reused by every later check.
PROBE_BASE=''
PROBE_HDR=''

probe_once() {
  _u="$1"
  _h="${2:-}"
  : > "${WORKDIR}/body.html"
  if [ -n "${_h}" ]; then
    curl -sS -k -m 6 -H "Host: ${_h}" -o "${WORKDIR}/body.html" \
      -w '%{http_code}|%{content_type}' "${_u}" 2>/dev/null || printf '000|'
  else
    curl -sS -k -m 6 -o "${WORKDIR}/body.html" \
      -w '%{http_code}|%{content_type}' "${_u}" 2>/dev/null || printf '000|'
  fi
}

http_probe() {
  if [ -z "${PROBE_BASE}" ]; then
    printf '000|'
    return 0
  fi
  probe_once "${PROBE_BASE}$1" "${PROBE_HDR}"
}

# Finds an endpoint that serves <path> with 200 + </body>.
detect_base_for() {
  _path="$1"
  while IFS='|' read -r _base _hdr; do
    [ -n "${_base}" ] || continue
    _r=$(probe_once "${_base}${_path}" "${_hdr}")
    if [ "${_r%%|*}" = '200' ] && grep -q '</body>' "${WORKDIR}/body.html" 2>/dev/null; then
      PROBE_BASE="${_base}"
      PROBE_HDR="${_hdr}"
      return 0
    fi
  done < <(probe_bases "${BLOCK_IDX}")
  return 1
}

detect_entry() {
  _log="${WORKDIR}/probe.log"
  : > "${_log}"
  while IFS='|' read -r _base _hdr; do
    [ -n "${_base}" ] || continue
    for _p in "${ENTRY_DEFAULT}" "${ENTRY_ALT}"; do
      _r=$(probe_once "${_base}${_p}" "${_hdr}")
      _code=${_r%%|*}
      printf '  %-48s %s\n' "${_base}${_p}" "${_code}" >> "${_log}"
      if [ "${_code}" = '200' ]; then
        if grep -q '</body>' "${WORKDIR}/body.html" 2>/dev/null; then
          ENTRY="${_p}"
          ENTRY_SCHEME=$(block_scheme "${BLOCK_IDX}")
          PROBE_BASE="${_base}"
          PROBE_HDR="${_hdr}"
          return 0
        fi
        printf '  %-48s %s\n' "${_base}${_p}" '200 但没有 </body>' >> "${_log}"
      fi
    done
  done < <(probe_bases "${BLOCK_IDX}")
  return 1
}

nginx_version_text() {
  if [ "${RUNNER}" = 'docker' ]; then
    docker exec "${NGX_CONTAINER}" nginx -V 2>&1
  elif [ -n "${NGINX_BIN}" ]; then
    "${NGINX_BIN}" -V 2>&1
  fi
}

nginx_conf_root() {
  _v=$(nginx_version_text)
  _p=$(printf '%s\n' "${_v}" | tr ' ' '\n' | grep -m1 -- '--conf-path=' | cut -d= -f2)
  if [ -z "${_p}" ]; then
    return 1
  fi
  dirname "${_p}"
}

# container path -> host path, prints nothing when unmapped
host_path_for() {
  _ctr="$1"
  _out=''
  _mounts=$(docker inspect -f '{{range .Mounts}}{{.Source}}|{{.Destination}}{{"\n"}}{{end}}' "${NGX_CONTAINER}" 2>/dev/null)
  while IFS='|' read -r _src _dst; do
    [ -n "${_dst}" ] || continue
    case "${_ctr}" in
      "${_dst}")
        _out="${_src}"
        break
        ;;
      "${_dst}"/*)
        _out="${_src}${_ctr#${_dst}}"
        break
        ;;
    esac
  done <<EOF
${_mounts}
EOF
  printf '%s' "${_out}"
}

home_candidates() {
  _confdir=$(dirname "${REAL_CONF}")
  printf '%s\n' "${_confdir}/.ves-theme"
  printf '%s\n' "$(dirname "${_confdir}")/ves-theme"
  _root=$(nginx_conf_root) || return 0
  if [ -z "${_root}" ]; then
    return 0
  fi
  if [ "${RUNNER}" = 'docker' ]; then
    _host_root=$(host_path_for "${_root}")
    if [ -n "${_host_root}" ]; then
      printf '%s\n' "${_host_root}/ves-theme"
    fi
  else
    printf '%s\n' "${_root}/ves-theme"
  fi
}

# Tries every candidate; a candidate is accepted only when nginx -t still passes
# with a glob-matchable probe file placed inside it. The probe never touches an
# existing snippet.conf.
pick_home() {
  HOME_DIR=''
  while IFS= read -r _cand; do
    [ -n "${_cand}" ] || continue
    mkdir -p "${_cand}" 2>/dev/null || continue
    _probe="${_cand}/zz-ves-probe.conf"
    printf 'location ^~ /__ves_probe__/ { return 404; }\n' > "${_probe}" 2>/dev/null || continue
    if [ "${RUNNER}" = 'docker' ]; then
      _ctr=$(container_path_for "${_probe}")
      if [ -z "${_ctr}" ] || ! docker exec "${NGX_CONTAINER}" test -f "${_ctr}" 2>/dev/null; then
        rm -f "${_probe}"
        continue
      fi
    fi
    if run_nginx_test; then
      HOME_DIR="${_cand}"
      rm -f "${_probe}"
      THEME_DIR="${HOME_DIR}/${THEME_SUBDIR}"
      BACKUP_DIR="${HOME_DIR}/${BACKUP_SUBDIR}"
      SNIPPET_PATH="${HOME_DIR}/${SNIPPET_NAME}"
      return 0
    fi
    rm -f "${_probe}"
  done < <(home_candidates)
  return 1
}

# -----------------------------------------------------------------------------
# 8. Assets and snippet
# -----------------------------------------------------------------------------
stage_probe() {
  mkdir -p "${WORKDIR}/stage/probe" || return 1
  cat > "${WORKDIR}/stage/probe/probe.js" <<'JS'
(function () {
  var el = document.currentScript;
  var id = '';
  if (el && el.src) {
    var m = el.src.match(/\/theme\/([0-9a-zA-Z]+)\//);
    if (m) { id = m[1]; }
  }
  window.VES = window.VES || { modules: ['probe'], build: id };
  document.documentElement.className += ' ves-on';
  try {
    console.log('[ves] probe active, build ' + (window.VES.build || 'unknown'));
  } catch (e) {}
})();
JS
  return 0
}

stage_loading() {
  _src="${VES_ROOT}/components/loading"
  _dst="${WORKDIR}/stage/loading"
  if [ ! -d "${_src}" ]; then
    return 1
  fi
  mkdir -p "${_dst}" || return 1
  cp -R "${_src}/." "${_dst}/" 2>/dev/null || return 1
  return 0
}

stage_home() {
  _src="${VES_ROOT}/components/home"
  _dst="${WORKDIR}/stage/home"
  if [ ! -d "${_src}" ]; then
    return 1
  fi
  mkdir -p "${_dst}" || return 1
  cp -R "${_src}/." "${_dst}/" 2>/dev/null || return 1
  return 0
}

stage_detail() {
  _src="${VES_ROOT}/components/detail"
  _dst="${WORKDIR}/stage/detail"
  if [ ! -d "${_src}" ]; then
    return 1
  fi
  mkdir -p "${_dst}" || return 1
  cp -R "${_src}/." "${_dst}/" 2>/dev/null || return 1
  return 0
}

stage_modules() {
  rm -rf "${WORKDIR}/stage"
  mkdir -p "${WORKDIR}/stage" || return 1
  for _m in ${SELECTED}; do
    case "${_m}" in
      probe) stage_probe || return 1 ;;
      loading) stage_loading || return 1 ;;
      home) stage_home || return 1 ;;
      detail) stage_detail || return 1 ;;
      *) return 1 ;;
    esac
  done
  return 0
}

compute_build_id() {
  _manifest="${WORKDIR}/manifest.txt"
  : > "${_manifest}"
  _base="${WORKDIR}/stage"
  _files=$(cd "${_base}" && find . -type f | sort)
  for _f in ${_files}; do
    printf '%s ' "${_f}" >> "${_manifest}"
    cksum < "${_base}/${_f}" | cut -d' ' -f1 >> "${_manifest}"
  done
  printf '%s\n' "${SELECTED}" >> "${_manifest}"
  hash8 "${_manifest}"
}

# copies the staged tree to <theme-dir>/<build-id> atomically
install_assets() {
  _dest="${THEME_DIR}/${BUILD_ID}"
  _tmp="${_dest}.tmp.$$"
  rm -rf "${_tmp}"
  mkdir -p "${_tmp}" || return 1
  if ! cp -R "${WORKDIR}/stage/." "${_tmp}/" 2>/dev/null; then
    rm -rf "${_tmp}"
    return 1
  fi
  rm -rf "${_dest}"
  if ! mv "${_tmp}" "${_dest}" 2>/dev/null; then
    rm -rf "${_tmp}"
    return 1
  fi
  printf '%s' "${_dest}"
}

# ---- per-module injection metadata ----------------------------------------
marker_for() {
  printf '<!--ves:%s-->' "$1"
}

marker_head_for() {
  printf '<!--ves:%s-head-->' "$1"
}

module_head_tag() {
  case "$1" in
    loading)
      printf '<link rel="stylesheet" href="/theme/%s/loading/loading.css">' "${BUILD_ID}"
      ;;
    home)
      printf '<link rel="stylesheet" href="/theme/%s/home/home.css">' "${BUILD_ID}"
      ;;
    detail)
      printf '<link rel="stylesheet" href="/theme/%s/detail/detail.css">' "${BUILD_ID}"
      ;;
  esac
}

module_body_tag() {
  case "$1" in
    probe)
      printf '<script src="/theme/%s/probe/probe.js" defer></script>' "${BUILD_ID}"
      ;;
    loading)
      printf '<script src="/theme/%s/loading/loading.js" defer></script>' "${BUILD_ID}"
      ;;
    home)
      printf '<script src="/theme/%s/home/home.js" defer></script>' "${BUILD_ID}"
      ;;
    detail)
      printf '<script src="/theme/%s/detail/detail.js" defer></script>' "${BUILD_ID}"
      ;;
  esac
}

module_verify_paths() {
  case "$1" in
    probe)
      printf '/theme/%s/probe/probe.js\n' "${BUILD_ID}"
      ;;
    loading)
      printf '/theme/%s/loading/loading.css\n' "${BUILD_ID}"
      printf '/theme/%s/loading/loading.js\n' "${BUILD_ID}"
      ;;
    home)
      printf '/theme/%s/home/home.css\n' "${BUILD_ID}"
      printf '/theme/%s/home/home.js\n' "${BUILD_ID}"
      ;;
    detail)
      printf '/theme/%s/detail/detail.css\n' "${BUILD_ID}"
      printf '/theme/%s/detail/detail.js\n' "${BUILD_ID}"
      ;;
  esac
}

snippet_sub_filters() {
  # nginx keeps one rule per anchor: identical patterns replace each other, so
  # every module's tags must be concatenated into a single replacement string.
  _head=''
  _body=''
  for _m in ${SELECTED}; do
    _h=$(module_head_tag "${_m}")
    if [ -n "${_h}" ]; then
      _head="${_head}${_h}$(marker_head_for "${_m}")"
    fi
    _b=$(module_body_tag "${_m}")
    if [ -n "${_b}" ]; then
      _body="${_body}${_b}$(marker_for "${_m}")"
    fi
  done
  if [ -n "${_head}" ]; then
    printf "    sub_filter '</head>' '%s</head>';\n" "${_head}"
  fi
  if [ -n "${_body}" ]; then
    printf "    sub_filter '</body>' '%s</body>';\n" "${_body}"
  fi
}

build_snippet() {
  {
    printf '# ves-theme managed snippet — do not edit by hand\n'
    printf '# build_id: %s\n' "${BUILD_ID}"
    printf '# modules: %s\n' "${SELECTED}"
    printf '# assets: %s\n' "${THEME_DIR}/${BUILD_ID}"
    printf '# site: %s\n' "${REAL_CONF}"
    printf '# created: %s\n' "$(now_human)"
    printf '\n'
    printf '# Theme assets, served from local disk.\n'
    printf 'location ^~ /theme/ {\n'
    printf '    root        %s;\n' "${HOME_IN_NGINX:-${HOME_DIR}}"
    printf '    try_files   $uri =404;\n'
    printf '    expires     7d;\n'
    printf '    access_log  off;\n'
    printf '}\n'
    printf '\n'
    printf '# Entry page: inject the theme payload.\n'
    printf 'location = %s {\n' "${ENTRY}"
    printf '    proxy_pass          %s;\n' "${B_PROXY[${BLOCK_IDX}]}"
    if [ -n "${B_HEADERS[${BLOCK_IDX}]:-}" ]; then
      printf '%s\n' "${B_HEADERS[${BLOCK_IDX}]}" | while IFS= read -r _h; do
        [ -n "${_h}" ] || continue
        printf '    %s\n' "${_h}"
      done
    fi
    printf '\n'
    printf '    proxy_set_header    Accept-Encoding   "";\n'
    printf '    proxy_hide_header   Content-Encoding;\n'
    printf '\n'
    printf '    proxy_hide_header   ETag;\n'
    printf '    proxy_hide_header   Last-Modified;\n'
    printf '    expires             -1;\n'
    printf '\n'
    printf '    proxy_buffering     on;\n'
    printf '    proxy_buffer_size   64k;\n'
    printf '    proxy_buffers       8 64k;\n'
    printf '    proxy_busy_buffers_size 128k;\n'
    printf '    proxy_temp_file_write_size 128k;\n'
    printf '\n'
    printf '    sub_filter_once     off;\n'
    snippet_sub_filters
    printf '}\n'
  }
}

# -----------------------------------------------------------------------------
# 9. Marker, include and state
# -----------------------------------------------------------------------------
STATE=''
MARK_RANGE=''
INSTALLED_MODULES=''
INSTALLED_ASSETS=''
INSTALLED_AT=''

marker_range() {
  [ -f "${REAL_CONF}" ] || return 0
  awk -v b="${MARK_BEGIN}" -v e="${MARK_END}" '
    index($0, b) { s = NR }
    index($0, e) { if (s) { print s " " NR; exit } }
  ' "${REAL_CONF}" 2>/dev/null
}

snippet_meta() {
  _f="$1"
  _k="$2"
  [ -f "${_f}" ] || return 1
  sed -n "s/^# ${_k}: *//p" "${_f}" 2>/dev/null | head -n 1
}

detect_state() {
  STATE=''
  MARK_RANGE=''
  INSTALLED_MODULES=''
  INSTALLED_ASSETS=''
  INSTALLED_AT=''
  MARK_RANGE=$(marker_range)
  if [ -n "${MARK_RANGE}" ]; then
    _s=${MARK_RANGE%% *}
    _e=${MARK_RANGE##* }
    _inc_path=$(awk -v s="${_s}" -v e="${_e}" '
      NR >= s && NR <= e && /^[ \t]*include[ \t]/ {
        sub(/^[ \t]*include[ \t]+/, "")
        sub(/[ \t;].*/, "")
        print
        exit
      }' "${REAL_CONF}")
    SNIPPET_PATH=$(include_to_host "${_inc_path}")
    if [ -n "${SNIPPET_PATH}" ] && [ -f "${SNIPPET_PATH}" ]; then
      STATE='已安装'
      BUILD_ID=$(snippet_meta "${SNIPPET_PATH}" build_id)
      INSTALLED_MODULES=$(snippet_meta "${SNIPPET_PATH}" modules)
      INSTALLED_ASSETS=$(snippet_meta "${SNIPPET_PATH}" assets)
      INSTALLED_AT=$(snippet_meta "${SNIPPET_PATH}" created)
    else
      STATE='异常'
      SNIPPET_PATH=''
    fi
  else
    if [ -n "${HOME_DIR}" ] && [ -f "${HOME_DIR}/${SNIPPET_NAME}" ]; then
      STATE='残留'
      SNIPPET_PATH="${HOME_DIR}/${SNIPPET_NAME}"
      BUILD_ID=$(snippet_meta "${SNIPPET_PATH}" build_id)
      INSTALLED_MODULES=$(snippet_meta "${SNIPPET_PATH}" modules)
      INSTALLED_ASSETS=$(snippet_meta "${SNIPPET_PATH}" assets)
      INSTALLED_AT=$(snippet_meta "${SNIPPET_PATH}" created)
    else
      STATE='未安装'
    fi
  fi
}

# Keeps the rewritten file's EOF style identical to the source: awk always
# appends a newline, so strip one when the source did not end with one.
match_eof() {
  _orig="$1"
  _file="$2"
  if [ -n "$(tail -c 1 "${_orig}" 2>/dev/null)" ]; then
    _sz=$(wc -c < "${_file}" 2>/dev/null | tr -d ' ')
    case "${_sz}" in
      ''|*[!0-9]*) return 0 ;;
    esac
    if [ "${_sz}" -gt 1 ]; then
      head -c $((_sz - 1)) "${_file}" > "${_file}.eof" 2>/dev/null && mv -f "${_file}.eof" "${_file}"
    fi
  fi
  return 0
}

# Inserts the marker block before <line> of the configuration file.
insert_include() {
  _conf="$1"
  _at="$2"
  _inc="$3"
  [ -f "${_conf}" ] || return 1
  _tmp="${_conf}.ves.tmp.$$"
  if ! awk -v at="${_at}" -v b="${MARK_BEGIN}" -v e="${MARK_END}" -v inc="${_inc}" '
    NR == at {
      print "    " b
      print "    include " inc ";"
      print "    " e
    }
    { print }
  ' "${_conf}" > "${_tmp}" 2>/dev/null; then
    rm -f "${_tmp}"
    return 1
  fi
  match_eof "${_conf}" "${_tmp}"
  chmod --reference="${_conf}" "${_tmp}" 2>/dev/null || chmod 644 "${_tmp}" 2>/dev/null || true
  if ! mv -f "${_tmp}" "${_conf}" 2>/dev/null; then
    rm -f "${_tmp}"
    return 1
  fi
  return 0
}

remove_include() {
  _conf="$1"
  [ -f "${_conf}" ] || return 1
  _tmp="${_conf}.ves.tmp.$$"
  if ! awk -v b="${MARK_BEGIN}" -v e="${MARK_END}" '
    index($0, b) { skip = 1 }
    skip == 0 { print }
    index($0, e) { skip = 0 }
  ' "${_conf}" > "${_tmp}" 2>/dev/null; then
    rm -f "${_tmp}"
    return 1
  fi
  match_eof "${_conf}" "${_tmp}"
  chmod --reference="${_conf}" "${_tmp}" 2>/dev/null || chmod 644 "${_tmp}" 2>/dev/null || true
  if ! mv -f "${_tmp}" "${_conf}" 2>/dev/null; then
    rm -f "${_tmp}"
    return 1
  fi
  return 0
}

# -----------------------------------------------------------------------------
# 10. Verification
# -----------------------------------------------------------------------------
count_needle() {
  _n="$1"
  _f="$2"
  if [ ! -f "${_f}" ]; then
    printf '0'
    return 0
  fi
  awk -v n="${_n}" '{
    s = $0
    while ((i = index(s, n)) > 0) {
      c++
      s = substr(s, i + length(n))
    }
  } END { print c + 0 }' "${_f}"
}

asset_probe() {
  if [ -z "${PROBE_BASE}" ]; then
    printf '000|0'
    return 0
  fi
  if [ -n "${PROBE_HDR}" ]; then
    curl -sS -k -m 10 -H "Host: ${PROBE_HDR}" -o /dev/null \
      -w '%{http_code}|%{size_download}' "${PROBE_BASE}$1" 2>/dev/null
  else
    curl -sS -k -m 10 -o /dev/null \
      -w '%{http_code}|%{size_download}' "${PROBE_BASE}$1" 2>/dev/null
  fi
}

# Total theme markers of any module in the fetched body.
count_any_marker() {
  count_needle '<!--ves:' "${WORKDIR}/body.html"
}

VERIFY_CODE=''
VERIFY_MARKERS=''
VERIFY_MARKERS_OK=0
VERIFY_APP=''
VERIFY_ASSET_CODE=''
VERIFY_ASSET_SIZE=''
VERIFY_ASSET_FAIL=''
VERIFY_ASSETS_OK=0
VERIFY_OK=0

# Every selected module must put its marker(s) into the entry document once.
verify_markers() {
  _ok=1
  _n=0
  for _m in ${SELECTED}; do
    if [ -n "$(module_body_tag "${_m}")" ]; then
      _n=$((_n + 1))
      _c=$(count_needle "$(marker_for "${_m}")" "${WORKDIR}/body.html")
      if [ "${_c}" != '1' ]; then
        _ok=0
      fi
    fi
    if [ -n "$(module_head_tag "${_m}")" ]; then
      _n=$((_n + 1))
      _c=$(count_needle "$(marker_head_for "${_m}")" "${WORKDIR}/body.html")
      if [ "${_c}" != '1' ]; then
        _ok=0
      fi
    fi
  done
  VERIFY_MARKERS="${_n}"
  VERIFY_MARKERS_OK="${_ok}"
}

# Every asset a selected module injects must answer 200 with a non-zero size.
verify_assets() {
  VERIFY_ASSET_CODE='-'
  VERIFY_ASSET_SIZE='-'
  VERIFY_ASSET_FAIL=''
  if [ -z "${BUILD_ID}" ]; then
    VERIFY_ASSETS_OK=0
    return 1
  fi
  _ok=1
  _first=1
  for _m in ${SELECTED}; do
    while IFS= read -r _u; do
      [ -n "${_u}" ] || continue
      _a=$(asset_probe "${_u}")
      _c=${_a%%|*}
      _s=${_a#*|}
      if [ "${_first}" = '1' ]; then
        VERIFY_ASSET_CODE="${_c}"
        VERIFY_ASSET_SIZE="${_s}"
        _first=0
      fi
      if [ "${_c}" != '200' ]; then
        _ok=0
        if [ -z "${VERIFY_ASSET_FAIL}" ]; then
          VERIFY_ASSET_FAIL="${_u}"
        fi
        continue
      fi
      case "${_s}" in
        ''|*[!0-9]*)
          _ok=0
          if [ -z "${VERIFY_ASSET_FAIL}" ]; then
            VERIFY_ASSET_FAIL="${_u}"
          fi
          ;;
        *)
          if [ "${_s}" -le 0 ]; then
            _ok=0
            if [ -z "${VERIFY_ASSET_FAIL}" ]; then
              VERIFY_ASSET_FAIL="${_u}"
            fi
          fi
          ;;
      esac
    done <<EOF
$(module_verify_paths "${_m}")
EOF
  done
  VERIFY_ASSETS_OK="${_ok}"
  if [ "${_ok}" = '1' ]; then
    return 0
  fi
  return 1
}

verify_live() {
  VERIFY_OK=0
  _res=$(http_probe "${ENTRY}")
  VERIFY_CODE=${_res%%|*}
  if [ "${VERIFY_CODE}" = '200' ]; then
    verify_markers
    VERIFY_APP=$(count_needle 'apploader.js' "${WORKDIR}/body.html")
  else
    VERIFY_MARKERS='-'
    VERIFY_MARKERS_OK=0
    VERIFY_APP='-'
  fi
  verify_assets || true
  if [ "${VERIFY_CODE}" = '200' ] && [ "${VERIFY_MARKERS_OK}" = '1' ] && [ "${VERIFY_ASSETS_OK}" = '1' ]; then
    VERIFY_OK=1
  fi
}

# -----------------------------------------------------------------------------
# 11. Derivation orchestration
# -----------------------------------------------------------------------------
CONF_PATH=''
PROXY_BLOCK_CANDIDATES=''

runner_text() {
  if [ "${RUNNER}" = 'docker' ]; then
    printf 'docker (容器 %s)' "${NGX_CONTAINER}"
  elif have systemctl; then
    printf 'native (systemd)'
  else
    printf 'native'
  fi
}

block_name_text() {
  _n="${B_NAME[${BLOCK_IDX}]:-}"
  case "${_n}" in
    '') printf '（未设置）' ;;
    *) printf '%s' "${_n}" ;;
  esac
}

select_proxy_block() {
  _i=1
  _n=0
  while [ "${_i}" -le "${BLOCK_COUNT}" ]; do
    if [ -n "${B_PROXY[${_i}]:-}" ]; then
      _n=$((_n + 1))
      PROXY_BLOCK_CANDIDATES="${PROXY_BLOCK_CANDIDATES} ${_i}"
    fi
    _i=$((_i + 1))
  done
  case "${_n}" in
    0) return 1 ;;
    1) BLOCK_IDX=$(printf '%s' "${PROXY_BLOCK_CANDIDATES}" | awk '{print $1}') ;;
    *) return 2 ;;
  esac
  return 0
}

# 0 ok | 2 runner | 3 unhealthy | 4 entry | 5 home | 6 no block | 7 many blocks
derive_all() {
  [ -n "${CONF_PATH}" ] || return 6
  REAL_CONF=$(resolve_path "${CONF_PATH}")
  SNIPPET_NAME="snippet-$(printf '%s' "${REAL_CONF}" | cksum | cut -d' ' -f1).conf"
  parse_conf "${REAL_CONF}"
  if [ "${BLOCK_COUNT}" -lt 1 ]; then
    return 6
  fi

  # Marker first: an existing install already tells us the home directory, the
  # snippet path and which server block carries the include.
  MARK_RANGE=$(marker_range)
  if [ -n "${MARK_RANGE}" ]; then
    _ms=${MARK_RANGE%% *}
    _me=${MARK_RANGE##* }
    if [ -z "${SNIPPET_PATH}" ]; then
      _inc=$(awk -v s="${_ms}" -v e="${_me}" '
        NR >= s && NR <= e && /^[ \t]*include[ \t]/ {
          sub(/^[ \t]*include[ \t]+/, "")
          sub(/[ \t;].*/, "")
          print
          exit
        }' "${REAL_CONF}")
      if [ -n "${_inc}" ]; then
        _inc_host=$(include_to_host "${_inc}")
        SNIPPET_PATH="${_inc_host}"
        HOME_DIR=$(dirname "${_inc_host}")
        if [ -f "${_inc_host}" ] && [ -z "${ENTRY}" ]; then
          ENTRY=$(awk '/^[ \t]*location[ \t]*=[ \t]*/ {
              sub(/^[ \t]*location[ \t]*=[ \t]*/, "")
              sub(/[ \t]*\{.*/, "")
              print
              exit
            }' "${_inc_host}")
        fi
      fi
    fi
    if [ -z "${BLOCK_IDX}" ]; then
      _i=1
      while [ "${_i}" -le "${BLOCK_COUNT}" ]; do
        _bs="${B_START[${_i}]:-}"
        _be="${B_END[${_i}]:-}"
        if [ -n "${_bs}" ] && [ -n "${_be}" ]; then
          if [ "${_ms}" -ge "${_bs}" ] 2>/dev/null && [ "${_ms}" -le "${_be}" ] 2>/dev/null; then
            BLOCK_IDX="${_i}"
            break
          fi
        fi
        _i=$((_i + 1))
      done
    fi
  fi
  if [ -n "${HOME_DIR}" ]; then
    THEME_DIR="${HOME_DIR}/${THEME_SUBDIR}"
    BACKUP_DIR="${HOME_DIR}/${BACKUP_SUBDIR}"
    sync_nginx_paths
  fi

  if [ "${FORCE_RUNNER:-0}" != '1' ]; then
    if ! detect_runner; then
      return 2
    fi
  fi
  if [ "${RUNNER}" = 'native' ] && [ -z "${NGINX_BIN}" ]; then
    if ! resolve_nginx_bin; then
      return 11
    fi
  fi
  if [ "${RUNNER}" = 'docker' ]; then
    CONF_IN_NGINX=$(container_path_for "${REAL_CONF}")
    if [ -z "${CONF_IN_NGINX}" ]; then
      return 3
    fi
  fi

  # Broken install (include present, snippet gone): stay recoverable, because
  # nginx -t cannot pass until the include is removed.
  if [ -n "${SNIPPET_PATH}" ] && [ ! -f "${SNIPPET_PATH}" ]; then
    return 0
  fi

  # Installed: no block picking and no write-side checks are needed.
  if [ -n "${SNIPPET_PATH}" ]; then
    if run_nginx_test; then
      if [ -z "${ENTRY}" ]; then
        detect_entry || true
      fi
      if [ -n "${ENTRY}" ] && [ -z "${PROBE_BASE}" ]; then
        detect_base_for "${ENTRY}" || true
      fi
    fi
    return 0
  fi

  PROXY_BLOCK_CANDIDATES=''
  if [ "${FORCE_BLOCK:-0}" != '1' ]; then
    select_proxy_block
    _rc=$?
    if [ "${_rc}" = '2' ]; then
      return 7
    elif [ "${_rc}" != '0' ]; then
      return 6
    fi
  fi

  # Reusing a proxy_pass that carries its own URI, or one built from variables,
  # changes request mapping. Refuse instead of guessing.
  _pp="${B_PROXY[${BLOCK_IDX}]:-}"
  case "${_pp}" in
    *'$'*) return 10 ;;
    http://*|https://*) ;;
    *) return 10 ;;
  esac
  _rest=${_pp#*://}
  case "${_rest}" in
    */*) return 10 ;;
  esac

  if ! run_nginx_test; then
    return 3
  fi
  if [ -z "${ENTRY}" ]; then
    if [ "${NEED_ENTRY:-1}" = '1' ]; then
      if ! detect_entry; then
        return 4
      fi
    else
      detect_entry || true
    fi
  fi
  if [ -n "${ENTRY}" ] && [ -z "${PROBE_BASE}" ]; then
    detect_base_for "${ENTRY}" || true
  fi

  # Refuse before writing anything when the target block already owns the
  # locations we are about to inject.
  if [ -n "${ENTRY}" ]; then
    _bs="${B_START[${BLOCK_IDX}]:-}"
    _be="${B_END[${BLOCK_IDX}]:-}"
    if [ -n "${_bs}" ] && [ -n "${_be}" ]; then
      _blk=$(sed -n "${_bs},${_be}p" "${REAL_CONF}")
      case "${_blk}" in
        *'location ^~ /theme/'*) return 8 ;;
      esac
      case "${_blk}" in
        *"location = ${ENTRY}"*) return 9 ;;
      esac
    fi
  fi

  if [ -z "${HOME_DIR}" ]; then
    if ! pick_home; then
      return 5
    fi
  fi
  sync_nginx_paths
  if [ -z "${SNIPPET_IN_NGINX}" ]; then
    return 3
  fi
  return 0
}

# -----------------------------------------------------------------------------
# 12. Fallback prompts
# -----------------------------------------------------------------------------
ask_block() {
  _n=$(printf '%s' "${PROXY_BLOCK_CANDIDATES}" | wc -w | tr -d ' ')
  while :; do
    print_title
    printf '文件中找到 %s 个包含 proxy_pass 的 server 块，请选择要注入的那个：\n\n' "${_n}"
    _i=1
    for _b in ${PROXY_BLOCK_CANDIDATES}; do
      printf '  %s) server_name : %s\n' "${_i}" "${B_NAME[${_b}]:-（未设置）}"
      printf '     listen      : %s\n' "${B_LISTEN[${_b}]:-（未设置）}"
      printf '     proxy_pass  : %s\n' "${B_PROXY[${_b}]:-}"
      printf '     位置        : 第 %s-%s 行\n\n' "${B_START[${_b}]:-?}" "${B_END[${_b}]:-?}"
      _i=$((_i + 1))
    done
    printf '请输入序号 [1-%s]:' "${_n}"
    if ! read_line; then
      return 1
    fi
    case "${INPUT}" in
      ''|*[!0-9]*) continue ;;
    esac
    if [ "${INPUT}" -ge 1 ] && [ "${INPUT}" -le "${_n}" ]; then
      BLOCK_IDX=$(printf '%s' "${PROXY_BLOCK_CANDIDATES}" | awk -v k="${INPUT}" '{print $k}')
      return 0
    fi
  done
}

ask_runner() {
  while :; do
    print_title
    printf '无法自动判断 nginx 的运行方式，请选择：\n\n'
    printf '  1) 本机原生 nginx\n'
    printf '  2) docker 容器\n\n'
    printf '请输入序号 [1-2]:'
    if ! read_line; then
      return 1
    fi
    case "${INPUT}" in
      1)
        RUNNER='native'
        return 0
        ;;
      2)
        RUNNER='docker'
        _cands=$(nginx_containers)
        if [ -z "${_cands}" ]; then
          print_title
          printf '没有找到 nginx 容器，请输入容器名:\n> '
          if ! read_line; then
            return 1
          fi
          [ -n "${INPUT}" ] || continue
          NGX_CONTAINER="${INPUT}"
          return 0
        fi
        _n=$(printf '%s\n' "${_cands}" | wc -l | tr -d ' ')
        print_title
        printf '检测到以下 nginx 容器，请选择：\n\n'
        _i=1
        while IFS='|' read -r _nm _img _ports; do
          printf '  %s) %s  (%s)\n' "${_i}" "${_nm}" "${_img}"
          _i=$((_i + 1))
        done <<EOF
${_cands}
EOF
        printf '\n请输入序号 [1-%s]:' "${_n}"
        if ! read_line; then
          return 1
        fi
        case "${INPUT}" in
          ''|*[!0-9]*) continue ;;
        esac
        if [ "${INPUT}" -ge 1 ] && [ "${INPUT}" -le "${_n}" ]; then
          NGX_CONTAINER=$(printf '%s\n' "${_cands}" | sed -n "${INPUT}p" | cut -d'|' -f1)
          return 0
        fi
        ;;
      *)
        continue
        ;;
    esac
  done
}

ask_entry() {
  while :; do
    print_title
    printf '无法自动确定入口页面。探测记录：\n\n'
    if [ -s "${WORKDIR}/probe.log" ]; then
      while IFS= read -r _l; do
        printf '%s\n' "${_l}"
      done < "${WORKDIR}/probe.log"
    else
      printf '  （没有可用的候选地址）\n'
    fi
    printf '\n可输入完整 URL（推荐），或只输入路径：\n'
    printf '  例: https://emby.example.com/web/index.html\n'
    printf '  例: /web/index.html\n> '
    if ! read_line; then
      return 1
    fi
    case "${INPUT}" in
      http://*|https://*)
        _u="${INPUT}"
        _r=$(probe_once "${_u}" '')
        _code=${_r%%|*}
        if [ "${_code}" = '200' ] && grep -q '</body>' "${WORKDIR}/body.html" 2>/dev/null; then
          _base=$(printf '%s' "${_u}" | sed -e 's#^\(https\?://[^/]*\).*#\1#')
          _path=$(printf '%s' "${_u}" | sed -e 's#^https\?://[^/]*##')
          [ -n "${_path}" ] || _path='/'
          PROBE_BASE="${_base}"
          PROBE_HDR=''
          ENTRY="${_path}"
          ENTRY_SCHEME=$(block_scheme "${BLOCK_IDX}")
          return 0
        fi
        printf '\n该 URL 返回 %s（需要 200 且正文含 </body>）。\n' "${_code}"
        pause_return
        continue
        ;;
      /*)
        _hit=0
        while IFS='|' read -r _base _hdr; do
          [ -n "${_base}" ] || continue
          _r=$(probe_once "${_base}${INPUT}" "${_hdr}")
          _code=${_r%%|*}
          if [ "${_code}" = '200' ] && grep -q '</body>' "${WORKDIR}/body.html" 2>/dev/null; then
            PROBE_BASE="${_base}"
            PROBE_HDR="${_hdr}"
            ENTRY="${INPUT}"
            ENTRY_SCHEME=$(block_scheme "${BLOCK_IDX}")
            _hit=1
            break
          fi
        done < <(probe_bases "${BLOCK_IDX}")
        if [ "${_hit}" = '1' ]; then
          return 0
        fi
        printf '\n该路径在所有候选地址上都没有返回 200 + </body>。\n'
        pause_return
        continue
        ;;
      '')
        continue
        ;;
      *)
        printf '\n请输入完整 URL，或以 / 开头的路径。\n'
        pause_return
        continue
        ;;
    esac
  done
}

ask_home() {
  while :; do
    print_title
    printf '自动选择存放位置失败（候选目录都不可写，或放进去会让 nginx -t 失败）。\n\n'
    printf '请手动指定一个目录（不要落在任何 include 通配范围内）:\n> '
    if ! read_line; then
      return 1
    fi
    [ -n "${INPUT}" ] || continue
    _dir="${INPUT%/}"
    case "${_dir}" in
      /*) ;;
      *)
        printf '\n请使用以 / 开头的绝对路径。\n'
        pause_return
        continue
        ;;
    esac
    if ! mkdir -p "${_dir}" 2>/dev/null; then
      printf '\n无法创建目录。\n'
      pause_return
      continue
    fi
    if ! printf 'location ^~ /__ves_probe__/ { return 404; }\n' > "${_dir}/zz-ves-probe.conf" 2>/dev/null; then
      printf '\n目录不可写。\n'
      pause_return
      continue
    fi
    if [ "${RUNNER}" = 'docker' ]; then
      _ctr=$(container_path_for "${_dir}/zz-ves-probe.conf")
      if [ -z "${_ctr}" ] || ! docker exec "${NGX_CONTAINER}" test -f "${_ctr}" 2>/dev/null; then
        rm -f "${_dir}/zz-ves-probe.conf"
        printf '\n容器看不到该目录。\n'
        pause_return
        continue
      fi
    fi
    if run_nginx_test; then
      rm -f "${_dir}/zz-ves-probe.conf"
      HOME_DIR="${_dir}"
      THEME_DIR="${HOME_DIR}/${THEME_SUBDIR}"
      BACKUP_DIR="${HOME_DIR}/${BACKUP_SUBDIR}"
      SNIPPET_PATH="${HOME_DIR}/${SNIPPET_NAME}"
      sync_nginx_paths
      return 0
    fi
    rm -f "${_dir}/zz-ves-probe.conf"
    printf '\n放进这个目录会让 nginx -t 失败。\n'
    pause_return
  done
}

# -----------------------------------------------------------------------------
# 15. Shared step helpers
# -----------------------------------------------------------------------------
count_selected() {
  _n=0
  for _m in ${SELECTED}; do
    _n=$((_n + 1))
  done
  printf '%s' "${_n}"
}

module_id_at() {
  _i=1
  for _m in ${MODULE_IDS}; do
    if [ "${_i}" = "$1" ]; then
      printf '%s' "${_m}"
      return 0
    fi
    _i=$((_i + 1))
  done
  return 1
}

step_begin() {
  printf '  [%s/%s] %s ' "$1" "$2" "$3"
}

step_ok() {
  printf '%sOK%s\n' "${C_GREEN}" "${C_RESET}"
}

step_fail() {
  printf '%s失败%s\n' "${C_RED}" "${C_RESET}"
}

step_skip() {
  printf '跳过\n'
}

nginx_error_any() {
  if [ -s "${WORKDIR}/nginx-reload.log" ]; then
    tail -n 3 "${WORKDIR}/nginx-reload.log"
    return 0
  fi
  if [ -s "${WORKDIR}/nginx-t.log" ]; then
    grep -v 'syntax is ok' "${WORKDIR}/nginx-t.log" 2>/dev/null | tail -n 3
  fi
}

# -----------------------------------------------------------------------------
# 16. Install
# -----------------------------------------------------------------------------
BACKUP_PATH=''

install_rollback() {
  section '失败处理'
  if [ -n "${BACKUP_PATH}" ] && [ -f "${BACKUP_PATH}" ]; then
    if cp -p "${BACKUP_PATH}" "${REAL_CONF}" 2>/dev/null; then
      printf '  已恢复备份     : %s\n' "${BACKUP_PATH}"
    fi
  fi
  if [ -n "${SNIPPET_PATH}" ] && [ -f "${SNIPPET_PATH}" ]; then
    if rm -f "${SNIPPET_PATH}" 2>/dev/null; then
      printf '  已删除 snippet : %s\n' "${SNIPPET_PATH}"
    fi
  fi
  if [ -n "${THEME_DIR}" ] && [ -n "${BUILD_ID}" ] && [ -d "${THEME_DIR}/${BUILD_ID}" ]; then
    if rm -rf "${THEME_DIR:?}/${BUILD_ID}" 2>/dev/null; then
      printf '  已删除资源     : %s\n' "${THEME_DIR}/${BUILD_ID}"
    fi
  fi
  printf '\nnginx 报错:\n'
  while IFS= read -r _l; do
    printf '  %s\n' "${_l}"
  done <<EOF
$(nginx_error_any)
EOF
  printf '\n安装失败，站点配置已回到安装前状态。\n'
  pause_return
}

run_install() {
  _total=6
  _mods=$(count_selected)

  print_title
  section '执行过程'

  step_begin 1 "${_total}" "生成资源 (${_mods} 个模块)"
  if ! stage_modules; then
    step_fail
    install_rollback
    return 1
  fi
  BUILD_ID=$(compute_build_id)
  if ! install_assets >/dev/null; then
    step_fail
    install_rollback
    return 1
  fi
  step_ok

  step_begin 2 "${_total}" '生成 snippet'
  if ! build_snippet > "${WORKDIR}/snippet.txt" 2>/dev/null; then
    step_fail
    install_rollback
    return 1
  fi
  if ! atomic_write "${SNIPPET_PATH}" < "${WORKDIR}/snippet.txt"; then
    step_fail
    install_rollback
    return 1
  fi
  step_ok

  step_begin 3 "${_total}" '备份站点配置'
  BACKUP_PATH=$(backup_file "${REAL_CONF}" "${BACKUP_DIR}")
  if [ -z "${BACKUP_PATH}" ]; then
    step_fail
    install_rollback
    return 1
  fi
  step_ok

  step_begin 4 "${_total}" '插入 include'
  if ! insert_include "${REAL_CONF}" "${B_END[${BLOCK_IDX}]}" "${SNIPPET_IN_NGINX:-${SNIPPET_PATH}}"; then
    step_fail
    install_rollback
    return 1
  fi
  step_ok

  step_begin 5 "${_total}" 'nginx -t'
  if ! run_nginx_test; then
    step_fail
    install_rollback
    return 1
  fi
  step_ok

  step_begin 6 "${_total}" 'reload'
  if ! run_nginx_reload; then
    step_fail
    install_rollback
    return 1
  fi
  step_ok
  return 0
}

result_line() {
  printf '  %s : %s' "$1" "$2"
  if [ "$3" = '1' ]; then
    printf ' %sOK%s\n' "${C_GREEN}" "${C_RESET}"
  else
    printf ' %s失败%s\n' "${C_RED}" "${C_RESET}"
  fi
}

bool_of() {
  if [ "$1" = "$2" ]; then
    printf '1'
  else
    printf '0'
  fi
}

verify_ttfb_ms() {
  if [ -z "${PROBE_BASE}" ]; then
    printf '?'
    return 0
  fi
  if [ -n "${PROBE_HDR}" ]; then
    _t=$(curl -sS -k -m 10 -H "Host: ${PROBE_HDR}" -o /dev/null \
      -w '%{time_starttransfer}' "${PROBE_BASE}${ENTRY}" 2>/dev/null)
  else
    _t=$(curl -sS -k -m 10 -o /dev/null \
      -w '%{time_starttransfer}' "${PROBE_BASE}${ENTRY}" 2>/dev/null)
  fi
  case "${_t}" in
    ''|*[!0-9.]*) printf '?' ;;
    *) awk -v t="${_t}" 'BEGIN { printf "%d", t * 1000 }' ;;
  esac
}

print_install_info() {
  section '安装信息'
  case "${STATE}" in
    未安装)
      printf '  状态 : 未安装\n'
      ;;
    已安装)
      _ms=${MARK_RANGE%% *}
      _me=${MARK_RANGE##* }
      printf '  状态     : 已安装\n'
      printf '  build_id : %s\n' "${BUILD_ID}"
      printf '  模块     : %s\n' "${INSTALLED_MODULES}"
      printf '  snippet  : %s\n' "${SNIPPET_PATH}"
      printf '  include  : %s 第 %s-%s 行\n' "${REAL_CONF}" "${_ms}" "${_me}"
      printf '  安装时间 : %s\n' "${INSTALLED_AT}"
      printf '  资源目录 : %s%s\n' "${INSTALLED_ASSETS}" "$(assets_summary "${INSTALLED_ASSETS}")"
      ;;
    异常)
      printf '  状态 : 异常\n\n'
      printf '  问题 : 站点配置中包含 include 标记，但目标文件不存在\n'
      printf '         %s\n\n' "$(marker_include_path)"
      printf '  影响 : nginx -t 会失败，reload 无法完成\n'
      printf '  建议 : 选择 "3) 卸载主题" 清理残留标记，然后重新安装\n'
      ;;
    残留)
      printf '  状态 : 残留\n\n'
      printf '  问题 : 发现未被引用的 snippet\n'
      printf '         %s\n\n' "${SNIPPET_PATH}"
      printf '  影响 : 无（未生效）\n'
      printf '  建议 : 选择 "3) 卸载主题" 清理，或忽略\n'
      ;;
  esac
}

show_install_result() {
  if ! have curl; then
    print_title
    section '校验结果'
    printf '  未找到 curl，跳过线上校验。\n'
    printf '\n安装完成。\n'
    pause_return
    return 0
  fi
  _try=0
  while :; do
    verify_live
    if [ "${VERIFY_OK}" = '1' ]; then
      break
    fi
    _try=$((_try + 1))
    if [ "${_try}" -ge 5 ]; then
      break
    fi
    sleep 1
  done
  print_title
  section '校验结果'
  if [ "${VERIFY_OK}" = '1' ]; then
    _ttfb=$(verify_ttfb_ms)
    result_line '注入标记' "${VERIFY_MARKERS} 个" 1
    result_line '资源文件' "${VERIFY_ASSET_CODE} / ${VERIFY_ASSET_SIZE} B" 1
    result_line '入口脚本' "apploader.js × ${VERIFY_APP}" 1
    result_line '注入耗时' "+${_ttfb} ms" 1
    printf '\n安装完成。\n'
    _host=$(block_host "${BLOCK_IDX}")
    case "${_host}" in
      127.0.0.1) printf '提示：浏览器请硬刷新后再打开站点。\n' ;;
      *) printf '提示：浏览器请硬刷新后打开 https://%s\n' "${_host}" ;;
    esac
    pause_return
    return 0
  fi
  result_line '注入标记' "${VERIFY_MARKERS} 个" "${VERIFY_MARKERS_OK}"
  result_line '资源文件' "${VERIFY_ASSET_CODE} / ${VERIFY_ASSET_SIZE} B" "${VERIFY_ASSETS_OK}"
  if [ -n "${VERIFY_ASSET_FAIL}" ]; then
    printf '  失败资源 : %s\n' "${VERIFY_ASSET_FAIL}"
  fi
  result_line '入口脚本' "apploader.js × ${VERIFY_APP}" 1
  result_line '入口页面' "${VERIFY_CODE}" "$(bool_of "${VERIFY_CODE}" '200')"
  printf '\n配置已生效，但校验未通过。常见原因：浏览器或中间层缓存、入口路径不是 %s。\n' "${ENTRY}"
  printf '建议：1) 浏览器硬刷新  2) 重新运行"查看状态"复查  3) 仍不通过请保留本屏输出\n'
  pause_return
  return 1
}

# -----------------------------------------------------------------------------
# 17. Menu actions
# -----------------------------------------------------------------------------
action_install() {
  case "${STATE}" in
    已安装)
      print_title
      print_probe_block
      section '安装信息'
      printf '  状态     : 已安装\n'
      printf '  已安装   : build_id %s，模块 %s\n' "${BUILD_ID}" "${INSTALLED_MODULES}"
      printf '\n已安装主题，不能重复安装。\n'
      printf '如需更换模块或升级版本，请返回主菜单选择 "3) 卸载主题"，卸载后再安装。\n'
      pause_return
      return 0
      ;;
    异常|残留)
      print_title
      section '安装信息'
      printf '  状态 : %s\n\n' "${STATE}"
      printf '检测到上次安装的残留，请先返回主菜单选择 "3) 卸载主题" 清理。\n'
      pause_return
      return 0
      ;;
  esac

  SELECTED=''
  while :; do
    print_title
    print_probe_block
    section '选择模块'
    _i=1
    for _m in ${MODULE_IDS}; do
      _mark=' '
      if module_selected "${_m}"; then
        _mark='x'
      fi
      if module_available "${_m}"; then
        printf '  %s) [%s] %s %s\n' "${_i}" "${_mark}" "${_m}" "$(module_label "${_m}")"
      else
        printf '  %s) [%s] %s %s（未实现）\n' "${_i}" "${_mark}" "${_m}" "$(module_label "${_m}")"
      fi
      _i=$((_i + 1))
    done
    printf '\n输入序号切换勾选（如 "2 3"），回车确认:'
    if ! read_line; then
      return 0
    fi
    if [ -z "${INPUT}" ]; then
      if [ -z "${SELECTED}" ]; then
        printf '\n请至少选择一个模块。\n'
        pause_return '按回车继续'
        continue
      fi
      break
    fi
    for _t in ${INPUT}; do
      case "${_t}" in
        ''|*[!0-9]*) continue ;;
      esac
      if ! _id=$(module_id_at "${_t}"); then
        continue
      fi
      if ! module_available "${_id}"; then
        printf '\n模块 %s 尚未实现。\n' "${_id}"
        pause_return '按回车继续'
        continue
      fi
      module_toggle "${_id}"
    done
  done

  print_title
  section '已选择'
  printf '  %s\n' "$(selected_labels)"
  printf '\n确认安装？输入 yes 继续（其他任意输入取消）:'
  if ! read_line; then
    return 0
  fi
  if [ "${INPUT}" != 'yes' ]; then
    print_title
    printf '已取消，未做任何修改。\n'
    pause_return
    return 0
  fi
  if run_install; then
    show_install_result
  fi
}

action_status() {
  print_title
  print_probe_block
  print_install_info
  case "${STATE}" in
    已安装)
      section '线上校验'
      if run_nginx_test; then
        printf '  nginx -t : %sOK%s\n' "${C_GREEN}" "${C_RESET}"
      else
        printf '  nginx -t : %s失败%s\n' "${C_RED}" "${C_RESET}"
      fi
      if [ -z "${ENTRY}" ]; then
        printf '  入口页面 : 未探测到，跳过线上校验\n'
      elif ! have curl; then
        printf '  线上校验 : 跳过（未找到 curl）\n'
      else
        verify_live
        printf '  入口页面 : %s\n' "${ENTRY}"
        result_line '注入标记' "${VERIFY_MARKERS} 个" "${VERIFY_MARKERS_OK}"
        result_line '入口脚本' "apploader.js × ${VERIFY_APP}" 1
      fi
      ;;
    未安装)
      :
      ;;
    *)
      section '线上校验'
      if run_nginx_test; then
        printf '  nginx -t : OK\n'
      else
        printf '  nginx -t : 失败\n'
      fi
      printf '  入口页面 : 跳过（配置异常）\n'
      ;;
  esac
  pause_return
}

uninstall_restore() {
  section '失败处理'
  if [ -n "${BACKUP_PATH}" ] && [ -f "${BACKUP_PATH}" ]; then
    if cp -p "${BACKUP_PATH}" "${REAL_CONF}" 2>/dev/null; then
      printf '  已恢复备份 : %s\n' "${BACKUP_PATH}"
    fi
  fi
  if [ -n "${INSTALLED_ASSETS}" ]; then
    printf '  资源目录   : 保持已删除状态，如需恢复请重新安装\n'
  fi
  printf '\nnginx 报错:\n'
  while IFS= read -r _l; do
    printf '  %s\n' "${_l}"
  done <<EOF
$(nginx_error_any)
EOF
  printf '\n卸载失败，站点配置已回到卸载前状态。\n'
  pause_return
}

# mode: full | marker | orphan
run_uninstall() {
  _mode="$1"
  _total=4
  if [ "${_mode}" != 'full' ]; then
    _total=2
  fi

  print_title
  section '执行过程'

  if [ "${_mode}" = 'full' ]; then
    step_begin 1 "${_total}" '备份站点配置'
    BACKUP_PATH=$(backup_file "${REAL_CONF}" "${BACKUP_DIR}")
    if [ -z "${BACKUP_PATH}" ]; then
      step_fail
      uninstall_restore
      return 1
    fi
    step_ok

    step_begin 2 "${_total}" '移除 include 块'
    if ! remove_include "${REAL_CONF}"; then
      step_fail
      uninstall_restore
      return 1
    fi
    step_ok

    step_begin 3 "${_total}" '删除 snippet'
    rm -f "${SNIPPET_PATH}" 2>/dev/null
    step_ok

    step_begin 4 "${_total}" '删除资源目录'
    if [ -n "${INSTALLED_ASSETS}" ] && [ -d "${INSTALLED_ASSETS}" ]; then
      rm -rf "${INSTALLED_ASSETS:?}" 2>/dev/null
    fi
    step_ok
  elif [ "${_mode}" = 'marker' ]; then
    step_begin 1 "${_total}" '备份站点配置'
    BACKUP_PATH=$(backup_file "${REAL_CONF}" "${BACKUP_DIR}")
    if [ -z "${BACKUP_PATH}" ]; then
      step_fail
      uninstall_restore
      return 1
    fi
    step_ok

    step_begin 2 "${_total}" '移除 include 块'
    if ! remove_include "${REAL_CONF}"; then
      step_fail
      uninstall_restore
      return 1
    fi
    step_ok
  else
    step_begin 1 "${_total}" '删除 snippet'
    rm -f "${SNIPPET_PATH}" 2>/dev/null
    step_ok

    step_begin 2 "${_total}" '删除资源目录'
    if [ -n "${INSTALLED_ASSETS}" ] && [ -d "${INSTALLED_ASSETS}" ]; then
      rm -rf "${INSTALLED_ASSETS:?}" 2>/dev/null
    fi
    step_ok
  fi

  section '结果校验'
  if run_nginx_test; then
    printf '  nginx -t : %sOK%s\n' "${C_GREEN}" "${C_RESET}"
  else
    printf '  nginx -t : %s失败%s\n' "${C_RED}" "${C_RESET}"
    uninstall_restore
    return 1
  fi
  if run_nginx_reload; then
    printf '  reload  : %sOK%s\n' "${C_GREEN}" "${C_RESET}"
  else
    printf '  reload  : %s失败%s\n' "${C_RED}" "${C_RESET}"
    uninstall_restore
    return 1
  fi

  if have curl; then
    if [ -z "${ENTRY}" ]; then
      detect_entry || true
    fi
    if [ -z "${ENTRY}" ]; then
      printf '  线上校验 : 跳过（无法访问入口页面）\n'
    else
      _try=0
      while :; do
        verify_live
        if [ "$(count_any_marker)" = '0' ]; then
          break
        fi
        _try=$((_try + 1))
        if [ "${_try}" -ge 5 ]; then
          break
        fi
        sleep 1
      done
      _left=$(count_any_marker)
      result_line '注入标记' "${_left}（期望 0）" "$(bool_of "${_left}" '0')"
      result_line '入口脚本' "apploader.js × ${VERIFY_APP}" 1
    fi
  else
    printf '  未找到 curl，跳过线上校验。\n'
  fi

  printf '\n卸载完成，站点已恢复为安装前状态。\n'
  if [ -n "${BACKUP_PATH}" ]; then
    printf '备份文件已保留：%s\n' "${BACKUP_PATH}"
  fi
  pause_return
  return 0
}

action_uninstall() {
  _ms=''
  _me=''
  case "${STATE}" in
    未安装)
      print_title
      section '安装信息'
      printf '  状态 : 未安装\n\n没有需要卸载的主题。\n'
      pause_return
      return 0
      ;;
    已安装)
      print_title
      print_install_info
      _ms=${MARK_RANGE%% *}
      _me=${MARK_RANGE##* }
      section '将删除'
      printf '  1. 站点配置中的 include 块（第 %s-%s 行）\n' "${_ms}" "${_me}"
      printf '  2. snippet 文件 %s\n' "${SNIPPET_PATH}"
      printf '  3. 资源目录 %s\n' "${INSTALLED_ASSETS}"
      printf '\n确认卸载？输入 yes 继续（其他任意输入取消）:'
      if ! read_line; then
        return 0
      fi
      if [ "${INPUT}" != 'yes' ]; then
        print_title
        printf '已取消，未做任何修改。\n'
        pause_return
        return 0
      fi
      run_uninstall full
      ;;
    异常)
      print_title
      print_install_info
      _ms=${MARK_RANGE%% *}
      _me=${MARK_RANGE##* }
      section '将删除'
      printf '  1. 站点配置中的 include 块（第 %s-%s 行）\n\n' "${_ms}" "${_me}"
      printf '  说明：snippet 与资源目录已不存在，跳过\n'
      printf '\n确认清理？输入 yes 继续（其他任意输入取消）:'
      if ! read_line; then
        return 0
      fi
      if [ "${INPUT}" != 'yes' ]; then
        print_title
        printf '已取消，未做任何修改。\n'
        pause_return
        return 0
      fi
      run_uninstall marker
      ;;
    残留)
      print_title
      print_install_info
      section '将删除'
      printf '  1. snippet 文件 %s\n' "${SNIPPET_PATH}"
      printf '  2. 资源目录（按 snippet 头部记录） %s\n' "${INSTALLED_ASSETS}"
      printf '\n确认清理？输入 yes 继续（其他任意输入取消）:'
      if ! read_line; then
        return 0
      fi
      if [ "${INPUT}" != 'yes' ]; then
        print_title
        printf '已取消，未做任何修改。\n'
        pause_return
        return 0
      fi
      run_uninstall orphan
      ;;
  esac
}

# -----------------------------------------------------------------------------
# 18. Layer 2: site configuration path
# -----------------------------------------------------------------------------
reset_derived() {
  unset B_START
  unset B_END
  unset B_LISTEN
  unset B_NAME
  unset B_PROXY
  unset B_PROXYLOC
  unset B_HEADERS
  HOME_IN_NGINX=''
  SNIPPET_IN_NGINX=''
  NGINX_BIN=''
  PROBE_BASE=''
  PROBE_HDR=''
  REAL_CONF=''
  ENTRY=''
  ENTRY_SCHEME=''
  HOME_DIR=''
  THEME_DIR=''
  BACKUP_DIR=''
  SNIPPET_PATH=''
  BLOCK_IDX=''
  BUILD_ID=''
  STATE=''
  MARK_RANGE=''
  SELECTED=''
  BACKUP_PATH=''
  INSTALLED_MODULES=''
  INSTALLED_ASSETS=''
  INSTALLED_AT=''
  RUNNER=''
  NGX_CONTAINER=''
  BLOCK_COUNT=0
  FORCE_BLOCK=0
  FORCE_RUNNER=0
  PROXY_BLOCK_CANDIDATES=''
}

ask_conf_path() {
  while :; do
    print_title
    printf '请输入 nginx 站点配置路径（输入 q 返回菜单）:\n> '
    if ! read_line; then
      return 1
    fi
    case "${INPUT}" in
      '') printf '\n路径不能为空\n'; pause_return; continue ;;
      /*) ;;
      *) printf '\n请使用绝对路径\n'; pause_return; continue ;;
    esac
    if [ ! -e "${INPUT}" ]; then
      printf '\n路径不存在: %s\n' "${INPUT}"
      pause_return
      continue
    fi
    if [ -d "${INPUT}" ]; then
      printf '\n不是配置文件: %s\n' "${INPUT}"
      pause_return
      continue
    fi
    if [ ! -r "${INPUT}" ]; then
      printf '\n无读取权限: %s\n' "${INPUT}"
      pause_return
      continue
    fi
    if ! grep -q 'proxy_pass' "${INPUT}" 2>/dev/null; then
      printf '\n该文件中未找到 proxy_pass: %s\n' "${INPUT}"
      pause_return
      continue
    fi
    reset_derived
    CONF_PATH="${INPUT}"
    return 0
  done
}

# -----------------------------------------------------------------------------
# 19. Entry
# -----------------------------------------------------------------------------
print_menu() {
  printf '  1) 安装主题\n'
  printf '  2) 查看状态\n'
  printf '  3) 卸载主题\n'
  printf '  4) 退出\n\n'
}

main() {
  if [ "$#" -gt 0 ]; then
    printf 'emby-theme-macos 安装器（交互菜单，不接受任何参数）\n\n'
    printf '用法: %s\n' "$0"
    exit 1
  fi
  if ! is_root; then
    printf '请使用 sudo 运行：sudo %s\n' "$0" >&2
    exit 1
  fi
  WORKDIR=$(mktemp -d 2>/dev/null) || {
    printf '无法创建临时目录\n' >&2
    exit 1
  }
  trap 'cleanup' EXIT

  while :; do
    print_title
    print_menu
    while :; do
      printf '请输入序号 [1-4]:'
      if ! read_line; then
        print_title
        printf '已退出。\n'
        return 0
      fi
      case "${INPUT}" in
        1|2|3|4) break ;;
        *) printf '\n请输入 1-4\n' ;;
      esac
    done
    _choice="${INPUT}"
    if [ "${_choice}" = '4' ]; then
      print_title
      printf '已退出。\n'
      return 0
    fi
    case "${_choice}" in
      1) NEED_ENTRY=1 ;;
      *) NEED_ENTRY=0 ;;
    esac
    if ! ask_conf_path; then
      continue
    fi
    if ! prepare_context; then
      continue
    fi
    case "${_choice}" in
      1) action_install ;;
      2) action_status ;;
      3) action_uninstall ;;
    esac
  done
}

# -----------------------------------------------------------------------------
# 20. Shared printers
# -----------------------------------------------------------------------------
print_probe_block() {
  section '探测结果'
  printf '  nginx    : %s\n' "$(runner_text)"
  printf '  站点配置 : %s\n' "${REAL_CONF}"
  printf '  域名     : %s\n' "$(block_name_text)"
  printf '  上游     : %s\n' "${B_PROXY[${BLOCK_IDX}]:-}"
  if [ -n "${PROBE_BASE}" ]; then
    printf '  入口地址 : %s%s\n' "${PROBE_BASE}" "${ENTRY}"
  fi
  printf '  nginx -t : %s\n' "$(nginx_test_text)"
  printf '  reload   : %s\n' "$(nginx_reload_text)"
  if [ -n "${HOME_DIR}" ]; then
    printf '  资源目录 : %s\n' "${HOME_DIR}"
  fi
}

marker_include_path() {
  _s=${MARK_RANGE%% *}
  _e=${MARK_RANGE##* }
  awk -v s="${_s}" -v e="${_e}" '
    NR >= s && NR <= e && /^[ \t]*include[ \t]/ {
      sub(/^[ \t]*include[ \t]+/, "")
      sub(/[ \t;].*/, "")
      print
      exit
    }' "${REAL_CONF}" 2>/dev/null
}

assets_summary() {
  _d="$1"
  if [ -z "${_d}" ] || [ ! -d "${_d}" ]; then
    printf '（不存在）'
    return 0
  fi
  _n=$(find "${_d}" -type f 2>/dev/null | wc -l | tr -d ' ')
  _k=$(du -sk "${_d}" 2>/dev/null | cut -f1)
  printf '（%s 个文件，%s KB）' "${_n}" "${_k:-?}"
}

# -----------------------------------------------------------------------------
# 21. Prepare
# -----------------------------------------------------------------------------
FORCE_BLOCK=0
FORCE_RUNNER=0

prepare_context() {
  while :; do
    derive_all
    _rc=$?
    case "${_rc}" in
      0)
        detect_state
        return 0
        ;;
      2)
        if ! ask_runner; then
          return 1
        fi
        FORCE_RUNNER=1
        ;;
      4)
        if ! ask_entry; then
          return 1
        fi
        ;;
      5)
        if ! ask_home; then
          return 1
        fi
        ;;
      7)
        if ! ask_block; then
          return 1
        fi
        FORCE_BLOCK=1
        ;;
      8)
        print_title
        section '无法继续'
        printf '  站点配置中已存在 location ^~ /theme/，与本主题冲突。\n'
        printf '  请先确认该 location 的用途，手工处理后再安装。\n\n'
        pause_return
        return 1
        ;;
      9)
        print_title
        section '无法继续'
        printf '  站点配置中已存在 location = %s，与本主题冲突。\n' "${ENTRY}"
        printf '  请先确认该 location 的用途，手工处理后再安装。\n\n'
        pause_return
        return 1
        ;;
      10)
        print_title
        section '无法继续'
        printf '  站点配置中的 proxy_pass 带有 URI 路径或使用了变量，无法安全复用。\n'
        printf '  请改成 proxy_pass http://<地址>; 的形式（不带路径）后重试。\n\n'
        printf '  当前值: %s\n\n' "${B_PROXY[${BLOCK_IDX}]:-}"
        pause_return
        return 1
        ;;
      11)
        print_title
        section '无法继续'
        printf '  本机找不到 nginx 可执行文件（PATH 与常见目录都没有）。\n\n'
        printf '  如果 nginx 跑在容器里，请重新运行并选择 docker。\n'
        printf '  如果 nginx 装在自定义目录，请把该目录加入 PATH 后再运行，例如：\n'
        printf '    sudo env "PATH=$PATH:/your/nginx/sbin" %s\n\n' "$0"
        pause_return
        return 1
        ;;
      3)
        print_title
        section '无法继续'
        printf '  nginx 配置检查未通过，或容器看不到该配置文件。\n\n'
        if [ -s "${WORKDIR}/nginx-t.log" ]; then
          printf 'nginx 报错:\n'
          while IFS= read -r _l; do
            printf '  %s\n' "${_l}"
          done < "${WORKDIR}/nginx-t.log"
          printf '\n'
        fi
        if [ "${RUNNER}" = 'docker' ] && [ -n "${NGX_CONTAINER}" ]; then
          printf '容器 %s 的挂载:\n' "${NGX_CONTAINER}"
          _mnts=$(docker inspect -f '{{range .Mounts}}{{.Source}} => {{.Destination}}{{"\n"}}{{end}}' "${NGX_CONTAINER}" 2>/dev/null)
          while IFS= read -r _m; do
            [ -n "${_m}" ] || continue
            printf '  %s\n' "${_m}"
          done <<EOF
${_mnts}
EOF
          printf '\n'
        fi
        pause_return
        return 1
        ;;
      *)
        print_title
        section '无法继续'
        printf '  该文件中没有找到包含 proxy_pass 的 http server 块。\n\n'
        printf '  注意：如果这是 stream{} / frp 之类的四层配置，请改指 Emby 的 http 反向代理配置\n'
        printf '  （通常是包含 server_name 和 proxy_pass 的那份 vhost）。\n\n'
        pause_return
        return 1
        ;;
    esac
  done
}

main "$@"

