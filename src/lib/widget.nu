# Widget folders: widgets/<slug>/{widget.json,template.html,schema.json,config.json}.
# The directory comes from $env.LILCOMMERCE_WIDGETS_DIR.

const STARTER = (path self ../starter/card)

def widgets-dir []: nothing -> string {
  $env | get --optional LILCOMMERCE_WIDGETS_DIR | default ""
}

def widget-path [slug: string, file: string]: nothing -> string {
  widgets-dir | path join $slug $file
}

def read-raw [slug: string, file: string]: nothing -> any {
  let p = (widget-path $slug $file)
  if ($p | path exists) { open --raw $p } else { null }
}

# Widgets that have a widget.json, ignoring names starting with . or _.
export def "list" []: nothing -> table<slug: string, name: string, template_uuid: any, storefront_api_query: any> {
  let root = (widgets-dir)
  if $root == "" or not ($root | path exists) { return [] }
  ls --short-names $root
  | where type == dir
  | where {|d| not ($d.name | str starts-with ".") and not ($d.name | str starts-with "_") }
  | where {|d| (widget-path $d.name widget.json) | path exists }
  | sort-by name
  | each {|d|
    let meta = (try { open (widget-path $d.name widget.json) } catch { {} })
    {
      slug: $d.name
      name: ($meta | get --optional name | default $d.name)
      template_uuid: ($meta | get --optional bigcommerce.template_uuid)
      storefront_api_query: ($meta | get --optional bigcommerce.storefront_api_query)
    }
  }
}

export def "load" [slug: string]: nothing -> record {
  let dir = (widgets-dir | path join $slug)
  if ($slug | str contains "/") or $slug == ".." or not ($dir | path exists) {
    return {
      ok: false, slug: $slug, dir: $dir, meta: null, template: null,
      schema_raw: null, config_raw: null,
      error: $"Widget '($slug)' not found in widgets/"
    }
  }
  let meta = (try { open (widget-path $slug widget.json) } catch { null })
  {
    ok: true, slug: $slug, dir: $dir, meta: $meta
    template: (read-raw $slug template.html)
    schema_raw: (read-raw $slug schema.json)
    config_raw: (read-raw $slug config.json)
    error: null
  }
}

# null if valid, else a message.
export def "valid-slug" [slug: string]: nothing -> any {
  if ($slug | str length) > 40 {
    "Use 40 characters or fewer."
  } else if ($slug | parse --regex '^[a-z0-9]+(-[a-z0-9]+)*$' | is-empty) {
    "Use lowercase letters, digits and single hyphens only (e.g. summer-cards)."
  } else if (widgets-dir | path join $slug | path exists) {
    $"A widget named '($slug)' already exists."
  } else {
    null
  }
}

def save-meta [slug: string, meta: record] {
  ($meta | to json --indent 2) + "\n" | save --force (widget-path $slug widget.json)
}

export def "scaffold" [slug: string, name: string]: nothing -> record {
  let err = (valid-slug $slug)
  if $err != null { return {ok: false, error: $err} }
  let root = (widgets-dir)
  if $root == "" { return {ok: false, error: "LILCOMMERCE_WIDGETS_DIR is not set"} }
  mkdir $root
  let dest = ($root | path join $slug)
  try {
    cp --recursive $STARTER $dest
    # The packaged starter lives in the read-only Nix store; cp keeps its modes.
    ^chmod -R u+w $dest
    save-meta $slug {name: $name, bigcommerce: {template_uuid: null}}
    {ok: true}
  } catch {|e|
    {ok: false, error: $e.msg}
  }
}

export def "set-uuid" [slug: string, uuid: string] {
  let meta = (open (widget-path $slug widget.json))
  save-meta $slug ($meta | upsert bigcommerce ($meta | get --optional bigcommerce | default {} | upsert template_uuid $uuid))
}

def is-list []: any -> bool {
  ($in | describe) =~ '^(list|table)'
}

def is-record []: any -> bool {
  ($in | describe) =~ '^record'
}

# {id: default} for each setting that has both.
def setting-defaults [settings: any]: nothing -> record {
  if not ($settings | is-list) { return {} }
  $settings
  | where {|s| ($s | is-record) and ($s | columns | any {|c| $c == "id" }) and ($s | columns | any {|c| $c == "default" }) and (($s.id | describe) == "string") }
  | reduce --fold {} {|s, acc| $acc | upsert $s.id $s.default }
}

