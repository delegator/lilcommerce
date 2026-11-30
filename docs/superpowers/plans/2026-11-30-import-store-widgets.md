# Import and Delete Store Widgets Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** In the builder UI, list the store's custom widget templates that no local widget manages and import them into `widgets/<slug>/`; delete unmanaged store templates and local widgets behind a typed-name confirmation screen.

**Architecture:** `bc.nu` gains a paginated list call and carries `storefront_api_query` on create/update. `widget.nu` gains pure helpers (schema defaults, slugify) and filesystem ops (import, remove). `pipeline.nu` exports one payload-hash function and sends the query. A new `admin.nu` holds the BC client seam (env-overridable record of closures) and the import/delete handlers; `serve.nu` routes to them; `views.nu` renders the pages.

**Tech Stack:** Nushell 0.117, http-nu (router, html DSL, Datastar, `.append`/`.last` store), Pico CSS, BigCommerce Content API v3.

**Spec:** `docs/superpowers/specs/2026-11-30-import-store-widgets-design.md`

## Global Constraints

- BC list: `GET /widget-templates?widget_template_kind=custom&limit=250&page=N`; also filter `kind == "custom"` client-side.
- `bc.nu` commands return `{ok, status, data, error}` and never throw.
- Import never writes to BigCommerce. GETs never delete or write.
- Every POST stays behind the existing `cross-origin` guard in `serve.nu` (403).
- Slug rules and messages = `widget valid-slug` (≤40 chars, `^[a-z0-9]+(-[a-z0-9]+)*$`, "already exists").
- On import: append `settings.<slug> {autopush: false}` and `pushed.<slug> {hash, uuid}` (hash from `payload-hash`, same as pipeline).
- On local delete: append `settings.<slug> {autopush: true}` and `pushed.<slug> {}`.
- `widget.json` holds a non-empty query as `bigcommerce.storefront_api_query`; widgets without one keep today's request bodies and payload hashes byte-for-byte.
- Confirmation: type template **name** (store delete) or **slug** (local delete); button disabled until exact match; server re-checks `confirm` exactly.
- Copy (verbatim from spec):
  - store warning: "This deletes the template from BigCommerce. Any placed widgets that use it on storefront pages may stop rendering. BigCommerce does not say where it is used. This cannot be undone."
  - local note: "Deleting the folder removes local files; if they were committed you can restore them from git."
  - query note: "Uses a Storefront GraphQL query. LilCommerce keeps it and sends it on every push, but the local preview won't have its data."
  - empty states: "Every custom widget template on the store is already in widgets/." / "The store has no custom widget templates."
  - managed refusal: "Delete it from the widget list instead"
- Run tests: `nix develop -c lilcommerce-dev-test` (full offline suite; needs to run outside the sandbox for the Nix lock). Expected tail: every `== tests/*.test.nu` followed by its `ok` line, exit 0.

## Review Focus

1. **Template names with quotes/HTML/unicode** (e.g. `Bob's "Hero" <b>`): pages must escape them, the confirm-match expression must not be built by string-concatenating the name into JS, and slugify must still produce a valid slug. → Task 2 (slugify), Task 5 (confirm signal test).
2. **Pre-filled slug collisions on one page** (two templates named "Banner"): each row gets a distinct pre-fill (`banner`, `banner-2`), not only distinct from existing folders. → Task 2 (`slugify --taken`), Task 4.
3. **Import of a uuid that became managed between page load and click** (second tab): refuse, write nothing. → Task 4.
4. **Delete confirm with trailing whitespace / different case**: must not match (exact). → Task 5, Task 6.
5. **Slug path tricks in delete** (`..`, `a/b`, `.hid`, URL-encoded): `widget remove` refuses; never deletes outside `widgets/<slug>`. → Task 2, Task 6.

---

### Task 1: BC client — list, query carry-through

**Files:**
- Modify: `src/lib/bc.nu`
- Test: `tests/bc.test.nu`

