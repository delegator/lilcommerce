use std/assert
use widget.nu

# Never reach BigCommerce from this test: no credentials, store marked live.
hide-env --ignore-errors BC_STORE_HASH BC_ACCESS_TOKEN
$env.LILCOMMERCE_STORE_LIVE = "true"
$env.LILCOMMERCE_PREVIEW_CSS = ""

let dir = (mktemp -d)
$env.LILCOMMERCE_WIDGETS_DIR = $"($dir)/widgets"
assert equal (widget scaffold card "Card").ok true

let handler = (source ../src/serve.nu)

def req [method: string, path: string, --sse] {
  let headers = if $sse { {accept: "text/event-stream"} } else { {content-type: "application/json"} }
  {method: $method, path: $path, headers: $headers, query: {}}
}

# resp: `metadata` of the response pipeline, taken before `let` (which drops metadata).
def status-of [resp: any] {
  $resp | get --optional 'http.response' | get --optional status
}

# --- POST /_changed: slug from the path, appended to changed.<slug> ---
let p = ($env.LILCOMMERCE_WIDGETS_DIR | path join card template.html)
let r = ({path: $p} | to json | do $handler (req POST "/_changed") | metadata)
assert equal (status-of $r) 204
assert equal (.last changed.card).meta.path $p

# A file directly in widgets/ (no slug folder) is ignored.
let before = (.last changed.card).id
let r = ({path: ($env.LILCOMMERCE_WIDGETS_DIR | path join ".DS_Store")} | to json | do $handler (req POST "/_changed") | metadata)
assert equal (status-of $r) 204
assert equal (.last changed.card).id $before

# --- Cross-origin POSTs are refused (local exposure) ---
$env.LILCOMMERCE_PORT = "3001"
def req-h [method: string, path: string, extra: record] {
  {method: $method, path: $path, headers: ({content-type: "application/json"} | merge $extra), query: {}}
}
let before = (.last changed.card).id
for h in [
  {origin: "https://evil.example"}
  {origin: "http://localhost:9999"}
  {origin: "null"}
  {"sec-fetch-site": "cross-site"}
  {"sec-fetch-site": "same-site"}
  {origin: "http://localhost:3001", "sec-fetch-site": "cross-site"}
] {
  let r = ({path: $p} | to json | do $handler (req-h POST "/_changed" $h) | metadata)
  assert equal (status-of $r) 403 $"POST with ($h | to nuon) should be 403"
  let r = ("{}" | do $handler (req-h POST "/w/card/push" $h) | metadata)
  assert equal (status-of $r) 403 $"push with ($h | to nuon) should be 403"
}
assert equal (.last changed.card).id $before
# The watcher's `http post` sends no Origin; the builder page is same-origin.
for h in [
  {}
  {origin: "http://localhost:3001"}
  {origin: "http://127.0.0.1:3001", "sec-fetch-site": "same-origin"}
  {"sec-fetch-site": "none"}
] {
  let r = ({path: $p} | to json | do $handler (req-h POST "/_changed" $h) | metadata)
  assert equal (status-of $r) 204 $"POST with ($h | to nuon) should be 204"
}
# GETs are not affected.
let r = (null | do $handler (req-h GET "/" {origin: "https://evil.example"}) | metadata)
assert equal (status-of $r) null

# --- POST /w/:slug/autopush stores the Datastar signal ---
assert equal (.last settings.card | default null) null
let r = ({autopush: false} | to json | do $handler (req POST "/w/card/autopush") | metadata)
assert equal (status-of $r) 204
assert equal (.last settings.card).meta.autopush false

# --- POST /w/:slug/push and /publish append a forced run ---
let r = ("{}" | do $handler (req POST "/w/card/push") | metadata)
assert equal (status-of $r) 204
assert equal (.last changed.card).meta {path: null, mode: "push"}
let r = ("{}" | do $handler (req POST "/w/card/publish") | metadata)
assert equal (status-of $r) 204
assert equal (.last changed.card).meta {path: null, mode: "publish"}

# --- Patch classification ---
# Every patch is one `data: elements` line (newlines are encoded as &#10;).
# Kind of a patch line: its root element's first attribute (id or data-kind).
def kind-of [line: string] {
  let k = ($line | parse --regex '^data: elements <[a-z]+ (?:id|data-kind)="(?<k>[a-z-]+)"' | get --optional 0.k)
  match $k {
    "check" => "check"
    "pane-local" => "local"
    "pane-bc" => "bc"
    "push" => "push"
    "error" => "error"
    "notice" => "notice"
    _ => null
  }
}
def kinds-of [elements: list<string>] { $elements | each {|l| kind-of $l } | compact }
def busy-of [elements: list<string>] { $elements | where ($it | str starts-with 'data: elements <span id="busy"') }
def first-kind [elements: list<string>, kind: string] { $elements | where {|l| (kind-of $l) == $kind } | first }

# --- GET /w/:slug/stream: open run, then one run per change ---
# A bad run (unknown mode makes `pipeline run` throw) must not kill the stream.
job spawn {
  sleep 500ms
  null | .append changed.card --meta {path: null, mode: "bogus"}
  sleep 300ms
  null | .append changed.card --meta {path: "x"}
}
# open: busy check pane-local raw-local pane-bc raw-bc header busy (8)
# bogus: busy error busy (3); auto: busy check pl rl push pb rb header busy (9)
let elements = (
  null | do $handler (req GET "/w/card/stream" --sse)
  | lines
  | where ($it | str starts-with "data: elements ")
  | first 20
)
assert equal (kinds-of $elements) [check local bc error check local push bc]
let busy = (busy-of $elements)
assert equal ($busy | length) 6
assert ($busy.0 | str contains 'aria-busy="true"')
assert ($busy.1 | str contains 'aria-busy="false"')
let err = (first-kind $elements error)
assert ($err | str contains "Builder error: Run failed unexpectedly")
assert ($err | str contains "--mode must be one of")
assert not ($err | str contains "setTimeout")
# Change run (stored autopush=false, store live): a skipped notification that
# auto-dismisses. The live reason wins over auto-push off.
let push = (first-kind $elements push)
assert ($push | str contains "LILCOMMERCE_STORE_LIVE")
assert not ($push | str contains "Auto-push is off.")
assert ($push | str contains "setTimeout(")
# The header is re-rendered after a run.
assert ($elements | any {|l| $l | str starts-with 'data: elements <header id="widget-header"' })
# Patches are single-line: the local pane carries the rendered starter in srcdoc.
let pane = (first-kind $elements local)
assert ($pane | str contains "srcdoc=")
assert ($pane | str contains "Unstyled: set the previewCss module option or LILCOMMERCE_PREVIEW_CSS (see Help: /help/getting-started)")
assert (not ($pane | str contains "README"))
# The BigCommerce pane says the widget was never pushed.
assert ((first-kind $elements bc) | str contains "Not in BigCommerce yet")

