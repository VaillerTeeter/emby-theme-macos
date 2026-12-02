---
description: "emby-theme-macos project overview — a theme kit for Emby Server injected at the nginx layer. Always apply."
globs: ""
alwaysApply: true
---

# Project Identity

## Project Name & Purpose

emby-theme-macos is a theme kit for Emby Server. It adds a pre-loading screen, a home carousel, a detail-page hero image, third-party player launchers, and frosted-glass styling.

Everything is applied at the reverse-proxy layer by one installer script. The Emby application itself is never modified.

## Nature

This is an **injection-layer** project:

- Emby is not forked, patched, or extended with a plugin.
- nginx rewrites the web entry page in flight (`sub_filter`) and serves the theme assets from a dedicated path prefix.
- The installer receives the path of an existing nginx site configuration and derives the upstream, hostname, header block, and service runner from it at run time.
- The change set is small and reversible: one marked `include` block, one generated snippet, and one versioned asset directory.

## Deployment Topology

Reference deployment: Emby runs on a private host, a public nginx owns the domain.

```text
browser --TLS--> [ public nginx :443 <domain> ] --tunnel--> [ Emby host :8096 ]
                          ^
                          |
                  injection point (sub_filter + local assets)
```

- The public nginx owns the domain, the TLS certificate, and the single `include` line. It is the only hop where the entry page is plain HTML and under our control.
- The tunnel (frp or equivalent) is out of scope: hosts, ports, domains, and certificates never enter the repository.
- Theme assets are served by that nginx straight from local disk, so theme requests never cross the tunnel.
- Native Emby clients (iOS / Android / TV) do not load the web UI; the theme only affects browser access.

## Repository Layout

```text
install-theme-nginx.sh       # single entry point (interactive menu, no arguments)
lib/                         # log, fs, conf, build, render, apply, verify
modules.d/                   # one file per UI module, 10-probe.sh first
templates/                   # nginx snippet template
components/                  # theme assets (css / js / images)
scripts/                     # preflight, bench, deploy-remote
docs/                        # architecture, preflight, roadmap
```

- The interactive UI is specified in `docs/menu.md`; the implementation must not
  deviate from it.

## Technology Stack

- **Bash 3.2 compatible**: runs on the macOS default shell and on Linux; no `sed -i`, no bash-4-only syntax.
- **nginx**: `sub_filter` performs the HTML injection, plus one static `location` for the assets.
- **HTML / CSS / vanilla JS**: assets only; no build step, no bundler, no npm.
- **Lint**: configuration lives in `.lintrc/`.

## Architecture Decisions

1. **Cache-safe assets**: every install computes a `build_id` (short hash over all assets to deploy) and publishes them under `/theme/<build_id>/…`. Any asset change produces a new path, so updates never collide with browser caches. The injected entry location sends `Cache-Control: no-cache` and hides the upstream `ETag` and `Last-Modified`.
2. **Single core, lazy modules**: the entry page receives at most three injected tags (loading stylesheet, config, probe/core script). `core.js` watches Emby's route changes and loads later modules on demand, so adding a module never requires regenerating the nginx snippet.
3. **Marker-wrapped include**: the installer wraps the single `include` line in `# >>> ves-theme >>>` and `# <<< ves-theme <<<`, which keeps repeated installs idempotent and makes uninstall exact.
4. **Minimal first step**: the first module is a probe that only logs and tags `<html>`; it proves the injection pipeline before any theme logic exists.
5. **Own the pipeline**: the implementation is written from scratch against the contracts below; earlier implementations are reference material for effects and UX only, never a source of code.

## Installer Contract

```text
./install-theme-nginx.sh          # interactive menu, no arguments
```

- The script accepts **no command-line arguments**. Running it with any argument is
  an error: print the usage text and exit 1.
- Without arguments it shows the menu defined in `docs/menu.md`: install, status,
  uninstall, exit.
- The nginx site configuration path is entered interactively on the second screen;
  the script never scans the filesystem for it.
- The installer derives the upstream, `server_name`, existing `proxy_set_header`
  block, and reload command from that site configuration; no value is hardcoded.
- Writes must be atomic (temp file + rename); a timestamped backup is taken before
  touching a live config; `nginx -t` must pass before reload. On failure the backup
  is restored and the new snippet removed.
- Uninstall removes only what a previous install created: the marked include block,
  the generated snippet, and the deployed assets.
- Status reports the installed `build_id`, module list, snippet path, and whether
  the live HTML still carries the markers.

## Module Workflow

- One UI module per iteration, in this order: probe -> loading -> home -> detail -> login -> trailer.
- Each module lives in `modules.d/` and exposes four functions: stage assets, list destination directories, provide head/body injection, and provide verification paths.
- All selected modules are aggregated into one snippet, so repeated runs stay idempotent.
- A module is complete when its assets return 200 with a non-zero size, its marker appears exactly once in the entry HTML, Emby's own entry scripts are still referenced the same number of times, and uninstalling
  from the menu restores the state completely.

## Verification & Acceptance

- Verification is **GET-only** (Emby answers HEAD with 404).
- Required checks: marker uniqueness, asset status and size, unchanged entry-script reference count, `nginx -t` passing, and zero markers after
  uninstalling.
- `scripts/bench.sh` records `/web/index.html` TTFB before and after install; injection overhead must stay below 5 ms and theme assets must be clearly faster than tunnel-backed resources.

## Performance Budget

- First paint: at most 3 requests, at most 40 KB gzipped.
- `probe.js` and `core.js` at most 6 KB each; the loading module at most 10 KB.
- Every injected script uses `defer`; no synchronous `document.write`.
- The theme issues no network requests of its own, except the lazy-loaded module scripts.
- A module must never block or slow Emby's own boot: it degrades silently and hides itself on timeout.

## Key Rules

- **Never modify the Emby application or its data.**
- **Back up before editing a live config**; reload only after `nginx -t` passes.
- **No `add_header` inside injected locations**: it overrides server-level response headers.
- **Repeat the full `proxy_set_header` block** in any location that defines one.
- **Strip `Accept-Encoding`** in the injected location.
- **Verify with GET, never HEAD.**
- **One module per iteration.**
- **No `sed -i`** in scripts; use atomic temp-file writes instead.
- **No secrets in the repository**: hostnames, keys, and certificates stay on the server.
- **Branch workflow**: all changes go through feature branches; never push directly to `master` (see `.clinerules/git-workflow.md`).
- **Commit messages**: Conventional Commits, English, at most 100 characters per line.
- **No command-line arguments**: the installer is menu-driven; any argument is
  rejected with the usage text.

## Scope

**In scope:** nginx injection, theme assets, per-module installer, documentation, verification helpers.

**Out of scope:** Emby binaries or plugins, containers other than nginx, tunnel and VPN configuration, TLS certificates, media libraries.

## Change Log

- **2026-12-02**: history rolled back to the scaffold state (`55a18d0`) and the implementation is being rebuilt from scratch; directory structure, CLI, module contract, and caching strategy redesigned as described above.
