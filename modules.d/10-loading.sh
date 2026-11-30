#!/usr/bin/env bash
# shellcheck shell=bash
# =============================================================================
#  10-loading.sh - full-screen loading screen for the Emby web entry page
#
#  Fixed configuration: graphite theme, default layout, bundled logo/favicon.
#  To customize, edit this module or replace the files under components/loading/.
# =============================================================================

_loading_assets() {
  local root=""
  root="${VES_ROOT:-}"
  [[ -n "${root}" ]] || return 1
  printf "%s/components/loading" "${root}"
}

m_loading_stage() {
  local dir=""
  local assets=""
  local brand_src=""
  local favicon_src=""
  local brand_v=""
  local favicon_v=""

  dir="${1:-}"
  [[ -n "${dir}" ]] || return 1
  assets="$(_loading_assets)" || return 1

  stage_put "${assets}/loading.js" "loading/loading.js" || return 1
  stage_put "${assets}/loading.css" "loading/loading.css" || return 1

  brand_src="${assets}/logo/brand.png"
  favicon_src="${assets}/logo/favicon.png"
  stage_put "${brand_src}" "loading/logo/brand.png" || return 1
  stage_put "${favicon_src}" "loading/logo/favicon.png" || return 1
  brand_v="$(hash8 "${brand_src}")"
  favicon_v="$(hash8 "${favicon_src}")"

  ensure_dir "${dir}/loading" || return 1
  {
    echo 'window.VANVY_LOADING_CONFIG = {'
    echo '  theme: "graphite",'
    echo '  style: "",'
    echo '  useLogo: true,'
    echo '  replaceFavicon: true,'
    printf '  brandLogo: "logo/brand.png?v=%s",' "${brand_v}"
    echo
    printf '  favicon: "logo/favicon.png?v=%s"' "${favicon_v}"
    echo
    echo '};'
  } > "${dir}/loading/config.js"
}

m_loading_dests() {
  echo "loading"
}

m_loading_head() {
  printf '%s' '<link rel="stylesheet" href="/theme/loading/loading.css">'
}

m_loading_body() {
  printf '%s' '<script src="/theme/loading/config.js"></script>'
  printf '%s' '<script src="/theme/loading/loading.js"></script>'
  printf '%s' '<!-- THEME-LOADING -->'
}

m_loading_urls() {
  echo "/theme/loading/loading.js"
  echo "/theme/loading/loading.css"
  echo "/theme/loading/config.js"
  echo "/theme/loading/logo/brand.png"
  echo "/theme/loading/logo/favicon.png"
}