# --- Two streams on one slug: only the newest connection pushes ---
let a_out = $"($dir)/stream-a.nuon"
# Stream A (older): open run (8), then two frames as non-leader:
# the notice once (1) + two render-only runs (8 each).
job spawn {
  null | do $handler (req GET "/w/card/stream" --sse)
  | lines
  | where ($it | str starts-with "data: elements ")
  | first 25
  | to nuon | save $a_out
}
sleep 400ms
job spawn {
  sleep 800ms
  null | .append changed.card --meta {path: null, mode: "push"}
  sleep 1500ms
  null | .append changed.card --meta {path: null, mode: "push"}
}
# Stream B (newer, leader): open run (8) + two push runs (9 each).
let b = (
  null | do $handler (req GET "/w/card/stream" --sse)
  | lines
  | where ($it | str starts-with "data: elements ")
  | first 26
)
mut waited = 0
while not ($a_out | path exists) and $waited < 50 { sleep 100ms; $waited += 1 }
let a = (open $a_out)
assert equal (kinds-of $a) [check local bc notice check local bc check local bc]
assert equal (kinds-of $b) [check local bc check local push bc check local push bc]
assert ((first-kind $a notice) | str contains "This widget is open in a newer tab — pushes and notifications happen there.")
assert not ((first-kind $a notice) | str contains "setTimeout")
# Forced push from the leader (skipped only because the test store is marked live).
assert ((first-kind $b push) | str contains "LILCOMMERCE_STORE_LIVE")

# --- Pages ---
def html-of [resp: any] {
  if ($resp | describe | str starts-with "record") { $resp.__html } else { $resp | into string }
}
# Attribute values are entity-escaped by http-nu/html; decode quotes for readable assertions.
def decoded [s: string] { $s | str replace --all "&#x27;" "'" | str replace --all "&quot;" '"' }

let index = (html-of (null | do $handler (req GET "/")))
assert ($index | str contains "One developer at a time")
assert ($index | str contains 'href="/w/card"')
assert ($index | str contains "becomes the folder name")
assert ($index | str contains "shown to merchants in Page Builder under Custom")
assert ($index | str contains 'href="/static/pico.min.css"')
assert not ($index | str contains "cdn.jsdelivr.net")
assert ($index | str contains "datastar")
assert ((decoded $index) | str contains "@post('/new')")

$env.LILCOMMERCE_STORE_LIVE = "false"
let wp = (html-of (null | do $handler (req GET "/w/card")))
assert ($wp | str contains "One developer at a time")
for id in [pane-local pane-bc raw-local raw-bc notifications check widget-header busy] {
  assert ($wp | str contains $'id="($id)"') $"widget page lacks #($id)"
}
assert ((decoded $wp) | str contains "data-init=\"@get('/w/card/stream')\"")
assert ((decoded $wp) | str contains "@post('/w/card/push')")
assert ((decoded $wp) | str contains "@post('/w/card/publish')")
assert ((decoded $wp) | str contains "@post('/w/card/autopush')")
assert not ($wp | str contains "Disabled: store is live")
assert not ((decoded $wp) | str contains "Uses a Storefront GraphQL query.")
# A widget carrying a Storefront query shows the note.
widget scaffold "qnote" "Q Note" | ignore
let qpath = ($env.LILCOMMERCE_WIDGETS_DIR | path join qnote widget.json)
open $qpath | upsert bigcommerce.storefront_api_query "query { site { settings { storeName } } }" | save --force $qpath
let qpage = (decoded (html-of (null | do $handler (req GET "/w/qnote"))))
assert ($qpage | str contains "Uses a Storefront GraphQL query. LilCommerce keeps it and sends it on every push, but the local preview won't have its data.")
# autopush was stored false above: the toggle starts off.
assert ((decoded $wp) | str contains 'data-signals:autopush="false"')

$env.LILCOMMERCE_STORE_LIVE = "true"
let wp_live = (html-of (null | do $handler (req GET "/w/card")))
assert ($wp_live | str contains "Disabled: store is live")
assert not ((decoded $wp_live) | str contains "@post('/w/card/push')")
assert ((decoded $wp_live) | str contains "@post('/w/card/publish')")

# --- Auto-push toggle: boolean attributes render only when true ---
# The toggle's own <input> tag, not the whole page.
def toggle-of [page: string] {
  $page | parse --regex '(?<tag><input type="checkbox"[^>]*>)' | get 0.tag
}
def has-attr [tag: string, attr: string] {
  $tag | parse --regex $'\s($attr)[\s>=]' | is-not-empty
}
def signal-of [page: string] {
  $page | parse --regex 'data-signals:autopush="(?<v>[a-z]+)"' | get 0.v
}
for ap in [true false] {
  {autopush: $ap} | to json | do $handler (req POST "/w/card/autopush") | ignore
  $env.LILCOMMERCE_STORE_LIVE = "false"
  let page = (html-of (null | do $handler (req GET "/w/card")))
  let t = (toggle-of $page)
  assert not (has-attr $t disabled) $"non-live toggle is disabled: ($t)"
  assert equal (has-attr $t checked) $ap $"non-live toggle checked should be ($ap): ($t)"
  assert equal (signal-of $page) ($ap | into string)
  $env.LILCOMMERCE_STORE_LIVE = "true"
  let page = (html-of (null | do $handler (req GET "/w/card")))
  let t = (toggle-of $page)
  assert (has-attr $t disabled) $"live toggle is not disabled: ($t)"
  assert not (has-attr $t checked) $"live toggle is checked: ($t)"
  # Auto-push is off while live, so the bound signal (which drives the switch) is false.
  assert equal (signal-of $page) "false"
}

# Missing widget: 404 page with a way back.
let r = (null | do $handler (req GET "/w/nope") | metadata)
assert equal (status-of $r) 404
let missing = (decoded (html-of (null | do $handler (req GET "/w/nope"))))
assert ($missing | str contains "Widget 'nope' not found in widgets/")
assert ($missing | str contains 'href="/"')

# --- POST /new ---
let bad = ({slug: "Bad Slug", name: "Bad"} | to json | do $handler (req POST "/new") | str join)
assert ($bad | str contains "Use lowercase letters, digits and single hyphens only")
assert ($bad | str contains 'id="slug-error"')
let noname = ({slug: "promo", name: "  "} | to json | do $handler (req POST "/new") | str join)
assert ($noname | str contains 'id="name-error"')
assert not ($env.LILCOMMERCE_WIDGETS_DIR | path join promo | path exists)
let good = ({slug: "promo", name: "Promo"} | to json | do $handler (req POST "/new") | str join)
assert ($good | str contains "/w/promo")
assert equal (open ($env.LILCOMMERCE_WIDGETS_DIR | path join promo widget.json)).name "Promo"

