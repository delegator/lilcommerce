use std/assert
use widget.nu
use bc.nu
use pipeline.nu *

let dir = (mktemp -d)
$env.LILCOMMERCE_WIDGETS_DIR = $"($dir)/widgets"
hide-env --ignore-errors LILCOMMERCE_STORE_LIVE

const CHECK_REASON = "Check has errors — fix them to push."
const AUTO_REASON = "Auto-push is off."
const LIVE_REASON = "Store is marked live (LILCOMMERCE_STORE_LIVE) — use Publish version."

def ok-resp [uuid: string, ver: string] {
  {ok: true, status: 200, data: {uuid: $uuid, current_version_uuid: $ver}, error: ""}
}

# Stub client. Each call appends a JSON line to $log; responses are canned.
def stub [log: string, --create: record, --update: record, --preview: record] {
  let c = ($create | default (ok-resp "new-uuid" "v-create"))
  let u = ($update | default (ok-resp "old-uuid" "v-update"))
  let p = ($preview | default {ok: true, status: 200, data: "<p>bc</p>", error: ""})
  {
    create: {|name, template, schema, query|
      ({call: create, name: $name, query: $query} | to json --raw) + "\n" | save --append $log
      $c
    }
    update: {|uuid, name, template, schema, new_version, query|
      ({call: update, uuid: $uuid, new_version: $new_version, query: $query} | to json --raw) + "\n" | save --append $log
      $u
    }
    preview: {|uuid, config|
      ({call: preview, uuid: $uuid} | to json --raw) + "\n" | save --append $log
      $p
    }
  }
}

def calls [log: string] {
  if ($log | path exists) { open --raw $log | lines | each {|l| $l | from json } } else { [] }
}

def fresh [slug: string] {
  let s = (widget scaffold $slug "Test")
  assert equal $s.ok true
}

def wfile [slug: string, file: string] { $env.LILCOMMERCE_WIDGETS_DIR | path join $slug $file }

def uuid-of [slug: string] { (open (wfile $slug widget.json)).bigcommerce.template_uuid }

def ev [events: list, kind: string] { $events | where kind == $kind | first }

# --- open: no push, check local bc, stale ---
fresh "w-open"
widget set-uuid "w-open" "old-uuid"
let log = $"($dir)/open.log"
let e = (pipeline run "w-open" --mode open --autopush=true --client (stub $log))
assert equal ($e | get kind) [check local bc]
assert equal (calls $log | where call in [create update] | length) 0
assert equal (ev $e check).ok true
assert ((ev $e local).html | str contains "First card")
assert equal (ev $e local).error null
assert equal (ev $e bc).stale true
assert equal (ev $e bc).html "<p>bc</p>"
assert equal (calls $log | where call == preview | first).uuid "old-uuid"

# --- auto, clean, null uuid -> create ---
fresh "w-new"
let log = $"($dir)/new.log"
let e = (pipeline run "w-new" --mode auto --autopush=true --client (stub $log))
assert equal ($e | get kind) [check local push bc]
let p = (ev $e push)
assert equal $p.result ok
assert equal $p.op create
assert equal $p.template_uuid "new-uuid"
assert equal $p.version_uuid "v-create"
assert equal ($p.at | describe) datetime
assert equal (calls $log | where call == create | length) 1
assert equal (calls $log | where call == create | first).name "Test"
assert equal (calls $log | where call == update | length) 0
assert equal (uuid-of "w-new") "new-uuid"
assert equal (ev $e bc).stale false
assert equal (calls $log | where call == preview | first).uuid "new-uuid"

# --- auto, existing uuid -> update without new version ---
let log = $"($dir)/upd.log"
let e = (pipeline run "w-new" --mode auto --autopush=true --client (stub $log))
let p = (ev $e push)
assert equal $p.result ok
assert equal $p.op update
assert equal (calls $log | where call == update | first).new_version false
assert equal (calls $log | where call == update | first).uuid "new-uuid"

