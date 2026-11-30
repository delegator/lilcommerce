# One builder pass over a widget: check -> local render -> push -> BigCommerce preview.
# `pipeline run` returns the events in order; it never throws for widget or API problems.

use widget.nu
use bc.nu
use live.nu [store-live]

const CLI = (path self cli.mjs)
const MODES = [open auto push publish]

const REASON_CHECK = "Check has errors — fix them to push."
const REASON_AUTO = "Auto-push is off."
const REASON_LIVE = "Store is marked live (LILCOMMERCE_STORE_LIVE) — use Publish version."
const DETAIL_RECREATED = "Template was missing in BigCommerce; created a new one."
const BC_NOT_PUSHED = "Not in BigCommerce yet — push to see its render."
const BC_BAD_CONFIG = "config.json must be a JSON object to preview in BigCommerce."
const LOCAL_NOT_RENDERED = "Not rendered: fix the template errors shown in Check."

def issue [level: string, file: string, where: string, message: string, fix: string, help: string]: nothing -> record {
  {level: $level, file: $file, where: $where, message: $message, fix: $fix, help: $help}
}

# BigCommerce client backed by bc.nu. Tests pass stubs with the same shape.
def default-client []: nothing -> record {
  {
    create: {|name, template, schema, query| bc template create --name $name --template $template --schema $schema --query $query }
    update: {|uuid, name, template, schema, new_version, query|
      if $new_version {
        bc template update $uuid --name $name --template $template --schema $schema --query $query --new-version
      } else {
        bc template update $uuid --name $name --template $template --schema $schema --query $query
      }
    }
    preview: {|uuid, config| bc template preview $uuid $config }
  }
}

# What a push sends, as a hash. The query joins the payload only when non-empty,
# so widgets without one keep their existing hashes.
export def payload-hash [name: string, template: string, schema: any, query: any]: nothing -> string {
  let base = {name: $name, template: $template, schema: $schema}
  let payload = if ($query | describe) == "string" and $query != "" { $base | insert storefront_api_query $query } else { $base }
  $payload | to json --raw | hash sha256
}

def is-record [v: any]: nothing -> bool { $v | describe | str starts-with "record" }

def first-line [s: any]: nothing -> string {
  let t = ($s | default "" | into string | str trim)
  if $t == "" { "(no output)" } else { $t | lines | first }
}

# The useful line of a crash's stderr: the last non-empty line containing
# "Error" (Node prints the stack location first), else the first line.
def error-line [s: any]: nothing -> string {
  let ls = ($s | default "" | into string | lines | each {|l| $l | str trim } | where $it != "")
  let errs = ($ls | where ($it | str contains "Error"))
  if ($errs | is-not-empty) { $errs | last } else { first-line $s }
}

# Parse a JSON file's raw text. Returns {value, issue}: value is the parsed
# value, or the raw string when it does not parse (the checker reports shape).
def parse-json [raw: any, file: string, help: string, slug: string]: nothing -> record {
  if $raw == null {
    return {
      value: null
      issue: (issue error $file "$" $"($file) is missing" $"Create widgets/($slug)/($file)." $help)
    }
  }
  try {
    {value: ($raw | from json), issue: null}
  } catch {|e|
    {
      value: $raw
      issue: (issue error $file "$" $"($file) is not valid JSON: ($e.msg)" "Fix the JSON syntax (check for missing commas, quotes or brackets)." $help)
    }
  }
}

# Run the Node checker. Always returns {issues, helpers, html, renderError, crashed}.
def run-checker [checker: string, input: record]: nothing -> record {
  let crash = {|why: string|
    {
      issues: [(issue error "template.html" "checker" $"The local checker crashed: ($why)" "Report this bug; the local checker crashed" "handlebars#syntax")]
      helpers: [], html: null, renderError: null, crashed: $why
    }
  }
  let r = try {
    $input | to json --raw | ^node $checker | complete
  } catch {|e|
    {exit_code: -1, stdout: "", stderr: $e.msg}
  }
  if $r.exit_code != 0 {
    return (do $crash (error-line $r.stderr))
  }
  let out = try { $r.stdout | from json } catch { null }
  if not (is-record $out) or ($out | get --optional issues) == null {
    let why = if ($r.stderr | default "" | str trim) != "" { first-line $r.stderr } else { $"unreadable output: (first-line $r.stdout)" }
    return (do $crash $why)
  }
  $out | upsert crashed null
}

