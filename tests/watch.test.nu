use std/assert
use ../src/watch.nu [should-notify change-paths]

let root = "/w/widgets"

for f in [widget.json template.html schema.json config.json] {
  assert (should-notify $"($root)/card/($f)" $root) $"($f) should notify"
}
assert (should-notify $"($root)/summer-cards/template.html" $root)

# Any file directly inside a slug folder notifies: macOS FSEvents reports BSD
# `sed -i` / editor atomic replaces on the temp path, so temp names must count.
# The pipeline's payload-hash dedupe absorbs the extra runs.
for p in [
  "card/.!123!template.html" "card/template.html___jb_tmp___" "card/.template.html.swp"
  "card/template.html~" "card/4913" "card/notes.md"
] {
  assert (should-notify $"($root)/($p)" $root) $"($p) should notify"
}

# Wrong depth, bad slugs, files directly in root, outside root.
for p in [
  "card/sub/template.html" "card/sub/.!9!template.html" "card" ".DS_Store" "template.html"
  ".git/config.json" "_drafts/template.html" "Card/template.html" "bad_slug/.!1!x"
] {
  assert (not (should-notify $"($root)/($p)" $root)) $"($p) should not notify"
}
assert (not (should-notify "/elsewhere/card/template.html" $root))
assert (not (should-notify "/elsewhere/card/.!1!template.html" $root))

# Both path and new_path are considered (renames report the destination in new_path).
assert equal (change-paths {path: "/a", new_path: "/b"}) ["/a" "/b"]
assert equal (change-paths {path: "/a", new_path: null}) ["/a"]
assert equal (change-paths {path: "/a"}) ["/a"]
assert equal (change-paths {path: null, new_path: "/b"}) ["/b"]

# Run without LILCOMMERCE_WIDGETS_DIR: the error names the launcher, which sets it.
const WATCH = (path self ../src/watch.nu)
do {
  let r = (with-env {LILCOMMERCE_WIDGETS_DIR: ""} { ^nu -n $WATCH | complete })
  assert ($r.exit_code != 0)
  assert ($r.stderr | str contains "LILCOMMERCE_WIDGETS_DIR is not set — start the builder with `lilcommerce`") $r.stderr
  assert (not ($r.stderr | str contains "devshell")) $r.stderr
}

print "watch.test.nu: ok"
