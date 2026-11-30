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
export def "list" []: nothing -> table<slug: string, name: string, template_uuid: any> {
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