def push-event [
  result: string, op: any, reason: any, status: any, detail: any,
  template_uuid: any, version_uuid: any, bc_error: any
]: nothing -> record {
  {
    kind: "push", result: $result, op: $op, reason: $reason, status: $status,
    detail: $detail, template_uuid: $template_uuid, version_uuid: $version_uuid,
    bc_error: $bc_error, at: (date now), payload_hash: null
  }
}

def failed-event [op: string, r: record, uuid: any]: nothing -> record {
  push-event failed $op null $r.status (bc explain $r.status $op) $uuid null $r.error
}

# Create a template and write its uuid to widget.json.
def push-create [slug: string, client: record, name: string, template: string, schema: any, query: any, detail: any]: nothing -> record {
  let r = (do $client.create $name $template $schema $query)
  if not $r.ok { return (failed-event create $r null) }
  let uuid = ($r.data | get --optional uuid)
  let ver = ($r.data | get --optional current_version_uuid)
  if $uuid == null {
    return (push-event failed create null $r.status "BigCommerce did not return a template uuid." null null null)
  }
  let saved = try { widget set-uuid $slug $uuid; null } catch {|e| $e.msg }
  if $saved != null {
    return (push-event failed create null $r.status $"Created template ($uuid) but could not save it to widget.json: ($saved)" $uuid $ver null)
  }
  push-event ok create null $r.status $detail $uuid $ver null
}

def do-push [slug: string, client: record, mode: string, uuid: any, name: string, template: string, schema: any, query: any]: nothing -> record {
  if $uuid == null {
    return (push-create $slug $client $name $template $schema $query null)
  }
  let op = if $mode == "publish" { "publish" } else { "update" }
  let r = (do $client.update $uuid $name $template $schema ($mode == "publish") $query)
  if $r.ok {
    let data = ($r.data | default {})
    push-event ok $op null $r.status null ($data | get --optional uuid | default $uuid) ($data | get --optional current_version_uuid) null
  } else if $r.status == 404 {
    push-create $slug $client $name $template $schema $query $DETAIL_RECREATED
  } else {
    failed-event $op $r $uuid
  }
}

