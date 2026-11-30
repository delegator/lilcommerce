# Schema reference

`schema.json` describes the controls merchants see in Page Builder. `config.json` holds sample values keyed by setting id. This page is complete: every setting type, with the JSON to paste, the value that ends up in `config.json`, and how to use it in `template.html`. Where behavior verified on a real store differs from BigCommerce's docs, it is marked **Verified behavior:**.

<a id="schema"></a>
## schema.json structure

`schema.json` is a JSON **array** of top-level entries. Each entry is a `tab`, an `array` or `hidden`:

```json
[
  { "type": "tab", "label": "Content", "sections": [ { "label": "Text", "settings": [ ] } ] },
  { "type": "array", "id": "cards", "label": "Cards", "schema": [ ] },
  { "type": "hidden", "settings": [ { "id": "internal", "default": "x" } ] }
]
```

Every setting has:

| Field | Meaning |
|---|---|
| `type` | The control (see below). One of: `alignment`, `boolean`, `boxModel`, `code`, `color`, `imageManager`, `input`, `number`, `productId`, `productImage`, `range`, `regexInput`, `select`, `text`, `toggle`. |
| `id` | The variable name in the template (`{{id}}`) and the key in `config.json`. Unique within its scope; array item schemas are their own scope. |
| `label` | The text shown to the merchant. |
| `default` | The value used when the widget is first placed. |
| `typeMeta` | Extra options that depend on the type. |
| `conditional` | Optional show/hide rule, see [conditional](#conditional). |

<a id="config"></a>
## config.json

An object keyed by setting id, holding one value per setting; array settings hold a list. Example for a heading and a `cards` array:

```json
{ "heading": "Featured", "cards": [ { "title": "One" }, { "title": "Two" } ] }
```

The builder sends it as the preview body `{"widget_configuration": <config.json>}` to the store. Verified behavior: the `widget_configuration` key is **required** (a body of `{}` returns 422, although BigCommerce's docs call it optional), but an empty value `{"widget_configuration": {}}` is fine. The check warns if a key has no matching setting id, and errors if an array setting's value is not a list.

<a id="tab"></a>
## tab and sections

Tabs group settings in the Page Builder panel; sections group settings inside a tab. Top-level schema entries are `tab`, `array` or `hidden`; BigCommerce's schema page says visible sections go in a root-level `tab` (not verified here). Sections render in order; a section's `label` is optional, but only labelled sections are collapsible.

```json
{
  "type": "tab",
  "label": "Content",
  "sections": [
    { "label": "Text", "settings": [ { "type": "text", "id": "heading", "label": "Heading", "default": "Hello" } ] }
  ]
}
```

A `tab` needs `sections`; each section needs `settings`. Tabs and sections produce no values themselves.

<a id="array"></a>
## array

A repeatable list. The merchant adds, removes and reorders entries; each entry has the settings you describe in `schema`.

```json
{
  "type": "array",
  "id": "cards",
  "label": "Cards",
  "entryLabel": "Card",
  "defaultCount": 3,
  "thumbnail": { "type": "image", "valueKey": "image.src" },
  "schema": [
    {
      "type": "tab",
      "label": "Card",
      "sections": [
        { "settings": [
          { "type": "text", "id": "title", "label": "Title", "default": "Card title" },
          { "type": "imageManager", "id": "image", "label": "Image" }
        ] }
      ]
    }
  ]
}
```

- `id`: the list's key. `label`: its heading. `entryLabel`: the name for one entry. `defaultCount`: how many entries a new widget starts with. `thumbnail.valueKey`: the path to an image value shown on each entry's row.
- `config.json` value: a list of objects, one per entry, keyed by the item setting ids:
  `"cards": [ { "title": "One", "image": { "src": "https://...", "type": "IMAGE_MANAGER" } } ]`
- Template: `{{#each cards}}<h3>{{title}}</h3>{{/each}}`. Inside the loop item fields are direct, `@index`/`@first`/`@last` exist, and `../` reaches outer settings. See [each](/help/handlebars#each).
- Verified behavior: `array` settings work and render through `{{#each <id>}}` in the BigCommerce preview.

<a id="hidden"></a>
## hidden

Settings with no control in Page Builder; they sit at the top level of the schema and just carry a default value (useful for advanced widgets). They are not grouped in a tab; entries need `id` and `default`.

```json
{ "type": "hidden", "settings": [ { "id": "variant", "default": "dark" } ] }
```

Value shape: whatever the default is. Template: `{{variant}}`.

<a id="conditional"></a>
## conditional

Add `conditional` to a setting to show its control in Page Builder only when a `select` setting has a given value. It only hides the control; it does not clear the value stored in the setting.

```json
[
  { "type": "select", "id": "imageHeight", "label": "Image height", "default": "200px",
    "typeMeta": { "selectOptions": [ { "label": "Short", "value": "200px" }, { "label": "Tall", "value": "400px" } ] } },
  { "type": "text", "id": "tallCaption", "label": "Caption for tall images",
    "conditional": { "key": "imageHeight", "operator": "IN", "value": [ { "label": "Tall", "value": "400px" } ] } }
]
```

Fields, as documented by BigCommerce:

- `key` (string): The ID of the `settings` object the conditional attribute is related to. The key must be defined within the same settings array as the conditional property. This ensures the conditional logic is scoped to the relevant settings group.
- `operator` (string): Specifies the operation used to determine whether to display the setting. The `IN` operator is currently the only supported operator. The setting will be displayed if the conditional's `value` property is equal to the selected value of the `selectOptions`.
- `value` (list): A single-item array holding one whole option object from the `select`'s `typeMeta.selectOptions` — both its `label` and `value`, e.g. `[ { "label": "Tall", "value": "400px" } ]`.

A `select`'s `default` must be the `value` of one of its `selectOptions` (here `"200px"`).

Here `tallCaption` appears only while "Tall" is selected. Documented by BigCommerce; not yet verified against the store. The local builder neither validates nor evaluates it.

## Setting types

Each section below: what the merchant sees, the JSON, the `config.json` value, and template use.

<a id="alignment"></a>
### alignment

Horizontal and/or vertical alignment buttons.

```json
{ "type": "alignment", "id": "contentAlignment", "label": "Content alignment",
  "default": { "horizontal": "center", "vertical": "middle" },
  "typeMeta": { "display": "both" } }
```

- `typeMeta.display`: which controls to show (the docs example uses `"both"`).
- Value: `{ "horizontal": "left"|"right"|"center", "vertical": "top"|"bottom"|"middle" }`
- Template: `style="text-align: {{contentAlignment.horizontal}}"`

<a id="boolean"></a>
### boolean

A checkbox.

```json
{ "type": "boolean", "id": "showControls", "label": "Show controls", "default": true }
```

- Value: `true` or `false`. Template: `{{#if showControls}}...{{/if}}`

<a id="boxModel"></a>
### boxModel

Top / right / bottom / left spacing fields (margin or padding).

```json
{ "type": "boxModel", "id": "cardMargin", "label": "Margin",
  "default": {
    "top": { "value": "0", "type": "px" }, "right": { "value": "10.5", "type": "px" },
    "bottom": { "value": "0", "type": "px" }, "left": { "value": "10.5", "type": "px" } } }
```

- Value: the same object; each side has a string `value` and a `type` (unit).
- Template: `style="margin-top: {{cardMargin.top.value}}{{cardMargin.top.type}}; margin-left: {{cardMargin.left.value}}{{cardMargin.left.type}}"` (and likewise right, bottom).

<a id="code"></a>
### code

An HTML code editor.

```json
{ "type": "code", "id": "html", "label": "HTML", "default": "<div>html code can go here</div>",
  "typeMeta": { "language": "html", "placeholder": "Insert HTML code here" } }
```

- `typeMeta.language`, `typeMeta.placeholder`.
- Value: a string of markup. Template: `{{html}}` (escaped, the safe default). Use `{{{html}}}` (raw) only when the merchant is trusted to enter HTML: raw output of untrusted input is an XSS risk. See [syntax](/help/handlebars#syntax).

<a id="color"></a>
### color

A color picker with RGBA support and a transparent option.

```json
{ "type": "color", "id": "backgroundColor", "label": "Background color", "default": "#444444" }
```

- Value: a string like `"#444444"`, an rgba string, or `"transparent"`.
- Template: `style="background: {{backgroundColor}}"`

<a id="imageManager"></a>
### imageManager

An image picker; uploads go to the store's Image Manager and "My Images" reuses uploaded ones.

```json
{ "type": "imageManager", "id": "image", "label": "Image",
  "default": { "src": "https://placehold.co/600x400", "type": "IMAGE_MANAGER" } }
```

- Value in `config.json`: `{ "src": "<url>", "type": "IMAGE_MANAGER" }`
- Template: `{{#if image.src}}<img src="{{image.src}}" alt="">{{/if}}`
- Verified behavior: with a value we supplied, `{"src": "<url>", "type": "IMAGE_MANAGER"}` renders through `{{image.src}}` in the BigCommerce preview. BigCommerce's docs are inconsistent: the `default` is an object but the "Widget Configuration Output" example shows a bare URL string. The shape Page Builder itself saves has not been verified yet. Verified with sample data; confirm in Page Builder. Guard with `{{#if image.src}}`.

<a id="input"></a>
### input

A single-line text input.

```json
{ "type": "input", "id": "altText", "label": "Alt text", "default": "A cool grey shirt" }
```

- Value: a string. Template: `{{altText}}`

<a id="number"></a>
### number

A numeric field with a unit.

```json
{ "type": "number", "id": "fontSize", "label": "Font size",
  "default": { "value": 24, "type": "px" }, "typeMeta": { "parseType": "integer" } }
```

- `typeMeta.parseType`: `"integer"` or `"float"`.
- Value: `{ "value": 24, "type": "px" }`. Template: `font-size: {{fontSize.value}}{{fontSize.type}}`

<a id="productId"></a>
### productId

A product search box (by name or SKU).

```json
{ "type": "productId", "id": "productId", "label": "Product",
  "typeMeta": { "placeholder": "Search by name or SKU" } }
```

- Value: the product id as a string, e.g. `"80"`. Template: `{{productId}}`. It is mainly the reference a `productImage` setting looks up.

<a id="productImage"></a>
### productImage

An image chosen from a product's images, looked up via another setting.

```json
{ "type": "productImage", "id": "productImage", "label": "Product image",
  "typeMeta": { "reference": "productId" } }
```

- `typeMeta.reference`: the id of the `productId` setting to look the product up by.
- Value: `{ "src": "https://cdn11.bigcommerce.com/.../image.png", "type": "PRODUCT_IMAGE" }`. Template: `<img src="{{productImage.src}}">`

<a id="range"></a>
### range

A slider.

```json
{ "type": "range", "id": "lineWidth", "label": "Line width", "default": 100,
  "typeMeta": { "rangeValues": { "min": 0, "max": 100, "step": 1, "unit": "%" } } }
```

- Value: a plain number, `100`. Units are not stored. Template: `width: {{lineWidth}}%` (write the unit yourself).

<a id="regexInput"></a>
### regexInput

A text input validated against patterns; matches are stored beside the value in `parts`.

```json
{ "type": "regexInput", "id": "videoUrl", "label": "Video URL (YouTube or Vimeo)", "default": "",
  "typeMeta": { "placeholder": "https://",
    "regExPatterns": [ { "pattern": "(vimeo|youtube|youtu)", "matchIndex": 0, "configKey": "type" } ] } }
```

- Value: `{ "value": "https://www.youtube.com/watch?v=...", "parts": { "type": "youtube" } }`
- Template: `{{videoUrl.value}}` and `{{#if videoUrl.parts.type}}...{{/if}}`. Each pattern writes its match into `parts.<configKey>`.

<a id="select"></a>
### select

A dropdown.

```json
{ "type": "select", "id": "imageHeight", "label": "Image height", "default": "auto",
  "typeMeta": { "selectOptions": [ { "label": "Auto", "value": "auto" }, { "label": "Tall", "value": "400px" } ] } }
```

- Value: the chosen option's `value` string. Template: `height: {{imageHeight}}`

<a id="text"></a>
### text

A single-line text box.

```json
{ "type": "text", "id": "bodyText", "label": "Body text", "default": "This is some text." }
```

- Value: a string. New line characters are not supported (use `code` for multi-line markup). Template: `{{bodyText}}`

<a id="toggle"></a>
### toggle

An on/off switch.

```json
{ "type": "toggle", "id": "showBadge", "label": "Show badge", "default": false }
```

- Value: `true` or `false`. Template: `{{#if showBadge}}...{{/if}}`
- Docs gap: BigCommerce's published docs have no page for `toggle`, so this shape is inferred from `boolean` and has not been verified. Confirm in Page Builder before relying on it.