**Interfaces:**
- Produces:
  - `bc collect-pages [fetch: closure, limit: int]: nothing -> record` — calls `do $fetch $page` for page = 1,2,…; each returns a `request`-shaped result whose `data` is the full parsed body `{data: list, meta: {pagination: {total_pages}}}`. Stops when a page has `< limit` items or `current_page >= total_pages`; hard cap 100 pages. Returns `{ok, status, data: list, error}`; first failing page's result is returned as-is (with `data: null`).
  - `bc template list []: nothing -> record` — `collect-pages` over `request GET "/widget-templates?widget_template_kind=custom&limit=250&page=N" "list" --raw-body`, then `where kind == "custom"`.
  - `request ... --raw-body` flag: on 2xx, `data` = whole parsed body (no `.data` unwrap). Default behaviour unchanged.
  - `template create --query: string` / `template update --query: string`: `put-body` adds `storefront_api_query` only when `--query` is non-null.

- [ ] **Step 1: Write failing tests** in `tests/bc.test.nu`:
  - `collect-pages` with a fake fetch returning 250 items on page 1 and 3 on page 2 → `ok`, 253 items, fetch called exactly twice.
  - fake fetch returning `{ok: false, status: 401, ...}` on page 2 → result `ok == false`, `status == 401`.
  - pagination says `total_pages: 1` with exactly 250 items → one call.
  - `bc template list` without `BC_STORE_HASH` → `ok == false`, `status == 0`, error contains "BC_STORE_HASH".
- [ ] **Step 2: Run** `nix develop -c lilcommerce-dev-test` → FAIL in `bc.test.nu` (`collect-pages` not found).
- [ ] **Step 3: Implement** the interfaces above in `src/lib/bc.nu`.
- [ ] **Step 4: Run** suite → all `ok`.
- [ ] **Step 5: Commit** `feat(bc): list custom widget templates; carry storefront query`

### Task 2: Widget helpers — defaults, slugify, import, remove

**Files:**
- Modify: `src/lib/widget.nu`
- Test: `tests/widget.test.nu`

**Interfaces:**
- Produces:
  - `widget schema-defaults [schema: any]: nothing -> record` — tab: `sections[].settings[]` with `id` → `{id: default}` (no `default` → key omitted); hidden: its `settings[]`; array: `{id: [defaultCount × (schema-defaults item.schema)]}` (`defaultCount` missing → 0); non-list input or malformed entries → skipped (non-list → `{}`).
  - `widget slugify [name: string, uuid: string, --taken: list<string>]: nothing -> string` — lowercase; runs of non `[a-z0-9]` → `-`; trim `-`; cut to 40 and re-trim; empty → `widget-<first 8 hex of uuid without dashes>`; if result is an existing folder or in `--taken`, append `-2`, `-3`, … (cut base so total ≤ 40). Result always passes the regex in `valid-slug`.
  - `widget import [slug: string, tpl: record]: nothing -> record` → `{ok: bool, error: any}`. `tpl` = BC template `{uuid, name, template, schema, storefront_api_query?}`. Validates with `valid-slug`; writes to `<widgets>/.import-<slug>-<random>/` then `mv` to `<widgets>/<slug>`: `template.html` (verbatim), `schema.json` (`to json --indent 2` + `\n`), `config.json` (`schema-defaults`, same format), `widget.json` `{name, bigcommerce: {template_uuid: uuid}}` plus `storefront_api_query` inside `bigcommerce` when non-empty. On any error, removes the temp dir; returns `{ok: false, error}`.
  - `widget remove [slug: string]: nothing -> record` → `{ok, error}`. Refuses unless `slug` matches the `valid-slug` regex (not the "exists" rule) and `<widgets>/<slug>` is an existing directory; then `rm --recursive`.
  - `widget list` rows gain `storefront_api_query: any` (string or null).

