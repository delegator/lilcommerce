# LilCommerce

LilCommerce is a local widget builder for BigCommerce Page Builder. It runs a small loopback-only server (127.0.0.1) where you edit widget templates, preview them locally and on the store, run checks, and push them to BigCommerce. It is packaged as a Nix flake with a devshell module, so any BigCommerce theme project can adopt it. The built-in help (linked from the builder's index page) documents the widget files, schema and Handlebars.

> **One developer at a time.** Each widget maps to one template on the store and every push overwrites it. If two people work on the same widget at once, their pushes overwrite each other; if two people create the same new widget before either commits, BigCommerce gets duplicate templates.

## Tour

**Create a widget.** The index lists every widget with its check and push status. **New widget** scaffolds `widgets/<slug>/` from the starter and opens it.

![Creating a widget from the index page](docs/media/create.gif)

**Edit in your own editor.** The builder watches `widgets/`. Each save re-runs the check and the local preview; with auto-push on, a clean check pushes to BigCommerce and the BigCommerce pane shows the store's own render.

![Saving config.json and template.html updates the local and BigCommerce previews](docs/media/edit.gif)

**Catch mistakes before the store does.** BigCommerce accepts broken Handlebars and then fails the preview with a bare 502. The check names the file, line and fix, and nothing is pushed until it passes.

![A missing {{/each}} shows a check error; fixing it clears the error](docs/media/check.gif)

**Push or publish.** **Push** overwrites the current template version in place. **Publish version** creates a new one, so widgets already placed on pages keep theirs.

![Push and Publish version buttons with their confirmations](docs/media/push.gif)

**Built-in help.** The schema reference and Handlebars cheat sheet sit under every widget, and **Getting started** covers the whole loop.

![Opening the schema reference and the Getting started page](docs/media/help.gif)

## Use it in a store project

Add the flake input and import the module in your devshell. A complete `flake.nix` (the same shape as `examples/consumer/flake.nix`):

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    systems.url = "github:nix-systems/default";
    devshell.url = "github:numtide/devshell";
    lilcommerce.url = "github:delegator/lilcommerce";
  };

  outputs =
    {
      nixpkgs,
      systems,
      devshell,
      lilcommerce,
      ...
    }:
    {
      devShells = nixpkgs.lib.genAttrs (import systems) (system: {
        default = devshell.legacyPackages.${system}.mkShell {
          name = "my-store";
          imports = [ lilcommerce.devshellModules.lilcommerce ];
          lilcommerce = {
            widgetsDir = "widgets";
            # secretsFile = ./secrets.enc.json;  # sops file with BC_STORE_HASH, BC_ACCESS_TOKEN
          };
        };
      });
    };
}
```

The repository is public, so no token is needed to fetch it.

Leave the `lilcommerce` input without `follows`. LilCommerce builds against its own locked nixpkgs: it needs Nushell 0.117 or newer and compiles http-nu from source. *Advanced:* `inputs.nixpkgs.follows = "nixpkgs"` works only if your nixpkgs provides Nushell >= 0.117 and builds http-nu, and then every nixpkgs bump in your project recompiles http-nu (about 10 minutes).

### Options

| Option | Type | Default | Meaning |
|---|---|---|---|
| `enable` | bool | `true` | Add the launcher, its env and the service group. |
| `widgetsDir` | string | `"widgets"` | Widget folders, relative to the project root (`LILCOMMERCE_WIDGETS_DIR`). |
| `secretsFile` | path or null | `null` | sops file holding `BC_STORE_HASH` and `BC_ACCESS_TOKEN`, decrypted at shell entry. |
| `port` | port or null | `null` | Fixed port (`LILCOMMERCE_PORT`); null uses the cached per-project port. |
| `previewCss` | list of strings | `[]` | Preview stylesheet URLs (`LILCOMMERCE_PREVIEW_CSS`, space-separated). |
| `storeLive` | bool | `false` | The store is live: no auto-push or forced Push (`LILCOMMERCE_STORE_LIVE`). |
| `dataIgnore.enable` | bool | `true` | On shell entry, add the devshell data dir (`.data/`) to the project's `.gitignore` if it is not ignored (see State). |

### Credentials

The builder needs `BC_STORE_HASH` and `BC_ACCESS_TOKEN`. With `secretsFile` set, the shell decrypts them with sops on entry (you need a usable age key). The file is read from the copy Nix makes at evaluation, so after re-encrypting or rotating secrets, reload the shell (`direnv reload`, or re-enter `nix develop`). Without `secretsFile`, export them yourself.

For the `LILCOMMERCE_*` variables, an already exported value wins over the module's setting. `BC_*` values come from the sops file when `secretsFile` is set.

### State

State lives in `.data/lilcommerce/` per checkout: the cached port (`port`), the store, and `lilcommerce.pid` while the builder runs. The launcher puts a `.gitignore` containing `*` in that folder, so it stays out of git even without the devshell. On shell entry the module also adds `.data/` to the project's `.gitignore` if it is not already ignored; commit that change once (turn this off with `dataIgnore.enable = false`). If git itself fails there (`git check-ignore` errors), the module warns and leaves `.gitignore` alone. Each checkout or jj workspace has its own state and URL.

One builder runs per checkout. If `lilcommerce.pid` names a running process, `lilcommerce` refuses to start (with or without `--reset-port` or `--port`) and prints the running one's URL; stop it with Ctrl-C or `lilcommerce:stop`. A lock left by a process that is no longer running is replaced.

The port is chosen on the first run and reused; the builder prints its URL as `LilCommerce: http://127.0.0.1:<port>`. If the cached port is busy and no other LilCommerce is running for this checkout, `lilcommerce` stops with an error that suggests `--reset-port`. A port set explicitly (`--port`, `LILCOMMERCE_PORT`, or the `port` option) is used as given and not cached.

