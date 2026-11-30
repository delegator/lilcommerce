use std/assert
use widget.nu

let dir = (mktemp -d)
$env.LILCOMMERCE_WIDGETS_DIR = $"($dir)/widgets"

# list with missing dir is empty
assert equal (widget list | length) 0

# valid-slug
assert ((widget valid-slug "Bad Slug") != null)
assert ((widget valid-slug "-a") != null)
assert ((widget valid-slug "a--b") != null)
assert ((widget valid-slug ("a" | fill --character a --width 41)) != null)
assert equal (widget valid-slug "my-widget-2") null

# scaffold
let s = (widget scaffold "my-card" "My Card")
assert equal $s.ok true
let l = (widget list)
assert equal ($l | length) 1
assert equal $l.0.slug "my-card"
assert equal $l.0.name "My Card"
assert equal $l.0.template_uuid null
assert ((widget valid-slug "my-card") != null)
assert equal (widget scaffold "my-card" "X").ok false
let bad = (widget scaffold "Bad Slug" "X")
assert equal $bad.ok false
assert equal $bad.error (widget valid-slug "Bad Slug")
assert (($env.LILCOMMERCE_WIDGETS_DIR | path join my-card widget.json | open --raw) | str ends-with "}\n")

# hidden / non-widget dirs ignored
mkdir ($env.LILCOMMERCE_WIDGETS_DIR | path join ".hid")
mkdir ($env.LILCOMMERCE_WIDGETS_DIR | path join "_x")
mkdir ($env.LILCOMMERCE_WIDGETS_DIR | path join "nojson")
"{}" | save ($env.LILCOMMERCE_WIDGETS_DIR | path join ".hid" "widget.json")
assert equal (widget list | length) 1

# load
let ld = (widget load "my-card")
assert equal $ld.ok true
assert equal $ld.meta.name "My Card"
assert ($ld.template | str contains "{{#each cards}}")
assert (($ld.schema_raw | describe) == "string")
assert (($ld.config_raw | describe) == "string")
let miss = (widget load "nope")
assert equal $miss.ok false
assert equal $miss.error "Widget 'nope' not found in widgets/"

# set-uuid keeps name
widget set-uuid "my-card" "abc-123"
let j = (open ($env.LILCOMMERCE_WIDGETS_DIR | path join my-card widget.json))
assert equal $j.name "My Card"
assert equal $j.bigcommerce.template_uuid "abc-123"
assert equal (widget list | where slug == "my-card" | first).template_uuid "abc-123"

# schema-defaults
let starter = (open src/starter/card/schema.json)
let sd = (widget schema-defaults $starter)
assert equal $sd.heading "Featured"
assert equal ($sd.cards | length) 3
assert equal $sd.cards.0 {title: "Card title", body: "Card body text"}
assert equal (widget schema-defaults [{type: hidden, settings: [{id: x, default: 1}]}]) {x: 1}
assert equal (widget schema-defaults [{type: hidden, settings: [{id: x}]}]) {}
assert equal (widget schema-defaults [{type: bogus}]) {}
assert equal (widget schema-defaults "nope") {}
let nested = (widget schema-defaults [{type: array, id: outer, defaultCount: 2, schema: [{type: array, id: inner, defaultCount: 1, schema: [{type: hidden, settings: [{id: k, default: "v"}]}]}]}])
assert equal $nested {outer: [{inner: [{k: "v"}]}, {inner: [{k: "v"}]}]}
assert equal (widget schema-defaults [{type: array, id: a, schema: []}]) {a: []}
assert equal (widget schema-defaults [{type: array, id: a, defaultCount: -3, schema: []}]) {a: []}
assert equal ((widget schema-defaults [{type: array, id: a, defaultCount: 1000, schema: []}]).a | length) 100

# slugify
assert equal (widget slugify "Hero Banner!" "abc") "hero-banner"
assert equal (widget slugify "Bob's \"Hero\" <b>" "x") "bob-s-hero-b"
assert equal (widget slugify "!!!" "4f2c9a1b-0000-4000-8000-000000000000") "widget-4f2c9a1b"
let long = (widget slugify (1..12 | each { "word" } | str join " ") "u")
assert (($long | str length) <= 40)
assert equal (widget valid-slug $long) null
mkdir ($env.LILCOMMERCE_WIDGETS_DIR | path join card)
assert equal (widget slugify "Card" "u") "card-2"
assert equal (widget slugify "Card" "u" --taken [card-2]) "card-3"
rm -rf ($env.LILCOMMERCE_WIDGETS_DIR | path join card)

# import
let tpl = {uuid: "u-1", name: "Hero", template: "<p>{{x}}</p>", schema: [{type: tab, label: T, sections: [{settings: [{type: text, id: x, default: "hi"}]}]}]}
let im = (widget import "hero" $tpl)
assert equal $im.ok true
let hd = ($env.LILCOMMERCE_WIDGETS_DIR | path join hero)
for f in [template.html schema.json config.json widget.json] { assert ($hd | path join $f | path exists) }
assert equal (open --raw ($hd | path join template.html)) "<p>{{x}}</p>"
assert equal (open ($hd | path join config.json)) {x: "hi"}
assert (open --raw ($hd | path join config.json) | str ends-with "}\n")
assert (open --raw ($hd | path join schema.json) | str ends-with "]\n")
let hr = (widget list | where slug == "hero" | first)
assert equal $hr.template_uuid "u-1"
assert equal $hr.name "Hero"
assert equal $hr.storefront_api_query null
assert equal (widget import "hero" $tpl).error (widget valid-slug "hero")
assert equal (widget import "hero" $tpl).ok false
assert equal (ls --all --short-names $env.LILCOMMERCE_WIDGETS_DIR | where name =~ '^\.import-' | length) 0
# failed write cleans up its temp dir and leaves no widget folder
let broken = (widget import "broken" {uuid: "u-2", name: "Broken", schema: []})
assert equal $broken.ok false
assert (($broken.error | describe) == "string")
assert equal (ls --all --short-names $env.LILCOMMERCE_WIDGETS_DIR | where name =~ '^\.import-' | length) 0
assert (not ($env.LILCOMMERCE_WIDGETS_DIR | path join broken | path exists))
widget import "hq" ($tpl | insert storefront_api_query "query { site { id } }")
assert equal (open ($env.LILCOMMERCE_WIDGETS_DIR | path join hq widget.json)).bigcommerce.storefront_api_query "query { site { id } }"
assert equal (widget list | where slug == "hq" | first).storefront_api_query "query { site { id } }"
widget import "hempty" ($tpl | insert storefront_api_query "")
assert equal ((open ($env.LILCOMMERCE_WIDGETS_DIR | path join hempty widget.json)).bigcommerce | columns) [template_uuid]

# remove
assert equal (widget remove "hero").ok true
assert (not ($hd | path exists))
assert ($env.LILCOMMERCE_WIDGETS_DIR | path join hq | path exists)
for bad in ["..", "a/b", ".hid", "", "missing"] {
  assert equal (widget remove $bad).ok false
}
assert ($env.LILCOMMERCE_WIDGETS_DIR | path join .hid | path exists)
assert ($env.LILCOMMERCE_WIDGETS_DIR | path join my-card | path exists)

rm -rf $dir
print "widget.test.nu: ok"