- [ ] **Step 1: Write failing tests** in `tests/widget.test.nu`:
  - `schema-defaults` of the starter `src/starter/card/schema.json` equals the starter's heading/cards structure (`heading: "Featured"`, `cards` length 3, each with the starter's per-card defaults).
  - hidden entry `{type: hidden, settings: [{id: x, default: 1}]}` → `{x: 1}`; setting without default → key absent; `[{type: bogus}]` → `{}`; `"nope"` → `{}`; nested array inside array item schema → nested list.
  - `slugify "Hero Banner!" "abc"` → `hero-banner`; `slugify "Bob's \"Hero\" <b>" "x"` → `bob-s-hero-b`; `slugify "!!!" "4f2c9a1b-0000-..."` → `widget-4f2c9a1b`; 60-char name → length ≤ 40, valid; `slugify "Card" "u"` when folder `card` exists → `card-2`; `--taken [card-2]` too → `card-3`.
  - `import "hero" {uuid: "u-1", name: "Hero", template: "<p>{{x}}</p>", schema: [...tab with x default "hi"...]}` → ok; files exist; `config.json` parses to `{x: "hi"}`; `widget list` row has `template_uuid == "u-1"`, `name == "Hero"`, `storefront_api_query == null`.
  - import with `storefront_api_query: "query { site { id } }"` → `widget.json` has it under `bigcommerce`; empty string → key absent.
  - import onto existing slug → `ok == false`, error = `valid-slug` message; no `.import-*` dirs left in widgets dir.
  - `remove "hero"` → ok, folder gone, other folders intact; `remove ".."`, `remove "a/b"`, `remove ".hid"`, `remove ""`, `remove "missing"` → `ok == false`, nothing deleted.
- [ ] **Step 2: Run** suite → FAIL in `widget.test.nu`.
- [ ] **Step 3: Implement** in `src/lib/widget.nu`. `list` already ignores names starting with `.`, so the temp dir is invisible to it.
- [ ] **Step 4: Run** suite → all `ok`.
- [ ] **Step 5: Commit** `feat(widget): schema defaults, slugify, import and remove`

### Task 3: Pipeline — shared payload hash, send query

**Files:**
- Modify: `src/lib/pipeline.nu`, `src/lib/stream.nu` (`widget-info`), `src/lib/views.nu` (`widget-header`)
- Test: `tests/pipeline.test.nu`, `tests/serve.test.nu`

**Interfaces:**
- Consumes: `bc template create/update --query` (Task 1).
- Produces:
  - `export def payload-hash [name: string, template: string, schema: any, query: any]: nothing -> string` in `pipeline.nu` — `{name, template, schema}` (plus `storefront_api_query: $query` only when `$query` is a non-empty string) `| to json --raw | hash sha256`. Existing widgets' hashes unchanged.
  - Client record closures gain a trailing `query` param: `create: {|name, template, schema, query|}`, `update: {|uuid, name, template, schema, new_version, query|}`. `default-client` passes `--query $query` to bc.
  - `pipeline run` reads `bigcommerce.storefront_api_query` (string only, else null) and passes it on create, update, publish, and the 404 re-create.
  - `stream widget-info` adds `storefront_api_query`; `widget-header` shows the query note (copy in Global Constraints) when it is a non-empty string.

- [ ] **Step 1: Update stubs and write failing tests** in `tests/pipeline.test.nu`: extend `stub` closures with the `query` param and log it. New cases: widget with query in `widget.json` → create/update/publish/404-recreate log the query; widget without → logged query is null; `payload-hash` with query null equals the pre-change formula (`{name, template, schema} | to json --raw | hash sha256`); hash differs when query changes. In `tests/serve.test.nu`: widget page for a widget with a query contains the query note.
- [ ] **Step 2: Run** suite → FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** suite → all `ok`.
- [ ] **Step 5: Commit** `feat(pipeline): keep storefront_api_query on every push`

### Task 4: Import page and import action

**Files:**
- Create: `src/lib/admin.nu`
- Modify: `src/serve.nu`, `src/lib/views.nu`, `src/static/builder.css` (only if needed)
- Test: `tests/serve.test.nu`

**Interfaces:**
- Consumes: `bc template list/get/delete`, `widget list/slugify/import`, `payload-hash`.
- Produces (`src/lib/admin.nu`):
  - `export def client []: nothing -> record` — `$env.LILCOMMERCE_BC_CLIENT` if set (test seam: record of closures), else `{list: {|| bc template list}, get: {|uuid| bc template get $uuid}, delete: {|uuid| bc template delete $uuid}}`.
  - `export def unmanaged []: nothing -> record` → `{ok, error, rows: list, total: int, managed: list<string>}`. `rows` = custom templates whose uuid is not in `widget list | get template_uuid`, sorted by name, each `{uuid, name, date_modified, channel_id, has_query: bool, slug}` with `slug` from `widget slugify --taken <slugs of earlier rows>`. `managed` = slugs of local widgets whose uuid appears in the store list.
  - `export def import-one [uuid: string, slug: string]: nothing -> record` → `{ok, error, slug}`: refuse if uuid now managed locally ("Already imported as <slug>."); `get` (error → `bc` error text); `widget import`; on success append `settings.<slug> {autopush: false}` and `pushed.<slug> {hash: (payload-hash name template schema query), uuid}` (`--ttl "last:10"`).
  - `signal-key [uuid: string]: string` = `"slug_" + (uuid without "-")`; row error id `import-error-<uuid without "-">`.
