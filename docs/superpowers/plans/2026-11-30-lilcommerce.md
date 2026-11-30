# LilCommerce Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Extract the American Parks widget builder into a public, reusable flake `github.com/delegator/lilcommerce` (standalone package + devshell modules) and make `americanparkscompany.com` its first consumer.

**Architecture:** A new repo holds the builder source (`src/`), its tests, and Nix: an internal http-nu 0.19 build, Nix-fetched handlebars and Pico CSS, a `lilcommerce` launcher package, and two devshell modules (`lilcommerce`, `data-ignore`). Projects import the module, set per-project values, and run `lilcommerce` (or `lilcommerce:start`); state and a cached port live in each checkout's `.data/lilcommerce/`.

**Tech Stack:** Nix flakes, numtide/devshell, Nushell 0.117 (nixpkgs), http-nu 0.19.0 (built internally), Datastar 1.0.5 (from http-nu), Pico CSS 2.1.1 (fetched), Node 24 + handlebars 4.7.8 (fetched), jj (colocated with git), sops/age.

**Spec:** `docs/superpowers/specs/2026-11-30-lilcommerce-design.md` (copied into the new repo in Task 1). Predecessor behavior: `docs/superpowers/specs/2026-11-28-widget-builder-design.md`.

## Global Constraints

- Name `lilcommerce` everywhere a name is typed: repo `delegator/lilcommerce`, flake input `lilcommerce`, binary `lilcommerce`, modules `devshellModules.lilcommerce` / `devshellModules.data-ignore`, env prefix `LILCOMMERCE_`, state dir `.data/lilcommerce`. "LilCommerce" only in prose.
- Repo is **public**. Its content and history must never contain `secrets.enc.json`, `fnox.toml`, store hashes, tokens, template uuids, or theme files.
- New repo lives at `/Users/theutz/Projects/delegator/lilcommerce`, initialized with `jj git init --colocate`; commit with jj (`jj commit -m …`), bookmark `main`. The user prefers jj.
- No `package.json`, `package-lock.json` or `node_modules` in the new repo. handlebars 4.7.8 and Pico CSS 2.1.1 are fetched by Nix with pinned hashes; Datastar comes from http-nu `--datastar`. No CDN at runtime.
- nixpkgs lock must provide Nushell 0.117.0 (nixpkgs-unstable has it); no Nushell override. http-nu 0.19.0 is built internally from `cablehead/http-nu` tag `v0.19.0` (recipe: `americanparkscompany.com` `nix/overlay.nix`), not exported as an overlay.
- Env renames: `WIDGETS_DIR`→`LILCOMMERCE_WIDGETS_DIR`, `WIDGETS_PORT`→`LILCOMMERCE_PORT`, `WIDGETS_STORE_LIVE`→`LILCOMMERCE_STORE_LIVE`, `WIDGET_PREVIEW_CSS`→`LILCOMMERCE_PREVIEW_CSS`. Credentials stay `BC_STORE_HASH`, `BC_ACCESS_TOKEN`.
- Settings precedence: flag > env > module/default. Module env uses caller-env-wins (`eval = "\${VAR:-default}"`).
- Server binds `127.0.0.1` only; cross-origin POST guard stays.
- Port: Nushell `port` builtin picks a free port on first run; cached at `<data-dir>/port`; reused after; busy cached port → error (never silent switch); `--reset-port` re-picks; explicit port wins and is not cached.
- `<data-dir>` default `$PRJ_DATA_DIR/lilcommerce`, else `<project>/.data/lilcommerce`.
- Service group `serviceGroups.lilcommerce` has exactly one service: the `lilcommerce` launcher. Stale pid files are out of scope.
- data-ignore writes to the project's `.gitignore` (append `/.data/` with a comment line), never `.git/info/exclude`.
- All predecessor behavior is unchanged (checks, previews, notifications, live guard, single-developer warning, help, leader election, payload-hash dedupe).
- Harness note for agents: Bash commands containing the word `eval` (e.g. `nix eval`, `http-nu eval`) are blocked in this session's worktree; run them from a script file in `$TMPDIR` or via flake checks/devshell commands. Nix and paths outside the worktree need the Bash sandbox disabled (pre-approved).

