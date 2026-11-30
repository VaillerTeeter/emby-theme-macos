#!/usr/bin/env bash
# shellcheck shell=bash
# =============================================================================
#  10-loading.sh - full-screen loading screen for the Emby web entry page
#
#  Assets live in components/loading/ and are staged into <conf-root>/theme/loading/.
#  Optional environment overrides:
#    VES_LOADING_THEME              theme key (default: aurora)
#    VES_LOADING_STYLE              style variant name (default: none)
#    VES_LOADING_USE_LOGO=0         hide the logo
#    VES_LOADING_REPLACE_FAVICON=0  keep the Emby favicon
# =============================================================================

_loading_assets() {
  local root=""
  root="${VES_ROOT:-}"
  [[ -n "${root}" ]] || return 1
  printf "%s/components/loading" "${root}"
}

_loading_slug() {
  printf "%s" "${1:-}" | tr "[:upper:]" "[:lower:]" | tr -cd "a-z0-9-"
}

m_loading_stage() {
  local dir=""
  local assets=""
  local theme=""
  local style=""
  local use_logo=""
  local replace_favicon=""
  local brand_src=""
  local favicon_src=""
  local style_src=""
  local brand_v="blank"
  local favicon_v="blank"
  local use_logo_bool="false"
  local replace_favicon_bool="false"

  dir="${1:-}"
  [[ -n "${dir}" ]] || return 1
  assets="$(_loading_assets)" || return 1

  theme="$(_loading_slug "${VES_LOADING_THEME:-aurora}")"
  [[ -n "${theme}" ]] || theme="aurora"
  style="$(_loading_slug "${VES_LOADING_STYLE:-}")"
  use_logo="${VES_LOADING_USE_LOGO:-1}"
  replace_favicon="${VES_LOADING_REPLACE_FAVICON:-1}"

  stage_put "${assets}/loading.js" "loading/loading.js" || return 1
  stage_put "${assets}/loading.css" "loading/loading.css" || return 1

  brand_src="${assets}/logo/brand.png"
  favicon_src="${assets}/logo/favicon.png"

  if [[ "${use_logo}" == "1" ]] && [[ -f "${brand_src}" ]]; then
    stage_put "${brand_src}" "loading/logo/brand.png" || return 1
    brand_v="$(hash8 "${brand_src}")"
    use_logo_bool="true"
    warn "loading: bundled sample logo in use; replace components/loading/logo/brand.png or set VES_LOADING_USE_LOGO=0"
  else
    stage_blank_png "loading/logo/brand.png" || return 1
    warn "loading: logo disabled; only the text and progress line will be shown"
  fi

  if [[ "${replace_favicon}" == "1" ]] && [[ -f "${favicon_src}" ]]; then
    stage_put "${favicon_src}" "loading/logo/favicon.png" || return 1
    favicon_v="$(hash8 "${favicon_src}")"
    replace_favicon_bool="true"
  else
    stage_blank_png "loading/logo/favicon.png" || return 1
  fi

  style_src="${assets}/${style}/style.css"
  if [[ -n "${style}" ]] && [[ -f "${style_src}" ]]; then
    stage_put "${style_src}" "loading/styles/${style}.css" || return 1
  elif [[ -n "${style}" ]]; then
    warn "loading: style ${style} not found; using the default style"
    style=""
  fi

  ensure_dir "${dir}/loading" || return 1
  {
    echo "window.VANVY_LOADING_CONFIG = {"
    printf "  theme: \"%s\"," "${theme}"
    echo
    printf "  style: \"%s\"," "${style}"
    echo
    printf "  useLogo: %s," "${use_logo_bool}"
    echo
    printf "  replaceFavicon: %s," "${replace_favicon_bool}"
    echo
    printf "  brandLogo: \"logo/brand.png?v=%s\"," "${brand_v}"
    echo
    printf "  favicon: \"logo/favicon.png?v=%s\"" "${favicon_v}"
    echo
    echo "};"
  } > "${dir}/loading/config.js"
}

m_loading_dests() {
  echo "loading"
}

m_loading_head() {
  printf "%s" "<link rel=\"stylesheet\" href=\"/theme/loading/loading.css\">"
}

m_loading_body() {
  printf "%s" "<script src=\"/theme/loading/config.js\"></script>"
  printf "%s" "<script src=\"/theme/loading/loading.js\"></script>"
  printf "%s" "<!-- THEME-LOADING -->"
}

m_loading_urls() {
  echo "/theme/loading/loading.js"
  echo "/theme/loading/loading.css"
  echo "/theme/loading/config.js"
  echo "/theme/loading/logo/brand.png"
  echo "/theme/loading/logo/favicon.png"
}
