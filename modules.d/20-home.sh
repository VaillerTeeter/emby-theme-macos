#!/usr/bin/env bash
# shellcheck shell=bash
# =============================================================================
#  20-home.sh - full-screen home carousel for the Emby web entry page
#
#  Fixed configuration: graphite theme, 10 items per library, 6.5s per slide.
#  To customize, edit this module or the vendored vanvy-home.js.
# =============================================================================

_home_assets() {
  local root=""
  root="${VES_ROOT:-}"
  [[ -n "${root}" ]] || return 1
  printf "%s/components/home" "${root}"
}

m_home_stage() {
  local dir=""
  local assets=""

  dir="${1:-}"
  [[ -n "${dir}" ]] || return 1
  assets="$(_home_assets)" || return 1

  stage_put "${assets}/vanvy-home.js" "home/vanvy-home.js" || return 1
  stage_put "${assets}/vanvy-home.css" "home/vanvy-home.css" || return 1

  ensure_dir "${dir}/home" || return 1
  echo 'window.VANVY_HOME_CONFIG = { theme: "graphite" };' > "${dir}/home/config.js"
}

m_home_dests() {
  echo "home"
}

m_home_head() {
  printf '%s' '<link rel="stylesheet" href="/theme/home/vanvy-home.css">'
}

m_home_body() {
  printf '%s' '<script src="/theme/home/config.js"></script>'
  printf '%s' '<script src="/theme/home/vanvy-home.js"></script>'
  printf '%s' '<!-- THEME-HOME -->'
}

m_home_urls() {
  echo "/theme/home/vanvy-home.js"
  echo "/theme/home/vanvy-home.css"
  echo "/theme/home/config.js"
}
