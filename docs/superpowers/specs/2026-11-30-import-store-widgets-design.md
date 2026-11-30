# Import and delete store widgets — design

Date: 2026-11-30
Status: approved (import); delete section added at approval, awaiting sign-off
Parent spec: `2026-11-30-lilcommerce-design.md` ("Future work: Import existing custom widgets")

## Intent

A store already has custom Page Builder widget templates that were made
before LilCommerce (in the BigCommerce control panel, by hand via the API, or
by an older tool). Today the only way to bring one under LilCommerce is to
rebuild it as a new widget, which creates a *second* template on the store.

This feature lets the developer see, in the builder's web UI, which of the
store's custom widget templates no widget folder manages yet, and import any
of them into `widgets/<slug>/`. After import the widget behaves like any other:
its `widget.json` holds the existing `template_uuid`, so pushes update that
template in place.

## Goals

- A page in the builder listing the store's custom widget templates that no
  local widget manages.
- One-click import (with an editable slug) that writes a complete widget
  folder and opens it.
- The imported widget pushes to the **existing** template (no duplicate).
- Delete from both lists (added at approval): an unmanaged store template
  from the Import page, and a local widget (optionally with its store
  template) from the index. Every delete goes through a separate
  confirmation screen that must be completed before anything is removed.

## Non-goals

- A CLI command (`lilcommerce import`). The parent spec sketched one; the
  developer chose the web UI only.
- Showing imports on the index page (approach B/C below).
- Built-in / app templates (any `kind` other than `custom`).
- Two-way sync, pulling later store-side edits into an already-imported
  widget, or "re-import / overwrite" of an existing folder.
- Editing `storefront_api_query` in the builder, or using its data in the
  local preview. LilCommerce only carries it through (see below).
- Bulk import.

## Anti-goals

- Any delete happening from a single click, from a GET, from another
  site's page, or without the developer typing the name to confirm.
- Deleting a store template that a local widget still manages via the
  Import page's delete (that path is for unmanaged templates only).
- Importing creates or changes anything on the store. Import is read-only
  against BigCommerce; the first change to the store is the developer's
  first push.
- Overwriting an existing widget folder.
- A stray save after import changing a template that is live on storefront
  pages (auto-push starts off for imported widgets).
- Losing a template's `storefront_api_query` on any push path.
- The index page making BigCommerce calls or breaking without credentials.
- A template already managed by a local widget showing up as importable
  (that leads to two folders pushing to one template).

## Constraints

- Existing stack: Nushell libs under `src/lib`, http-nu router in
  `src/serve.nu`, `http-nu/html` DSL views in `src/lib/views.nu`, Datastar for
  form posts (the New widget form is the model), Pico CSS.
- `bc.nu` commands return `{ok, status, data, error}` and never throw;
  `request` currently returns only `.data`, dropping `meta`.
- BigCommerce `GET /v3/content/widget-templates`: query `page`, `limit`,
  `widget_template_kind` (use `custom`). Response `data: [ {uuid, name, kind,
  template, schema, storefront_api_query, current_version_uuid, date_created,
  date_modified, channel_id, ...} ]`, `meta.pagination {total, count,
  per_page, current_page, total_pages}`. No documented max for `limit`.
- POST routes keep the existing cross-origin guard (`cross-origin` in
  `serve.nu`) — import writes files, so it must be same-origin only.
- Offline test suite must not call BigCommerce: the list call is injected
  as a client record, the way `pipeline run` takes `--client`.
- Single-developer rule (README): an imported widget is still one widget ↔
  one template; the page repeats the single-developer warning.

## Approaches

| | Approach | Trade-off |
|---|---|---|
| **A (chosen)** | Separate page `GET /import`, linked from the index; fetches on load. | Index stays fast and offline-safe; errors stay on the import page. One more click. |
| B | Lazy section on the index, filled by a Datastar fetch after render. | Everything on one screen, but an API call on every index visit and BC errors on a page that otherwise never talks to BC. |
| C | Inline on the index, fetched during render. | Rejected: index blocks on the network and breaks without credentials. |

