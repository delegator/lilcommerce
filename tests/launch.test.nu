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

# --- settings: an explicit --project ignores env widgets/data dirs (ruling) ----
do {
  clear-env
  $env.PRJ_DATA_DIR = "/env/data"
  $env.LILCOMMERCE_WIDGETS_DIR = "/env/widgets"
  let p = $"($tmp)/q"
  let s = (launch settings --project $p)
  assert equal $s.widgets_dir $"($p)/widgets"
  assert equal $s.data_dir $"($p)/.data/lilcommerce"
  # Explicit dir flags still win over the --project defaults.
  let f = (launch settings --project $p --widgets-dir /flag/w --data-dir /flag/d)
  assert equal $f.widgets_dir "/flag/w"
  assert equal $f.data_dir "/flag/d"
  # Without --project the env still applies.
  let e = (launch settings)
  assert equal $e.widgets_dir "/env/widgets"
  assert equal $e.data_dir "/env/data/lilcommerce"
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

  # A real directory squatting on the link path is an error naming it.
  let long2 = ($tmp | path join ("" | fill --width 120 --character y) .data lilcommerce)
  let squat = ($tmp | path join $"lc-($long2 | hash sha256 | str substring 0..11)")
  mkdir $squat
  let msg = (try { launch store-dir $long2; null } catch {|err| $err.msg })
  assert ($msg != null and ($msg | str contains $squat)) $"error: ($msg)"
  assert (($squat | path type) == dir) "the squatting directory is left alone"
}

# --- data dir: store-dir writes <data_dir>/.gitignore (`*`) only if absent ------
do {
  let fresh = ($tmp | path join gi-fresh)
  launch store-dir $fresh | ignore
  assert equal (open --raw ($fresh | path join .gitignore)) "*\n"
  let kept = ($tmp | path join gi-kept)
  mkdir $kept
  "# mine\n!keep\n" | save ($kept | path join .gitignore)
  launch store-dir $kept | ignore
  assert equal (open --raw ($kept | path join .gitignore)) "# mine\n!keep\n"
}

# --- lock: `running` reads <data_dir>/lilcommerce.pid ---------------------------
const DEAD_PID = 2147483000
# A live pid for "another LilCommerce" (killed at the end of the file).
let LIVE_PID = (^sh -c 'sleep 600 >/dev/null 2>&1 & echo $!' | str trim | into int)
do {
  let d = ($tmp | path join lockunit)
  mkdir $d
  let lock = ($d | path join lilcommerce.pid)
  assert equal (launch lock-path $d) $lock
  assert equal (launch running $d) null
  $"($LIVE_PID)\n4555\n" | save --force $lock
  assert equal (launch running $d) {pid: $LIVE_PID, port: 4555}
  $"($DEAD_PID)\n4555\n" | save --force $lock
  assert equal (launch running $d) null
  "garbage" | save --force $lock
  assert equal (launch running $d) null
}

# --- supervision: a dying child stops the other, exit non-zero naming it -----
def launcher-run [dir: string, watch_cmd: string, serve_cmd: string, extra: list<string> = []]: nothing -> record {
  let t0 = (date now)
  let r = (
    with-env {LILCOMMERCE_WATCH_CMD: $watch_cmd, LILCOMMERCE_SERVE_CMD: $serve_cmd} {
      ^timeout 20 nu -n $LAUNCHER --project $dir --port (port) ...$extra | complete
    }
  )
  $r | insert elapsed ((date now) - $t0)
}

hide-env --ignore-errors LILCOMMERCE_BASH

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

# --- banner: the printed URL is the bound address (127.0.0.1) -------------------
do {
  let dir = ($tmp | path join banner)
  mkdir $dir
  let r = (launcher-run $dir "sleep 30sec" "sleep 1sec; exit 2")
  assert ($r.stdout =~ 'LilCommerce: http://127\.0\.0\.1:\d+') $"stdout: ($r.stdout)"
  assert (not ($r.stdout | str contains "localhost")) $"stdout: ($r.stdout)"
}

# --- lock: one LilCommerce per data dir ---------------------------------------
# Runs the launcher without --port (children exit at once if they ever start).
def launcher-bare [dir: string, args: list<string> = [], --watch: string = "exit 5", --serve: string = "exit 5"]: nothing -> record {
  with-env {LILCOMMERCE_WATCH_CMD: $watch, LILCOMMERCE_SERVE_CMD: $serve} {
    ^timeout 20 nu -n $LAUNCHER --project $dir ...$args | complete
  }
}

