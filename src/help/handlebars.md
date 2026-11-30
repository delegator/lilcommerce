# Handlebars cheat sheet

Widget templates use Handlebars. Every setting in `schema.json` is available by its `id`; for example a setting with `"id": "heading"` is `{{heading}}`. Settings come from `config.json` locally and from the merchant's values in Page Builder.

<a id="syntax"></a>
## Syntax

- `{{name}}` prints a value, HTML-escaped (`<` becomes `&lt;`). Use this by default.
- `{{{name}}}` (triple braces) prints raw HTML, unescaped. Use it only for markup (such as a `code` setting) from a merchant you trust to enter HTML; raw output of untrusted text is an XSS risk. Prefer `{{name}}`.
- `{{name.sub}}` reaches into an object: `{{image.src}}`, `{{margin.top.value}}`.
- `{{!-- comment --}}` is not output.
- Block helpers open with `{{#name ...}}` and must close with `{{/name}}`. An unclosed block is a syntax error: the local check reports it, whereas BigCommerce accepts it on save and then fails the preview with a 502 and no details.
- Missing values print as nothing.

<a id="each"></a>
## each

Loops over a list, normally an `array` setting (see [array](/help/schema-reference#array)):

```handlebars
{{#each cards}}
  <article class="card {{#if @first}}first{{/if}}">
    <h3>{{title}}</h3>          {{!-- item fields are direct --}}
    <p>{{../heading}} #{{@index}}</p>  {{!-- ../ reaches the outer scope --}}
  </article>
{{else}}
  <p>No cards yet.</p>
{{/each}}
```

Inside the loop:

- Fields of the current item are direct: `{{title}}`, `{{image.src}}`.
- `@index` (0-based), `@first`, `@last` are available. `@key` for objects.
- `../` reaches the scope outside the loop (a top-level setting like `heading`).
- `{{this}}` is the current item (the value itself for a list of strings).
- `{{else}}` renders when the list is empty or missing.

Verified behavior: `array` settings render through `{{#each <id>}}` on the real store.

## if / unless

```handlebars
{{#if image.src}}<img src="{{image.src}}" alt="">{{/if}}
{{#unless hideTitle}}<h2>{{title}}</h2>{{/unless}}
{{#if showSale}}Sale{{else}}Regular{{/if}}
```

Falsy: missing, `false`, `0`, `""`, `[]`. Note `"0"` (a string) is truthy. `if` and `unless` do not change scope.

## with

Moves into an object so you can drop the prefix:

```handlebars
{{#with image}}<img src="{{src}}">{{/with}}
```

Renders nothing if the value is missing. Use `../` to get back out.

## lookup

Reads a dynamic key or index:

```handlebars
{{lookup colors @index}}
{{lookup person "name"}}
```

## log

`{{log "message" value}}` writes to the console; it prints nothing into the page.

<a id="scope"></a>
## What the local preview renders (v1 scope)

The local render supports your settings and the Handlebars built-ins: `if`, `unless`, `each`, `with`, `lookup`, `log`. That is all.

- Any other helper (BigCommerce Paper helpers such as `{{money}}`, `{{lang}}`, `{{cdn}}`, or custom ones) is **not rendered locally**. The check reports a **warning**, not an error, and the Local pane shows nothing for it.
- Verified behavior: on BigCommerce an unknown helper renders as an empty string, silently, with no error. So a typo in a helper name produces missing output, not a failure. The **BigCommerce** pane is the source of truth for anything beyond the built-ins: push, then check it there.
- Theme variables and page context (the current product, customer, `settings.*`) are not available to widget templates locally.
