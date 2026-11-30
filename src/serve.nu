# Widget builder server (http-nu). Started by the `lilcommerce` launcher.
# Libraries resolve through `-I src/lib`; state lives in the --store.
#
# Routes:
#   GET  /                    index: widgets, single-developer warning, New widget form (?deleted=<name> notice)
#   POST /new                 signals {slug, name} -> scaffold + redirect, or inline errors (SSE)
#   GET  /w/:slug/delete      typed-slug confirmation page (404 missing page for unknown/bad slugs)
#   POST /w/:slug/delete      signals {confirm, also_store} -> [store delete] + folder removal + redirect, or #confirm-error (SSE)
#   GET  /w/:slug             widget page (404 page when the folder is missing)
#   GET  /import              store templates no widget manages (?deleted=<name>&note= notice)
#   POST /import/:uuid        signals {slug_<uuid w/o dashes>} -> import + redirect, or row error (SSE)
#   GET  /import/:uuid/delete typed-name confirmation page (404 when gone or not custom)
#   POST /import/:uuid/delete signals {confirm} -> delete on BigCommerce + redirect, or #confirm-error (SSE)
#                             :uuid =~ ^[0-9a-f-]+$ (case-insensitive), else 404 with no BigCommerce call
#   GET  /help/:page         help/<page>.md rendered (placeholder until written); page =~ ^[a-z-]+$
#   POST /_changed            {path}            file watcher -> changed.<slug>   204
#   POST /w/:slug/autopush    signals {autopush} -> settings.<slug>              204
#   POST /w/:slug/push        -> changed.<slug> {path: null, mode: push}         204
#   POST /w/:slug/publish     -> changed.<slug> {path: null, mode: publish}      204
#   GET  /w/:slug/stream      (Accept: text/event-stream) Datastar patch stream
#   GET  /static/pico.min.css $env.LILCOMMERCE_PICO_CSS (404 when unset or missing)
#   *                         static files from src/static, else 404
#
# Any POST with a foreign Origin, or Sec-Fetch-Site other than same-origin/none,
# gets 403 (another site's page must not push to the store via this server).

use http-nu/router *
use http-nu/datastar *
use stream.nu *
use views.nu *
use widget.nu
use admin.nu

const STATIC_DIR = (path self static)
const HELP_DIR = (path self help)

def status [code: int]: nothing -> nothing {
  null | metadata set { merge {'http.response': {status: $code}} }
}

def with-status [code: int]: any -> any {
  $in | metadata set { merge {'http.response': {status: $code}} }
}

def not-found []: nothing -> any {
  "Not found" | metadata set { merge {'http.response': {status: 404}} }
}

def bad-request [msg: string]: nothing -> any {
  $msg | metadata set { merge {'http.response': {status: 400}} }
}

def run-request [slug: string, mode: string]: nothing -> any {
  if not (stream valid-slug $slug) { return (not-found) }
  null | .append $"changed.($slug)" --meta {path: null, mode: $mode} --ttl "last:10" | ignore
  status 204
}

def new-widget [body: string, req: record]: nothing -> any {
  let signals = ($body | from datastar-signals $req)
  let slug = ($signals | get --optional slug | default "" | into string | str trim)
  let name = ($signals | get --optional name | default "" | into string | str trim)
  let slug_error = (widget valid-slug $slug)
  let name_error = if $name == "" { "Enter a name." } else { null }
  if $slug_error != null or $name_error != null {
    return (new-form-errors $slug_error $name_error | each {|e| $e.__html | to datastar-patch-elements } | to sse)
  }
  let r = (widget scaffold $slug $name)
  if not $r.ok {
    return (new-form-errors $r.error null | each {|e| $e.__html | to datastar-patch-elements } | to sse)
  }
  [($"/w/($slug)" | to datastar-redirect)] | to sse
}

# Import store template `uuid` into the slug from its row's signal.
def import-template [uuid: string, body: string, req: record]: nothing -> any {
  let signals = ($body | from datastar-signals $req)
  let slug = ($signals | get --optional (admin signal-key $uuid) | default "" | into string | str trim)
  let err = (widget valid-slug $slug)
  let r = if $err == null { admin import-one $uuid $slug } else { {ok: false, error: $err} }
  if not $r.ok {
    return ([((import-error $uuid $r.error).__html | to datastar-patch-elements)] | to sse)
  }
  [($"/w/($slug)" | to datastar-redirect)] | to sse
}