- Routes (`src/serve.nu`):
  - `GET /import` → `import-page (admin unmanaged) (deleted query param)`.
  - `POST /import/:uuid` → reads signal `signal-key uuid`; on `valid-slug` error or `import-one` failure → SSE patch of that row's error element; success → `to datastar-redirect "/w/<slug>"`.
- Views: `import-page [result: record, deleted?: any]`. Index gets a link `href="/import"` text "Import from store". Channel column only when `rows | get channel_id | uniq | length > 1`. Footer: "<total> custom templates on the store; <n> already managed (<slugs>)." Error state: `article` with the error text, no table. Each row: slug input `data-bind:<signal-key>` pre-filled via `data-signals` (built with `to json`), Import button `@post('/import/<uuid>')`, Delete link `/import/<uuid>/delete`, query note when `has_query`.

- [ ] **Step 1: Write failing tests** in `tests/serve.test.nu`, with `$env.LILCOMMERCE_BC_CLIENT` set to a stub over a fixed list: `card` (managed: give the existing test widget uuid `u-card` via `widget set-uuid`), `Hero` (`u-hero`, with query), two named `Banner`, a `kind: pp-homepage-fullbanner` item.
  - `GET /import`: contains Hero and both Banners, not `u-card`, not the pp kind; pre-fills `banner` and `banner-2`; contains query note once; footer mentions `card`; no Channel column (all channel 1); add one channel-2 row → Channel column present.
  - stub `list` returning `{ok: false, status: 401, ...}` → page shows `bc explain 401` text, no `<table`.
  - empty list → "The store has no custom widget templates."; only managed → "Every custom widget template on the store is already in widgets/."
  - `POST /import/u-hero` with signals `{slug_uhero: "hero"}` → body contains redirect to `/w/hero`; `widgets/hero/widget.json` uuid `u-hero` and query kept; `.last settings.hero` autopush false; `.last pushed.hero` hash equals `payload-hash` of the imported files; then `pipeline run hero --mode auto --autopush=true --last-hash <that> --last-uuid u-hero --client <stub>` emits no push event.
  - same POST again (now managed) → error patch for `import-error-uhero`, no new folder.
  - bad slug `"Bad Slug"` → error patch with the `valid-slug` message; no folder.
  - cross-origin POST `/import/u-hero` → 403.
  - stub records every call; no test path calls `delete`.
- [ ] **Step 2: Run** suite → FAIL.
- [ ] **Step 3: Implement** `admin.nu`, views, routes.
- [ ] **Step 4: Run** suite → all `ok`.
- [ ] **Step 5: Commit** `feat(import): list unmanaged store widgets and import them`

### Task 5: Delete unmanaged store template

**Files:**
- Modify: `src/lib/admin.nu`, `src/serve.nu`, `src/lib/views.nu`
- Test: `tests/serve.test.nu`

**Interfaces:**
- Produces:
  - `admin delete-store [uuid: string, confirm: string]: nothing -> record` → `{ok, error, name, note}`: `get` (404 → "already gone" error with no delete); refuse if uuid managed locally (managed-refusal copy); require `confirm == name` exactly (else "Type the template name exactly to confirm."); `delete`; 404 on delete → ok with `note: "It was already gone."`.
  - `confirm-page [kind: string, target: record, error?: any]` view shared with Task 6: shows details, warning copy, `store-live` extra warning ("Store is live" + one sentence), text input `data-bind:confirm`, `data-signals` = `{confirm: "", expected: <name>} | to json`, button `data-attr:disabled="$confirm !== $expected"`, Cancel link.
