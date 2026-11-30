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

rm -rf $dir
print "widget.test.nu: ok"