The developer picked **A**: importing is occasional, so it does not earn
a permanent place on the index.

## Design

### Behaviour (what the developer sees)

Index page: a link **"Import from store"** next to the New widget form
(e.g. a secondary button under the widgets table).

`GET /import`:

```
Import from store
One developer at a time. … (single-dev-warning)

Custom widget templates on the store that no widget in widgets/ manages.

| Name            | Last modified     | Slug                 |          |
|-----------------|-------------------|----------------------|----------|
| Hero banner     | 2026-10-02 14:11  | [hero-banner      ]  | [Import] |
|                 |                   |  ⚠ uses a Storefront GraphQL query (not imported) |
| Summer promo    | 2026-08-19 09:40  | [summer-promo     ]  | [Import] |

3 custom templates on the store; 1 already managed (card-grid).
```

- Rows sorted by name. "Last modified" from `date_modified`, local time.
- Slug input pre-filled by `slugify(name)` (lowercase, non-alnum → `-`,
  collapse/trim dashes, cut to 40 chars; if empty, `widget-<first 8 of uuid>`;
  if it collides with an existing folder, append `-2`, `-3`, …).
- Footer line counts all custom templates and lists which are already
  managed (by slug), so a missing template is explainable.
- Empty state: "Every custom widget template on the store is already in
  widgets/." (or "The store has no custom widget templates." when zero).
- Error state (missing credentials, 401/403, network, 5xx): an error box with
  `bc explain`'s message; no table. The rest of the builder is unaffected.
- **Import** posts `{uuid, slug}`. On success → Datastar redirect to
  `/w/<slug>`, where the normal pipeline runs (check, local render,
  BigCommerce preview). On a slug error → inline error under that row's
  input (same `field-error` pattern as New widget). On a BC error (template
  gone, auth) → inline error on that row.

Push safety (decided with the developer): an imported template is probably
already placed on live pages, so on successful import the server also
appends to the store:

- `settings.<slug> {autopush: false}`: auto-push starts **off** for this
  widget; the developer switches it on deliberately (the switch already
  exists on the widget page).
- `pushed.<slug> {hash, uuid}` where `hash` is the payload hash of exactly
  what was imported, computed by the same function the pipeline uses
  (extract it from `pipeline.nu` so both share it). The BigCommerce pane
  then shows the store render without "Stale", and an unchanged widget is
  never re-pushed.

Opening `/w/<slug>` runs the pipeline in `open` mode (no push). The store is
first written only by a manual Push / Publish, or by a save once the
developer turns auto-push on.

Channels: the list does not filter by channel. A "Channel" column
(`channel_id`) appears only when the templates span more than one channel.
The optional live test confirms the call returns every channel.

### Backend pieces

1. **`bc template list`** (`src/lib/bc.nu`): pages through
   `GET /widget-templates?widget_template_kind=custom&limit=250&page=N` until
   a page returns fewer than `limit` items (or `meta.pagination.total_pages`
   is reached, whichever the response gives), concatenating `data`. Returns
   `{ok, status, data: list, error}`; any failed page → that failure.
   Needs `request` to expose the full parsed body (add a `--full`-style
   variant or return `meta` alongside `data`) without changing what existing
   callers get. Also filters client-side to `kind == "custom"` in case the
   filter is ignored.

2. **`widget managed-uuids`** (or reuse `widget list | get template_uuid`):
   set of uuids already in `widget.json` files.

3. **`widget import [slug, tpl: record]`** (`src/lib/widget.nu`):
   - validates the slug with `valid-slug` (same rules and messages as
     New widget, including "already exists");
   - writes `template.html` (`tpl.template` verbatim), `schema.json`
     (`tpl.schema`, 2-space JSON + newline), `config.json` (from
     `schema-defaults`), `widget.json` `{name: tpl.name, bigcommerce:
     {template_uuid: tpl.uuid}}` via the existing `save-meta`;
   - writes into a temp dir inside the widgets dir and renames it into
     place, so a failure never leaves a half-written folder that `list`
     would pick up;
   - returns `{ok, error}` like `scaffold`.

