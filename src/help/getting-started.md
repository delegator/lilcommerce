# Getting started

A **widget** is a reusable block of HTML that merchants add to a page in BigCommerce Page Builder and customize with settings (text, images, colors, repeatable entries). You build it here, in your editor, and the builder previews and pushes it to the store. You never need BigCommerce's documentation: the [schema reference](/help/schema-reference) and [Handlebars cheat sheet](/help/handlebars) cover everything, and say where verified behavior differs from BigCommerce's docs.

> **One developer at a time.** Each widget maps to one template on the store and every push overwrites it. If two people work on the same widget at once, their pushes overwrite each other; if two people create the same new widget before either commits, BigCommerce gets duplicate templates.

## The four files

Each widget is a folder `widgets/<slug>/` at the repo root with exactly these files:

| File | What it is |
|---|---|
| `widget.json` | `{"name": "...", "bigcommerce": {"template_uuid": null}}`. The name shown in Page Builder; the uuid is filled in on the first push. Commit it. |
| `template.html` | The Handlebars markup. Settings appear as `{{id}}`. See the [Handlebars cheat sheet](/help/handlebars). |
| `schema.json` | The settings merchants see in Page Builder: tabs, sections and controls. See the [schema reference](/help/schema-reference). |
| `config.json` | Sample values for the settings. Used for the previews; also the starting values you see while building. Keys are setting ids. |

## The loop: edit, check, preview, push

1. **Create** a widget with **New widget** on the index page (or open the committed `card-grid` example).
2. **Edit** the files in your editor. The builder watches the folder.
3. **Check** runs automatically on every save. Errors and warnings say what is wrong, where (file, line or JSON path) and how to fix it, with a link to the relevant help section.
4. **Preview** shows two panes: *Local* (rendered here with Handlebars, instant) and *BigCommerce* (rendered by the store from the pushed template).
5. **Push** sends the widget to the store. With **Auto-push** on, a clean check pushes after about one second without clicking anything.

Things to know about the loop:

- The BigCommerce preview always renders the template **as last saved on the store**, never your unsaved markup. That is why a push comes before the BigCommerce pane updates.
- Auto-push only happens for widgets open in the builder, and only after a clean check. Unchanged content is not re-pushed (no notification); use **Push** to force it.
- If the same widget is open in two tabs, only the newest tab pushes; older tabs show a notice.
- **Push** overwrites the current template version in place. **Publish version** creates a new version; widgets already placed on pages stay pinned to their old version until upgraded.
- BigCommerce accepts broken Handlebars when you save (HTTP 200) and then fails the preview with a bare 502 and no details. The local check exists to catch that before you push.

## Finding the widget in Page Builder

After the first push, open Page Builder, click **Add widget** (the **+** in a region) and look under **Custom**. Your widget appears there under the `name` in `widget.json`. Place it, then edit its settings in the left panel.

Note: widgets already placed keep the version they were placed with. After a **Publish version**, upgrade the placed widget to see the new one.

## Live-store mode

When the store is live, start the builder with `LILCOMMERCE_STORE_LIVE=true`. Auto-push is turned off and the forced **Push** button is disabled; only **Publish version** is allowed, which never changes widgets that are already placed. For example: `LILCOMMERCE_STORE_LIVE=true lilcommerce` (or `lilcommerce --store-live`, or `storeLive = true` in the devshell module).

## Styling the preview

The preview iframe has no theme CSS unless you configure `LILCOMMERCE_PREVIEW_CSS` (space-separated stylesheet URLs). Run `stencil start`, view the page source and copy the theme CSS link. Set it with `previewCss` in the devshell module, `--preview-css <url>`, or the env var (see the README).

## Where your settings state lives

Auto-push on/off and the last-pushed hash are kept in `.data/lilcommerce/` in your checkout (ignored by version control, so each checkout and jj workspace has its own). The builder's port is chosen on first run and cached there in `.data/lilcommerce/port`, so its URL stays stable; if that port is busy, `lilcommerce` stops with an error and `lilcommerce --reset-port` picks a new one. Widget files are the only thing that matters long term.

## Importing a widget from the store

If the store already has custom widget templates, open **Import from store** on the index page. It lists the custom templates that no widget in `widgets/` manages. Check the slug (pre-filled from the name; you can change it) and click **Import**. The builder writes `widgets/<slug>/` with `template.html`, `schema.json`, a `config.json` seeded from the schema defaults, and a `widget.json` holding the existing template uuid, so later pushes update that template in place.

- Imported widgets start with **Auto-push** off, and the import counts as the last push, so nothing is sent to the store until you change the widget and push.
- If a template has a Storefront GraphQL query, it is kept in `widget.json` as `bigcommerce.storefront_api_query` and sent on every push. Edit it there by hand if you need to change it. The local preview does not have the data the query returns. Removing `storefront_api_query` from `widget.json` does not clear it on the store: LilCommerce only sends a non-empty query.
- A template already managed by a local widget is not listed. If the store has several channels, the list shows each template's channel.

## Deleting widgets

- **Local widget:** click **Delete** on the index page. Type the widget's slug to confirm. You can tick **Also delete the template from BigCommerce**; when you do, the store template is deleted first, and the folder is removed only if that worked.
- **Store template:** on **Import from store**, **Delete** removes a template that no local widget manages, from BigCommerce. Type the template's name to confirm.

Deleting is allowed on a live store, with a warning. Placed widgets that use a deleted template may stop rendering, and BigCommerce does not say where a template is used. Deletes cannot be undone, and the one-developer-at-a-time warning applies.
