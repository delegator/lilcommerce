# Launcher logic for `lilcommerce`: settings (flag > env > default), the
# stable cached port, the xs store location and argument parsing. Everything
# here is pure except the port cache, the busy check, the instance lock and
# store-dir's mkdir/link/.gitignore.

use live.nu

# Byte limit for a Unix socket path on macOS (104 incl. the trailing NUL).
const SOCK_MAX = 103

# Value-taking flags of the launcher, mapped to their settings field.
const VALUE_FLAGS = {
  "--project": project
  "--widgets-dir": widgets_dir
  "--data-dir": data_dir
  "--port": port
  "--preview-css": preview_css
}

def env-str [name: string]: nothing -> any {
  let v = ($env | get --optional $name)
  if $v == null or ($v | into string | str trim) == "" { null } else { $v | into string | str trim }
}

def to-port [v: string, what: string]: nothing -> int {
  let n = try { $v | into int } catch { null }
  if $n == null or $n < 1 or $n > 65535 {
    error make {msg: $"($what) must be a port number \(1-65535\), got '($v)'"}
  }
  $n
}

# Resolve settings: flag > environment variable > default. An explicit
# --project means "this project": its widgets/data defaults then ignore
# LILCOMMERCE_WIDGETS_DIR and PRJ_DATA_DIR (explicit dir flags still win).
export def settings [
  --project: string        # project root (env PRJ_ROOT, default: current directory)
  --widgets-dir: string    # widgets folder (env LILCOMMERCE_WIDGETS_DIR, default: <project>/widgets)
  --data-dir: string       # state folder (env PRJ_DATA_DIR + /lilcommerce, default: <project>/.data/lilcommerce)
  --port: int              # explicit port (env LILCOMMERCE_PORT, default: cached)
  --store-live             # mark the store live (env LILCOMMERCE_STORE_LIVE)
  --preview-css: list<string> # preview stylesheet URLs (env LILCOMMERCE_PREVIEW_CSS, space-separated)
]: nothing -> record {
  let project_flag = ($project != null)
  let project = ($project | default (env-str PRJ_ROOT) | default $env.PWD | path expand)
  let env_widgets = if $project_flag { null } else { env-str LILCOMMERCE_WIDGETS_DIR }
  let widgets_dir = ($widgets_dir | default $env_widgets | default ($project | path join widgets) | path expand)
  let prj_data = if $project_flag { null } else { env-str PRJ_DATA_DIR }
  let data_dir = (
    $data_dir
    | default (if $prj_data != null { $prj_data | path join lilcommerce })
    | default ($project | path join .data lilcommerce)
    | path expand
  )
  let env_port = (env-str LILCOMMERCE_PORT)
  let port = ($port | default (if $env_port != null { to-port $env_port LILCOMMERCE_PORT }))
  let store_live = ($store_live or (live truthy ($env | get --optional LILCOMMERCE_STORE_LIVE)))
  let preview_css = (
    $preview_css
    | default ((env-str LILCOMMERCE_PREVIEW_CSS) | default "" | split row --regex '\s+' | where $it != "")
  )
  {
    project: $project
    widgets_dir: $widgets_dir
    data_dir: $data_dir
    port: $port
    port_explicit: ($port != null)
    store_live: $store_live
    preview_css: $preview_css
  }
}

# The `port` builtin, wrapped before the module's own `port` (exported as an
# alias at the end) would shadow it: Nushell predeclares a module's commands.
def free-port []: nothing -> int { port }
def probe-port [p: int]: nothing -> int { port $p $p }

# true when something is listening on 127.0.0.1:<port> (we cannot bind it).
export def port-busy [port: int]: nothing -> bool {
  try { probe-port $port | ignore; false } catch { true }
}

# The port to serve on: explicit (never cached), cached in <data_dir>/port,
# or a new free one (written to the cache). --reset ignores the cache.
# A busy cached port is an error: the URL must not change silently.
def resolve-port [settings: record, --reset]: nothing -> record {
  if $settings.port != null {
    return {port: $settings.port, source: explicit}
  }
  let cache = ($settings.data_dir | path join port)
  let cached = if $reset or not ($cache | path exists) { null } else {
    let n = try { open --raw $cache | str trim | into int } catch { null }
    if $n != null and $n >= 1 and $n <= 65535 { $n }
  }
  if $cached != null {
    if (port-busy $cached) {
      error make {msg: $"Port ($cached) \(cached in ($settings.data_dir)/port\) is in use. Stop the other process or run: lilcommerce --reset-port"}
    }
    return {port: $cached, source: cached}
  }
  let picked = (free-port)
  mkdir $settings.data_dir
  $"($picked)\n" | save --force $cache
  {port: $picked, source: new}
}