# --- auto-push off ---
let log = $"($dir)/off.log"
let e = (pipeline run "w-new" --mode auto --autopush=false --client (stub $log))
let p = (ev $e push)
assert equal $p.result skipped
assert equal $p.reason $AUTO_REASON
assert equal $p.op null
assert equal (calls $log | where call in [create update] | length) 0
assert equal (ev $e bc).stale true

# --- forced push ignores autopush ---
let log = $"($dir)/forced.log"
let e = (pipeline run "w-new" --mode push --autopush=false --client (stub $log))
assert equal (ev $e push).result ok
assert equal (calls $log | where call == update | length) 1
let forced_hash = (ev $e push).payload_hash
assert equal ($forced_hash | describe) string

# --- payload hash: an auto run whose payload was already pushed does not push again ---
# (after a create, set-uuid rewrites widget.json and the watcher fires a second auto run)
let log = $"($dir)/same-hash.log"
let e = (pipeline run "w-new" --mode auto --autopush=true --last-hash $forced_hash --last-uuid "new-uuid" --client (stub $log))
assert equal ($e | get kind) [check local bc]
assert equal (calls $log | where call in [create update] | length) 0
assert equal (calls $log | where call == preview | first).uuid "new-uuid"
# The store already has this payload: the BigCommerce pane is not stale.
assert equal (ev $e bc).stale false
let e = (pipeline run "w-new" --mode open --last-hash $forced_hash --last-uuid "new-uuid" --client (stub $"($dir)/open-fresh.log"))
assert equal (ev $e bc).stale false
# ...but it is stale when the last push went to another template or another payload.
let e = (pipeline run "w-new" --mode open --last-hash $forced_hash --last-uuid "other-uuid" --client (stub $"($dir)/open-stale1.log"))
assert equal (ev $e bc).stale true
let e = (pipeline run "w-new" --mode open --last-hash "not-the-hash" --last-uuid "new-uuid" --client (stub $"($dir)/open-stale2.log"))
assert equal (ev $e bc).stale true
let e = (pipeline run "w-new" --mode open --client (stub $"($dir)/open-stale3.log"))
assert equal (ev $e bc).stale true
# Same payload but widget.json now names a different template: push again.
let log = $"($dir)/same-hash-other-uuid.log"
let e = (pipeline run "w-new" --mode auto --autopush=true --last-hash $forced_hash --last-uuid "other-uuid" --client (stub $log))
assert equal (calls $log | where call == update | length) 1
assert equal (calls $log | where call == update | first).uuid "new-uuid"
assert equal (ev $e push).result ok
# Without a last uuid, a matching hash alone does not skip.
let log = $"($dir)/same-hash-no-uuid.log"
let e = (pipeline run "w-new" --mode auto --autopush=true --last-hash $forced_hash --client (stub $log))
assert equal (calls $log | where call == update | length) 1
# A different payload pushes and reports its hash.
let log = $"($dir)/other-hash.log"
let e = (pipeline run "w-new" --mode auto --autopush=true --last-hash "not-the-hash" --client (stub $log))
assert equal (calls $log | where call == update | length) 1
assert equal (ev $e push).payload_hash $forced_hash
# Explicit push/publish always push, even with a matching hash.
let log = $"($dir)/forced-hash.log"
let e = (pipeline run "w-new" --mode push --autopush=true --last-hash $forced_hash --client (stub $log))
assert equal (calls $log | where call == update | length) 1
assert equal (ev $e push).result ok
# Changing the template changes the hash.
"<p>changed</p>\n" | save --append (wfile "w-new" template.html)
let log = $"($dir)/changed-hash.log"
let e = (pipeline run "w-new" --mode auto --autopush=true --last-hash $forced_hash --client (stub $log))
assert equal (calls $log | where call == update | length) 1
assert not ((ev $e push).payload_hash == $forced_hash)
# Non-ok push events carry payload_hash null.
let e = (pipeline run "w-new" --mode auto --autopush=false --client (stub $"($dir)/off2.log"))
assert equal (ev $e push).payload_hash null

