# LilCommerce — Design

Date: 2026-11-30
Status: approved (2026-11-30)
Repo: `github.com/delegator/lilcommerce` (public; to be created)
Predecessor: the widget builder in `americanparkscompany.com` (branch
`worktree-widget-builder-design`, spec `2026-11-28-widget-builder-design.md`)

## Intent

Delegator builds many BigCommerce stores, and most need the same custom
Page Builder widget workflow. The widget builder built for American Parks
works well but lives inside that one theme repo, pinned to one store, one
port and one secrets file. **LilCommerce** extracts it into its own repo so
every store project can use it, pinned per project, upgraded on purpose, and
run side by side with other projects on the same machine.

After a one-time setup in a project, a developer types one word —
`lilcommerce` — and the builder runs for that project.

## Goals

- One repo (`lilcommerce`) holds the builder: server, checker, watcher,
  help, starter, tests.
- A **standalone package** runnable with `nix run` that takes all
  per-project values as flags or environment variables.
- A **devshell module** (numtide/devshell) a project imports to set those
  values declaratively, giving a one-word `lilcommerce` command.
- A second, independent **`.data` ignore guard** devshell module.
- Several projects (and several jj workspaces of one project) can run at
  once without sharing ports or state.
- Each project's URL is stable on a given machine after first run.
- `americanparkscompany.com` becomes LilCommerce's first consumer.

## Non-goals

- Importing existing custom widget templates from a store into widget
  folders (planned follow-up; see "Future work").
- A shared widget library or syncing widgets between stores (copy/paste a
  folder is the accepted workflow).
- NixOS / home-manager modules (state is per project, not per machine).
- Non-Nix installation paths.
- Changing the builder's behavior beyond what extraction and the new
  per-project settings require. The predecessor spec's behavior (checks,
  previews, notifications, live-store guard, single-developer warning,
  help) carries over unchanged.

## Anti-goals

- Two projects on one machine clobbering each other's port, auto-push
  setting or push history.
- A project's `.data` ending up tracked by git/jj.
- The URL changing between runs without the developer asking for it.
- Requiring consumers to carry LilCommerce's version pins (overlays).

## Constraints

- Nix flake; numtide/devshell for the module; Nushell + http-nu + Datastar +
  Pico + Node/handlebars as in the predecessor.
