# Store administration for the builder: list BigCommerce custom widget
# templates that no local widget manages, and import one into widgets/<slug>.
# Import only reads from BigCommerce; it never writes there.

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
  $"slug_($uuid | str replace --all '-' '')"
}

# Id of a row's inline error element.
export def error-id [uuid: string]: nothing -> string {
  $"import-error-($uuid | str replace --all '-' '')"
}

def non-empty-query [q: any]: nothing -> any {
  if ($q | describe) == "string" and $q != "" { $q } else { null }
}

# Custom templates on the store that no widget in widgets/ manages.
# {ok, error, rows, total, managed}: rows sorted by name, each with a
# pre-filled slug distinct from folders and from earlier rows.
export def unmanaged []: nothing -> record {
  let r = (do (client).list)
  if not $r.ok {
    return {ok: false, error: $r.error, rows: [], total: 0, managed: []}
  }
  let custom = ($r.data | default [] | where {|t| ($t | get --optional kind) == "custom" })
  let local = (widget list)
  let local_uuids = ($local | get template_uuid | where {|u| ($u | describe) == "string" })
  let store_uuids = ($custom | get --optional uuid | default [])
  let managed = ($local | where {|w| $w.template_uuid in $store_uuids } | get slug)
  let rows = (
    $custom
    | where {|t| $t.uuid not-in $local_uuids }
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
  let existing = (widget list | where template_uuid == $uuid)
  if ($existing | is-not-empty) {
    return {ok: false, error: $"Already imported as ($existing | first | get slug).", slug: $slug}
  }
  let r = (do (client).get $uuid)
  if not $r.ok { return {ok: false, error: $r.error, slug: $slug} }
  let tpl = $r.data
  let w = (widget import $slug $tpl)
  if not $w.ok { return {ok: false, error: $w.error, slug: $slug} }
  let query = (non-empty-query ($tpl | get --optional storefront_api_query))
  let hash = (payload-hash $tpl.name $tpl.template $tpl.schema $query)
  null | .append $"settings.($slug)" --meta {autopush: false} --ttl "last:10" | ignore
  null | .append $"pushed.($slug)" --meta {hash: $hash, uuid: $uuid} --ttl "last:10" | ignore
  {ok: true, error: null, slug: $slug}
}
