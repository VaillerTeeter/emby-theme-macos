---
description: "emby-theme-macos project overview — a theme kit for Emby Server injected at the nginx layer. Always apply."
globs: ""
alwaysApply: true
---

# Project Identity

## Project Name & Purpose

emby-theme-macos is a theme kit for Emby Server. It adds a pre-loading screen, a
home carousel, a detail-page hero, third-party player launchers, and frosted-glass
styling.

Everything is applied at the reverse-proxy layer by one installer script. The Emby
application itself is never modified.

## Nature

This is an **injection-layer** project:

- Emby is not forked, patched, or extended with a plugin.
- nginx rewrites the web entry page in flight and serves the theme assets from a
  dedicated prefix.
- The installer receives the path of an existing nginx site configuration and
  derives the proxy target, hostname, and service runner from it at run time.
- The change set is small and reversible: one `include` line, one generated snippet,
  and one asset directory.

## Directory Structure

Current repository layout:

```text
.
├── .clineignore
├── .clinerules/
│   ├── git-workflow.md
│   └── project-identity.md
├── .editorconfig
├── .github/                 # issue templates, PR template, CI, dependabot
├── .gitignore
├── .lintrc/                 # lint configs
├── .vscode/                 # editor settings
├── CODE_OF_CONDUCT.md
├── CONTRIBUTING.md
├── LICENSE
├── README.md
└── SECURITY.md
```

Project code will be added as:

```text
install-theme-nginx.sh       # entry point: ./install-theme-nginx.sh <site.conf>
lib/                         # detect / deploy / verify / util helpers
modules.d/                   # one file per UI module
templates/                   # nginx snippet template
components/                  # theme assets
docs/                        # install and roadmap docs
scripts/                     # helper scripts
```

## Technology Stack

- **Bash** — the toolchain is shell scripts, compatible with the macOS default and
  with Linux.
- **nginx** — `sub_filter` for HTML injection, plus a static location for assets.
- **HTML / CSS / vanilla JS** — theme assets only; no build step.
- **Lint** — configuration lives in `.lintrc/`.

## Deployment Model

1. The installer receives one argument: the path of an existing nginx site
   configuration.
2. It derives the proxy target and public hostname from that file — no hosts, ports,
   or domains are hardcoded in the repository.
3. It stages assets, renders one nginx snippet, and adds a single `include` line to
   the site configuration after taking a timestamped backup.
4. `nginx -t` must pass before any reload; on failure the backup is restored and the
   new snippet is removed.
5. Verification is GET-only and checks marker uniqueness, asset status, and that the
   original entry script is still referenced exactly once.

## Module Workflow

- One UI module per iteration, in this order: loading -> home -> detail -> login ->
  trailer.
- Each module lives in `modules.d/` and exposes four functions: stage assets, list
  destination directories, provide head/body injection, and provide verification
  paths.
- All selected modules are aggregated into a single snippet, so repeated runs stay
  idempotent.
- A module is complete when assets return 200, the HTML marker appears exactly once,
  the original entry script is intact, and `--uninstall` restores the configuration
  exactly.

## Key Rules

- **Never modify the Emby application or its data.**
- **Back up before editing a live config**, run `nginx -t`, then reload.
- **No `add_header` inside injected locations** — it cancels server-level headers.
- **Repeat the full `proxy_set_header` block** in any location that defines one.
- **Strip `Accept-Encoding`** for the injected location.
- **Verify with GET, never HEAD.**
- **One module per iteration.**
- **No `sed -i`** in scripts.
- **No secrets in the repository** — hostnames, keys, and certificates stay on the
  server.
- **Branch workflow** — all changes go through feature branches; never push directly
  to `master`. See `.clinerules/git-workflow.md`.
- **Commit messages** — Conventional Commits, English, at most 100 characters per
  line.

## Scope

**In scope:** nginx injection, theme assets, per-module installers, docs, and
verification helpers.

**Out of scope:** Emby binaries or plugins, containers other than nginx, tunnel/VPN
configuration, TLS certificates, and media libraries.