- **Versions:** nixpkgs-unstable now ships Nushell 0.117.0, so the Nushell
  override is dropped (LilCommerce's nixpkgs lock must be at or after it).
  nixpkgs still has http-nu 0.17.2 (open PR #568483 only goes to 0.18.4);
  the builder needs http-nu 0.19.0 (embeds Nushell 0.117). LilCommerce
  therefore builds its own http-nu 0.19.0 internally (the existing override
  recipe) and **does not export an overlay**; consumers get http-nu only
  through LilCommerce's package. Drop the pin when nixpkgs reaches ≥ 0.19.
- devshell already defines `PRJ_DATA_DIR` (`${PRJ_DATA_DIR:-$PRJ_ROOT/.data}`,
  `modules/env.nix`) and `serviceGroups` (`modules/services.nix`: generates
  `<group>:start` / `<group>:stop`, runs a Procfile with honcho, keeps a pid
  in `$PRJ_DATA_DIR/pids/<group>.pid`, refuses a second start).
- macOS Unix-socket paths are limited to 104 bytes; deep checkouts (e.g.
  `.claude/worktrees/...`) exceed it if the xs store socket lives under
  `.data`.
- Developers use jj (colocated with git); jj honors `.gitignore`.

## Approaches considered

- **Flake exposing a package + devshell modules** ✅ chosen. Per-project,
  pinned via `flake.lock`, upgraded with `nix flake update lilcommerce`.
- NixOS/home-manager module — rejected: per machine, not per project.
- Overlay + hand-written commands copied into each project — rejected: it's
  the duplication this project removes.

## Design

### Repo layout (`lilcommerce`)

```
flake.nix                 # outputs below
nix/http-nu.nix           # http-nu 0.19.0 build (internal, not exported)
nix/package.nix           # the lilcommerce package
nix/devshell/lilcommerce.nix
nix/devshell/data-ignore.nix
src/                      # moved from americanparkscompany.com widget-builder/
  serve.nu watch.nu lib/ help/ starter/   # no package.json / node_modules
tests/                    # moved test suites
README.md
```

### Flake outputs

- `packages.<system>.default` / `packages.<system>.lilcommerce` — the
  standalone package.
- `apps.<system>.default` — `nix run github:delegator/lilcommerce`.
- `devshellModules.lilcommerce` — imports `data-ignore`, defines options,
  the service group and the one-word command.
- `devshellModules.data-ignore` — usable on its own by any devshell.
- `checks.<system>` — the offline test suite.
- A `devShells.default` for working on LilCommerce itself.

### Standalone package: `lilcommerce`

A launcher that resolves settings and the port **once**, then starts the
watcher and the server together with that port (Ctrl-C stops both; if one
dies, the launcher stops the other and exits non-zero) for one project. A
second start in the same checkout fails on the busy port check below. No `package.json`, `package-lock.json` or `node_modules`
anywhere: the only JS dependency, handlebars 4.7.8, is fetched by Nix
(`fetchurl` with a pinned hash, from the npm registry tarball or the
official release file) and loaded by the checker from its store path.
Datastar comes from http-nu (`--datastar`). Pico CSS 2.1.1 is fetched by Nix
the same way and served by the builder from the package (no CDN at
runtime).

Settings (flag > environment variable > default):

| Flag | Env | Default |
|---|---|---|
| `--project <dir>` | `PRJ_ROOT` | current directory |
| `--widgets-dir <dir>` | `LILCOMMERCE_WIDGETS_DIR` | `<project>/widgets` |
| `--data-dir <dir>` | `PRJ_DATA_DIR` (+`/lilcommerce`) | `<project>/.data/lilcommerce` |
| `--port <n>` | `LILCOMMERCE_PORT` | cached, see below |
| `--reset-port` | — | — |
| `--preview-css <url>` (repeatable) | `LILCOMMERCE_PREVIEW_CSS` (space-separated) | none |
| `--store-live` | `LILCOMMERCE_STORE_LIVE` (true/1/yes) | false |
| — | `BC_STORE_HASH`, `BC_ACCESS_TOKEN` | required for BigCommerce calls |

Subcommands: `lilcommerce` (serve, default), `lilcommerce test-live`
(the live BigCommerce test against this project's credentials, creates and
deletes a `zz-test-*` template). Bind address stays `127.0.0.1`.

### Stable port

- First run with no explicit port: pick a free port with Nushell's `port`
  builtin, write it to `<data-dir>/port`, use it.
- Later runs: read `<data-dir>/port` and reuse it. If it is in use, exit
  with a clear message naming the port and the fix (`--reset-port` or stop
  the other process) — never silently switch.
- `--reset-port`: pick a new free port, overwrite the cache.
- An explicit `--port` / `LILCOMMERCE_PORT` / module `port` wins and is not
  cached.
- Because `<data-dir>` is inside each checkout, every checkout and every jj
  workspace gets its own stable port automatically.
- On start, print the URL prominently.

### State

All per-project state lives under `<data-dir>` (default
`$PRJ_DATA_DIR/lilcommerce`): the port cache, the xs store (auto-push
setting, push history, leader frames). It survives reboots (fixes the
predecessor's `$TMPDIR` reset). The xs store's Unix socket must not cause
a startup error in deep paths: if http-nu can run the store without its
API socket, do that; otherwise place only the socket under `$TMPDIR` with a
short name derived from a hash of `<data-dir>`.

### Devshell module: `devshellModules.lilcommerce`

Options (under `lilcommerce.*`):

| Option | Type | Default |
|---|---|---|
| `enable` | bool | `true` when imported |
| `widgetsDir` | str (relative to `PRJ_ROOT`) | `"widgets"` |
| `secretsFile` | null or path (sops file with `BC_STORE_HASH`, `BC_ACCESS_TOKEN`) | `null` |
| `port` | null or int | `null` (use cache) |
| `previewCss` | list of str | `[]` |
| `storeLive` | bool | `false` |

It:
- adds the `lilcommerce` package and `sops`/`age` (when `secretsFile` set);
- exports `LILCOMMERCE_*` env with **caller-env-wins** semantics
  (`eval = "\${VAR:-default}"`), so `LILCOMMERCE_STORE_LIVE=true lilcommerce`
  works;
- decrypts `secretsFile` into `BC_STORE_HASH` / `BC_ACCESS_TOKEN` at shell
  entry (never at eval time), with a one-line startup warning if it fails,
  exactly like the predecessor flake;
- puts the package's `lilcommerce` binary on `PATH`, configured entirely by
  the `LILCOMMERCE_*` / `BC_*` env the module exports (flags like
  `--reset-port` and `lilcommerce test-live` remain available on it);
- declares `serviceGroups.lilcommerce` with **one** service whose command is
  the `lilcommerce` launcher, giving the standard devshell
  `lilcommerce:start` / `lilcommerce:stop` alongside the other service
  groups these repos will have. The launcher resolves the port once and runs
  watcher + server itself, so the group needs no pre-start step. Stale pid
  files left by devshell's service runner are a devshell-wide concern, not
  handled here;
- imports `devshellModules.data-ignore`.

### Devshell module: `devshellModules.data-ignore`

Runs on every shell entry (devshell `startup` hook), fast:

1. If `$PRJ_DATA_DIR` is not inside `$PRJ_ROOT`, do nothing.
2. If `$PRJ_ROOT` is a git checkout (colocated jj repos and jj 0.47+
   workspaces of colocated repos are): if `git check-ignore -q` says the
   data dir is ignored, do nothing.
3. If there is no git (e.g. a non-colocated jj workspace): if
   `$PRJ_ROOT/.gitignore` already has a line matching the data dir
   (`.data`, `.data/`, `/.data`, `/.data/`), do nothing.
4. Otherwise append `/.data/` (the data dir relative to the root) to
   `$PRJ_ROOT/.gitignore` with a comment line, and print one line saying so
   ("added .data/ to .gitignore — commit it").
5. If writing fails, warn; the shell still starts.

Option: `dataIgnore.enable` (default `true`).

### First consumer: `americanparkscompany.com`

- Remove `widget-builder/`, `nix/overlay.nix`, and the widget commands/env
  from `flake.nix`.
- Add input `lilcommerce` (`github:delegator/lilcommerce`), import
  `devshellModules.lilcommerce`, set `widgetsDir = "widgets"`,
  `secretsFile = ./secrets.enc.json`; keep its other devshell contents
  (nodejs, Stencil, other secrets) intact.
- Keep `widgets/card-grid`.
- `.data/` lands in `.gitignore` on first shell entry (commit it).
- Update the predecessor spec/plan with a pointer to LilCommerce.
- Lands on branch `worktree-widget-builder-design` (before it merges), so
  `widget-builder/` never reaches `master`.

### Moving the code

Bring `widget-builder/` over with its history if practical (e.g. a
filtered history import); otherwise a single import commit referencing the
source branch and commit `9c39589b`. Because the repo is public, the import
must contain **only** builder files (`widget-builder/**`, and the relevant
docs) — never `secrets.enc.json`, `fnox.toml`, theme files, store hashes or
template uuids, even in history. The card-grid example stays in the
consumer; the starter (no uuid) moves. Rename `WIDGETS_*` env vars to
`LILCOMMERCE_*` throughout code, tests, help and README.

### Testing

- All existing offline suites move and keep passing (`nix flake check`
  runs them).
- New tests: port cache (first run caches; reuse; busy → clear error;
  `--reset-port`; explicit port not cached); settings precedence (flag >
  env > default); data-ignore script (ignored → no-op; not ignored →
  appended once; not a repo → warning; data dir outside root → no-op).
- Manual: two projects (or two jj workspaces) running at once on different
  stable ports; `americanparkscompany.com` runs `lilcommerce` after
  migration; `lilcommerce test-live` passes.

## Decided by the user

- Name `lilcommerce` everywhere a name is typed (repo, flake input, binary,
  module, env prefix); "LilCommerce" only in prose.
- No `package.json`: Datastar from http-nu, Pico CSS downloaded and bundled,
  handlebars fetched by Nix.
- Keep devshell `serviceGroups` as a thin wrapper around the executable;
  configuration comes from the module's env. Stale pids are out of scope
  (shared with other service groups in these repos).

- Extract to `github.com/delegator/lilcommerce`, named LilCommerce.
- Standalone package taking flags/env, plus a devshell module for
  declarative per-project settings; one-word command after setup.
- Widget reuse across stores is copy/paste; no automation.
- Port picked with Nushell's `port` builtin and cached so the URL is stable
  per machine.
- State under devshell's `.data` dir.
- A devshell module that checks `.data` is ignored on every shell entry and
  adds it to `.gitignore` if not.
- `americanparkscompany.com` becomes the first consumer.
- Drop the overlay where nixpkgs allows (Nushell now; http-nu not yet).
- Public repo (no GitHub token needed for the flake input or `nix run`).

## Calls made by Claude (open to correction)

- Port cache keyed by checkout path (via `.data` location), so each jj
  workspace gets its own port.
- Busy cached port → error, not silent switch; `--reset-port` to change.
- Env var prefix `LILCOMMERCE_*`; `BC_*` kept for credentials.
- http-nu 0.19 pin kept internal to LilCommerce, no exported overlay.
- The service group wraps the single launcher (rather than listing server
  and watcher as two services), so the port is resolved once and both
  processes always agree on it.
- data-ignore falls back to reading `.gitignore` when there is no git.
- The consumer migration lands on the `worktree-widget-builder-design`
  branch, so `widget-builder/` never reaches `master`.
- handlebars and Pico CSS pinned and fetched by Nix; served/loaded from the
  package.

### Repo creation

Create `github.com/delegator/lilcommerce` as a public repo with
`gh repo create delegator/lilcommerce --public` (the user approved the
name and visibility). If the account lacks org permission, stop and ask the
user to create it.

## Left to the builder

- How check.mjs loads the Nix-fetched handlebars (e.g. `createRequire` on
  the CJS build) and how tests find it (`node --test` without npm).
- How the launcher supervises the two processes.
- Whether xs can run without its API socket (then the `$TMPDIR` fallback is
  unnecessary).
- History-preserving import vs single import commit.

## Future work

- **Import existing custom widgets** (`lilcommerce import`): list the
  store's custom widget templates (`GET /v3/content/widget-templates`,
  `kind=custom`), and for a chosen template write `widgets/<slug>/` with
  `template.html`, `schema.json`, a `config.json` seeded from the schema
  defaults, and `widget.json` holding its name and existing
  `template_uuid`, so later pushes update it in place.
