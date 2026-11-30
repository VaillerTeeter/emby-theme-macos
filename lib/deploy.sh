#!/usr/bin/env bash
# shellcheck shell=bash
# shellcheck disable=SC2016,SC2089,SC2090
# =============================================================================
#  deploy.sh — staging, snippet rendering, include wiring, reload, rollback
# =============================================================================

stage_init() {
  STAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/theme-stage.XXXXXX")" || die 'cannot create temp dir'
  trap 'rm -rf "${STAGE_DIR}"' EXIT INT TERM
}

stage_put() {
  local src="$1"
  local rel="$2"
  [[ -f ${src} ]] || {
    warn "missing asset: ${src}"
    return 1
  }
  ensure_dir "${STAGE_DIR}/$(dirname "${rel}")" || return 1
  cp -p "${src}" "${STAGE_DIR}/${rel}" || return 1
}

stage_text() {
  local rel="$1"
  ensure_dir "${STAGE_DIR}/$(dirname "${rel}")" || return 1
  cat > "${STAGE_DIR}/${rel}"
}

stage_blank_png() {
  local rel="$1"
  ensure_dir "${STAGE_DIR}/$(dirname "${rel}")" || return 1
  printf '\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x06\x00\x00\x00\x1f\x15\xc4\x89\x00\x00\x00\nIDATx\x9cc\x00\x01\x00\x00\x05\x00\x01\r\n-\xb4\x00\x00\x00\x00IEND\xaeB`\x82' \
    > "${STAGE_DIR}/${rel}"
}