4. **`widget schema-defaults [schema: list]`** → record:
   - `tab` → for each `sections[].settings[]` with an `id`: `id: default`
     (missing `default` → omit the key);
   - `hidden` → same over its `settings[]`;
   - `array` → `id: [ … ]` with `defaultCount` (default 0) entries, each
     `schema-defaults` of the array's `schema`;
   - unknown / malformed entries are skipped (the checker reports them
     after import).

5. **Routes** (`src/serve.nu`):
   - `GET /import` → `import-page` (calls `bc template list`, subtracts
     managed uuids).
   - `POST /import` → Datastar signals `{uuid, slug}`; re-fetches that one
     template with `bc template get <uuid>` (so the page holds no template
     bodies and the import uses current store data), refuses if the uuid
     is now managed locally, then `widget import`; redirect or inline
     error patch. Covered by the cross-origin guard like every POST.
   - The BC client is injectable for tests (an env/record seam like
     `pipeline run --client`).

6. **Views** (`src/lib/views.nu`): `import-page [result, managed]`,
   `import-row`, inline error ids per row (`import-error-<uuid>`), the
   index link. Each row is its own Datastar form with signals scoped per
   row (e.g. `slug_<n>`), mirroring the New widget form.

### `storefront_api_query` (carried through)

Decided with the developer: never trust BigCommerce to keep the query
across push paths (PUT update, PUT with `create_new_version` for Publish,
and the 404 fallback that re-creates the template).

- Import stores a non-empty query in `widget.json` as
  `bigcommerce.storefront_api_query` (string).
- `pipeline run` reads it and passes it to every `create` / `update` call;
  `bc.nu`'s `put-body` adds `storefront_api_query` when non-null. The
  client stub shape in `pipeline.nu` and tests gains a `query` argument
  (null for widgets without one, which keeps today's request bodies
  byte-for-byte).
- The payload hash includes the query when present, so editing it in
  `widget.json` counts as a change.
- The Import row shows a note: "Uses a Storefront GraphQL query. LilCommerce
  keeps it and sends it on every push, but the local preview won't have its
  data." The widget page header shows the same note for such widgets.
- Editing the query is done by hand in `widget.json` (documented in help);
  no UI.

### Delete (added at approval)

The developer asked for delete in both listings, each guarded by a
confirmation screen. Shared rules:

- The list row has a **Delete** link (styled as a secondary/contrast
  button). It is a plain link to a confirmation page; GETs never delete.
- The confirmation page states exactly what will be removed and what can't
  be undone, and has a text field "Type `<name>` to confirm". The
  **Delete permanently** button stays disabled (Datastar
  `data-attr:disabled`) until the field matches exactly. A **Cancel** link
  returns to the list.
- The POST re-checks everything server-side (the confirmation text must
  match exactly, and the target is re-fetched), so the disabled button is
  a convenience, not the guard. POSTs keep the cross-origin 403 guard.
- On success: redirect back to the list with a one-line notice
  (`?deleted=<name>`, shown once by the list page, text-escaped). On
  failure: inline error on the confirmation page; nothing removed.
- Deletes work even when `LILCOMMERCE_STORE_LIVE` is set (cleanup on a live
  store is the realistic case), but the confirmation page then adds a
  "Store is live" warning. *(my call)*

**A. Store template (Import page).**
`GET /import/:uuid/delete` → confirmation page: name, uuid, last modified,
channel, a note if it has a Storefront query, and the warning: "This
deletes the template from BigCommerce. Any placed widgets that use it on
storefront pages may stop rendering. BigCommerce does not say where it is
used. This cannot be undone." Confirm by typing the **template name**.
`POST /import/:uuid/delete` (signals `{confirm}`): re-fetch with
`bc template get`; refuse if a local `widget.json` now manages that uuid
("Delete it from the widget list instead"); require `confirm == name`;
`bc template delete`; 404 counts as already gone → success with a note.
Redirect to `/import?deleted=<name>`.

