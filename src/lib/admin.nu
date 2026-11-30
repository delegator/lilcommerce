# Store administration for the builder: list BigCommerce custom widget
# templates that no local widget manages, import one into widgets/<slug>, or
# delete one from the store, or delete a local widget. Import only reads from
# BigCommerce; delete-store and delete-local (with also_store) write there.

use bc.nu
use widget.nu
use pipeline.nu [payload-hash]

# BigCommerce client. Tests set $env.LILCOMMERCE_BC_CLIENT to a record of
# closures with the same shape; it is read per request.
export def client []: nothing -> record {
  $env | get --optional LILCOMMERCE_BC_CLIENT | default {
    list: {|| bc template list }
    get: {|uuid| bc template get $uuid }
    delete: {|uuid| bc template delete $uuid }
  }
}

# Datastar signal holding a row's slug input (uuid dashes dropped).
export def signal-key [uuid: string]: nothing -> string {
  $"slug_($uuid | str replace --all '-' '' | str downcase)"
}

# Id of a row's inline error element.
export def error-id [uuid: string]: nothing -> string {
  $"import-error-($uuid | str replace --all '-' '' | str downcase)"
}

# True for a template uuid safe to put in a route, href or @post: hex and dashes.
# Routes check it before any client call.
export def valid-uuid [uuid: any]: nothing -> bool {
  ($uuid | describe) == "string" and ($uuid | parse --regex '(?i)^[0-9a-f-]+$' | is-not-empty)
}

# Slugs of local widgets whose template uuid equals `uuid`, ignoring case
# (the route accepts any case; BigCommerce may resolve uuids case-insensitively).
export def managed-by [uuid: string]: nothing -> list<string> {
  let u = ($uuid | str lowercase)
  widget list
  | where {|w| ($w.template_uuid | describe) == "string" and ($w.template_uuid | str lowercase) == $u }
  | get slug
}

def non-empty-query [q: any]: nothing -> any {
  if ($q | describe) == "string" and $q != "" { $q } else { null }
}

# Custom templates on the store that no widget in widgets/ manages.
# {ok, error, detail?, rows, total, managed}: on failure error is the
# explanation and detail the raw bc text when it differs.
# rows sorted by name, each with a
# pre-filled slug distinct from folders and from earlier rows. Templates whose
# uuid fails `valid-uuid` get no row.
export def unmanaged []: nothing -> record {
  let r = (do (client).list)
  if not $r.ok {
    let explained = (bc explain $r.status "list")
    let detail = if $r.error != $explained { $r.error } else { null }
    return {ok: false, error: $explained, detail: $detail, rows: [], total: 0, managed: []}
  }
  let custom = ($r.data | default [] | where {|t| ($t | get --optional kind) == "custom" })
  let local = (widget list)
  let local_uuids = ($local | get template_uuid | where {|u| ($u | describe) == "string" })
  let store_uuids = ($custom | get --optional uuid | default [])
  let managed = ($local | where {|w| $w.template_uuid in $store_uuids } | get slug)
  let rows = (
    $custom
    | where {|t| (valid-uuid ($t | get --optional uuid)) and $t.uuid not-in $local_uuids }
    | sort-by name
    | reduce --fold [] {|t, acc|
      let slug = (widget slugify ($t.name | default "") $t.uuid --taken ($acc | get --optional slug | default []))
      $acc | append {
        uuid: $t.uuid
        name: $t.name
        date_modified: ($t | get --optional date_modified)
        channel_id: ($t | get --optional channel_id)
        has_query: ((non-empty-query ($t | get --optional storefront_api_query)) != null)
        slug: $slug
      }
    }
  )
  {ok: true, error: null, rows: $rows, total: ($custom | length), managed: $managed}
}

# Fetch template `uuid` and write it to widgets/<slug>. Auto-push starts off
# and the import counts as already pushed, so nothing is re-pushed unchanged.
export def import-one [uuid: string, slug: string]: nothing -> record {
  let existing = (managed-by $uuid)
  if ($existing | is-not-empty) {
    return {ok: false, error: $"Already imported as ($existing | first).", slug: $slug}
  }
  let r = (do (client).get $uuid)
  if not $r.ok { return {ok: false, error: $r.error, slug: $slug} }
  let tpl = $r.data
  # From here on use the store's canonical uuid, not the route's spelling.
  let uuid = ($tpl | get --optional uuid)
  if not (valid-uuid $uuid) { return {ok: false, error: "BigCommerce returned a template without a valid uuid.", slug: $slug} }
  let existing = (managed-by $uuid)
  if ($existing | is-not-empty) {
    return {ok: false, error: $"Already imported as ($existing | first).", slug: $slug}
  }
  if ($tpl | get --optional kind) != "custom" {
    return {ok: false, error: "Only custom widget templates can be imported.", slug: $slug}
  }
  let name = ($tpl | get --optional name)
  let body = ($tpl | get --optional template)
  let schema = ($tpl | get --optional schema)
  if ($name | describe) != "string" or ($body | describe) != "string" or not (($schema | describe) =~ '^(list|table)') {
    return {ok: false, error: "BigCommerce returned a template without a usable name, template or schema.", slug: $slug}
  }
  let query = (non-empty-query ($tpl | get --optional storefront_api_query))
  # Computed before the write: nothing that can throw may sit between the
  # folder landing and the store appends.
  let hash = (payload-hash $name $body $schema $query)
  let w = (widget import $slug $tpl)
  if not $w.ok { return {ok: false, error: $w.error, slug: $slug} }
  null | .append $"settings.($slug)" --meta {autopush: false} --ttl "last:10" | ignore
  null | .append $"pushed.($slug)" --meta {hash: $hash, uuid: $uuid} --ttl "last:10" | ignore
  {ok: true, error: null, slug: $slug}
}

