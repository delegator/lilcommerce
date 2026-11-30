# LilCommerce launcher: `lilcommerce` resolves settings and the port once,
# then runs the widget watcher and the http-nu builder server together under
# supervise.sh: Ctrl-C stops both (exit 0); if either exits, the other is
# stopped and the launcher exits non-zero naming it.
#
# Source files are found via LILCOMMERCE_SRC (set by the package wrapper),
# else this file's directory. Test seams: LILCOMMERCE_WATCH_CMD and
# LILCOMMERCE_SERVE_CMD replace the children with a `nu -c <cmd>` script.
# One instance per data dir: a live <data-dir>/lilcommerce.pid (see
# launch.nu `running`) makes the launcher refuse to start.
# The supervisor needs bash >= 5.1: LILCOMMERCE_BASH (set by the package
# wrapper to Nix bash), else `bash` from PATH.

use lib/launch.nu

const SELF_DIR = (path self .)

const HELP = "LilCommerce: local BigCommerce Page Builder widget builder.

Usage:
  lilcommerce [flags]       serve the builder for one project
  lilcommerce test-live     run the live BigCommerce test (creates and deletes a zz-test-* template)

Flags (flag > environment variable > default):
  --project <dir>           project root            env PRJ_ROOT, default: current directory
  --widgets-dir <dir>       widget folders          env LILCOMMERCE_WIDGETS_DIR, default: <project>/widgets
  --data-dir <dir>          state (port, store)     env PRJ_DATA_DIR (+/lilcommerce), default: <project>/.data/lilcommerce
  --port <n>                serve on this port      env LILCOMMERCE_PORT, default: cached in <data-dir>/port
  --reset-port              pick a new free port and overwrite the cache
  --preview-css <url>       preview stylesheet (repeatable)  env LILCOMMERCE_PREVIEW_CSS (space-separated)
  --store-live              the store is live: no auto-push or forced Push  env LILCOMMERCE_STORE_LIVE (true/1/yes)
  -h, --help                show this help

BigCommerce credentials come from BC_STORE_HASH and BC_ACCESS_TOKEN.
The server binds 127.0.0.1 only."

def src-dir []: nothing -> string {
  let v = ($env | get --optional LILCOMMERCE_SRC | default "")
  if $v == "" { $SELF_DIR } else { $v | path expand }
}

def fail [msg: string, code: int = 1] {
  print --stderr $"lilcommerce: ($msg)"
  exit $code
}

def child-cmd [seam: string, default: list<string>]: nothing -> list<string> {
  let override = ($env | get --optional $seam | default "")
  if $override == "" { $default } else { [$nu.current-exe -n -c $override] }
}

def --wrapped main [...args: string] {
  let a = try { launch parse-args $args } catch {|e| fail $e.msg 2 }
  if $a.help { print $HELP; return }
  let f = $a.flags
  let s = try {
    (launch settings --project=$f.project --widgets-dir=$f.widgets_dir --data-dir=$f.data_dir
      --port=$f.port --store-live=$f.store_live --preview-css=$f.preview_css)
  } catch {|e| fail $e.msg }
  # Before any port handling: --reset-port/--port must not start a second
  # server and watcher on the same store.
  let other = (launch running $s.data_dir)
  if $other != null {
    fail $"LilCommerce is already running for this project at http://127.0.0.1:($other.port) \(stop it with Ctrl-C or lilcommerce:stop\)"
  }
  let p = try { launch port $s --reset=$a.reset_port } catch {|e| fail $e.msg }
  if $p.source == explicit and (launch port-busy $p.port) {
    fail $"Port ($p.port) is in use. Stop the other process or choose another port."
  }
  let store = (launch store-dir $s.data_dir)
  let src = (src-dir)

  load-env {
    LILCOMMERCE_SRC: $src
    LILCOMMERCE_PORT: ($p.port | into string)
    LILCOMMERCE_WIDGETS_DIR: $s.widgets_dir
    LILCOMMERCE_STORE_LIVE: ($s.store_live | into string)
    LILCOMMERCE_PREVIEW_CSS: ($s.preview_css | str join " ")
  }

  let watch = (child-cmd LILCOMMERCE_WATCH_CMD [$nu.current-exe -n ($src | path join watch.nu)])
  let serve = (child-cmd LILCOMMERCE_SERVE_CMD [
    http-nu -I ($src | path join lib) --datastar --store $store $"127.0.0.1:($p.port)" ($src | path join serve.nu)
  ])

  print $"\nLilCommerce: http://127.0.0.1:($p.port)\n"
  print $"  project ($s.project)\n  widgets ($s.widgets_dir)\n  state   ($s.data_dir) \(port ($p.source)\)\n"

  # Hand over to the supervisor (see supervise.sh for why it is not Nushell).
  let bash = ($env | get --optional LILCOMMERCE_BASH | default "" | if $in == "" { "bash" } else { $in })
  # `exec` keeps this pid, so the lock names the supervisor, which removes it.
  $env.LILCOMMERCE_LOCK = (launch write-lock $s.data_dir $nu.pid $p.port)
  exec $bash ($src | path join supervise.sh) ($watch | length) ...$watch ...$serve
}

# Run the live BigCommerce test against this project's credentials.
def "main test-live" [] {
  let src = (src-dir)
  let file = (
    [($src | path join tests bc.live.nu) ($src | path join .. tests bc.live.nu)]
    | where ($it | path exists) | get --optional 0
  )
  if $file == null { fail "tests/bc.live.nu not found" }
  ^$nu.current-exe -n -I ($src | path join lib) ($file | path expand)
}