# Default config values for a Page Builder schema.
export def "schema-defaults" [schema: any]: nothing -> record {
  if not ($schema | is-list) { return {} }
  $schema | reduce --fold {} {|e, acc|
    if not ($e | is-record) { return $acc }
    let t = ($e | get --optional type)
    let part = if $t == "tab" {
      let sections = ($e | get --optional sections)
      if ($sections | is-list) {
        $sections | where {|s| $s | is-record } | reduce --fold {} {|s, a| $a | merge (setting-defaults ($s | get --optional settings)) }
      } else { {} }
    } else if $t == "hidden" {
      setting-defaults ($e | get --optional settings)
    } else if $t == "array" and (($e | get --optional id | describe) == "string") {
      let n = ($e | get --optional defaultCount | default 0)
      let n = if ($n | describe) == "int" { [([$n 0] | math max) 100] | math min } else { 0 }
      let item = (schema-defaults ($e | get --optional schema))
      {($e.id): (0..<$n | each { $item })}
    } else { {} }
    $acc | merge $part
  }
}

def slug-clean [max: int]: string -> string {
  let t = ($in | str downcase | str replace --all --regex '[^a-z0-9]+' '-' | str trim --char '-')
  $t | str substring 0..<([$max, ($t | str length)] | math min) | str trim --char '-'
}

# Folder-safe slug from a display name; avoids existing folders and --taken.
export def "slugify" [name: string, uuid: string, --taken: list<string> = []]: nothing -> string {
  let base = ($name | slug-clean 40)
  let base = if $base == "" {
    $"widget-($uuid | str replace --all '-' '' | slug-clean 8)"
  } else { $base }
  let root = (widgets-dir)
  let used = {|c: string| ($c in $taken) or ($root != "" and ($root | path join $c | path exists)) }
  mut cand = $base
  mut n = 1
  while (do $used $cand) {
    $n += 1
    let suffix = $"-($n)"
    $cand = $"($base | slug-clean (40 - ($suffix | str length)))($suffix)"
  }
  $cand
}

def save-json [path: string, value: any] {
  ($value | to json --indent 2) + "\n" | save --force $path
}

# Write a BigCommerce template {uuid, name, template, schema, storefront_api_query?} to widgets/<slug>.
export def "import" [slug: string, tpl: record]: nothing -> record {
  let err = (valid-slug $slug)
  if $err != null { return {ok: false, error: $err} }
  let root = (widgets-dir)
  if $root == "" { return {ok: false, error: "LILCOMMERCE_WIDGETS_DIR is not set"} }
  let tmp = ($root | path join $".import-($slug)-(random uuid | str substring 0..<8)")
  try {
    mkdir $tmp
    $tpl.template | save --raw --force ($tmp | path join template.html)
    save-json ($tmp | path join schema.json) $tpl.schema
    save-json ($tmp | path join config.json) (schema-defaults $tpl.schema)
    let query = ($tpl | get --optional storefront_api_query | default "")
    let bc = {template_uuid: $tpl.uuid}
    let bc = if ($query | describe) == "string" and $query != "" { $bc | insert storefront_api_query $query } else { $bc }
    save-json ($tmp | path join widget.json) {name: $tpl.name, bigcommerce: $bc}
    mv $tmp ($root | path join $slug)
    {ok: true, error: null}
  } catch {|e|
    rm --recursive --force $tmp
    {ok: false, error: $e.msg}
  }
}

# null when `remove` would delete widgets/<slug>, else the reason it refuses.
export def "removable" [slug: string]: nothing -> any {
  let root = (widgets-dir)
  if $root == "" { return "LILCOMMERCE_WIDGETS_DIR is not set" }
  if ($slug | str length) > 40 or ($slug | parse --regex '^[a-z0-9]+(-[a-z0-9]+)*$' | is-empty) {
    return $"Invalid widget name '($slug)'."
  }
  let dir = ($root | path join $slug)
  if ($dir | path type) != "dir" or (ls --long --directory $dir | first | get type) == "symlink" {
    return $"Widget '($slug)' not found in widgets/"
  }
  null
}

# Delete widgets/<slug>; never touches anything outside the widgets dir.
export def "remove" [slug: string]: nothing -> record {
  let err = (removable $slug)
  if $err != null { return {ok: false, error: $err} }
  try {
    rm --recursive (widgets-dir | path join $slug)
    {ok: true, error: null}
  } catch {|e|
    {ok: false, error: $e.msg}
  }
}
