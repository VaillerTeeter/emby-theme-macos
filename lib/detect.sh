#!/usr/bin/env bash
# shellcheck shell=bash
# shellcheck disable=SC2034
# =============================================================================
#  detect.sh — derive deployment parameters from an existing nginx site config
#  Nothing about the host, port or domain is hardcoded.
# =============================================================================

# proxy_pass target inside the root location (or the first one found)
conf_target() {
  local conf="$1"
  awk '
    /^[ \t]*location[ \t]+\/[ \t]*\{/ { in_root = 1 }
    in_root && /proxy_pass/ {
      if (match($0, /https?:\/\/[A-Za-z0-9_.:-]+/)) {
        value = substr($0, RSTART, RLENGTH)
        sub(/^https?:\/\//, "", value)
        print value
        exit
      }
    }
    in_root && /^[ \t]*\}/ { in_root = 0 }
  ' "${conf}"
}

# server address declared inside the matching upstream block
conf_server_addr() {
  local conf="$1"
  local target="$2"
  awk -v t="${target}" '
    $0 ~ "^[ \t]*upstream[ \t]+" t "[ \t]*\\{" { inside = 1 }
    inside && /^[ \t]*server[ \t]/ {
      value = $0
      sub(/^[ \t]*server[ \t]+/, "", value)
      sub(/[ \t;].*/, "", value)
      print value
      exit
    }
    inside && /^[ \t]*\}/ { inside = 0 }
  ' "${conf}"
}

# server_name of the HTTPS server block
conf_domain() {
  local conf="$1"
  awk '
    /^[ \t]*listen[ \t]+[^;]*443([^0-9]|$)/ { on_443 = 1 }
    on_443 && /^[ \t]*server_name[ \t]/ {
      value = $0
      sub(/^[ \t]*server_name[ \t]+/, "", value)
      sub(/[ \t;].*/, "", value)
      if (value != "" && value != "_" && value != "localhost") {
        print value
        exit
      }
      on_443 = 0
    }
  ' "${conf}"
}

nginx_container() {
  (
    cd "${COMPOSE_DIR}" || exit 1
    docker compose ps -q "${NGINX_SERVICE}" 2> /dev/null | head -1
  )
}

detect_runner() {
  RUNNER=''
  NGINX_SERVICE=''
  MOUNT_OK=0

  if have docker && docker compose version > /dev/null 2>&1; then
    if [[ -f ${COMPOSE_DIR}/docker-compose.yml ]] ||
      [[ -f ${COMPOSE_DIR}/docker-compose.yaml ]] ||
      [[ -f ${COMPOSE_DIR}/compose.yml ]] ||
      [[ -f ${COMPOSE_DIR}/compose.yaml ]]; then
      local services=''
      services="$(
        cd "${COMPOSE_DIR}" || exit 1
        docker compose config --services 2> /dev/null
      )"
      if [[ -n ${services} ]]; then
        local service=''
        while IFS= read -r service; do
          [[ -n ${service} ]] || continue
          if (
            cd "${COMPOSE_DIR}" || exit 1
            docker compose exec -T "${service}" \
              sh -c 'command -v nginx >/dev/null 2>&1 || test -x /usr/sbin/nginx' > /dev/null 2>&1
          ); then
            NGINX_SERVICE="${service}"
            break
          fi
        done <<< "${services}"
        if [[ -z ${NGINX_SERVICE} ]]; then
          NGINX_SERVICE="$(printf '%s\n' "${services}" | grep -x 'nginx' | head -1)"
        fi
        if [[ -z ${NGINX_SERVICE} ]]; then
          NGINX_SERVICE="$(printf '%s\n' "${services}" | head -1)"
        fi
        RUNNER='docker'
      fi
    fi
  fi

  if [[ ${RUNNER} == 'docker' ]]; then
    CONTAINER_CONF_ROOT='/etc/nginx/conf.d'
    local rel=''
    rel="${CONF_FILE#"${CONF_ROOT}"/}"
    if (
      cd "${COMPOSE_DIR}" || exit 1
      docker compose exec -T "${NGINX_SERVICE}" \
        test -f "/etc/nginx/conf.d/${rel}" > /dev/null 2>&1
    ); then
      local host_sum=''
      local box_sum=''
      host_sum="$(cksum < "${CONF_FILE}" | cut -d' ' -f1-2)"
      box_sum="$(
        cd "${COMPOSE_DIR}" || exit 1
        docker compose exec -T "${NGINX_SERVICE}" \
          cksum "/etc/nginx/conf.d/${rel}" 2> /dev/null | tr -d '\r' | cut -d' ' -f1-2
      )"
      if [[ -n ${box_sum} ]] && [[ ${host_sum} == "${box_sum}" ]]; then
        MOUNT_OK=1
      fi
    fi
    CONTAINER_SNIPPET="${CONTAINER_CONF_ROOT}/${SNIPPET_FILE#"${CONF_ROOT}"/}"
    CONTAINER_ASSETS_ROOT="${CONTAINER_CONF_ROOT}/$(basename "${ASSETS_HOST_ROOT}")"
    return 0
  fi

  if have nginx; then
    RUNNER='native'
    CONTAINER_CONF_ROOT="${CONF_ROOT}"
    CONTAINER_SNIPPET="${SNIPPET_FILE}"
    CONTAINER_ASSETS_ROOT="${ASSETS_HOST_ROOT}"
    MOUNT_OK=1
    return 0
  fi

  if [[ ${DRY_RUN} == '1' ]]; then
    RUNNER='unknown'
    CONTAINER_CONF_ROOT="${CONF_ROOT}"
    CONTAINER_SNIPPET="${SNIPPET_FILE}"
    CONTAINER_ASSETS_ROOT="${ASSETS_HOST_ROOT}"
    MOUNT_OK=1
    warn 'dry-run: no nginx runner detected, using host paths'
    return 0
  fi
  return 1
}