# A live lock refuses to start, whatever port flags are given, and touches nothing.
do {
  let dir = ($tmp | path join lock-live)
  let data = ($dir | path join .data lilcommerce)
  mkdir $data
  let lock = ($data | path join lilcommerce.pid)
  $"($LIVE_PID)\n4555\n" | save $lock
  "4556\n" | save ($data | path join port)
  let want = "lilcommerce: LilCommerce is already running for this project at http://127.0.0.1:4555 (stop it with Ctrl-C or lilcommerce:stop)"
  for args in [[] [--reset-port] [--port 4999] [--port=4999 --reset-port]] {
    let r = (launcher-bare $dir $args)
    assert equal $r.exit_code 1 $"args ($args | to nuon): ($r.stdout)($r.stderr)"
    assert equal ($r.stderr | str trim) $want $"args ($args | to nuon)"
    assert (not ($r.stdout | str contains "LilCommerce: http")) "no banner"
    assert equal (open --raw ($data | path join port)) "4556\n" "port cache untouched"
    assert equal (open --raw $lock) $"($LIVE_PID)\n4555\n" "lock untouched"
  }
}

# A stale lock (dead pid) is ignored, replaced by the launcher's own, and the
# supervisor removes it when it exits.
do {
  let dir = ($tmp | path join lock-stale)
  let data = ($dir | path join .data lilcommerce)
  mkdir $data
  let lock = ($data | path join lilcommerce.pid)
  $"($DEAD_PID)\n4555\n" | save $lock
  let seen = ($dir | path join seen)
  let watch = $"open --raw ($lock) | save -f ($seen); sleep 30sec"
  let r = (launcher-bare $dir --watch $watch --serve "sleep 2sec; exit 3")
  let out = $"($r.stdout)($r.stderr)"
  assert ($out | str contains "server exited") $"output: ($out)"
  let port = (open --raw ($data | path join port) | str trim | into int)
  let held = (open --raw $seen | lines)
  assert not equal ($held | get 0 | into int) $DEAD_PID "stale lock replaced"
  assert equal ($held | get 1 | into int) $port "lock records the port"
  assert (not ($lock | path exists)) "lock removed when the supervisor exits"
}

# The lock is removed on Ctrl-C too (supervisor INT trap), but only its own.
do {
  let dir = ($tmp | path join lock-int)
  mkdir $dir
  let lock = ($dir | path join lilcommerce.pid)
  let sup = ($LAUNCHER | path dirname | path join supervise.sh)
  # sh writes its pid, then execs the supervisor under the same pid.
  let script = $"echo $$ > ($lock); echo 1234 >> ($lock); exec bash ($sup) 2 sleep 30 sleep 30"
  let r = (with-env {LILCOMMERCE_LOCK: $lock} { ^timeout -s INT 2 sh -c $script | complete })
  assert ($r.stderr | str contains "lilcommerce: stopped") $"stderr: ($r.stderr)"
  assert (not ($lock | path exists)) "lock removed on INT"

  # A lock owned by another pid is left alone.
  $"($DEAD_PID)\n1234\n" | save --force $lock
  let r2 = (with-env {LILCOMMERCE_LOCK: $lock} { ^timeout -s INT 2 bash $sup 2 sleep 30 sleep 30 | complete })
  assert ($r2.stderr | str contains "lilcommerce: stopped") $"stderr: ($r2.stderr)"
  assert equal (open --raw $lock) $"($DEAD_PID)\n1234\n"
}

# No lock but the cached port is busy: the --reset-port hint, as before.
do {
  let dir = ($tmp | path join lock-busy)
  let data = ($dir | path join .data lilcommerce)
  mkdir $data
  let p = (port)
  $"($p)\n" | save ($data | path join port)
  let j = job spawn { ^http-nu $"127.0.0.1:($p)" -c '{|req| "busy" }' o+e>| ignore }
  mut tries = 0
  while not (launch port-busy $p) and $tries < 50 { sleep 100ms; $tries += 1 }
  let r = (launcher-bare $dir)
  job kill $j
  assert equal $r.exit_code 1 $"($r.stdout)($r.stderr)"
  assert equal ($r.stderr | str trim) $"lilcommerce: Port ($p) \(cached in ($data)/port\) is in use. Stop the other process or run: lilcommerce --reset-port"
  assert (not ($data | path join lilcommerce.pid | path exists)) "no lock written"
}