# --- invalid config JSON blocks push (Review Focus 1) ---
fresh "w-bad"
'{"a":' | save --force (wfile "w-bad" config.json)
let log = $"($dir)/bad.log"
let e = (pipeline run "w-bad" --mode auto --autopush=true --client (stub $log))
let c = (ev $e check)
assert equal $c.ok false
assert (($c.issues | where level == error and file == "config.json" | length) >= 1)
assert (($c.issues | where file == "config.json" | get message | str join " ") =~ "not valid JSON")
let p = (ev $e push)
assert equal $p.result skipped
assert equal $p.reason $CHECK_REASON
assert equal (calls $log | where call in [create update] | length) 0
# no uuid and nothing pushed: bc pane says so, no preview call
assert equal (calls $log | where call == preview | length) 0
assert equal (ev $e bc).stale true
assert ((ev $e bc).error != null)

# --- invalid schema JSON -> error issue naming schema.json ---
fresh "w-bads"
'[' | save --force (wfile "w-bads" schema.json)
let e = (pipeline run "w-bads" --mode open --client (stub $"($dir)/bads.log"))
assert equal (ev $e check).ok false
assert (((ev $e check).issues | where file == "schema.json" and level == error | length) >= 1)

# --- empty config is fine to push (ruling) ---
fresh "w-empty"
'{}' | save --force (wfile "w-empty" config.json)
let log = $"($dir)/empty.log"
let e = (pipeline run "w-empty" --mode auto --autopush=true --client (stub $log))
assert equal (ev $e check).ok true
assert equal (ev $e push).result ok

# --- missing file -> check error for that file ---
fresh "w-notpl"
rm (wfile "w-notpl" template.html)
let e = (pipeline run "w-notpl" --mode auto --autopush=true --client (stub $"($dir)/notpl.log"))
assert equal (ev $e check).ok false
assert (((ev $e check).issues | where file == "template.html" and level == error | length) >= 1)
assert equal (ev $e push).result skipped

# --- store live ---
$env.LILCOMMERCE_STORE_LIVE = "true"
let log = $"($dir)/live.log"
let e = (pipeline run "w-new" --mode auto --autopush=true --client (stub $log))
assert equal (ev $e push).result skipped
assert equal (ev $e push).reason $LIVE_REASON
let e = (pipeline run "w-new" --mode push --autopush=true --client (stub $log))
assert equal (ev $e push).result skipped
assert equal (ev $e push).reason $LIVE_REASON
assert equal (calls $log | where call in [create update] | length) 0
# Live wins over auto-push off: the reason names the live store.
let e = (pipeline run "w-new" --mode auto --autopush=false --client (stub $log))
assert equal (ev $e push).result skipped
assert equal (ev $e push).reason $LIVE_REASON
# Truthy spellings count as live.
for v in ["TRUE" "1" "yes" "Yes"] {
  $env.LILCOMMERCE_STORE_LIVE = $v
  let e = (pipeline run "w-new" --mode push --autopush=true --client (stub $log))
  assert equal (ev $e push).reason $LIVE_REASON $"LILCOMMERCE_STORE_LIVE=($v) should be live"
}
$env.LILCOMMERCE_STORE_LIVE = "true"
let e = (pipeline run "w-new" --mode publish --autopush=false --client (stub $log))
let p = (ev $e push)
assert equal $p.result ok
assert equal $p.op publish
assert equal $p.version_uuid "v-update"
let u = (calls $log | where call == update)
assert equal ($u | length) 1
assert equal $u.0.new_version true
hide-env LILCOMMERCE_STORE_LIVE

# --- publish with null uuid -> create ---
fresh "w-pub"
let log = $"($dir)/pub.log"
let e = (pipeline run "w-pub" --mode publish --client (stub $log))
assert equal (ev $e push).op create
assert equal (calls $log | where call == create | length) 1
assert equal (uuid-of "w-pub") "new-uuid"