# Run one pass for a widget. --mode: open (no push) | auto (push if allowed)
# | push (forced) | publish (new version). --autopush comes from the caller.
# `run` is a reserved keyword, so the command is named in full: import with
# `use pipeline.nu *` (or `use pipeline.nu ["pipeline run"]`).
export def "pipeline run" [
  slug: string
  --mode: string = "open"
  --autopush          # switch; callers pass --autopush=$bool (value-typed bool flags are not allowed)
  --client: record
  --checker: string   # path to the checker script (default: cli.mjs next to this file)
  --last-hash: string # payload_hash of the last successful push
  --last-uuid: string # template_uuid of that push. An `auto` run whose payload and
                      # template both match emits no push event (e.g. after set-uuid's
                      # own write), and the BigCommerce pane is not stale.
]: nothing -> list<record> {
  if $mode not-in $MODES {
    error make {msg: $"pipeline run: --mode must be one of ($MODES | str join ', '), got '($mode)'"}
  }
  let client = ($client | default (default-client))
  let checker = ($checker | default $CLI)

  let w = (widget load $slug)
  if not $w.ok {
    return [{kind: "missing", message: $w.error}]
  }

  # ---- check ----
  mut file_issues = []
  if not (is-record $w.meta) {
    $file_issues = ($file_issues | append (issue error "widget.json" "$" "widget.json is missing or not valid JSON" $"Create widgets/($slug)/widget.json like {\"name\": \"My widget\", \"bigcommerce\": {\"template_uuid\": null}}." "schema-reference#schema"))
  }
  if $w.template == null {
    $file_issues = ($file_issues | append (issue error "template.html" "$" "template.html is missing" $"Create widgets/($slug)/template.html." "handlebars#syntax"))
  }
  let schema = (parse-json $w.schema_raw "schema.json" "schema-reference#schema" $slug)
  let config = (parse-json $w.config_raw "config.json" "schema-reference#config" $slug)
  $file_issues = ($file_issues | append ([$schema.issue $config.issue] | where {|i| $i != null }))

  let template = ($w.template | default "")
  let out = (run-checker $checker {template: $template, schema: $schema.value, config: $config.value})
  let issues = ($file_issues | append $out.issues)
  let check_ok = ($issues | where level == "error" | is-empty)
  let check_ev = {kind: "check", issues: $issues, ok: $check_ok}

  # ---- local render ----
  let local_ev = if $out.crashed != null {
    {kind: "local", html: null, error: $"The local checker crashed: ($out.crashed)"}
  } else if ($out | get --optional html) == null and ($out | get --optional renderError) == null {
    {kind: "local", html: null, error: $LOCAL_NOT_RENDERED}
  } else {
    {kind: "local", html: ($out | get --optional html), error: ($out | get --optional renderError)}
  }

  # ---- push ----
  # widget.json may be valid JSON of any shape: only trust a record, and only a string uuid.
  let meta = if (is-record $w.meta) { $w.meta } else { {} }
  let bcmeta = ($meta | get --optional bigcommerce)
  let raw_uuid = if (is-record $bcmeta) { $bcmeta | get --optional template_uuid } else { null }
  let old_uuid = if ($raw_uuid | describe) == "string" { $raw_uuid } else { null }
  let live = (store-live)
  let name = ($meta | get --optional name | default $slug)
  let raw_query = if (is-record $bcmeta) { $bcmeta | get --optional storefront_api_query } else { null }
  let query = if ($raw_query | describe) == "string" and $raw_query != "" { $raw_query } else { null }
  # Identifies what a push sends; widget.json's uuid is not part of it
  # (the uuid is compared separately, against --last-uuid).
  let payload_hash = (payload-hash $name $template $schema.value $query)
  # true when template `u` already holds exactly this payload.
  let in_store = {|u| $u != null and $last_hash == $payload_hash and $last_uuid == $u }
  let push_ev = if $mode == "open" {
    null
  } else if not $check_ok {
    push-event skipped null $REASON_CHECK null null $old_uuid null null
  } else if $mode in [auto push] and $live {
    # Live wins over auto-push off: it is the reason that matters.
    push-event skipped null $REASON_LIVE null null $old_uuid null null
  } else if $mode == "auto" and not $autopush {
    push-event skipped null $REASON_AUTO null null $old_uuid null null
  } else if $mode == "auto" and (do $in_store $old_uuid) {
    null   # already pushed exactly this payload to this template: no push, no notification
  } else {
    let ev = (do-push $slug $client $mode $old_uuid $name $template $schema.value $query)
    if $ev.result == "ok" { $ev | upsert payload_hash $payload_hash } else { $ev }
  }
  let pushed = ($push_ev != null and $push_ev.result == "ok")

  # ---- BigCommerce preview ----
  let uuid = if $pushed { $push_ev.template_uuid } else { $old_uuid }
  # Stale: BigCommerce does not hold this payload (not pushed now, nor before).
  let stale = (not $pushed) and not (do $in_store $uuid)
  let bc_ev = if $uuid == null {
    {kind: "bc", html: null, error: $BC_NOT_PUSHED, stale: true}
  } else if not (is-record $config.value) {
    {kind: "bc", html: null, error: $BC_BAD_CONFIG, stale: $stale}
  } else {
    let r = (do $client.preview $uuid $config.value)
    if $r.ok {
      {kind: "bc", html: ($r.data | default "" | into string), error: null, stale: $stale}
    } else {
      {kind: "bc", html: null, error: $r.error, stale: $stale}
    }
  }

  [$check_ev $local_ev $push_ev $bc_ev] | where {|e| $e != null }
}