- Routes: `GET /import/:uuid/delete` (stub `get` 404 → 404 page); `POST /import/:uuid/delete` signals `{confirm}` → success redirect `/import?deleted=<name, url-encoded>`; failure → SSE patch of `#confirm-error`. `/import` shows "Deleted <name>." when `deleted` query param present (escaped).

- [ ] **Step 1: Write failing tests:** GET confirm page for `u-hero` contains name, uuid, warning copy, `data-attr:disabled`, and the name only inside escaped attribute/text (use a stub template named `Bob's "Hero" <b>`; assert raw `<b>` absent from the page and `$expected` used in the expression); GET does not call `delete`. POST with `confirm: "Hero "` / `"hero"` / missing → error, `delete` not called. POST exact → `delete` called once, redirect `/import?deleted=Hero`. POST for managed `u-card` → refusal, no delete. Delete stub returning 404 → success with note. Store-live on → confirm page contains "Store is live". Cross-origin → 403.
- [ ] **Step 2: Run** suite → FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** suite → all `ok`.
- [ ] **Step 5: Commit** `feat(import): delete unmanaged store templates behind confirmation`

### Task 6: Delete local widget

**Files:**
- Modify: `src/lib/admin.nu`, `src/serve.nu`, `src/lib/views.nu`
- Test: `tests/serve.test.nu`

**Interfaces:**
- Consumes: `confirm-page` (Task 5), `widget remove` (Task 2).
- Produces:
  - `admin delete-local [slug: string, confirm: string, also_store: bool]: nothing -> record` → `{ok, error, name}`: folder must exist (`widget load`); `confirm == slug` exactly; if `also_store` and uuid is a string: `delete` first — failure other than 404 → `{ok: false, error}` and folder kept; then `widget remove`; then append `settings.<slug> {autopush: true}` and `pushed.<slug> {}`.
- Routes: `GET /w/:slug/delete` (unknown slug → 404 missing page); `POST /w/:slug/delete` signals `{confirm, also_store}` → redirect `/?deleted=<name>`; failure → `#confirm-error` patch.
- Views: index row gains a Delete link `/w/<slug>/delete`; index shows "Deleted <name>." from `deleted` query param; confirm page for local: name, slug, folder path, uuid or "not pushed", git note copy, checkbox `data-bind:also_store` (absent when no uuid) revealing the store warning via `data-show="$also_store"`.

- [ ] **Step 1: Write failing tests:** index has `href="/w/card/delete"`; GET confirm page for `card` has git note, checkbox present (card has uuid), store warning present; widget without uuid → no checkbox. POST `confirm: "Card"` (name, not slug) → error, folder kept. POST exact, `also_store: false` → folder gone, `delete` not called, `.last settings.card` autopush true, redirect `/?deleted=Card`. Re-create, POST with `also_store: true` and stub delete failing 500 → folder kept, error shown. Stub delete 404 → folder removed. POST `/w/..%2F/delete` and `/w/.hid/delete` → 404/not removed. Cross-origin → 403. Existing stream test for a vanished folder still passes.
- [ ] **Step 2: Run** suite → FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** suite → all `ok`.
- [ ] **Step 5: Commit** `feat(widgets): delete local widgets behind confirmation`

### Task 7: Docs, help, live test

**Files:**
- Modify: `README.md` (replace "Future work" paragraph), `src/help/getting-started.md` (sections "Importing a widget from the store" and "Deleting widgets", incl. editing `bigcommerce.storefront_api_query` by hand), `docs/superpowers/specs/2026-11-30-lilcommerce-design.md` (Future work item → pointer to new spec), `src/serve.nu` route comment block, `tests/bc.live.nu`.

- [ ] **Step 1:** In `tests/bc.live.nu`: create the `zz-test-*` template with a `storefront_api_query`; assert `bc template list` contains its uuid; after an update without `--query` and an update with `--new-version` plus `--query`, `template get` still returns the query. (Not run offline; note in commit if it was not run.)
- [ ] **Step 2:** Write docs; update the routes comment in `serve.nu`.
- [ ] **Step 3: Run** suite → all `ok`; `nix flake check` (outside the sandbox) → passes.
- [ ] **Step 4: Commit** `docs: import and delete widgets`