# --- update 404 -> create, uuid rewritten (Review Focus 2) ---
fresh "w-404"
widget set-uuid "w-404" "gone-uuid"
let log = $"($dir)/404.log"
let e = (pipeline run "w-404" --mode push --client (stub $log --update {ok: false, status: 404, data: null, error: "Not Found"} --create (ok-resp "fresh-uuid" "v9")))
let p = (ev $e push)
assert equal $p.result ok
assert equal $p.op create
assert equal $p.detail "Template was missing in BigCommerce; created a new one."
assert equal $p.template_uuid "fresh-uuid"
assert equal (uuid-of "w-404") "fresh-uuid"
assert equal (calls $log | get call) [update create preview]

# --- update 503 -> failed, detail explained, local still rendered (Review Focus 5) ---
let log = $"($dir)/503.log"
let e = (pipeline run "w-404" --mode push --client (stub $log --update {ok: false, status: 503, data: null, error: "Service Unavailable"}))
let p = (ev $e push)
assert equal $p.result failed
assert equal $p.op update
assert equal $p.status 503
assert equal $p.detail (bc explain 503 update)
assert equal $p.bc_error "Service Unavailable"
assert ((ev $e local).html | str contains "First card")
assert equal (ev $e bc).stale true
assert equal (uuid-of "w-404") "fresh-uuid"

# --- 401 -> detail is pinned explain text, BC text in bc_error ---
let e = (pipeline run "w-404" --mode push --client (stub $"($dir)/401.log" --update {ok: false, status: 401, data: null, error: "Unauthorized token"}))
let p = (ev $e push)
assert equal $p.detail (bc explain 401 update)
assert equal $p.bc_error "Unauthorized token"

# --- create fails -> failed, uuid untouched ---
fresh "w-cfail"
let e = (pipeline run "w-cfail" --mode push --client (stub $"($dir)/cfail.log" --create {ok: false, status: 422, data: null, error: "schema invalid"}))
let p = (ev $e push)
assert equal $p.result failed
assert equal $p.op create
assert equal $p.detail (bc explain 422 create)
assert equal (uuid-of "w-cfail") null

# --- preview failure -> bc error ---
let e = (pipeline run "w-404" --mode open --client (stub $"($dir)/pf.log" --preview {ok: false, status: 502, data: null, error: (bc explain 502 preview)}))
assert equal (ev $e bc).html null
assert equal (ev $e bc).error (bc explain 502 preview)

# --- checker crash -> check error + local error, no throw ---
let crash = $"($dir)/crash.mjs"
'process.stderr.write("boom: kaput\nmore\n"); process.exitCode = 3;' | save $crash
let log = $"($dir)/crash.log"
let e = (pipeline run "w-404" --mode auto --autopush=true --checker $crash --client (stub $log))
let c = (ev $e check)
assert equal $c.ok false
assert equal ($c.issues | length) 1
assert equal $c.issues.0.level error
assert equal $c.issues.0.file "template.html"
assert equal $c.issues.0.where "checker"
assert ($c.issues.0.message | str contains "boom: kaput")
assert equal $c.issues.0.fix "Report this bug; the local checker crashed"
assert equal $c.issues.0.help "handlebars#syntax"
assert ((ev $e local).error != null)
assert equal (ev $e local).html null
assert equal (ev $e push).result skipped
# A Node crash shows its Error line, not the first line of the stack dump.
let crash2 = $"($dir)/crash2.mjs"
'process.stderr.write("node:internal/modules/esm/resolve:873\n  throw new ERR_MODULE_NOT_FOUND(packageName);\n        ^\n\nError [ERR_MODULE_NOT_FOUND]: Cannot find package 'handlebars'\n    at packageResolve (node:internal)\n\nNode.js v24.0.0\n"); process.exitCode = 1;' | save $crash2
let e = (pipeline run "w-404" --mode open --checker $crash2 --client (stub $"($dir)/crash2.log"))
let msg = (ev $e check).issues.0.message
assert ($msg | str contains "Error [ERR_MODULE_NOT_FOUND]: Cannot find package 'handlebars'") $msg
let junk = $"($dir)/junk.mjs"
'process.stdout.write("not json")' | save $junk
let e = (pipeline run "w-404" --mode open --checker $junk --client (stub $"($dir)/junk.log"))
assert equal (ev $e check).ok false
assert equal (ev $e check).issues.0.where "checker"