## Review Focus

1. **Corrupt or empty `<data-dir>/port`** (truncated write, hand edit) → treated as no cache: pick a free port, rewrite the cache, print the URL. Test: Task 3.
2. **One child process exits** (server crashes, watcher dies at start) → launcher stops the other and exits non-zero with which one died. Test: Task 3.
3. **Project has no `.gitignore`, or it lacks a trailing newline** → data-ignore creates the file / appends on a new line; second entry is a no-op. Test: Task 5.
4. **`LILCOMMERCE_STORE_LIVE` set in the caller's shell while the module says `storeLive = false`** → caller wins; truthy values `true/1/yes` in any case. Test: Task 6.
5. **`lilcommerce` started from a subdirectory of the project** → uses `PRJ_ROOT` (module) or `--project`, not cwd; widgets dir and `.data` resolve to the project root. Test: Task 3.

---

## File Structure (new repo `lilcommerce/`)

```
flake.nix  flake.lock  README.md  LICENSE  .gitignore
docs/superpowers/specs/2026-11-30-lilcommerce-design.md
docs/superpowers/plans/2026-11-30-lilcommerce.md
nix/http-nu.nix               # http-nu 0.19.0 derivation (internal)
nix/assets.nix                # fetched handlebars + pico (pinned)
nix/package.nix               # lilcommerce package (src + wrapper)
nix/checks.nix                # offline test suite as flake checks
nix/devshell/lilcommerce.nix  # devshell module
nix/devshell/data-ignore.nix  # devshell module
src/lilcommerce.nu            # launcher entry (main + subcommands)
src/serve.nu  src/watch.nu
src/lib/{bc,widget,pipeline,stream,views,live,launch}.nu  src/lib/{check,cli}.mjs
src/help/*.md  src/starter/card/*  src/static/builder.css
src/data-ignore.sh            # startup check script used by the data-ignore module
tests/*.test.nu  tests/check.test.mjs  tests/bc.live.nu  tests/data-ignore.test.nu
examples/consumer/flake.nix   # minimal consumer used by checks/manual tests
```

---

### Task 1: Repo, flake skeleton, internal http-nu

**Files:** Create `flake.nix`, `nix/http-nu.nix`, `README.md` (title + one-paragraph intro), `LICENSE` (MIT), `.gitignore` (`/.data/`, `result*`), copy spec and plan into `docs/superpowers/`.

**Interfaces:**
- Produces: flake inputs `nixpkgs` (nixpkgs-unstable), `systems` (nix-systems/default), `devshell` (numtide/devshell, follows nixpkgs); `eachSystem` helper; `packages.<system>.http-nu` (internal, used by later tasks; may also be exposed for debugging); `devShells.<system>.default` (devshell with nushell, nodejs_24, http-nu, jq).

- [ ] **Step 1:** Create the GitHub repo: `gh repo create delegator/lilcommerce --public --description "Local BigCommerce Page Builder widget builder"`. If it fails for permissions, STOP and report BLOCKED (do not create elsewhere).
- [ ] **Step 2:** `mkdir /Users/theutz/Projects/delegator/lilcommerce && cd` it; `jj git init --colocate`; `jj git remote add origin git@github.com:delegator/lilcommerce.git`.
- [ ] **Step 3:** Write `nix/http-nu.nix` as a function `{ pkgs }: pkgs.http-nu.overrideAttrs (…)` copying the version/src/cargoDeps/buildInputs recipe from `americanparkscompany.com` `nix/overlay.nix` (hashes verbatim). Write `flake.nix` with the inputs/outputs above.
- [ ] **Step 4: Verify** `nix build .#http-nu && ./result/bin/http-nu --version` → `0.19.0`; `nix develop -c nu --version` → `0.117.0`.
- [ ] **Step 5: Commit** `jj commit -m "build: flake skeleton with internal http-nu 0.19"`; `jj bookmark create main -r @-`; `jj git push --bookmark main --allow-new`.