# --- GET /help/:page ---
# Every help anchor check.mjs can emit (plus one per setting type) resolves to an element id.
const CHECK_MJS = (path self ../src/lib/check.mjs)
let check_src = (open --raw $CHECK_MJS)
let types = ($check_src | parse --regex '(?s)SETTING_TYPES = \[(?<body>.*?)\]' | get 0.body | parse --regex '"(?<t>[A-Za-z]+)"' | get t)
assert (($types | length) >= 15)
let anchors = (
  ($check_src | parse --regex '"(?<a>(?:handlebars|schema-reference)#[A-Za-z]+)"' | get a)
  ++ ($types | each {|t| $"schema-reference#($t)" })
  ++ ["schema-reference#conditional" "handlebars#syntax"]
  | uniq
)
assert (($anchors | length) > 20)
for a in $anchors {
  let parts = ($a | split row "#")
  let r = (null | do $handler (req GET $"/help/($parts.0)") | metadata)
  assert equal (status-of $r) null $"GET /help/($parts.0) should be 200"
  let body = (html-of (null | do $handler (req GET $"/help/($parts.0)")))
  assert (not ($body | str contains "Help is coming")) $"($parts.0) not written"
  assert ($body | str contains $'id="($parts.1)"') $"missing anchor ($a)"
}
for page in [getting-started schema-reference handlebars] {
  assert (not ((html-of (null | do $handler (req GET $"/help/($page)"))) | str contains "Help is coming")) $"($page) not written"
}
let r = (null | do $handler (req GET "/help/Bad_Page") | metadata)
assert equal (status-of $r) 404

# --- views ---
use views.nu *
let at = ("2026-11-28T12:34:56" | into datetime)
def push-ev [result: string, op: any, extra: record] {
  {kind: push, result: $result, op: $op, reason: null, status: 200, detail: null,
   template_uuid: "t-1", version_uuid: null, bc_error: null, at: $at} | merge $extra
}
let failed = (notification (push-ev failed update {status: 503, detail: "BigCommerce had a server error.", bc_error: "Service Unavailable"})).__html
assert ($failed | str contains "Push failed (HTTP 503)")
assert ($failed | str contains "BigCommerce had a server error.")
assert ($failed | str contains "Service Unavailable")
assert not ($failed | str contains "setTimeout")
assert ($failed | str contains "Dismiss")
let ok = (notification (push-ev ok update {version_uuid: "v-2"})).__html
assert ($ok | str contains "setTimeout(")
assert ($ok | str contains "Saved to BigCommerce · 12:34:56 · template t-1 · version v-2") $ok
assert ((notification (push-ev ok create {version_uuid: "v-1"})).__html | str contains "Created in BigCommerce · 12:34:56 · template t-1 · version v-1")
let published = (notification (push-ev ok publish {version_uuid: "v-3"})).__html
assert ($published | str contains "Published new version · 12:34:56 · template t-1 · version v-3")
assert ($published | str contains "Placed widgets stay on their old version until upgraded.")
let skipped = (notification (push-ev skipped null {status: null, reason: "Auto-push is off."})).__html
assert ($skipped | str contains "Auto-push is off.")
assert ($skipped | str contains "setTimeout(")

# srcdoc is attribute-escaped: quotes and ampersands cannot break out of the attribute.
$env.LILCOMMERCE_PREVIEW_CSS = "https://cdn.example/a.css  https://cdn.example/b.css?x=1&y=2"
let frame = (preview-frame pane-local '<p class="x">Tom & "Jerry"</p>').__html
assert ($frame | str contains 'srcdoc="&lt;!DOCTYPE html&gt;')
assert ($frame | str contains '&lt;p class=&quot;x&quot;&gt;Tom &amp; &quot;Jerry&quot;&lt;/p&gt;')
assert ($frame | str contains 'href=&quot;https://cdn.example/a.css&quot;')
assert ($frame | str contains 'href=&quot;https://cdn.example/b.css?x=1&amp;amp;y=2&quot;')
assert not ($frame | str contains '"x"')
assert not ($frame | str contains "Unstyled")
$env.LILCOMMERCE_PREVIEW_CSS = ""
assert ((preview-frame pane-local "<p>x</p>").__html | str contains "Unstyled: set the previewCss module option or LILCOMMERCE_PREVIEW_CSS (see Help: /help/getting-started)")
let noted = (preview-frame pane-bc null "Not in BigCommerce yet").__html
assert ($noted | str contains "Not in BigCommerce yet")
assert not ($noted | str contains "<iframe")

let panel = (check-panel [{level: error, file: "template.html", where: "line 3", message: "Unclosed {{#each}}",
  fix: "Add {{/each}}.", help: "handlebars#each"}]).__html
for s in ['id="check"' "error" "template.html" "line 3" "Unclosed {{#each}}" "Add {{/each}}." 'href="/help/handlebars#each"'] {
  assert ($panel | str contains $s) $"check panel lacks ($s)"
}
assert ((check-panel []).__html | str contains "No problems found")
assert ((single-dev-warning).__html | str contains "One developer at a time.")

# --- Self-write double push: an auto run with an already-pushed payload does not push ---
# After a create, set-uuid rewrites widget.json; the watcher's change frame must not
# produce a second push (or toast).
use stream.nu *
$env.LILCOMMERCE_STORE_LIVE = "false"
{autopush: true} | to json | do $handler (req POST "/w/card/autopush") | ignore
let stub_log = $"($dir)/stub.log"
let stub = {
  create: {|name, template, schema, query| "create\n" | save --append $stub_log; {ok: true, status: 200, data: {uuid: "stub-uuid", current_version_uuid: "v1"}, error: ""} }
  update: {|uuid, name, template, schema, nv, query| "update\n" | save --append $stub_log; {ok: true, status: 200, data: {uuid: $uuid, current_version_uuid: "v1"}, error: ""} }
  preview: {|uuid, config| "preview\n" | save --append $stub_log; {ok: true, status: 200, data: "<p>bc</p>", error: ""} }
}
def push-patches [patches: list] { $patches | where {|p| $p.data | any {|l| $l | str contains 'data-kind="push"' } } }
let first_run = (stream run-patches card auto --client $stub)
assert equal (push-patches $first_run | length) 1
assert ((push-patches $first_run | first).data | str join | str contains "Created in BigCommerce")
assert equal ((.last pushed.card).meta.hash | describe) string
assert equal (.last pushed.card).meta.uuid "stub-uuid"
# The widget.json rewrite (uuid) triggers another auto run: no push, no toast.
let second_run = (stream run-patches card auto --client $stub)
assert equal (push-patches $second_run | length) 0
# BigCommerce already has this payload: the pane is not marked stale.
assert not ($second_run | any {|p| $p.data | any {|l| $l | str contains "Stale:" } })
assert equal (open --raw $stub_log | lines) [create preview preview]
# An explicit Push still pushes.
let forced = (stream run-patches card push --client $stub)
assert equal (push-patches $forced | length) 1
assert equal (open --raw $stub_log | lines | last 2) [update preview]