# --- missing slug (Review Focus 4) ---
let log = $"($dir)/miss.log"
let e = (pipeline run "nope" --mode auto --autopush=true --client (stub $log))
assert equal ($e | length) 1
assert equal $e.0.kind missing
assert equal $e.0.message "Widget 'nope' not found in widgets/"
assert equal (calls $log | length) 0

# --- widget.json that is valid JSON but not a record: no throw (ruling) ---
fresh "w-arr"
"[1]" | save --force (wfile "w-arr" widget.json)
let log = $"($dir)/arr.log"
let e = (pipeline run "w-arr" --mode auto --autopush=true --client (stub $log))
assert equal (ev $e check).ok false
assert equal (ev $e check).issues.0.file "widget.json"
assert equal (ev $e push).result skipped
assert equal (ev $e push).template_uuid null

# --- template_uuid that is not a string is treated as null ---
fresh "w-numid"
'{"name": "N", "bigcommerce": {"template_uuid": 5}}' | save --force (wfile "w-numid" widget.json)
let log = $"($dir)/numid.log"
let e = (pipeline run "w-numid" --mode open --client (stub $log))
assert equal (ev $e bc).error "Not in BigCommerce yet — push to see its render."
assert equal (calls $log | length) 0


# --- storefront_api_query: sent on create, update, publish, 404 re-create; null without ---
fresh "w-q"
let qfile = (wfile "w-q" widget.json)
open $qfile | upsert bigcommerce.storefront_api_query "query { site { settings { storeName } } }" | save --force $qfile
let log = $"($dir)/q-create.log"
pipeline run "w-q" --mode push --client (stub $log) | ignore
assert equal (calls $log | where call == create | first).query "query { site { settings { storeName } } }"
let log = $"($dir)/q-update.log"
pipeline run "w-q" --mode push --client (stub $log) | ignore
assert equal (calls $log | where call == update | first).query "query { site { settings { storeName } } }"
let log = $"($dir)/q-publish.log"
pipeline run "w-q" --mode publish --client (stub $log) | ignore
let u = (calls $log | where call == update | first)
assert equal $u.new_version true
assert equal $u.query "query { site { settings { storeName } } }"
let log = $"($dir)/q-404.log"
pipeline run "w-q" --mode push --client (stub $log --update {ok: false, status: 404, data: null, error: "Not Found"}) | ignore
assert equal (calls $log | where call == create | first).query "query { site { settings { storeName } } }"
# Without a query: null is passed.
fresh "w-noq"
let log = $"($dir)/noq.log"
pipeline run "w-noq" --mode push --client (stub $log) | ignore
assert equal (calls $log | where call == create | first).query null
# payload-hash: unchanged formula without a query; differs with one.
let s = {a: 1}
assert equal (payload-hash "N" "T" $s null) ({name: "N", template: "T", schema: $s} | to json --raw | hash sha256)
assert equal (payload-hash "N" "T" $s "") (payload-hash "N" "T" $s null)
assert not ((payload-hash "N" "T" $s "q1") == (payload-hash "N" "T" $s null))
assert not ((payload-hash "N" "T" $s "q1") == (payload-hash "N" "T" $s "q2"))
# Empty-string query is normalised to no query: null is sent, hash matches the no-query hash.
fresh "w-eq"
let eqfile = (wfile "w-eq" widget.json)
open $eqfile | upsert bigcommerce.storefront_api_query "" | save --force $eqfile
let log = $"($dir)/eq.log"
let e = (pipeline run "w-eq" --mode push --client (stub $log))
assert equal (calls $log | where call == create | first).query null
assert equal (ev $e push).payload_hash (payload-hash "Test" (open --raw (wfile "w-eq" template.html)) (open (wfile "w-eq" schema.json)) null)

rm -rf $dir
print "pipeline.test.nu: ok"
