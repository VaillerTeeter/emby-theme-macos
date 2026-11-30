#!/usr/bin/env bash
# shellcheck shell=bash
# =============================================================================
#  verify.sh — GET-only checks (Emby answers HEAD with 404)
# =============================================================================

_verify_check() {
  local name="$1"
  local actual="$2"
  local expected="$3"
  if [[ ${actual} == "${expected}" ]]; then
    printf '  %s[OK]%s %-32s %s\n' "${C_OK}" "${C_RESET}" "${name}" "${actual}"
    return 0
  fi
  printf '  %s[X]%s %-32s actual=%s expected=%s\n' \
    "${C_ERR}" "${C_RESET}" "${name}" "${actual}" "${expected}"
  return 1
}

_occurrences() {
  local needle="$1"
  awk -v needle="${needle}" '{ total += gsub(needle, "") } END { print total + 0 }'
}

verify_deploy() {
  local base="${VERIFY_BASE:-}"
  local html=''
  local fails=0
  local modules=0
  local path=''
  local res=''
  local code=''
  local size=''

  if [[ ${SKIP_VERIFY} == '1' ]]; then
    warn 'verification skipped (--skip-verify)'
    return 0
  fi
  if ! have curl; then
    warn 'curl not found, verification skipped'
    return 0
  fi
  if [[ -z ${base} ]]; then
    warn 'no verification URL (use --url), skipped'
    return 0
  fi

  modules="$(printf '%s' "${SELECTED:-}" | awk '{ print NF }')"
  if [[ ${modules} -eq 0 ]]; then
    info 'no modules selected, nothing to verify'
    return 0
  fi

  info "verifying: ${base}${ENTRY_PATH}"
  if ! html="$(curl -fsS -m 20 "${base}${ENTRY_PATH}" 2> /dev/null)"; then
    err "cannot fetch ${base}${ENTRY_PATH}"
    return 1
  fi

  _verify_check 'injected markers' \
    "$(printf '%s' "${html}" | _occurrences 'THEME-')" "${modules}" || fails=$((fails + 1))
  _verify_check 'apploader.js references' \
    "$(printf '%s' "${html}" | _occurrences 'apploader\.js')" '1' || fails=$((fails + 1))

  for path in "${VERIFY_PATHS[@]:-}"; do
    [[ -n ${path} ]] || continue
    res="$(curl -s -o /dev/null -w '%{http_code} %{size_download}' -m 20 "${base}${path}" 2> /dev/null)"
    code="${res%% *}"
    size="${res##* }"
    if [[ ${code} == '200' ]] && [[ ${size:-0} -gt 0 ]]; then
      printf '  %s[OK]%s %-46s 200 (%sB)\n' "${C_OK}" "${C_RESET}" "${path}" "${size}"
    else
      printf '  %s[X]%s %-46s %s\n' "${C_ERR}" "${C_RESET}" "${path}" "${res}"
      fails=$((fails + 1))
    fi
  done

  if [[ ${fails} -eq 0 ]]; then
    ok 'verification passed (hard reload the browser)'
    return 0
  fi
  err "verification failed: ${fails} check(s)"
  return 1
}

verify_removed() {
  local base="${VERIFY_BASE:-}"
  local html=''
  local markers=0

  if [[ ${SKIP_VERIFY} == '1' ]] || [[ -z ${base} ]]; then
    return 0
  fi
  have curl || return 0
  html="$(curl -fsS -m 20 "${base}${ENTRY_PATH}" 2> /dev/null)" || return 0
  markers="$(printf '%s' "${html}" | _occurrences 'THEME-')"
  if [[ ${markers} -eq 0 ]]; then
    ok 'entry HTML no longer contains theme markers'
  else
    warn 'entry HTML still contains theme markers (check for leftover includes)'
  fi
  return 0
}
