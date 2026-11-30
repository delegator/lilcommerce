# Widget folder watcher: POSTs each change to any file directly inside
# $LILCOMMERCE_WIDGETS_DIR/<slug>/ to the builder server's /_changed. Runs as plain `nu`
# (started by `lilcommerce`). The server may be down or restarting: connection
# errors are logged and skipped.

const SLUG_RE = '^[a-z0-9]+(-[a-z0-9]+)*$'

# true for any file directly inside <root>/<slug>/ (any basename). macOS
# FSEvents reports BSD `sed -i` and editor atomic saves on their temp path
# (e.g. `.!58252!template.html`, `template.html___jb_tmp___`) with no
# new_path, so filtering on the four widget file names misses real saves.
# Extra runs are cheap: the pipeline's payload-hash dedupe skips no-op pushes.
# Nested paths, files directly in root and anything outside are ignored.
export def should-notify [path: string, root: string]: nothing -> bool {
  # macOS may report /private/var/... for /var/...: try raw, then expanded.
  let rel = try { $path | path relative-to $root } catch {
    try { $path | path expand | path relative-to ($root | path expand) } catch { null }
  }
  if $rel == null { return false }
  let parts = ($rel | path split)
  ($parts | length) == 2 and ($parts.0 | parse --regex $SLUG_RE | is-not-empty)
}

# Paths a watch event touches: `path` and, for renames, `new_path`.
export def change-paths [e: record]: nothing -> list<string> {
  [($e | get --optional path) ($e | get --optional new_path)] | compact
}

def main [] {
  let root = ($env | get --optional LILCOMMERCE_WIDGETS_DIR | default "")
  if $root == "" { error make {msg: "LILCOMMERCE_WIDGETS_DIR is not set — start the builder with `lilcommerce`, which sets it"} }
  let port = ($env | get --optional LILCOMMERCE_PORT | default "3001")
  let url = $"http://127.0.0.1:($port)/_changed"
  mkdir $root
  print --stderr $"watching ($root) -> ($url)"

  watch $root --debounce 1sec --quiet
  | each {|e|
    # One post per event: the first of path/new_path inside a slug folder
    # (the server only needs the slug; /_changed accepts any depth >= 2).
    let path = (change-paths $e | where {|p| should-notify $p $root } | get --optional 0)
    if $path == null { return }
    try {
      http post --content-type application/json $url {path: $path} | ignore
    } catch {|err|
      print --stderr $"lilcommerce watch: could not reach ($url): ($err.msg)"
    }
  }
  | ignore
}