# Directory to pass to http-nu --store. The store lives in <data_dir>/store;
# xs also binds its API socket at <store>/sock, and macOS limits socket paths
# to 103 bytes. http-nu 0.19 has no option to skip that socket, so for deep
# data dirs a short symlink $TMPDIR/lc-<12 hex of sha256(data_dir)> pointing
# at the real store is passed instead: the socket address is short while the
# socket file and all state stay under <data_dir>.
export def store-dir [data_dir: string]: nothing -> string {
  let real = ($data_dir | path expand | path join store)
  mkdir $real
  # Keep the state out of git even without the devshell's data-ignore.
  let gi = ($data_dir | path expand | path join .gitignore)
  if not ($gi | path exists) { "*\n" | save $gi }
  if ($"($real)/sock" | str length --utf-8-bytes) <= $SOCK_MAX { return $real }
  let name = $"lc-($data_dir | hash sha256 | str substring 0..11)"
  let tmp = ($env | get --optional TMPDIR | default "" | str trim --right --char "/")
  let base = if $tmp != "" and ($"($tmp)/($name)/sock" | str length --utf-8-bytes) <= $SOCK_MAX { $tmp } else { "/tmp" }
  let link = ($base | path join $name)
  let kind = ([$link] | path type | get --optional 0 | default "")
  if $kind == symlink {
    if ($link | path expand) == ($real | path expand) { return $link }
    rm --force $link
  } else if $kind != "" {
    error make {msg: $"($link) exists and is not a symlink \(lilcommerce needs that path for the store socket link\). Remove it and start again."}
  }
  ^ln -s $real $link
  $link
}

# One LilCommerce per data dir: <data_dir>/lilcommerce.pid holds the
# supervisor's pid and the port (one per line). The launcher writes it with its
# own pid just before exec'ing the supervisor (same pid); supervise.sh removes
# it on exit. A lock whose pid is not alive (or unreadable) is stale.
export def lock-path [data_dir: string]: nothing -> string {
  $data_dir | path expand | path join lilcommerce.pid
}

def pid-alive [pid: int]: nothing -> bool {
  (do { ^kill -0 $pid } | complete).exit_code == 0
}

# The running instance for this data dir as {pid, port}, or null.
export def running [data_dir: string]: nothing -> any {
  let lock = (lock-path $data_dir)
  if not ($lock | path exists) { return null }
  let l = try { open --raw $lock | lines | each { str trim | into int } } catch { [] }
  if ($l | length) < 2 { return null }
  let r = {pid: $l.0, port: $l.1}
  if $r.pid > 0 and (pid-alive $r.pid) { $r } else { null }
}

# Write the lock for pid/port (replacing a stale one).
export def write-lock [data_dir: string, pid: int, port: int]: nothing -> string {
  let lock = (lock-path $data_dir)
  mkdir ($lock | path dirname)
  $"($pid)\n($port)\n" | save --force $lock
  $lock
}

# Parse the launcher's command line. Value flags accept `--flag v` and
# `--flag=v`; --preview-css may repeat. Unknown flags are errors.
export def parse-args [args: list<string>]: nothing -> record {
  mut flags: record = {project: null, widgets_dir: null, data_dir: null, port: null, store_live: false, preview_css: null}
  mut help = false
  mut reset = false
  mut i = 0
  let n = ($args | length)
  while $i < $n {
    let a = ($args | get $i)
    let eq = ($a | str index-of "=")
    let name = if ($a | str starts-with "--") and $eq > 0 { $a | str substring 0..<$eq } else { $a }
    if $name in [--help -h] {
      $help = true
    } else if $name == "--reset-port" {
      $reset = true
    } else if $name == "--store-live" {
      $flags.store_live = true
    } else if $name in $VALUE_FLAGS {
      let value = if $name != $a {
        $a | str substring ($eq + 1)..
      } else {
        $i += 1
        if $i >= $n { error make {msg: $"($name) needs a value"} }
        $args | get $i
      }
      let field = ($VALUE_FLAGS | get $name)
      if $field == port {
        $flags.port = (to-port $value "--port")
      } else if $field == preview_css {
        $flags.preview_css = (($flags.preview_css | default []) | append $value)
      } else {
        $flags = ($flags | upsert $field $value)
      }
    } else {
      error make {msg: $"unknown argument '($a)' \(see lilcommerce --help\)"}
    }
    $i += 1
  }
  {help: $help, reset_port: $reset, flags: $flags}
}

# `launch port`: an alias so the module's command can be named like the builtin
# it uses (see free-port).
export alias port = resolve-port