load_modules() {
  local file=''
  for file in "${VES_ROOT}"/modules.d/*.sh; do
    [[ -f ${file} ]] || continue
    # shellcheck source=/dev/null
    . "${file}"
  done
}

list_modules() {
  local file=''
  local id=''
  local out=''
  for file in "${VES_ROOT}"/modules.d/*.sh; do
    [[ -f ${file} ]] || continue
    id="$(basename "${file}" | sed 's/^[0-9]*-//; s/\.sh$//')"
    out="${out} ${id}"
  done
  printf '%s' "${out# }"
}

collect_modules() {
  HEAD_INJECT=''
  BODY_INJECT=''
  SELECTED=''
  MODULE_DESTS=()
  VERIFY_PATHS=()
  local rest="${MODULES},"
  local id=''
  local line=''
  while [[ -n ${rest} ]]; do
    id="${rest%%,*}"
    rest="${rest#*,}"
    id="$(to_lower "${id}")"
    [[ -n ${id} ]] || continue
    have_fn "m_${id}_stage" || die "unknown module: ${id} (available: $(list_modules))"
    SELECTED="${SELECTED} ${id}"
    "m_${id}_stage" "${STAGE_DIR}" || die "module ${id} failed to stage assets"
    HEAD_INJECT="${HEAD_INJECT}$("m_${id}_head" 2> /dev/null)"
    BODY_INJECT="${BODY_INJECT}$("m_${id}_body" 2> /dev/null)"
    while IFS= read -r line; do
      [[ -n ${line} ]] && MODULE_DESTS+=("${line}")
    done < <("m_${id}_dests" 2> /dev/null)
    while IFS= read -r line; do
      [[ -n ${line} ]] && VERIFY_PATHS+=("${line}")
    done < <("m_${id}_urls" 2> /dev/null)
  done
}

build_snippet() {
  local out="$1"
  local headers=''
  local filters=''
  headers='    proxy_set_header    Host              $host;
    proxy_set_header    X-Real-IP         $remote_addr;
    proxy_set_header    X-Forwarded-For   $remote_addr;
    proxy_set_header    X-Forwarded-Proto $scheme;
    proxy_set_header    X-Forwarded-Host  $host;
    proxy_set_header    X-Forwarded-Port  $server_port;
    proxy_set_header    Upgrade           $http_upgrade;
    proxy_set_header    Connection        $connection_upgrade;'
  if [[ -n ${HEAD_INJECT} ]]; then
    filters="${filters}    sub_filter '</head>' '${HEAD_INJECT}</head>';"$'\n'
  fi
  if [[ -n ${BODY_INJECT} ]]; then
    filters="${filters}    sub_filter '${BODY_ANCHOR}' '${BODY_INJECT}${BODY_ANCHOR}';"$'\n'
  fi
  TMPL_PROXY_PASS="http://${SITE_TARGET}"
  TMPL_PROXY_REDIRECT="http://${SITE_SERVER}/ /;"
  TMPL_ASSETS_ROOT_CONTAINER="${CONTAINER_CONF_ROOT}"
  TMPL_ENTRY_PATH="${ENTRY_PATH}"
  TMPL_PROXY_HEADERS="${headers}"
  TMPL_SUB_FILTERS="${filters}"
  TMPL_GENERATED_AT="$(date '+%Y-%m-%d %H:%M:%S')"
  TMPL_MODULES="${SELECTED# }"
  TMPL_CONF_FILE="${CONF_FILE}"
  export TMPL_PROXY_PASS TMPL_PROXY_REDIRECT TMPL_ASSETS_ROOT_CONTAINER
  export TMPL_ENTRY_PATH TMPL_PROXY_HEADERS TMPL_SUB_FILTERS
  export TMPL_GENERATED_AT TMPL_MODULES TMPL_CONF_FILE
  render_template "${VES_ROOT}/templates/theme-nginx.conf.tmpl" "${out}"
}

# Insert one include line after the server_name of the HTTPS server block.
# Returns 0 = inserted, 3 = already present, 4 = anchor not found.
patch_include() {
  local conf="$1"
  local line="$2"
  local tmp="${conf}.tmp.$$"
  local rc=0
  awk -v line="${line}" -v domain="${SITE_DOMAIN:-}" '
    { source[NR] = $0 }
    index($0, "theme-nginx.conf") { found = 1 }
    END {
      if (found) exit 3
      on_443 = 0
      for (i = 1; i <= NR; i++) {
        row = source[i]
        if (row ~ /^[ \t]*listen[ \t]+[^;]*443([^0-9]|$)/) on_443 = 1
        if (on_443 && row ~ /^[ \t]*server_name[ \t]/) {
          if (domain != "" && index(row, domain) == 0) {
            on_443 = 0
            continue
          }
          for (j = 1; j <= i; j++) print source[j]
          print "    " line
          for (j = i + 1; j <= NR; j++) print source[j]
          exit 0
        }
      }
      exit 4
    }
  ' "${conf}" > "${tmp}"
  rc=$?
  case "${rc}" in
    0)
      mv -f "${tmp}" "${conf}"
      return 0
      ;;
    3)
      rm -f "${tmp}"
      return 3
      ;;
    *)
      rm -f "${tmp}"
      return 4
      ;;
  esac
}

unpatch_include() {
  local conf="$1"
  local count=''
  local tmp="${conf}.tmp.$$"
  count="$(grep -c 'theme-nginx.conf' "${conf}" 2> /dev/null | tr -d ' ')"
  [[ ${count:-0} -gt 0 ]] || return 3
  awk 'index($0, "theme-nginx.conf") { next } { print }' "${conf}" > "${tmp}" || {
    rm -f "${tmp}"
    return 4
  }
  mv -f "${tmp}" "${conf}" || {
    rm -f "${tmp}"
    return 4
  }
  return 0
}

sync_assets() {
  local rel=''
  [[ ${#MODULE_DESTS[@]} -gt 0 ]] || return 0
  for rel in "${MODULE_DESTS[@]}"; do
    rel="${rel#/}"
    rel="${rel%/}"
    [[ -n ${rel} ]] || continue
    [[ -d ${STAGE_DIR}/${rel} ]] || continue
    ensure_dir "${ASSETS_HOST_ROOT}" || return 1
    rm -rf "${ASSETS_HOST_ROOT:?}/${rel}"
    ensure_dir "${ASSETS_HOST_ROOT}/${rel}" || return 1
    cp -R "${STAGE_DIR}/${rel}/." "${ASSETS_HOST_ROOT}/${rel}/" || return 1
  done
}

nginx_test() {
  case "${RUNNER}" in
    docker)
      (
        cd "${COMPOSE_DIR}" || exit 1
        docker compose exec -T "${NGINX_SERVICE}" nginx -t
      )
      ;;
    native)
      if [[ "$(id -u)" == '0' ]]; then
        nginx -t
      else
        sudo -n nginx -t
      fi
      ;;
    *)
      return 0
      ;;
  esac
}

nginx_reload() {
  case "${RUNNER}" in
    docker)
      (
        cd "${COMPOSE_DIR}" || exit 1
        docker compose exec -T "${NGINX_SERVICE}" nginx -s reload
      )
      ;;
    native)
      if [[ "$(id -u)" == '0' ]]; then
        nginx -s reload
      else
        sudo -n nginx -s reload
      fi
      ;;
    *)
      return 0
      ;;
  esac
}

rollback() {
  local backup="$1"
  local snippet_existed="$2"
  if [[ -n ${backup} ]] && [[ -f ${backup} ]]; then
    cp -p "${backup}" "${CONF_FILE}" && warn "restored ${CONF_FILE}"
  fi
  if [[ ${snippet_existed} != '1' ]]; then
    rm -f "${SNIPPET_FILE}"
  fi
}

print_plan() {
  local snippet="$1"
  echo
  info 'planned changes'
  echo "  site config      : ${CONF_FILE}"
  echo "  config root      : ${CONF_ROOT}"
  echo "  snippets dir     : ${SNIPPETS_DIR}"
  echo "  snippet file     : ${SNIPPET_FILE}"
  echo "  assets dir       : ${ASSETS_HOST_ROOT}"
  echo "  proxy target     : ${SITE_TARGET}"
  echo "  proxy server     : ${SITE_SERVER}"
  echo "  public hostname  : ${SITE_DOMAIN:-<none>}"
  echo "  entry path       : ${ENTRY_PATH}"
  echo "  runner           : ${RUNNER}${NGINX_SERVICE:+ (service: ${NGINX_SERVICE})}"
  echo "  modules          : ${SELECTED# }"
  echo
  info 'generated snippet'
  cat "${snippet}"
}

deploy_apply() {
  local backup=''
  local snippet_existed=0
  local rc=0
  [[ -f ${SNIPPET_FILE} ]] && snippet_existed=1

  build_snippet "${STAGE_DIR}/theme-nginx.conf"

  if [[ ${DRY_RUN} == '1' ]]; then
    print_plan "${STAGE_DIR}/theme-nginx.conf"
    return 0
  fi

  [[ -w ${CONF_FILE} ]] || die "no write permission: ${CONF_FILE}"
  backup="$(backup_file "${CONF_FILE}")" || die "backup failed: ${CONF_FILE}"
  ok "backup: ${backup}"

  ensure_dir "${SNIPPETS_DIR}" || die "cannot create ${SNIPPETS_DIR}"
  atomic_write "${SNIPPET_FILE}" < "${STAGE_DIR}/theme-nginx.conf" || die "cannot write ${SNIPPET_FILE}"
  ok "snippet: ${SNIPPET_FILE}"

  patch_include "${CONF_FILE}" "include ${CONTAINER_SNIPPET};"
  rc=$?
  case "${rc}" in
    0) ok "include added to ${CONF_FILE}" ;;
    3) info 'include already present' ;;
    *)
      rollback "${backup}" "${snippet_existed}"
      die "cannot find the HTTPS server block in ${CONF_FILE}"
      ;;
  esac

  sync_assets || {
    rollback "${backup}" "${snippet_existed}"
    die 'asset sync failed'
  }

  if ! nginx_test; then
    rollback "${backup}" "${snippet_existed}"
    die 'nginx -t failed, changes rolled back'
  fi
  ok 'nginx -t passed'

  if [[ ${NO_RELOAD} == '1' ]]; then
    warn 'reload skipped (--no-reload)'
  else
    nginx_reload || {
      rollback "${backup}" "${snippet_existed}"
      die 'nginx reload failed, changes rolled back'
    }
    ok 'nginx reloaded'
  fi

  verify_deploy || warn 'verification reported problems (see above)'
}

do_uninstall() {
  local backup=''
  local rc=0

  if [[ ${DRY_RUN} == '1' ]]; then
    info 'would remove the include line, the snippet and the assets dir'
    return 0
  fi

  backup="$(backup_file "${CONF_FILE}")" || die "backup failed: ${CONF_FILE}"
  ok "backup: ${backup}"

  unpatch_include "${CONF_FILE}"
  rc=$?
  case "${rc}" in
    0) ok 'include removed' ;;
    3) info 'include not present' ;;
    *)
      rollback "${backup}" 1
      die 'failed to remove the include line'
      ;;
  esac

  rm -f "${SNIPPET_FILE}" && ok 'snippet removed'
  rmdir "${SNIPPETS_DIR}" 2> /dev/null || true
  rm -rf "${ASSETS_HOST_ROOT}" && ok 'assets removed'

  if ! nginx_test; then
    rollback "${backup}" 1
    die 'nginx -t failed, changes rolled back'
  fi
  if [[ ${NO_RELOAD} == '1' ]]; then
    warn 'reload skipped (--no-reload)'
  else
    nginx_reload || warn 'reload failed, please reload manually'
  fi
  verify_removed
}
