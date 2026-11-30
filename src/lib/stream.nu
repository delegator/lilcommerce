# Per-widget change feed: turns pipeline runs into Datastar SSE patches.
#
# Topics in the http-nu store:
#   changed.<slug>   one frame per file change / Push / Publish: meta {path, mode?}
#   settings.<slug>  latest builder settings: meta {autopush: bool}
#
# Never bind the follow stream (`.cat --follow`) to `let`: it never ends.

use http-nu/datastar *
use pipeline.nu *
use views.nu *
use widget.nu

const SLUG_RE = '^[a-z0-9]+(-[a-z0-9]+)*$'

# true when `slug` is a widget slug we can use as a topic suffix.
export def "stream valid-slug" [slug: string]: nothing -> bool {
  ($slug | parse --regex $SLUG_RE | is-not-empty) and ($slug | str length) <= 40
}

# Slug for a changed file path: its first segment relative to $env.LILCOMMERCE_WIDGETS_DIR.
# null when the path is not inside a <slug>/ folder.
export def "stream slug-of" [path: string]: nothing -> any {
  let root = ($env | get --optional LILCOMMERCE_WIDGETS_DIR | default "")
  if $root == "" { return null }
  # macOS watchers may report /private/var/... for /var/...: try raw, then expanded.
  let rel = (
    [[$path $root] [($path | path expand) ($root | path expand)]]
    | each {|pair| try { $pair.0 | path relative-to $pair.1 } catch { null } }
    | compact
    | get --optional 0
  )
  if $rel == null { return null }
  let parts = ($rel | path split)
  if ($parts | length) < 2 { return null }
  let slug = ($parts | first)
  if (stream valid-slug $slug) { $slug } else { null }
}

# Auto-push setting for a widget (default on).
export def "stream autopush" [slug: string]: nothing -> bool {
  let v = (.last $"settings.($slug)" | default {meta: {autopush: true}} | get --optional meta.autopush)
  if ($v | describe) == "bool" { $v } else { true }
}

# Patch record for a component: newlines are encoded (&#10;) so every patch is a
# single `elements` line (component text and attributes are already escaped).
def patch [--selector: string, --mode: string = "outer"]: record -> record {
  let html = ($in.__html | str replace --all "\r" "&#13;" | str replace --all "\n" "&#10;")
  if $selector == null {
    $html | to datastar-patch-elements --mode $mode
  } else {
    $html | to datastar-patch-elements --selector $selector --mode $mode
  }
}

def notify []: record -> record { $in | patch --selector "#notifications" --mode append }

# Patch for the busy indicator.
export def "stream busy-patch" [busy: bool]: nothing -> record {
  {__html: $"<span id=\"busy\" aria-busy=\"($busy)\"></span>"} | patch
}

# Last recorded check/push status for a widget (status.<slug> meta), or null.
export def "stream status" [slug: string]: nothing -> any {
  try { .last $"status.($slug)" | get --optional meta } catch { null }
}

# Record the latest check/push outcome so the header and the index can show it.
def record-status [slug: string, events: list<record>]: nothing -> any {
  let check = ($events | where kind == "check" | get --optional 0)
  if $check == null { return (stream status $slug) }
  let errors = ($check.issues | where {|i| ($i | get --optional level) == "error" } | length)
  let prev = (stream status $slug | default {})
  let push = ($events | where kind == "push" | get --optional 0)
  let status = {
    check: {ok: $check.ok, errors: $errors, warnings: (($check.issues | length) - $errors)}
    push: (if $push == null { $prev | get --optional push } else {
      let at = ($push | get --optional at)
      {
        result: $push.result, op: $push.op, status: $push.status
        at: (if ($at | describe) == "datetime" { $at | date to-timezone local | format date "%H:%M:%S" } else { $at })
      }
    })
  }
  null | .append $"status.($slug)" --meta $status --ttl "last:5" | ignore
  $status
}

# Map pipeline events to Datastar patch records.
# --slug names the widget for the `missing` replacement.
export def "stream events-to-patches" [--slug: string = ""]: list<record> -> list<record> {
  $in | each {|ev|
    match ($ev | get --optional kind) {
      "check" => [(check-panel ($ev | get --optional issues | default []) | patch)]
      "local" => [
        (preview-frame pane-local $ev.html $ev.error | patch)
        (raw-view raw-local $ev.html | patch)
      ]
      "bc" => {
        let note = if $ev.error != null {
          $ev.error
        } else if $ev.stale == true {
          "Stale: this is the last pushed version, not your latest save."
        } else { null }
        [
          (preview-frame pane-bc $ev.html $note | patch)
          (raw-view raw-bc $ev.html | patch)
        ]
      }
      "push" => [(notification $ev | notify)]
      "missing" => [(missing-widget $slug | patch)]
      "error" => [(error-notification (($ev | get --optional message | default "unknown error") | into string) | notify)]
      _ => []
    }
  } | flatten
}