const MANAGED_REFUSAL = "Delete it from the widget list instead"
const CONFIRM_MISMATCH = "Type the template name exactly to confirm."

# Re-fetch `uuid` for a delete: {ok, error, template}. Unknown uuids carry the
# bc 404 text; templates whose kind is not "custom" are refused (built-ins are
# never deleted here). `template.uuid` is the store's canonical uuid: callers
# use it, not the route's spelling, for the managed check, URLs and delete.
export def store-template [uuid: string]: nothing -> record {
  let r = (do (client).get $uuid)
  if not $r.ok { return {ok: false, error: $r.error, template: null} }
  if ($r.data | get --optional kind) != "custom" {
    return {ok: false, error: "Only custom widget templates can be deleted here.", template: null}
  }
  if not (valid-uuid ($r.data | get --optional uuid)) {
    return {ok: false, error: "BigCommerce returned a template without a valid uuid.", template: null}
  }
  {ok: true, error: null, template: $r.data}
}

# Refusal text when a local widget manages any of `uuids` (case-insensitive), else null.
export def managed-refusal [...uuids: string]: nothing -> any {
  let slugs = ($uuids | each {|u| managed-by $u } | flatten | uniq)
  if ($slugs | is-empty) { return null }
  $"widgets/($slugs | first) manages this template. ($MANAGED_REFUSAL)."
}

# Delete custom template `uuid` from BigCommerce. Refused when a local widget
# manages it; `confirm` must equal the template name exactly (no trim,
# case-sensitive). A 404 on delete means it was already gone: success with a
# note. {ok, error, name, note}.
export def delete-store [uuid: string, confirm: string]: nothing -> record {
  let t = (store-template $uuid)
  if not $t.ok { return {ok: false, error: $t.error, name: null, note: null} }
  let name = ($t.template | get --optional name)
  let canonical = $t.template.uuid
  let refusal = (managed-refusal $uuid $canonical)
  if $refusal != null { return {ok: false, error: $refusal, name: $name, note: null} }
  if ($name | describe) != "string" or $name == "" or $confirm != $name {
    return {ok: false, error: $CONFIRM_MISMATCH, name: $name, note: null}
  }
  let d = (do (client).delete $canonical)
  if $d.ok { return {ok: true, error: null, name: $name, note: null} }
  if $d.status == 404 { return {ok: true, error: null, name: $name, note: "It was already gone."} }
  {ok: false, error: $d.error, name: $name, note: null}
}

const LOCAL_CONFIRM_MISMATCH = "Type the widget slug exactly to confirm."

# Delete local widget `slug` (its folder in widgets/). `confirm` must equal the
# slug exactly (no trim, case-sensitive). With `also_store` and a template
# uuid in widget.json, the BigCommerce template is deleted first; any failure
# there but 404 (already gone) keeps the folder. Then the per-slug store state
# is reset so a future widget reusing the slug starts clean. {ok, error, name}.
export def delete-local [slug: string, confirm: string, also_store: bool]: nothing -> record {
  # Checked before any store call, so the store is never changed for a folder
  # that cannot be removed (bad slug, missing, symlink).
  let err = (widget removable $slug)
  if $err != null { return {ok: false, error: $err, name: null} }
  let w = (widget load $slug)
  if not $w.ok { return {ok: false, error: $w.error, name: null} }
  let meta = if ($w.meta | describe | str starts-with "record") { $w.meta } else { {} }
  let name = ($meta | get --optional name | default $slug | into string)
  if $confirm != $slug { return {ok: false, error: $LOCAL_CONFIRM_MISMATCH, name: $name} }
  let uuid = ($meta | get --optional bigcommerce.template_uuid)
  mut store_deleted = false
  if $also_store and ($uuid | describe) == "string" {
    if not (valid-uuid $uuid) {
      return {ok: false, error: "widget.json has an invalid template uuid, so the store template cannot be deleted from here. Nothing was removed.", name: $name}
    }
    # Another local widget mapped to the same template would lose it too.
    let others = (managed-by $uuid | where $it != $slug)
    if ($others | is-not-empty) {
      return {ok: false, error: $"widgets/($others | first) also uses this template. Delete the folder without the store option, or delete that widget first.", name: $name}
    }
    let d = (do (client).delete $uuid)
    if not $d.ok and $d.status != 404 { return {ok: false, error: $d.error, name: $name} }
    $store_deleted = true
  }
  let r = (widget remove $slug)
  if not $r.ok {
    let msg = if $store_deleted {
      $"The BigCommerce template was already deleted, but the folder could not be removed: ($r.error) Pushing this widget again would re-create the template."
    } else { $r.error }
    return {ok: false, error: $msg, name: $name}
  }
  null | .append $"settings.($slug)" --meta {autopush: true} --ttl "last:10" | ignore
  null | .append $"pushed.($slug)" --meta {} --ttl "last:10" | ignore
  {ok: true, error: null, name: $name}
}