## Commands

| Command | What it does |
|---|---|
| `lilcommerce` | Run the builder in the foreground (server and file watcher). Ctrl-C stops both. |
| `lilcommerce test-live` | Run the live BigCommerce test; it creates and deletes a `zz-test-*` template on the store. |
| `lilcommerce:start` | Run `lilcommerce` as the devshell service group `lilcommerce`. It runs in the foreground: stop it with Ctrl-C, or with `lilcommerce:stop` from another shell. |
| `lilcommerce:stop` | Stop the builder started with `lilcommerce:start`. |

Flags (flag, then environment variable, then default):

| Flag | Environment | Default |
|---|---|---|
| `--project <dir>` | `PRJ_ROOT` | current directory |
| `--widgets-dir <dir>` | `LILCOMMERCE_WIDGETS_DIR` | `<project>/widgets` |
| `--data-dir <dir>` | `PRJ_DATA_DIR` (plus `/lilcommerce`) | `<project>/.data/lilcommerce` |
| `--port <n>` | `LILCOMMERCE_PORT` | cached in `<data-dir>/port` |
| `--reset-port` | | pick a new free port and overwrite the cache |
| `--preview-css <url>` (repeatable) | `LILCOMMERCE_PREVIEW_CSS` (space-separated) | none |
| `--store-live` | `LILCOMMERCE_STORE_LIVE` (`true`, `1` or `yes`) | off |

An explicit `--project` means "this project": its widgets and data defaults (`<project>/widgets`, `<project>/.data/lilcommerce`) then ignore `LILCOMMERCE_WIDGETS_DIR` and `PRJ_DATA_DIR`. `--widgets-dir` and `--data-dir` still win.

Without a preview stylesheet the preview has no theme CSS: run `stencil start`, view the page source and copy the theme CSS link into `previewCss`.

## Standalone use

Without the devshell module, export the credentials and run the app against a project directory:

```sh
export BC_STORE_HASH=... BC_ACCESS_TOKEN=...
nix run github:delegator/lilcommerce -- --project .
```

## Upgrading

```sh
nix flake update lilcommerce
```

## About the first build

The first build compiles http-nu 0.19 from source (about 10 minutes, no binary cache). It is pinned here because nixpkgs ships 0.17.2; the pin can be dropped once nixpkgs carries 0.19 or newer.

## Importing and deleting widgets

- **Import from store** (link on the index page) lists the store's custom widget templates that no widget in `widgets/` manages. Pick a slug (pre-filled from the name) and click **Import**: it writes `widgets/<slug>/` (template, schema, a `config.json` seeded from the schema defaults, and `widget.json` with the existing template uuid). Later pushes update the store template in place. Imported widgets start with auto-push off, and the import counts as the last push, so nothing is pushed until you change it. Removing `storefront_api_query` from `widget.json` does not clear it on the store: LilCommerce only sends a non-empty query.
- A template's Storefront GraphQL query (`storefront_api_query`) is kept in `widget.json` under `bigcommerce.storefront_api_query` and sent on every push. Edit it there by hand; the local preview does not have its data.
- **Delete** on the Import page deletes an unmanaged template from BigCommerce. **Delete** on the index deletes a local widget folder, optionally together with its store template. Both go through a confirmation page where you type the template name (store) or the slug (local). The store delete runs first. Deleting from a live store (`LILCOMMERCE_STORE_LIVE`) is allowed, with a warning. Placed widgets that use a deleted template may stop rendering, and BigCommerce does not say where a template is used. Deletes cannot be undone.

The single-developer warning above applies to these too. See the design spec in `docs/superpowers/specs/2026-11-30-import-store-widgets-design.md`.