# --- children get the resolved settings as env ------------------------------
do {
  let dir = ($tmp | path join envs)
  mkdir $dir
  let show = "print ({port: $env.LILCOMMERCE_PORT, widgets: $env.LILCOMMERCE_WIDGETS_DIR, live: $env.LILCOMMERCE_STORE_LIVE, css: $env.LILCOMMERCE_PREVIEW_CSS, src: $env.LILCOMMERCE_SRC} | to json --raw); sleep 30sec"
  let r = (launcher-run $dir $show "sleep 2sec; exit 3" [--widgets-dir $"($dir)/w" --store-live --preview-css a.css --preview-css b.css])
  let line = ($r.stdout | lines | where ($it | str starts-with "{") | get --optional 0)
  assert ($line != null) $"no env line in: ($r.stdout)($r.stderr)"
  let e = ($line | from json)
  assert (($e.port | into int) > 0)
  assert equal $e.widgets $"($dir)/w"
  assert equal $e.live "true"
  assert equal $e.css "a.css b.css"
  assert equal ($e.src | path expand) ($LAUNCHER | path dirname | path expand)
}

# --- LILCOMMERCE_BASH picks the supervisor's bash ------------------------------
do {
  let dir = ($tmp | path join fakebash)
  mkdir $dir
  let fake = ($dir | path join fake-bash)
  "#!/bin/sh\necho \"fake-bash ran $1\"\n" | save $fake
  chmod +x $fake
  let r = (with-env {LILCOMMERCE_BASH: $fake} { launcher-run $dir "sleep 30sec" "sleep 30sec" })
  assert equal $r.exit_code 0 $"($r.stdout)($r.stderr)"
  assert ($r.stdout | str contains "fake-bash ran") $"output: ($r.stdout)"
  assert ($r.stdout | str contains "supervise.sh") $"output: ($r.stdout)"
}

# --- supervise.sh: an old bash is refused with a clear message (dev only:
# needs a bash < 5.1 at /bin/bash, as on macOS) ---------------------------------
do {
  let old = if ("/bin/bash" | path exists) {
    let v = (^/bin/bash -c 'echo $((BASH_VERSINFO[0] * 100 + BASH_VERSINFO[1]))' | complete)
    $v.exit_code == 0 and (($v.stdout | str trim | into int) < 501)
  } else { false }
  if $old {
    let dir = ($tmp | path join oldbash)
    mkdir $dir
    let r = (with-env {LILCOMMERCE_BASH: "/bin/bash"} { launcher-run $dir "sleep 30sec" "sleep 30sec" })
    assert equal $r.exit_code 1
    assert ($r.stderr | str contains "lilcommerce: needs bash >= 5.1 (got 3.") $"stderr: ($r.stderr)"
    assert ($r.stderr | str contains "set LILCOMMERCE_BASH") $"stderr: ($r.stderr)"
  } else {
    print "skip: no bash < 5.1 at /bin/bash"
  }
}

# --- supervise.sh: a child ignoring TERM is killed after the grace period -----
do {
  let dir = ($tmp | path join stubborn)
  mkdir $dir
  let pidf = ($dir | path join stubborn.pid)
  let sup = ($LAUNCHER | path dirname | path join supervise.sh)
  let t0 = (date now)
  let r = (^timeout 30 bash $sup 3 sh -c 'sleep 1; exit 1' sh -c $"trap '' TERM; echo $$ > ($pidf); exec sleep 60" | complete)
  let took = ((date now) - $t0)
  assert equal $r.exit_code 1 $"($r.stdout)($r.stderr)"
  assert ($r.stderr | str contains "watcher exited") $r.stderr
  assert ($took < 12sec) $"took ($took)"
  sleep 300ms
  assert (not (alive $pidf)) "stubborn server should be killed"
}

# --- help ----------------------------------------------------------------------
do {
  let r = (^nu -n $LAUNCHER --help | complete)
  assert equal $r.exit_code 0
  for f in [--project --widgets-dir --data-dir --port --reset-port --preview-css --store-live test-live] {
    assert ($r.stdout | str contains $f) $"help mentions ($f)"
  }
}

^kill $LIVE_PID
rm -rf $tmp
print "launch.test.nu: ok"
