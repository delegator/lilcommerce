use std/assert
use launch.nu

const LAUNCHER = (path self ../src/lilcommerce.nu)

def --env clear-env [] {
  hide-env --ignore-errors PRJ_ROOT PRJ_DATA_DIR LILCOMMERCE_WIDGETS_DIR LILCOMMERCE_PORT LILCOMMERCE_STORE_LIVE LILCOMMERCE_PREVIEW_CSS
}

let tmp = (mktemp -d | path expand)
# store-dir's short socket links (and the launcher's) go under $tmp, removed below.
$env.TMPDIR = $tmp

# --- settings: defaults (no env) ----------------------------------------------
do {
  clear-env
  cd $tmp
  let s = (launch settings)
  assert equal $s.project $tmp
  assert equal $s.widgets_dir ($tmp | path join widgets)
  assert equal $s.data_dir ($tmp | path join .data lilcommerce)
  assert equal $s.port null
  assert equal $s.port_explicit false
  assert equal $s.store_live false
  assert equal $s.preview_css []
}

# --- settings: env beats default ---------------------------------------------
do {
  clear-env
  cd $tmp
  $env.PRJ_ROOT = "/env/root"
  $env.PRJ_DATA_DIR = "/env/data"
  $env.LILCOMMERCE_WIDGETS_DIR = "/env/widgets"
  $env.LILCOMMERCE_PORT = "4100"
  $env.LILCOMMERCE_STORE_LIVE = "Yes"
  $env.LILCOMMERCE_PREVIEW_CSS = " https://a/x.css   https://b/y.css "
  let s = (launch settings)
  assert equal $s.project "/env/root"
  assert equal $s.widgets_dir "/env/widgets"
  assert equal $s.data_dir "/env/data/lilcommerce"
  assert equal $s.port 4100
  assert equal $s.port_explicit true
  assert equal $s.store_live true
  assert equal $s.preview_css ["https://a/x.css" "https://b/y.css"]

  # --- flag beats env ---
  let f = (launch settings --project /flag/root --widgets-dir /flag/widgets --data-dir /flag/data --port 4200 --store-live --preview-css ["https://c/z.css"])
  assert equal $f.project "/flag/root"
  assert equal $f.widgets_dir "/flag/widgets"
  assert equal $f.data_dir "/flag/data"
  assert equal $f.port 4200
  assert equal $f.port_explicit true
  assert equal $f.store_live true
  assert equal $f.preview_css ["https://c/z.css"]

  # Env store-live false and no flag -> false; empty port env -> not explicit.
  $env.LILCOMMERCE_STORE_LIVE = "no"
  $env.LILCOMMERCE_PORT = ""
  let g = (launch settings)
  assert equal $g.store_live false
  assert equal $g.port null
  assert equal $g.port_explicit false

  # A non-numeric port env is an error, not silently ignored.
  $env.LILCOMMERCE_PORT = "abc"
  let e = (try { launch settings; null } catch {|err| $err.msg })
  assert ($e | str contains "LILCOMMERCE_PORT") $"error: ($e)"
}

# --- settings: --project flag drives the widgets/data defaults ---------------
do {
  clear-env
  let s = (launch settings --project $"($tmp)/p")
  assert equal $s.widgets_dir $"($tmp)/p/widgets"
  assert equal $s.data_dir $"($tmp)/p/.data/lilcommerce"
}

# --- settings: PRJ_ROOT set, cwd is a subdirectory (Review Focus 5) ----------
do {
  clear-env
  let root = ($tmp | path join root)
  mkdir ($root | path join sub)
  $env.PRJ_ROOT = $root
  cd ($root | path join sub)
  let s = (launch settings)
  assert equal $s.project $root
  assert equal $s.widgets_dir $"($root)/widgets"
  assert equal $s.data_dir $"($root)/.data/lilcommerce"
}

# --- parse-args ----------------------------------------------------------------
do {
  let a = (launch parse-args [--project /p --widgets-dir=/w --data-dir /d --port 4300 --reset-port --store-live --preview-css a.css --preview-css b.css])
  assert equal $a.help false
  assert equal $a.reset_port true
  assert equal $a.flags {project: "/p", widgets_dir: "/w", data_dir: "/d", port: 4300, store_live: true, preview_css: ["a.css" "b.css"]}
  let b = (launch parse-args [])
  assert equal $b.flags {project: null, widgets_dir: null, data_dir: null, port: null, store_live: false, preview_css: null}
  assert (launch parse-args [--help]).help
  assert (launch parse-args [-h]).help
  let e1 = (try { launch parse-args [--bogus]; null } catch {|err| $err.msg })
  assert ($e1 | str contains "--bogus") $"error: ($e1)"
  let e2 = (try { launch parse-args [--port abc]; null } catch {|err| $err.msg })
  assert ($e2 | str contains "--port") $"error: ($e2)"
  let e3 = (try { launch parse-args [--project]; null } catch {|err| $err.msg })
  assert ($e3 | str contains "--project") $"error: ($e3)"
}

# --- port: new, then cached ---------------------------------------------------
def settings-for [dir: string, --port: any]: nothing -> record {
  {project: $dir, widgets_dir: $"($dir)/widgets", data_dir: $"($dir)/.data/lilcommerce", port: $port, port_explicit: ($port != null), store_live: false, preview_css: []}
}