# GET confirmation page for deleting store template `uuid`. Never deletes.
def store-delete-screen [uuid: string]: nothing -> any {
  let t = (admin store-template $uuid)
  if not $t.ok {
    return (message-page "Not found" $t.error "/import" "← Import from store" | with-status 404)
  }
  # The page (and its @post URL) uses the store's canonical uuid.
  let refusal = (admin managed-refusal $uuid $t.template.uuid)
  if $refusal != null {
    return (message-page "Cannot delete here" $refusal "/" "← All widgets")
  }
  confirm-page store $t.template
}

# POST: delete store template `uuid` when signal `confirm` is exactly its name.
def store-delete [uuid: string, body: string, req: record]: nothing -> any {
  let confirm = ($body | from datastar-signals $req | get --optional confirm)
  let r = if ($confirm | describe) == "string" {
    admin delete-store $uuid $confirm
  } else {
    {ok: false, error: "Type the template name exactly to confirm."}
  }
  if not $r.ok {
    return ([((confirm-error $r.error).__html | to datastar-patch-elements)] | to sse)
  }
  # build-query percent-encodes quotes, so the URL is safe in the redirect's JS string.
  let query = ({deleted: $r.name} | merge (if $r.note != null { {note: $r.note} } else { {} }) | url build-query)
  [($"/import?($query)" | to datastar-redirect)] | to sse
}

def index [deleted?: any]: nothing -> any {
  index-page (widget list | each {|w| $w | insert status (stream status $w.slug) }) $deleted
}

# GET confirmation page for deleting local widget `slug`. Never deletes.
def local-delete-screen [slug: string]: nothing -> any {
  let info = if (stream valid-slug $slug) { stream widget-info $slug } else { null }
  if $info == null { return (missing-page $slug | with-status 404) }
  confirm-page local ($info | insert dir ($env.LILCOMMERCE_WIDGETS_DIR | path join $slug))
}

# POST: delete local widget `slug` when signal `confirm` is exactly the slug.
# Only a boolean `also_store: true` also deletes the BigCommerce template.
def local-delete [slug: string, body: string, req: record]: nothing -> any {
  let signals = ($body | from datastar-signals $req)
  let confirm = ($signals | get --optional confirm)
  let v = ($signals | get --optional also_store)
  let also_store = (($v | describe) == "bool" and $v)
  let r = if ($confirm | describe) == "string" {
    admin delete-local $slug $confirm $also_store
  } else {
    {ok: false, error: "Type the widget slug exactly to confirm."}
  }
  if not $r.ok {
    return ([((confirm-error $r.error).__html | to datastar-patch-elements)] | to sse)
  }
  # build-query percent-encodes quotes, so the URL is safe in the redirect's JS string.
  [($"/?({deleted: $r.name} | url build-query)" | to datastar-redirect)] | to sse
}

def widget-screen [slug: string]: nothing -> any {
  let info = if (stream valid-slug $slug) { stream widget-info $slug } else { null }
  if $info == null { return (missing-page $slug | with-status 404) }
  widget-page $info (stream status $slug) (stream autopush $slug)
}

def help [name: string]: nothing -> any {
  if ($name | parse --regex '^[a-z-]+$' | is-empty) { return (not-found) }
  let file = ($HELP_DIR | path join $"($name).md")
  help-page $name (if ($file | path exists) { open --raw $file } else { null })
}

# Local exposure guard: a page on another site must not be able to POST here
# (push to the store, scaffold widgets). Browsers send Origin and/or
# Sec-Fetch-Site on cross-origin POSTs; the watcher's `http post` sends
# neither, so a request without them is allowed.
def cross-origin [req: record]: nothing -> bool {
  let h = (
    $req | get --optional headers | default {}
    | items {|k, v| {($k | str downcase): $v} }
    | reduce --fold {} {|it, acc| $acc | merge $it }
  )
  let port = ($env | get --optional LILCOMMERCE_PORT | default "3001")
  let origin = ($h | get --optional origin)
  let site = ($h | get --optional sec-fetch-site)
  (
    ($origin != null and $origin not-in [$"http://localhost:($port)" $"http://127.0.0.1:($port)"])
    or ($site != null and $site not-in [same-origin none])
  )
}