# --- Import from store: GET /import, POST /import/:uuid ---
use bc.nu
use pipeline.nu *
widget set-uuid card aa-01
const HERO_QUERY = "query { site { settings { storeName } } }"
const HERO_SCHEMA = [{type: tab, label: "Content", sections: [{label: "Text", settings: [{type: text, id: title, label: "Title", default: "Hi"}]}]}]
def tpl [uuid: string, name: string, extra: record = {}] {
  {uuid: $uuid, name: $name, kind: custom, channel_id: 1, date_modified: "2026-10-02T14:11:00+00:00",
   template: $"<p>($name)</p>", schema: [], storefront_api_query: ""} | merge $extra
}
let store_tpls = [
  (tpl aa-01 card)
  (tpl aa-02 Hero {storefront_api_query: $HERO_QUERY, template: "<h1>{{title}}</h1>", schema: $HERO_SCHEMA})
  (tpl aa-b1 Banner)
  (tpl aa-b2 Banner)
  (tpl aa-ff "PP banner" {kind: "pp-homepage-fullbanner"})
]
let bc_log = $"($dir)/bc.log"
# BigCommerce client seam: every call is logged; `list` returns `$list`.
# `delete` answers `--delete-status` (204 = deleted).
def bc-stub [log: string, list: record, tpls: list, --delete-status: int = 204] {
  {
    list: {|| "list\n" | save --append $log; $list }
    get: {|uuid|
      $"get ($uuid)\n" | save --append $log
      # Case-insensitive, as BigCommerce may be: AA-01 finds aa-01 (returned canonical).
      let t = ($tpls | where {|t| ($t.uuid | str lowercase) == ($uuid | str lowercase) })
      if ($t | is-empty) {
        {ok: false, status: 404, data: null, error: (bc explain 404 get)}
      } else {
        {ok: true, status: 200, data: ($t | first), error: ""}
      }
    }
    delete: {|uuid|
      $"delete ($uuid)\n" | save --append $log
      if $delete_status == 204 {
        {ok: true, status: 204, data: null, error: ""}
      } else {
        {ok: false, status: $delete_status, data: null, error: (bc explain $delete_status delete)}
      }
    }
  }
}
def list-ok [tpls: list] { {ok: true, status: 200, data: $tpls, error: ""} }
$env.LILCOMMERCE_BC_CLIENT = (bc-stub $bc_log (list-ok $store_tpls) $store_tpls)

let imp = (decoded (html-of (null | do $handler (req GET "/import"))))
assert ($imp | str contains "Hero")
assert equal ($imp | parse --regex '<td>(?<n>Banner)</td>' | length) 2 "two Banner rows"
assert not ($imp | str contains "aa-01")
assert not ($imp | str contains "aa-ff")
assert not ($imp | str contains "PP banner")
assert ($imp | str contains '{"slug_aab1":"banner"}')
assert ($imp | str contains '{"slug_aab2":"banner-2"}')
assert ($imp | str contains '{"slug_aa02":"hero"}')
assert ($imp | str contains "data-bind:slug_aa02")
assert ($imp | str contains 'id="import-error-aa02"')
assert ($imp | str contains "@post('/import/aa-02')")
assert ($imp | str contains 'href="/import/aa-02/delete"')
assert equal ($imp | split row "Uses a Storefront GraphQL query. LilCommerce keeps it and sends it on every push, but the local preview won't have its data." | length) 2 "query note once"
assert ($imp | str contains "4 custom templates on the store; 1 already managed (card).")
assert not ($imp | str contains "Channel")
assert ($imp | str contains "One developer at a time")
# Banner (aa-b1) sorts before Hero.
assert (($imp | str index-of "aa-b1") < ($imp | str index-of "aa-02"))
# The index links here.
let index = (html-of (null | do $handler (req GET "/")))
assert ($index | str contains 'href="/import"')
assert ($index | str contains "Import from store")

# A second channel brings the Channel column.
let multi = ($store_tpls | append (tpl aa-c2 "Other channel" {channel_id: 2}))
$env.LILCOMMERCE_BC_CLIENT = (bc-stub $bc_log (list-ok $multi) $multi)
assert ((html-of (null | do $handler (req GET "/import"))) | str contains "Channel")

# Error state: the bc error text, no table.
$env.LILCOMMERCE_BC_CLIENT = (bc-stub $bc_log {ok: false, status: 401, data: null, error: "raw upstream detail"} $store_tpls)
let err_page = (decoded (html-of (null | do $handler (req GET "/import"))))
assert ($err_page | str contains (bc explain 401 list))
assert ($err_page | str contains "raw upstream detail")
$env.LILCOMMERCE_BC_CLIENT = (bc-stub $bc_log {ok: false, status: 401, data: null, error: (bc explain 401 list)} $store_tpls)
let err_same = (decoded (html-of (null | do $handler (req GET "/import"))))
assert equal ($err_same | split row (bc explain 401 list) | length) 2 "explain text shown once when error equals it"
assert not ($err_page | str contains "<table")

# Empty states.
$env.LILCOMMERCE_BC_CLIENT = (bc-stub $bc_log (list-ok []) [])
let empty = (decoded (html-of (null | do $handler (req GET "/import"))))
assert ($empty | str contains "The store has no custom widget templates.")
assert not ($empty | str contains "<table")
$env.LILCOMMERCE_BC_CLIENT = (bc-stub $bc_log (list-ok [(tpl aa-01 card)]) [])
let all_managed = (decoded (html-of (null | do $handler (req GET "/import"))))
assert ($all_managed | str contains "Every custom widget template on the store is already in widgets/.")
assert not ($all_managed | str contains "<table")

# ?deleted= is shown, escaped.
$env.LILCOMMERCE_BC_CLIENT = (bc-stub $bc_log (list-ok $store_tpls) $store_tpls)
let del_page = (html-of (null | do $handler ((req GET "/import") | upsert query {deleted: "<b>Old</b>"})))
assert ($del_page | str contains "Deleted &lt;b&gt;Old&lt;/b&gt;.")

# Uppercase uuid: the signal key and error id are lowercase in both places.
let up_tpls = [(tpl AA-E5 Upper)]
$env.LILCOMMERCE_BC_CLIENT = (bc-stub $bc_log (list-ok $up_tpls) $up_tpls)
let up_page = (decoded (html-of (null | do $handler (req GET "/import"))))
assert ($up_page | str contains '{"slug_aae5":"upper"}')
assert ($up_page | str contains "data-bind:slug_aae5")
assert ($up_page | str contains 'id="import-error-aae5"')
assert not ($up_page | str contains "slug_AAE5")
$env.LILCOMMERCE_BC_CLIENT = (bc-stub $bc_log (list-ok $store_tpls) $store_tpls)