do {
  let s = (settings-for ($tmp | path join cache))
  let cache = ($s.data_dir | path join port)
  let first = (launch port $s)
  assert equal $first.source new
  assert (($cache | path exists)) "cache file written"
  assert equal (open --raw $cache | str trim | into int) $first.port
  let second = (launch port $s)
  assert equal $second.source cached
  assert equal $second.port $first.port

  # Corrupt / empty cache is treated as absent and rewritten (Review Focus 1).
  for bad in ["abc" ""] {
    $bad | save --force $cache
    let r = (launch port $s)
    assert equal $r.source new $"cache ($bad | to nuon)"
    assert equal (open --raw $cache | str trim | into int) $r.port
  }

  # --reset re-picks and overwrites the cache.
  "2" | save --force $cache
  let r = (launch port $s --reset)
  assert equal $r.source new
  assert not equal $r.port 2
  assert equal (open --raw $cache | str trim | into int) $r.port
}

# --- port: explicit wins and is not cached ------------------------------------
do {
  let s = (settings-for ($tmp | path join explicit) --port 4567)
  let r = (launch port $s)
  assert equal $r {port: 4567, source: explicit}
  assert (not ($s.data_dir | path join port | path exists)) "explicit port must not be cached"
  # An existing cache is left untouched too.
  mkdir $s.data_dir
  "5001" | save ($s.data_dir | path join port)
  assert equal (launch port $s) {port: 4567, source: explicit}
  assert equal (open --raw ($s.data_dir | path join port)) "5001"
}

# --- port: busy cached port is an error, never a silent switch ---------------
do {
  let s = (settings-for ($tmp | path join busy))
  let p = (launch port $s).port
  assert (not (launch port-busy $p)) "fresh port should be free"
  let j = job spawn { ^http-nu $"127.0.0.1:($p)" -c '{|req| "busy" }' o+e>| ignore }
  mut tries = 0
  while not (launch port-busy $p) and $tries < 50 { sleep 100ms; $tries += 1 }
  assert (launch port-busy $p) "port bound by http-nu should be busy"
  let msg = (try { launch port $s; null } catch {|err| $err.msg })
  job kill $j
  assert equal $msg $"Port ($p) \(cached in ($s.data_dir)/port\) is in use. Stop the other process or run: lilcommerce --reset-port"
}

# --- store dir: short paths use <data_dir>/store; long ones get a short link --
do {
  let short = ($tmp | path join s)
  assert equal (launch store-dir $short) $"($short)/store"
  assert ($"($short)/store" | path exists)

  let long = ($tmp | path join ("" | fill --width 120 --character x) .data lilcommerce)
  let store = (launch store-dir $long)
  assert (($"($store)/sock" | str length --utf-8-bytes) <= 103) $"socket path too long: ($store)"
  assert equal ($store | path basename) $"lc-($long | hash sha256 | str substring 0..11)"
  assert equal ($store | path dirname) $tmp
  # The link resolves to the real store under the data dir: state stays per project.
  assert equal ($store | path expand) ($"($long)/store" | path expand)
  # Idempotent.
  assert equal (launch store-dir $long) $store
}

# --- supervision: a dying child stops the other, exit non-zero naming it -----
def launcher-run [dir: string, watch_cmd: string, serve_cmd: string]: nothing -> record {
  let t0 = (date now)
  let r = (
    with-env {LILCOMMERCE_WATCH_CMD: $watch_cmd, LILCOMMERCE_SERVE_CMD: $serve_cmd} {
      ^timeout 20 nu -n $LAUNCHER --project $dir --port 4999 | complete
    }
  )
  $r | insert elapsed ((date now) - $t0)
}

def alive [pid_file: string]: nothing -> bool {
  let pid = (open --raw $pid_file | str trim | into int)
  ps | where pid == $pid | is-not-empty
}

do {
  let dir = ($tmp | path join sup1)
  mkdir $dir
  let pidf = ($dir | path join serve.pid)
  let r = (launcher-run $dir "sleep 1sec; print 'fake watcher'; exit 1" $"$nu.pid | save -f ($pidf); sleep 30sec")
  let out = $"($r.stdout)($r.stderr)"
  assert ($r.exit_code != 0) $"exit code ($r.exit_code): ($out)"
  assert ($r.elapsed < 5sec) $"took ($r.elapsed)"
  assert ($out | str contains "watcher exited") $"output: ($out)"
  assert ($out | str contains "fake watcher") "child output is shown"
  sleep 300ms
  assert (not (alive $pidf)) "server child should be stopped"
}

do {
  let dir = ($tmp | path join sup2)
  mkdir $dir
  let pidf = ($dir | path join watch.pid)
  let r = (launcher-run $dir $"$nu.pid | save -f ($pidf); sleep 30sec" "sleep 1sec; exit 2")
  let out = $"($r.stdout)($r.stderr)"
  assert ($r.exit_code != 0) $"exit code ($r.exit_code): ($out)"
  assert ($r.elapsed < 5sec) $"took ($r.elapsed)"
  assert ($out | str contains "server exited") $"output: ($out)"
  sleep 300ms
  assert (not (alive $pidf)) "watcher child should be stopped"
}

# --- help ----------------------------------------------------------------------
do {
  let r = (^nu -n $LAUNCHER --help | complete)
  assert equal $r.exit_code 0
  for f in [--project --widgets-dir --data-dir --port --reset-port --preview-css --store-live test-live] {
    assert ($r.stdout | str contains $f) $"help mentions ($f)"
  }
}

rm -rf $tmp
print "launch.test.nu: ok"