# true when `conn` is the newest stream connection for the widget.
export def "stream is-leader" [slug: string, conn: string]: nothing -> bool {
  let leader = try {
    .last $"leader.($slug)" | default {meta: {}} | get --optional meta.conn
  } catch { null }
  $leader == $conn
}

# {hash, uuid} of the widget's last successful push (pushed.<slug>), or null.
# An auto run with the same payload to the same template skips the push:
# this absorbs the watcher frame caused by set-uuid rewriting widget.json
# after a create, and keeps the BigCommerce pane from showing "Stale".
export def "stream pushed" [slug: string]: nothing -> any {
  try { .last $"pushed.($slug)" | get --optional meta } catch { null }
}

# One pipeline run as patches: busy is set by the caller, cleared here.
# Never throws: an unexpected error becomes an {kind: error} event.
export def "stream run-patches" [slug: string, mode: any, --client: record]: nothing -> list<record> {
  let events = try {
    let autopush = (stream autopush $slug)
    let last = (stream pushed $slug | default {})
    # "" never matches a sha256 or a uuid, so a missing record always pushes.
    let last_hash = ($last | get --optional hash | default "" | into string)
    let last_uuid = ($last | get --optional uuid | default "" | into string)
    if $client == null {
      pipeline run $slug --mode $mode --autopush=$autopush --last-hash $last_hash --last-uuid $last_uuid
    } else {
      pipeline run $slug --mode $mode --autopush=$autopush --last-hash $last_hash --last-uuid $last_uuid --client $client
    }
  } catch {|e|
    [{kind: "error", message: $"Run failed unexpectedly: ($e.msg)", mode: $mode}]
  }
  let push = ($events | where kind == "push" | get --optional 0)
  let hash = ($push | get --optional payload_hash)
  if $hash != null {
    null | .append $"pushed.($slug)" --meta {hash: $hash, uuid: ($push | get --optional template_uuid)} --ttl "last:10" | ignore
  }
  let status = (record-status $slug $events)
  let info = if ($events | any {|e| $e.kind == "check" }) { stream widget-info $slug } else { null }
  let header = if $info != null { [(widget-header $info $status | patch)] } else { [] }
  ($events | stream events-to-patches --slug $slug) | append $header | append (stream busy-patch false)
}

# Header facts for a widget: {slug, name, template_uuid (string or null)}. null when missing.
export def "stream widget-info" [slug: string]: nothing -> any {
  let w = (widget load $slug)
  if not $w.ok { return null }
  let meta = if ($w.meta | describe | str starts-with "record") { $w.meta } else { {} }
  let bc = ($meta | get --optional bigcommerce)
  let uuid = if ($bc | describe | str starts-with "record") { $bc | get --optional template_uuid } else { null }
  let q = if ($bc | describe | str starts-with "record") { $bc | get --optional storefront_api_query } else { null }
  {
    slug: $slug
    storefront_api_query: (if ($q | describe) == "string" { $q } else { null })
    name: ($meta | get --optional name | default $slug | into string)
    template_uuid: (if ($uuid | describe) == "string" { $uuid } else { null })
  }
}

# Once per connection: the persistent "open in a newer tab" notice.
def leader-notice-once [conn: string]: nothing -> list<record> {
  let topic = $"notice.($conn)"
  let seen = (try { .last $topic } catch { null })
  if $seen != null { return [] }
  null | .append $topic --ttl "last:1" | ignore
  [(leader-notice | notify)]
}

# The SSE patch stream for a widget: an `open` run now, then one run per
# changed.<slug> frame (mode from the frame, default auto). Infinite.
#
# Leadership: every open stream runs the pipeline on each frame, so only the
# newest connection (latest leader.<slug> frame) may push; others render with
# --mode open. This stops two tabs (or a ghost connection) double-pushing.
# A stream that finds it is no longer leader shows a persistent notice once.
export def "stream follow" [slug: string, --client: record]: nothing -> any {
  let topic = $"changed.($slug)"
  let conn = (random uuid)
  null | .append $"leader.($slug)" --meta {conn: $conn} --ttl "last:10" | ignore
  let initial = {|| [{meta: {path: null, mode: "open"}}] }
  # xs.threshold (synthetic, no meta) is dropped.
  let changes = {|| .cat --follow --new -T $topic | where {|f| ($f | get --optional meta) != null } }
  null
  | interleave $initial $changes
  # Emit the busy patch before the (slow) run so the client sees it first.
  | each {|f| [{busy: true} {frame: $f}] }
  | flatten
  | each {|x|
    if ($x | get --optional busy) == true {
      [(stream busy-patch true)]
    } else {
      let wanted = (try { $x.frame.meta | get --optional mode } catch { null } | default "auto")
      if (stream is-leader $slug $conn) {
        stream run-patches $slug $wanted --client=$client
      } else {
        leader-notice-once $conn | append (stream run-patches $slug "open" --client=$client)
      }
    }
  }
  | flatten
}