---

### Task 2: Import builder source, rename env, Nix-fetched handlebars + Pico, offline checks

**Files:** Create `src/**` and `tests/**` from `americanparkscompany.com` branch `worktree-widget-builder-design` commit `9c39589b` paths `widget-builder/{serve.nu,watch.nu,lib,help,starter,static,tests}` (NOT `package.json`, `package-lock.json`, `README.md`, `widgets/`). Create `nix/assets.nix`, `nix/checks.nix`. Modify `src/lib/check.mjs`, `src/lib/views.nu`, all files referencing the old env names.

**Interfaces:**
- Produces: `nix/assets.nix` → `{ handlebars, pico }` where `handlebars` is a directory containing handlebars 4.7.8's CJS build (from `https://registry.npmjs.org/handlebars/-/handlebars-4.7.8.tgz`, unpacked) and `pico` is `pico.min.css` from `https://cdn.jsdelivr.net/npm/@picocss/pico@2.1.1/css/pico.min.css`. Both `fetchurl` with pinned hashes.
- Produces: env contract read by `src/`: `LILCOMMERCE_HANDLEBARS` (path to handlebars package dir), `LILCOMMERCE_PICO_CSS` (path to pico.min.css), plus the renamed settings env.
- Produces: `checks.<system>.offline` running `node --test tests/*.test.mjs` and each `tests/*.test.nu` via `http-nu eval -I src/lib --store $(mktemp -d)`, with `LILCOMMERCE_HANDLEBARS` set.