# POST imports: folder, settings off, pushed hash matching the pipeline.
let res = ({slug_aa02: "hero"} | to json | do $handler (req POST "/import/aa-02") | str join)
assert ($res | str contains "/w/hero") $res
let hero_meta = (open ($env.LILCOMMERCE_WIDGETS_DIR | path join hero widget.json))
assert equal $hero_meta.bigcommerce.template_uuid aa-02
assert equal $hero_meta.bigcommerce.storefront_api_query $HERO_QUERY
assert equal (.last settings.hero).meta.autopush false
let pushed_hero = (.last pushed.hero).meta
assert equal $pushed_hero.uuid aa-02
let files_hash = (payload-hash $hero_meta.name (open --raw ($env.LILCOMMERCE_WIDGETS_DIR | path join hero template.html))
  (open --raw ($env.LILCOMMERCE_WIDGETS_DIR | path join hero schema.json) | from json) $hero_meta.bigcommerce.storefront_api_query)
assert equal $pushed_hero.hash $files_hash
let hero_run = (pipeline run hero --mode auto --autopush=true --last-hash $pushed_hero.hash --last-uuid aa-02 --client $stub)
assert equal ($hero_run | where kind == push | length) 0 "imported widget re-pushed"
assert not ($hero_run | where kind == bc | first | get stale)

# Same uuid again (now managed): refused, nothing written.
let again = ({slug_aa02: "hero-again"} | to json | do $handler (req POST "/import/aa-02") | str join)
assert ($again | str contains 'id="import-error-aa02"')
assert ($again | str contains "Already imported as hero.")
assert not ($again | str contains "/w/hero-again")
assert not ($env.LILCOMMERCE_WIDGETS_DIR | path join hero-again | path exists)

# Bad slug: valid-slug's message on the row; no folder.
let bad = ({slug_aab1: "Bad Slug"} | to json | do $handler (req POST "/import/aa-b1") | str join)
assert ($bad | str contains 'id="import-error-aab1"')
assert ($bad | str contains "Use lowercase letters, digits and single hyphens only")
assert not ($env.LILCOMMERCE_WIDGETS_DIR | path join "Bad Slug" | path exists)

# Non-custom template: refused by uuid, nothing written.
let pp = ({slug_aaff: "ppbanner"} | to json | do $handler (req POST "/import/aa-ff") | str join)
assert ($pp | str contains 'id="import-error-aaff"') $pp
assert ($pp | str contains "Only custom widget templates can be imported.") $pp
assert not ($env.LILCOMMERCE_WIDGETS_DIR | path join ppbanner | path exists)
assert equal (.last settings.ppbanner) null
assert equal (.last pushed.ppbanner) null

# Malformed templates (null name, non-string template): refused before any write.
let bad_tpls = [(tpl aa-d1 x {name: null}) (tpl aa-d2 y {template: null}) (tpl aa-d3 z {schema: "nope"})]
$env.LILCOMMERCE_BC_CLIENT = (bc-stub $bc_log (list-ok $bad_tpls) $bad_tpls)
for c in [[aa-d1 aad1 nulln] [aa-d2 aad2 nullt] [aa-d3 aad3 strs]] {
  let out = ({($"slug_($c.1)"): $c.2} | to json | do $handler (req POST $"/import/($c.0)") | str join)
  assert ($out | str contains $"id=\"import-error-($c.1)\"") $out
  assert ($out | str contains "without a usable name, template or schema") $out
  assert not ($env.LILCOMMERCE_WIDGETS_DIR | path join $c.2 | path exists)
  assert equal (.last $"settings.($c.2)") null
  assert equal (.last $"pushed.($c.2)") null
}
$env.LILCOMMERCE_BC_CLIENT = (bc-stub $bc_log (list-ok $store_tpls) $store_tpls)

# Template gone from the store: the bc error on the row.
let gone = ({slug_dead00: "gone"} | to json | do $handler (req POST "/import/dead-00") | str join)
assert ($gone | str contains 'id="import-error-dead00"')
assert ($gone | str contains (bc explain 404 get))
assert not ($env.LILCOMMERCE_WIDGETS_DIR | path join gone | path exists)

# Cross-origin import is refused before anything runs.
let r = ({slug_aab2: "banner"} | to json | do $handler (req-h POST "/import/aa-b2" {origin: "https://evil.example"}) | metadata)
assert equal (status-of $r) 403
assert not ($env.LILCOMMERCE_WIDGETS_DIR | path join banner | path exists)

# Import never deletes (or writes) on the store.
assert not (open --raw $bc_log | lines | any {|l| $l | str starts-with "delete" })

# --- Route uuids must be hex and dashes: anything else is 404 before any client call ---
for path in ["/import/x'y" "/import/x'y/delete" "/import/AA-ZZ/delete"] {
  let calls = (open --raw $bc_log | lines | length)
  let r = ({slug_xy: "xy", confirm: "x"} | to json | do $handler (req POST $path) | metadata)
  assert equal (status-of $r) 404 $"POST ($path) should be 404"
  let r = (null | do $handler (req GET $path) | metadata)
  assert equal (status-of $r) 404 $"GET ($path) should be 404"
  assert equal (open --raw $bc_log | lines | length) $calls $"($path) reached the client"
}
# A store template with such a uuid gets no row (no href or @post built from it).
let weird = ($store_tpls | append (tpl "x'y" "Weird one"))
$env.LILCOMMERCE_BC_CLIENT = (bc-stub $bc_log (list-ok $weird) $weird)
let weird_page = (decoded (html-of (null | do $handler (req GET "/import"))))
assert not ($weird_page | str contains "Weird one")
assert not ($weird_page | str contains "x'y")

# --- Delete an unmanaged store template: GET/POST /import/:uuid/delete ---
const STORE_WARNING = "This deletes the template from BigCommerce. Any placed widgets that use it on storefront pages may stop rendering. BigCommerce does not say where it is used. This cannot be undone."
const CONFIRM_ERROR = "Type the template name exactly to confirm."
const ODD = "Bob's \"Hero\" <b>"
let del_tpls = [
  (tpl aa-01 card)
  (tpl aa-02 Hero)
  (tpl aa-03 Hero {storefront_api_query: $HERO_QUERY})
  (tpl aa-0dd $ODD)
  (tpl aa-04 Banner)
  (tpl aa-ff "PP banner" {kind: "pp-homepage-fullbanner"})
]
$env.LILCOMMERCE_BC_CLIENT = (bc-stub $bc_log (list-ok $del_tpls) $del_tpls)
def deletes [log: string] { open --raw $log | lines | where ($it | str starts-with "delete") }
def del-post [handler: closure, uuid: string, signals: record] {
  $signals | to json | do $handler (req POST $"/import/($uuid)/delete") | str join
}

# The Import row links here.
assert ((decoded (html-of (null | do $handler (req GET "/import")))) | str contains 'href="/import/aa-03/delete"')