def forbidden []: nothing -> any {
  "Forbidden: cross-origin request" | metadata set { merge {'http.response': {status: 403}} }
}

def static-or-404 [path: string]: nothing -> any {
  let rel = ($path | str trim --left --char "/")
  let file = ($STATIC_DIR | path join $rel)
  if $rel == "" or ($rel | str contains "..") or not ($file | path exists) { return (not-found) }
  .static $STATIC_DIR $rel
}

# Pico CSS lives in the Nix store; LILCOMMERCE_PICO_CSS is the file path.
def pico []: nothing -> any {
  let file = ($env | get --optional LILCOMMERCE_PICO_CSS | default "")
  if $file == "" or not ($file | path exists) { return (not-found) }
  open --raw $file | metadata set --content-type "text/css; charset=utf-8"
}

{|req|
  # Hold the body: the guard below would otherwise consume $in.
  let body = $in
  if $req.method == "POST" and (cross-origin $req) { return (forbidden) }
  $body | dispatch $req [
    (route {method: GET path: "/"} {|req ctx| index ($req | get --optional query.deleted) })

    (route {method: POST path: "/new"} {|req ctx| new-widget $in $req })

    (route {method: GET path: "/import"} {|req ctx|
      import-page (admin unmanaged) ($req | get --optional query.deleted) ($req | get --optional query.note)
    })

    # Uuids are checked before any BigCommerce call (and before they reach a URL).
    (route {method: GET path-matches: "/import/:uuid/delete"} {|req ctx|
      if not (admin valid-uuid $ctx.uuid) { return (not-found) }
      store-delete-screen $ctx.uuid
    })

    (route {method: POST path-matches: "/import/:uuid/delete"} {|req ctx|
      if not (admin valid-uuid $ctx.uuid) { return (not-found) }
      store-delete $ctx.uuid $in $req
    })

    (route {method: POST path-matches: "/import/:uuid"} {|req ctx|
      if not (admin valid-uuid $ctx.uuid) { return (not-found) }
      import-template $ctx.uuid $in $req
    })

    (route {method: GET path-matches: "/help/:page"} {|req ctx| help $ctx.page })

    (route {method: POST path: "/_changed"} {|req ctx|
      let body = try { $in | from json } catch { null }
      let path = if ($body | describe | str starts-with "record") { $body | get --optional path } else { null }
      if ($path | describe) != "string" { return (bad-request "expected JSON {path: string}") }
      let slug = (stream slug-of $path)
      if $slug != null {
        null | .append $"changed.($slug)" --meta {path: $path} --ttl "last:10" | ignore
      }
      status 204
    })

    (route {method: POST path-matches: "/w/:slug/autopush"} {|req ctx|
      if not (stream valid-slug $ctx.slug) { return (not-found) }
      let v = ($in | from datastar-signals $req | get --optional autopush)
      if ($v | describe) != "bool" { return (bad-request "expected signal autopush: bool") }
      null | .append $"settings.($ctx.slug)" --meta {autopush: $v} --ttl "last:10" | ignore
      status 204
    })

    (route {method: POST path-matches: "/w/:slug/push"} {|req ctx| run-request $ctx.slug push })

    (route {method: POST path-matches: "/w/:slug/publish"} {|req ctx| run-request $ctx.slug publish })

    (route {method: GET path-matches: "/w/:slug/stream" has-header: {accept: "text/event-stream"}} {|req ctx|
      if not (stream valid-slug $ctx.slug) { return (not-found) }
      stream follow $ctx.slug | to sse
    })

    # Before GET /w/:slug. The slug is checked before any file or BigCommerce access.
    (route {method: GET path-matches: "/w/:slug/delete"} {|req ctx| local-delete-screen $ctx.slug })

    (route {method: POST path-matches: "/w/:slug/delete"} {|req ctx|
      if not (stream valid-slug $ctx.slug) { return (not-found) }
      local-delete $ctx.slug $in $req
    })

    (route {method: GET path-matches: "/w/:slug"} {|req ctx| widget-screen $ctx.slug })

    (route {method: GET path: "/static/pico.min.css"} {|req ctx| pico })

    (route {method: GET} {|req ctx| static-or-404 $req.path })

    (route true {|req ctx| not-found })
  ]
}