- [ ] **Step 1:** Copy files with a single import commit message referencing source `americanparkscompany.com@9c39589b` (no history import — public repo must not carry the theme repo's history). `rg -n 'BC_STORE_HASH=|template_uuid": "[0-9a-f-]{36}|secrets\.enc' src tests` → no hits.
- [ ] **Step 2: Failing test** in `tests/check.test.mjs`: `checker loads handlebars from LILCOMMERCE_HANDLEBARS` — spawn `cli.mjs` with env `LILCOMMERCE_HANDLEBARS=<assets.handlebars>` and no `node_modules` anywhere → valid JSON with `html` containing `<li>`. And `missing LILCOMMERCE_HANDLEBARS → JSON contract with one error issue mentioning LILCOMMERCE_HANDLEBARS, exit 0`.
- [ ] **Step 3:** In `check.mjs`, load handlebars via `createRequire(import.meta.url)(process.env.LILCOMMERCE_HANDLEBARS)`; remove any bare `import "handlebars"`. In `views.nu`, link Pico at a local route `/static/pico.min.css` served from `LILCOMMERCE_PICO_CSS` (replace the jsdelivr `<link>`; adjust the views test that asserts the Pico URL). Apply the env renames everywhere (code, tests, help, starter).
- [ ] **Step 4: Verify** `nix flake check` → `checks.offline` passes (30 node tests + bc/live/pipeline/serve/watch/widget suites).
- [ ] **Step 5: Commit** `jj commit -m "feat: import widget builder; Nix-fetched handlebars and Pico"`; push.

---

### Task 3: Launcher — settings, stable port, supervision

**Files:** Create `src/lilcommerce.nu`, `src/lib/launch.nu`. Test `tests/launch.test.nu`.

**Interfaces:**
- Consumes: `src/serve.nu`, `src/watch.nu` (Task 2), env contract (Task 2).
- Produces (`launch.nu`, pure where possible):
  - `launch settings [--project: string --widgets-dir: string --data-dir: string --port: int --store-live --preview-css: list<string>]: nothing -> record<project: string, widgets_dir: string, data_dir: string, port: int?, port_explicit: bool, store_live: bool, preview_css: list<string>>` — applies flag > env > default (project default: `$env.PRJ_ROOT?` else cwd; widgets default `<project>/widgets`; data default `$env.PRJ_DATA_DIR?/lilcommerce` else `<project>/.data/lilcommerce`; preview from `LILCOMMERCE_PREVIEW_CSS` split on whitespace; store_live via `live truthy`).
  - `launch port [settings: record --reset]: nothing -> record<port: int, source: string>` — `source` ∈ `explicit|cached|new`. Reads `<data_dir>/port`; non-integer/empty → treated as absent; picks with `port` builtin; writes cache (mkdir -p) unless explicit.
  - `launch port-busy [port: int]: nothing -> bool`.
  - Error text when cached port busy (exact): `Port <n> (cached in <data_dir>/port) is in use. Stop the other process or run: lilcommerce --reset-port`.
- Produces (`lilcommerce.nu`): `def main [...flags]` (serve: resolve settings + port once, export `LILCOMMERCE_*`/port env, start `nu src/watch.nu` and `http-nu -I src/lib --datastar --store <store> 127.0.0.1:<port> src/serve.nu` as jobs, print `LilCommerce: http://localhost:<port>`; when either exits, stop the other and exit non-zero naming it; Ctrl-C stops both, exit 0), `def "main test-live" []` (runs `tests/bc.live.nu`), `--help`. xs store at `<data_dir>/store`; if its socket path would exceed 103 bytes, place the store socket per the spec (prefer running without the API socket if http-nu allows; otherwise `$TMPDIR/lc-<first 12 hex of sha256(data_dir)>`). Must start without "invalid socket address".

- [ ] **Step 1: Failing tests** (`tests/launch.test.nu`, temp dirs, `hide-env` as needed):
  - precedence: flag beats env beats default for each setting;
  - `PRJ_ROOT` set, cwd = `<root>/sub` → `project == <root>`, `widgets_dir == <root>/widgets`, `data_dir == <root>/.data/lilcommerce` (Review Focus 5);
  - first `launch port` → `source == new`, cache file holds the port; second → `source == cached`, same port;
  - cache file content `"abc"` and `""` → `source == new`, cache rewritten (Review Focus 1);
  - `--port 4567` → `source == explicit`, cache untouched;
  - `--reset` → new port written;
  - busy cached port (bind it with a spawned `http-nu :<port>` job or `nc -l`) → `launch port-busy` true.
- [ ] **Step 2:** Run tests → FAIL. **Step 3:** Implement. **Step 4:** PASS.
- [ ] **Step 5: Supervision test** (`tests/launch.test.nu` or a shell test): start `lilcommerce` with a watch script that exits 1 immediately (inject via `LILCOMMERCE_WATCH_CMD` test seam) → launcher exits non-zero within 5s and its output names the watcher (Review Focus 2).
- [ ] **Step 6: Commit** `jj commit -m "feat: lilcommerce launcher with stable cached port"`; push.

---

### Task 4: Package and app

**Files:** Create `nix/package.nix`; modify `flake.nix`, `nix/checks.nix`.

**Interfaces:**
- Consumes: `nix/http-nu.nix`, `nix/assets.nix`, `src/`.
- Produces: `packages.<system>.lilcommerce` and `.default` (bin `lilcommerce` = wrapper running `nu <out>/share/lilcommerce/lilcommerce.nu` with PATH containing http-nu 0.19, nushell, nodejs_24, coreutils; env `LILCOMMERCE_HANDLEBARS`, `LILCOMMERCE_PICO_CSS`, and `LILCOMMERCE_SRC=<out>/share/lilcommerce`); `apps.<system>.default`.

- [ ] **Step 1:** Write `package.nix` (`stdenvNoCC.mkDerivation` + `makeWrapper`). Launcher resolves `src/` via `LILCOMMERCE_SRC` (fallback: its own dir).
- [ ] **Step 2: Verify** `nix run . -- --help` lists flags; in a temp dir with `widgets/` and no secrets: `nix run .` → prints a localhost URL, `curl -s localhost:<port>/` returns 200 HTML, Ctrl-C (kill -INT) stops both processes; rerun → same URL.
- [ ] **Step 3:** Add `checks.package` = build of the package. **Step 4: Commit** `jj commit -m "feat: lilcommerce package and app"`; push.

---

### Task 5: `data-ignore` devshell module

**Files:** Create `src/data-ignore.sh`, `nix/devshell/data-ignore.nix`, `tests/data-ignore.test.nu`; modify `flake.nix` (`devshellModules.data-ignore`).

**Interfaces:**
- Produces: `src/data-ignore.sh` (POSIX sh, reads `PRJ_ROOT`, `PRJ_DATA_DIR`; exit 0 always) implementing the spec's 5 steps. Messages (exact): added → `data-ignore: added /.data/ to .gitignore — commit it`; write failure → `data-ignore: could not update .gitignore; add /.data/ yourself`.
- Produces: `devshellModules.data-ignore` with option `dataIgnore.enable` (default true) adding `devshell.startup.data-ignore.text` that runs the script.

- [ ] **Step 1: Failing tests** (temp dirs): git repo with `.data` not ignored → line appended, message printed; run again → no change; repo whose `.gitignore` lacks trailing newline → entry on its own line; no `.gitignore` → file created (Review Focus 3); already ignored via `/.data/` → no-op; `PRJ_DATA_DIR` outside root → no-op; non-git dir with `.gitignore` containing `.data` → no-op; non-git dir without it → appended.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS (added to `checks.offline`).
- [ ] **Step 5: Commit** `jj commit -m "feat: data-ignore devshell module"`; push.

---

### Task 6: `lilcommerce` devshell module + example consumer

**Files:** Create `nix/devshell/lilcommerce.nix`, `examples/consumer/flake.nix`, `examples/consumer/widgets/.gitkeep`; modify `flake.nix` (`devshellModules.lilcommerce`).

**Interfaces:**
- Consumes: package (Task 4), data-ignore (Task 5).
- Produces options `lilcommerce.{enable, widgetsDir, secretsFile, port, previewCss, storeLive}` exactly as in the spec table; env `LILCOMMERCE_WIDGETS_DIR` (`eval = "\${LILCOMMERCE_WIDGETS_DIR:-$PRJ_ROOT/<widgetsDir>}"`), `LILCOMMERCE_PORT` (only if `port != null`), `LILCOMMERCE_STORE_LIVE`, `LILCOMMERCE_PREVIEW_CSS` — all caller-wins; when `secretsFile != null`: `BC_STORE_HASH`/`BC_ACCESS_TOKEN` via `sops -d --extract '["KEY"]' <file>` at entry + startup warning `lilcommerce: secrets not decrypted (no usable age key?)` if empty; packages `lilcommerce` (+ `sops`, `age` when secrets set); `serviceGroups.lilcommerce.services.lilcommerce.command = "lilcommerce"`; imports data-ignore. The module receives the package via the flake (closure over `self.packages.${system}`).

- [ ] **Step 1:** `examples/consumer/flake.nix` imports `lilcommerce.devshellModules.lilcommerce` (input `path:../..`) with `widgetsDir = "widgets"; storeLive = false;`.
- [ ] **Step 2: Failing check script** (`tests/module.sh`, run from a script file): in `examples/consumer`, `nix develop -c sh -c 'command -v lilcommerce && command -v lilcommerce:start && echo "$LILCOMMERCE_WIDGETS_DIR $LILCOMMERCE_STORE_LIVE"'` → paths printed and `…/examples/consumer/widgets false`; `LILCOMMERCE_STORE_LIVE=yes nix develop -c sh -c 'echo $LILCOMMERCE_STORE_LIVE'` → `yes`, and `lilcommerce` treats it as live (assert via `launch settings` in a `nu -c`) (Review Focus 4).
- [ ] **Step 3:** Implement module. **Step 4:** Script passes; `lilcommerce:start` in the example starts, prints the URL, `lilcommerce:stop` stops it.
- [ ] **Step 5: Commit** `jj commit -m "feat: lilcommerce devshell module"`; push.

---

### Task 7: Docs

**Files:** Modify `README.md`, `src/help/getting-started.md`.

- [ ] **Step 1:** README: what it is; consumer setup (flake input `lilcommerce.url = "github:delegator/lilcommerce"`, import module, options table, `.data` note); commands (`lilcommerce`, `lilcommerce:start/stop`, `--reset-port`, `test-live`); standalone use (`nix run github:delegator/lilcommerce -- --project .` with `BC_*` env); single-developer warning verbatim from the predecessor; upgrading (`nix flake update lilcommerce`); http-nu pin note; Future work (import).
- [ ] **Step 2:** Help `getting-started.md`: replace `widgets`/`WIDGETS_*`/`$TMPDIR` store text with `lilcommerce`, `LILCOMMERCE_*`, `.data/lilcommerce`, stable cached port and `--reset-port`.
- [ ] **Step 3: Verify** `rg -n 'WIDGETS_|widgets-serve|widgets-test|wb-store|TMPDIR' README.md src/help` → no stale hits; `nix flake check` passes (help anchor test).
- [ ] **Step 4: Commit** `jj commit -m "docs: README and help for lilcommerce"`; push.

---

### Task 8: First consumer — americanparkscompany.com

**Files (in `americanparkscompany.com`, branch `worktree-widget-builder-design`, worktree `/Users/theutz/Projects/delegator/americanparkscompany.com/.claude/worktrees/widget-builder-design`):** Delete `widget-builder/`, `nix/overlay.nix`. Modify `flake.nix`, `flake.lock`, `.gitignore` (via data-ignore), `docs/superpowers/specs/2026-11-28-widget-builder-design.md` (pointer). Keep `widgets/card-grid/`, `secrets.enc.json`.

**Interfaces:** Consumes `github:delegator/lilcommerce` `devshellModules.lilcommerce`.

- [ ] **Step 1:** `flake.nix`: add input `lilcommerce = { url = "github:delegator/lilcommerce"; inputs.nixpkgs.follows = "nixpkgs"; inputs.devshell.follows = "devshell"; };` remove the overlay; drop the `WIDGETS_*` env and `widgets*` commands; import `lilcommerce.devshellModules.lilcommerce` with `lilcommerce = { widgetsDir = "widgets"; secretsFile = ./secrets.enc.json; };` keep other packages and the other sops-exported secrets (`STENCIL_API_KEY`, `BC_CLIENT_ID`, `BC_CLIENT_SECRET`) without duplicating `BC_STORE_HASH`/`BC_ACCESS_TOKEN`. `nix flake update lilcommerce nixpkgs`.
- [ ] **Step 2: Verify** `nix develop -c sh -c 'command -v lilcommerce; echo $LILCOMMERCE_WIDGETS_DIR; [ -n "$BC_ACCESS_TOKEN" ] && echo secrets-ok'`; first entry adds `/.data/` to `.gitignore` (message printed); `lilcommerce test-live` passes (creates/deletes `zz-test-*`).
- [ ] **Step 3: Verify side by side:** start `lilcommerce` here and in the jj workspace `.claude/worktrees/widget-builder` (after `jj new` onto this commit there) → two different URLs, both serve `/`; restart one → same URL as before. Stop both.
- [ ] **Step 4: Commit** (git in this worktree; conventional message ending with the session's Co-Authored-By/Claude-Session lines) `build: use lilcommerce flake for the widget builder`; push the branch.

---

### Task 9: Release check

- [ ] **Step 1:** In a fresh clone of `github:delegator/lilcommerce` (temp dir): `nix flake check` passes; `nix run github:delegator/lilcommerce -- --help` works without any token.
- [ ] **Step 2:** Public-safety scan of the new repo's full history: `jj log -r 'all()' -T 'commit_id ++ "\n"' --no-graph` then for each, `jj file list` shows no `secrets.enc.json`/`fnox.toml`; `rg -n '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' src tests` hits only test fixtures/stubs (no real store uuids); no store hash value appears (`rg -n "$BC_STORE_HASH"` from the consumer shell → no hits).
- [ ] **Step 3:** Tag `v0.1.0` (`jj tag`/git tag) and push.