# GET: details, warning, Datastar-guarded button; never deletes.
let r = (null | do $handler (req GET "/import/aa-03/delete") | metadata)
assert equal (status-of $r) null
let conf = (decoded (html-of (null | do $handler (req GET "/import/aa-03/delete"))))
for s in [
  "Hero" "aa-03" $STORE_WARNING "Uses a Storefront GraphQL query."
  'data-bind:confirm' 'data-attr:disabled="$confirm !== $expected"' '{"confirm":"","expected":"Hero"}'
  "@post('/import/aa-03/delete')" 'id="confirm-error"' 'href="/import"' "Cancel" "Delete permanently"
] {
  assert ($conf | str contains $s) $"confirm page lacks ($s)"
}
assert not ($conf | str contains "Store is live")
# A name with quotes and markup is only ever escaped text / JSON inside an escaped attribute.
let odd_raw = (html-of (null | do $handler (req GET "/import/aa-0dd/delete")))
assert not ($odd_raw | str contains "<b>")
assert not ($odd_raw | str contains "Bob's")
assert ($odd_raw | str contains "Bob&#x27;s &quot;Hero&quot; &lt;b&gt;")
assert ((decoded $odd_raw) | str contains r#'{"confirm":"","expected":"Bob's \"Hero\" &lt;b&gt;"}'#)
assert ((decoded $odd_raw) | str contains 'data-attr:disabled="$confirm !== $expected"')
assert equal (deletes $bc_log) [] "GET deleted"

# Store live: deletes stay possible, with an extra warning.
$env.LILCOMMERCE_STORE_LIVE = "true"
let live_conf = (decoded (html-of (null | do $handler (req GET "/import/aa-03/delete"))))
assert ($live_conf | str contains "Store is live")
assert ($live_conf | str contains "data-bind:confirm")
$env.LILCOMMERCE_STORE_LIVE = "false"

# GET refusals: unknown -> 404; managed -> refusal, no form; non-custom -> 404.
let r = (null | do $handler (req GET "/import/dead-00/delete") | metadata)
assert equal (status-of $r) 404
assert ((decoded (html-of (null | do $handler (req GET "/import/dead-00/delete")))) | str contains (bc explain 404 get))
let managed_conf = (decoded (html-of (null | do $handler (req GET "/import/aa-01/delete"))))
assert ($managed_conf | str contains "Delete it from the widget list instead")
assert not ($managed_conf | str contains "data-bind:confirm")
let r = (null | do $handler (req GET "/import/aa-ff/delete") | metadata)
assert equal (status-of $r) 404
assert not ((html-of (null | do $handler (req GET "/import/aa-ff/delete"))) | str contains "data-bind:confirm")
assert equal (deletes $bc_log) [] "GET refusal deleted"

# POST without an exact match: inline error, no delete.
for sig in [{confirm: "Hero "} {confirm: "hero"} {confirm: " Hero"} {} {confirm: 42} {confirm: null}] {
  let out = (del-post $handler aa-03 $sig)
  assert ($out | str contains 'id="confirm-error"') $"($sig | to nuon): ($out)"
  assert ($out | str contains $CONFIRM_ERROR) $"($sig | to nuon): ($out)"
  assert not ($out | str contains "/import?deleted")
}
# The client-side `expected` signal is not trusted.
assert ((del-post $handler aa-03 {confirm: "x", expected: "x"}) | str contains $CONFIRM_ERROR)
assert equal (deletes $bc_log) [] "mismatched confirm deleted"

# Managed (card, and Hero imported above): refused.
let out = (del-post $handler aa-01 {confirm: "card"})
assert ($out | str contains 'id="confirm-error"')
assert ($out | str contains "Delete it from the widget list instead")
assert ((del-post $handler aa-02 {confirm: "Hero"}) | str contains "Delete it from the widget list instead")
# Non-custom kind and unknown uuid: refused.
let out = (del-post $handler aa-ff {confirm: "PP banner"})
assert ($out | str contains 'id="confirm-error"')
assert not ($out | str contains "/import?deleted")
let out = (del-post $handler dead-00 {confirm: "Gone"})
assert ($out | str contains (bc explain 404 get))
assert equal (deletes $bc_log) [] "refused POST deleted"

# Cross-origin: 403 before anything runs.
let r = ({confirm: "Hero"} | to json | do $handler (req-h POST "/import/aa-03/delete" {origin: "https://evil.example"}) | metadata)
assert equal (status-of $r) 403
assert equal (deletes $bc_log) [] "cross-origin deleted"

# Exact match: one delete, redirect with the name url-encoded.
let out = (del-post $handler aa-03 {confirm: "Hero"})
assert ($out | str contains "/import?deleted=Hero'") $out
assert equal (deletes $bc_log) ["delete aa-03"]
let out = (del-post $handler aa-0dd {confirm: $ODD})
assert ($out | str contains "/import?deleted=Bob%27s+%22Hero%22+%3Cb%3E'") $out
assert equal (deletes $bc_log | length) 2

# Delete failure: inline error, no redirect.
$env.LILCOMMERCE_BC_CLIENT = (bc-stub $bc_log (list-ok $del_tpls) $del_tpls --delete-status 500)
let out = (del-post $handler aa-04 {confirm: "Banner"})
assert ($out | str contains 'id="confirm-error"')
assert ($out | str contains (bc explain 500 delete))
assert not ($out | str contains "/import?deleted")
# 404 on delete: it was already gone, which counts as success.
$env.LILCOMMERCE_BC_CLIENT = (bc-stub $bc_log (list-ok $del_tpls) $del_tpls --delete-status 404)
use admin.nu
assert equal (admin delete-store aa-04 Banner) {ok: true, error: null, name: "Banner", note: "It was already gone."}
let out = (del-post $handler aa-04 {confirm: "Banner"})
assert ($out | str contains "/import?deleted=Banner&note=It+was+already+gone.'") $out
let noted_page = (html-of (null | do $handler ((req GET "/import") | upsert query {deleted: "Banner", note: "It was already gone."})))
assert ($noted_page | str contains "Deleted Banner. It was already gone.")

# Uuid case cannot bypass the managed check (the route accepts any case).
$env.LILCOMMERCE_BC_CLIENT = (bc-stub $bc_log (list-ok $del_tpls) $del_tpls)
let before_deletes = (deletes $bc_log)
let out = (del-post $handler AA-01 {confirm: "card"})
assert ($out | str contains "Delete it from the widget list instead") $out
assert not ($out | str contains "/import?deleted")
let upper_conf = (decoded (html-of (null | do $handler (req GET "/import/AA-01/delete"))))
assert ($upper_conf | str contains "Delete it from the widget list instead")
assert not ($upper_conf | str contains "data-bind:confirm")
assert equal (deletes $bc_log) $before_deletes "uppercase managed uuid deleted"
# An unmanaged template reached by an uppercase uuid: page and delete use the canonical uuid.
let upper_b = (decoded (html-of (null | do $handler (req GET "/import/AA-04/delete"))))
assert ($upper_b | str contains "@post('/import/aa-04/delete')")
let out = (del-post $handler AA-04 {confirm: "Banner"})
assert ($out | str contains "/import?deleted=Banner'") $out
assert equal (deletes $bc_log | last) "delete aa-04"
# Import: an uppercase uuid of an already-managed template is refused, nothing written.
let again_upper = ({slug_aa02: "hero-upper"} | to json | do $handler (req POST "/import/AA-02") | str join)
assert ($again_upper | str contains "Already imported as hero.") $again_upper
assert not ($env.LILCOMMERCE_WIDGETS_DIR | path join hero-upper | path exists)

# --- Delete a local widget: GET/POST /w/:slug/delete ---
const LOCAL_NOTE = "Deleting the folder removes local files; if they were committed you can restore them from git."
const LOCAL_CONFIRM_ERROR = "Type the widget slug exactly to confirm."
$env.LILCOMMERCE_BC_CLIENT = (bc-stub $bc_log (list-ok $del_tpls) $del_tpls)
$env.LILCOMMERCE_STORE_LIVE = "false"
let wdir = $env.LILCOMMERCE_WIDGETS_DIR
let card_dir = ($wdir | path join card)
def local-post [handler: closure, slug: string, signals: record] {
  $signals | to json | do $handler (req POST $"/w/($slug)/delete") | str join
}
def recreate-card [] {
  assert equal (widget scaffold card "Card").ok true
  widget set-uuid card aa-01
}
assert equal (open ($card_dir | path join widget.json)).bigcommerce.template_uuid aa-01

# The index links each widget's delete page.
assert ((html-of (null | do $handler (req GET "/"))) | str contains 'href="/w/card/delete"')

# GET: details, git note, store checkbox (card has a uuid) revealing the store warning.
let before_deletes = (deletes $bc_log)
let r = (null | do $handler (req GET "/w/card/delete") | metadata)
assert equal (status-of $r) null
let lconf = (decoded (html-of (null | do $handler (req GET "/w/card/delete"))))
for s in [
  "Card" "<code>card</code>" $card_dir "aa-01" $LOCAL_NOTE
  "Also delete the template from BigCommerce" 'data-bind:also_store' 'data-show="$also_store"' $STORE_WARNING
  'data-bind:confirm' 'data-attr:disabled="$confirm !== $expected"' '{"confirm":"","expected":"card","also_store":false}'
  "@post('/w/card/delete')" 'id="confirm-error"' "Cancel" "Delete permanently"
] {
  assert ($lconf | str contains $s) $"local confirm page lacks ($s)"
}
assert equal ($lconf | parse --regex '<a href="(?<h>[^"]*)"[^>]*>Cancel' | get h | first) "/" "local Cancel links to the list"
assert not ($lconf | str contains "Store is live")
# Store live: the store option carries the live warning too.
$env.LILCOMMERCE_STORE_LIVE = "true"
let lconf_live = (decoded (html-of (null | do $handler (req GET "/w/card/delete"))))
assert ($lconf_live | str contains "Store is live")
assert ($lconf_live | str contains "data-bind:confirm")
# No uuid: no checkbox, no store warning, no also_store signal (even when live).
let qconf = (decoded (html-of (null | do $handler (req GET "/w/qnote/delete"))))
assert ($qconf | str contains "not pushed")
assert ($qconf | str contains $LOCAL_NOTE)
assert ($qconf | str contains '{"confirm":"","expected":"qnote"}')
for s in ["also_store" $STORE_WARNING "Store is live" "Also delete the template"] {
  assert not ($qconf | str contains $s) $"no-uuid confirm page has ($s)"
}
$env.LILCOMMERCE_STORE_LIVE = "false"
# Unknown or malformed slugs: 404.
mkdir ($wdir | path join .hid)
{name: "Hidden"} | save ($wdir | path join .hid widget.json)
for path in ["/w/nope/delete" "/w/..%2F/delete" "/w/.hid/delete" "/w/Card/delete" "/w/../delete"] {
  let r = (null | do $handler (req GET $path) | metadata)
  assert equal (status-of $r) 404 $"GET ($path) should be 404"
}
assert ((decoded (html-of (null | do $handler (req GET "/w/nope/delete")))) | str contains "Widget 'nope' not found in widgets/")
# The widget page itself still renders (route order).
assert ((decoded (html-of (null | do $handler (req GET "/w/card")))) | str contains "data-init=\"@get('/w/card/stream')\"")
assert equal (deletes $bc_log) $before_deletes "GET deleted on the store"
assert ($card_dir | path exists)

# POST without an exact slug: inline error, nothing removed or deleted.
for sig in [
  {confirm: "Card"} {confirm: "card "} {confirm: " card"} {confirm: "CARD"} {} {confirm: 42} {confirm: null}
  {confirm: "x", expected: "x"} {confirm: "Card", also_store: true}
] {
  let out = (local-post $handler card $sig)
  assert ($out | str contains 'id="confirm-error"') $"($sig | to nuon): ($out)"
  assert ($out | str contains $LOCAL_CONFIRM_ERROR) $"($sig | to nuon): ($out)"
  assert not ($out | str contains "/?deleted")
}
assert ($card_dir | path exists)
assert equal (deletes $bc_log) $before_deletes "mismatched local confirm deleted on the store"
# Malformed slugs: 404 before anything runs; nothing outside widgets/<slug> goes.
for slug in ["..%2F" ".hid" ".." "Card"] {
  let r = ({confirm: $slug, also_store: true} | to json | do $handler (req POST $"/w/($slug)/delete") | metadata)
  assert equal (status-of $r) 404 $"POST /w/($slug)/delete should be 404"
}
assert ($wdir | path join .hid | path exists)
assert ($wdir | path exists)
# A well-formed slug with no folder: error, nothing deleted.
let out = (local-post $handler nope {confirm: "nope", also_store: true})
assert ((decoded $out) | str contains "Widget 'nope' not found in widgets/") $out
assert not ($out | str contains "/?deleted")
assert equal (deletes $bc_log) $before_deletes "missing-folder POST deleted on the store"
# Cross-origin: 403, folder kept.
let r = ({confirm: "card", also_store: true} | to json | do $handler (req-h POST "/w/card/delete" {origin: "https://evil.example"}) | metadata)
assert equal (status-of $r) 403
assert ($card_dir | path exists)
assert equal (deletes $bc_log) $before_deletes "cross-origin local delete deleted on the store"

# also_store + store delete failing (500): folder kept, error shown.
$env.LILCOMMERCE_BC_CLIENT = (bc-stub $bc_log (list-ok $del_tpls) $del_tpls --delete-status 500)
let out = (local-post $handler card {confirm: "card", also_store: true})
assert ($out | str contains 'id="confirm-error"') $out
assert ($out | str contains (bc explain 500 delete)) $out
assert not ($out | str contains "/?deleted")
assert ($card_dir | path exists)
assert equal (deletes $bc_log | last) "delete aa-01"

# also_store + store delete ok but the folder cannot be removed: the error says the template is gone.
$env.LILCOMMERCE_BC_CLIENT = (
  bc-stub $bc_log (list-ok $del_tpls) $del_tpls
  | merge {delete: {|uuid|
    ^chmod 555 $wdir
    {ok: true, status: 204, data: null, error: ""}
  }}
)
let out = (local-post $handler card {confirm: "card", also_store: true})
^chmod 755 $wdir
assert ($out | str contains 'id="confirm-error"') $out
assert ($out | str contains "BigCommerce template was already deleted") $out
assert ($out | str contains "re-create") $out
assert ($card_dir | path exists)
# rm emptied the folder before failing on the directory itself: put it back.
rm --recursive --force $card_dir
recreate-card

# Exact slug, also_store false: folder gone, no store call, slug state reset.
$env.LILCOMMERCE_BC_CLIENT = (bc-stub $bc_log (list-ok $del_tpls) $del_tpls)
{autopush: false} | to json | do $handler (req POST "/w/card/autopush") | ignore
null | .append pushed.card --meta {hash: "h", uuid: "aa-01"} --ttl "last:10" | ignore
let before_deletes = (deletes $bc_log)
let out = (local-post $handler card {confirm: "card", also_store: false})
assert ($out | str contains "/?deleted=Card'") $out
assert not ($card_dir | path exists)
assert equal (deletes $bc_log) $before_deletes "also_store false deleted on the store"
assert equal (.last settings.card).meta.autopush true
assert equal ((.last pushed.card) | get --optional meta | default {}) {}
assert ($wdir | path join qnote | path exists)
# The index shows the notice, escaped.
let deleted_index = (html-of (null | do $handler ((req GET "/") | upsert query {deleted: "<b>Card</b>"})))
assert ($deleted_index | str contains "Deleted &lt;b&gt;Card&lt;/b&gt;.")
assert not ($deleted_index | str contains "<b>Card")
assert ((html-of (null | do $handler ((req GET "/") | upsert query {deleted: "Card"}))) | str contains "Deleted Card.")
assert not ((html-of (null | do $handler (req GET "/"))) | str contains "Deleted ")
# The vanished widget's page is now the missing page.
let r = (null | do $handler (req GET "/w/card") | metadata)
assert equal (status-of $r) 404

# also_store must be boolean true: anything else leaves the store alone.
for v in ["true" 1 null "yes"] {
  recreate-card
  let before_deletes = (deletes $bc_log)
  let out = (local-post $handler card {confirm: "card", also_store: $v})
  assert ($out | str contains "/?deleted=Card'") $"($v | to nuon): ($out)"
  assert not ($card_dir | path exists)
  assert equal (deletes $bc_log) $before_deletes $"also_store ($v | to nuon) deleted on the store"
}

# also_store true: the store delete runs first, while the folder still exists.
let order_log = $"($dir)/order.log"
$env.LILCOMMERCE_BC_CLIENT = (
  bc-stub $bc_log (list-ok $del_tpls) $del_tpls
  | merge {delete: {|uuid|
    $"delete ($uuid) folder=($card_dir | path exists)\n" | save --append $order_log
    {ok: true, status: 204, data: null, error: ""}
  }}
)
recreate-card
let out = (local-post $handler card {confirm: "card", also_store: true})
assert ($out | str contains "/?deleted=Card'") $out
assert not ($card_dir | path exists)
assert equal (open --raw $order_log | lines) ["delete aa-01 folder=true"]

# Store delete 404 (already gone): the folder is still removed.
$env.LILCOMMERCE_BC_CLIENT = (bc-stub $bc_log (list-ok $del_tpls) $del_tpls --delete-status 404)
recreate-card
let out = (local-post $handler card {confirm: "card", also_store: true})
assert ($out | str contains "/?deleted=Card'") $out
assert not ($card_dir | path exists)
assert equal (deletes $bc_log | last) "delete aa-01"

# An invalid uuid in widget.json: no checkbox; also_store refused, folder kept.
$env.LILCOMMERCE_BC_CLIENT = (bc-stub $bc_log (list-ok $del_tpls) $del_tpls)
recreate-card
widget set-uuid card "x'y"
let bad_conf = (html-of (null | do $handler (req GET "/w/card/delete")))
assert not ($bad_conf | str contains "also_store")
let before_deletes = (deletes $bc_log)
let out = (local-post $handler card {confirm: "card", also_store: true})
assert ($out | str contains 'id="confirm-error"') $out
assert not ($out | str contains "/?deleted")
assert ($card_dir | path exists)
assert equal (deletes $bc_log) $before_deletes "invalid uuid deleted on the store"

# Another local widget using the same template: also_store refused, folder kept.
widget set-uuid card aa-01
assert equal (widget scaffold card-copy "Card copy").ok true
widget set-uuid card-copy AA-01
let out = (local-post $handler card {confirm: "card", also_store: true})
assert ($out | str contains "widgets/card-copy also uses this template") $out
assert ($card_dir | path exists)
assert equal (deletes $bc_log) $before_deletes "shared uuid deleted on the store"
# Without the store option the folder goes; card-copy is untouched.
let out = (local-post $handler card {confirm: "card", also_store: false})
assert ($out | str contains "/?deleted=Card'") $out
assert not ($card_dir | path exists)
assert ($wdir | path join card-copy | path exists)

# A symlinked widget folder: refused before any store call; the target is untouched.
let outside = ($dir | path join outside)
mkdir $outside
{name: "Linked", bigcommerce: {template_uuid: "aa-04"}} | save ($outside | path join widget.json)
^ln -s $outside ($wdir | path join linked)
let out = (local-post $handler linked {confirm: "linked", also_store: true})
assert ($out | str contains 'id="confirm-error"') $out
assert not ($out | str contains "/?deleted")
assert ($outside | path join widget.json | path exists)
assert equal (deletes $bc_log) $before_deletes "symlinked widget deleted on the store"
rm ($wdir | path join linked)

# No uuid with also_store true: the folder goes, no store call.
let out = (local-post $handler qnote {confirm: "qnote", also_store: true})
assert ($out | str contains "/?deleted=Q+Note'") $out
assert not ($wdir | path join qnote | path exists)
assert equal (deletes $bc_log) $before_deletes "no-uuid widget deleted on the store"
assert ($wdir | path join .hid | path exists)
hide-env LILCOMMERCE_BC_CLIENT

rm -rf $dir
# --- Pico is served locally from LILCOMMERCE_PICO_CSS (no CDN at runtime) ---
let pico_file = (mktemp -d | path join "pico-test.min.css")
":root{--pico-test:1}" | save $pico_file
$env.LILCOMMERCE_PICO_CSS = $pico_file
let pico_meta = (null | do $handler (req GET "/static/pico.min.css") | metadata)
assert ($pico_meta.content_type | str starts-with "text/css")
let pico = (null | do $handler (req GET "/static/pico.min.css") | into string)
assert equal $pico ":root{--pico-test:1}"
hide-env LILCOMMERCE_PICO_CSS
let r = (null | do $handler (req GET "/static/pico.min.css") | metadata)
assert equal (status-of $r) 404

print "serve.test.nu: ok"