detect_all() {
  [[ -n ${ARG_CONF:-} ]] || die 'missing site config path (see --help)'
  [[ -f ${ARG_CONF} ]] || die "config not found: ${ARG_CONF}"

  local conf_dir=''
  conf_dir="$(dirname "${ARG_CONF}")"
  CONF_FILE="$(
    cd "${conf_dir}" || exit 1
    pwd
  )/$(basename "${ARG_CONF}")"
  SITES_DIR="$(dirname "${CONF_FILE}")"
  CONF_ROOT="$(dirname "${SITES_DIR}")"
  COMPOSE_DIR="$(dirname "${CONF_ROOT}")"

  if [[ -d ${CONF_ROOT}/snippets ]]; then
    SNIPPETS_DIR="${CONF_ROOT}/snippets"
  else
    SNIPPETS_DIR="${CONF_ROOT}"
  fi
  SNIPPET_FILE="${SNIPPETS_DIR}/theme-nginx.conf"
  ASSETS_HOST_ROOT="${CONF_ROOT}/theme"

  SITE_TARGET="$(conf_target "${CONF_FILE}")"
  [[ -n ${SITE_TARGET} ]] || die 'no proxy_pass found in the site config'
  SITE_SERVER="$(conf_server_addr "${CONF_FILE}" "${SITE_TARGET}")"
  [[ -n ${SITE_SERVER} ]] || SITE_SERVER="${SITE_TARGET}"
  SITE_DOMAIN="$(conf_domain "${CONF_FILE}")"

  BODY_ANCHOR='<script src="apploader.js'
  if have curl; then
    local upstream_html=''
    if upstream_html="$(curl -fsS -m 8 "http://${SITE_SERVER}${ENTRY_PATH}" 2> /dev/null)"; then
      if ! printf '%s' "${upstream_html}" | grep -q 'apploader\.js'; then
        BODY_ANCHOR='</body>'
        warn 'entry HTML has no apploader.js, injecting before </body>'
      fi
      if printf '%s' "${upstream_html}" | grep -q 'THEME-'; then
        warn 'entry HTML already contains THEME- markers (duplicate injection?)'
      fi
    fi
  fi

  detect_runner || die 'no nginx runner found (docker compose or nginx)'

  if [[ ${RUNNER} == 'docker' ]] && [[ ${MOUNT_OK} != '1' ]]; then
    die "the container does not see ${CONF_FILE} (bind mount mismatch). Refusing to edit the live config."
  fi
}