**B. Local widget (index).**
`GET /w/:slug/delete` → confirmation page: name, slug, folder path,
template uuid (or "not pushed"). A checkbox **"Also delete the template
from BigCommerce"**, off by default, absent when there is no uuid; when
it is ticked, the page shows the same store warning as A. Confirm by typing
the **slug**. Text: "Deleting the folder removes local files; if they
were committed you can restore them from git."
`POST /w/:slug/delete` (signals `{confirm, also_store}`): require
`confirm == slug` and that the folder exists. If `also_store` is set and the
widget has a uuid: `bc template delete` **first**. A failure aborts with
the folder kept (404 = already gone, continue). Then remove the folder
(`widget remove`: a slug-validated `rm -r` of `widgets/<slug>` only). Then
reset per-slug store state (`settings.<slug> {autopush: true}`,
`pushed.<slug> {}`), so a future widget reusing the slug starts clean.
Redirect to `/?deleted=<name>`.
Open tabs for that widget already handle a vanished folder (the existing
`missing` patch).

### Help & docs

- `src/help/getting-started.md`: short "Importing a widget from the store"
  section.
- README: replace the "Future work" paragraph with a sentence about the
  Import page; parent spec's Future work item points here.

### Testing

- `tests/widget.test.nu`: `schema-defaults` (tab, hidden, array with
  `defaultCount`, nested array, missing defaults, malformed entries);
  `import` writes four files with the expected content, round-trips through
  `widget list` with the uuid, refuses an existing slug, leaves no folder
  on failure.
- `tests/bc.test.nu`: `template list` pagination and error propagation
  against a stubbed request (or the existing test seam in that file).
- `tests/serve.test.nu`: `GET /import` with a stub client (lists only
  unmanaged custom templates; error state; empty state); `POST /import`
  success redirect, slug error, already-managed refusal, cross-origin 403.
- `tests/pipeline.test.nu`: query passed to create/update when present,
  absent when not; hash changes when the query changes.
- `tests/serve.test.nu` also: successful import appends
  `settings.<slug> {autopush: false}` and a `pushed.<slug>` whose hash
  equals what the pipeline computes for the imported folder (so an `auto`
  run right after import does not push).
- `tests/bc.live.nu`: list includes the `zz-test-*` template it creates
  (with a `storefront_api_query`), and the query survives an update and a
  `create_new_version` update.

### Testing: delete

- `tests/widget.test.nu`: `widget remove` deletes only the named folder,
  rejects bad slugs (`..`, `/`, empty) and missing folders.
- `tests/serve.test.nu` with a stub client: GET confirmation pages render
  (and 404 for unknown slug/uuid); POSTs: wrong/missing confirm → error,
  nothing removed; correct confirm → removed + redirect; A refuses a managed
  uuid; B with `also_store` calls the client delete before removing the folder
  and keeps the folder when it fails; 404 from BC is treated as gone;
  cross-origin POST → 403; GET never deletes.
- `tests/bc.live.nu` already deletes its `zz-test-*` template.

## Left to the builder

- Exact page/limit loop shape and whether `request` grows a flag or a
  sibling function to keep `meta`.
- The test seam for injecting a fake BC client into `serve.nu`.
- Markup details, CSS, wording of empty/error states beyond what is above.
- Datastar signal naming per row.

## Calls I made (not discussed — check these)

- Import never writes to the store; it only reads.
- `POST /import` re-fetches the template by uuid rather than trusting data
  carried from the list page.
- Slug pre-fill with collision suffix; fallback `widget-<uuid8>`.
- Channel column only when templates span several channels.
- Delete: type the template name (A) or the slug (B) to confirm; deletes
  allowed on a live store with an extra warning; the store delete runs before
  the folder delete; per-slug state reset on local delete.
- No overwrite/re-import of existing folders.
- Imported widget name = BigCommerce template name.
