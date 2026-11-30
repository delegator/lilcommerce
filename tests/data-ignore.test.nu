use std/assert

const SCRIPT = (path self ../src/data-ignore.sh)

let tmp = (mktemp -d | path expand)

# Run the script with PRJ_ROOT/PRJ_DATA_DIR; returns {stdout, stderr, exit_code}.
def run-di [root: string, data: string] {
  with-env {PRJ_ROOT: $root, PRJ_DATA_DIR: $data} {
    sh $SCRIPT | complete
  }
}

def fresh [name: string, --git] {
  let d = ($tmp | path join $name)
  mkdir $d
  if $git { git -C $d init -q }
  $d
}

let added = "data-ignore: added /.data/ to .gitignore — commit it\n"
let comment = "# devshell state (added by lilcommerce data-ignore)"

# git repo, .data not ignored -> appended + message; second run no-op
do {
  let d = (fresh a --git)
  "node_modules\n" | save ($d | path join .gitignore)
  let r = (run-di $d ($d | path join .data))
  assert equal $r.exit_code 0
  assert equal $r.stdout $added
  let after = (open --raw ($d | path join .gitignore))
  assert ($after | str contains $comment)
  assert ($after | lines | any {|l| $l == "/.data/" })
  let r2 = (run-di $d ($d | path join .data))
  assert equal $r2.stdout ""
  assert equal (open --raw ($d | path join .gitignore)) $after
}

# no trailing newline -> entry on its own line
do {
  let d = (fresh b --git)
  "node_modules" | save ($d | path join .gitignore)
  run-di $d ($d | path join .data) | ignore
  let l = (open --raw ($d | path join .gitignore) | lines)
  assert ($l | any {|x| $x == "node_modules" })
  assert ($l | any {|x| $x == "/.data/" })
}

# no .gitignore -> created
do {
  let d = (fresh c --git)
  let r = (run-di $d ($d | path join .data))
  assert equal $r.stdout $added
  assert ((open --raw ($d | path join .gitignore) | lines) | any {|x| $x == "/.data/" })
}

# already ignored via /.data/ -> no-op
do {
  let d = (fresh d --git)
  "/.data/\n" | save ($d | path join .gitignore)
  let r = (run-di $d ($d | path join .data))
  assert equal $r.stdout ""
  assert equal (open --raw ($d | path join .gitignore)) "/.data/\n"
}

# data dir outside root -> no-op
do {
  let d = (fresh e --git)
  let o = (fresh e-other)
  let r = (run-di $d ($o | path join .data))
  assert equal $r.stdout ""
  assert (not ($d | path join .gitignore | path exists))
}

# non-git dir whose .gitignore has the entry (each accepted form) -> no-op
do {
  for form in [".data" ".data/" "/.data" "/.data/"] {
    let d = (fresh $"f($form | str replace -a '/' '_')")
    $"($form)\n" | save ($d | path join .gitignore)
    let r = (run-di $d ($d | path join .data))
    assert equal $r.stdout ""
    assert equal (open --raw ($d | path join .gitignore)) $"($form)\n"
  }
}

# non-git dir without it -> appended
do {
  let d = (fresh g)
  "foo\n" | save ($d | path join .gitignore)
  let r = (run-di $d ($d | path join .data))
  assert equal $r.stdout $added
  assert ((open --raw ($d | path join .gitignore) | lines) | any {|x| $x == "/.data/" })
}

# nested data dir -> relative path in entry
do {
  let d = (fresh h --git)
  let r = (run-di $d ($d | path join tmp data))
  assert equal $r.stdout "data-ignore: added /tmp/data/ to .gitignore — commit it\n"
  assert ((open --raw ($d | path join .gitignore) | lines) | any {|x| $x == "/tmp/data/" })
}

# unwritable .gitignore -> warning, exit 0
do {
  let d = (fresh i)
  mkdir ($d | path join .gitignore) # a directory: cannot be appended to
  let r = (run-di $d ($d | path join .data))
  assert equal $r.exit_code 0
  assert ($r.stderr | str contains "data-ignore: could not update .gitignore; add /.data/ yourself")
}

# git check-ignore fails (exit 128) -> warn once, .gitignore left alone
let failed = "data-ignore: git check-ignore failed; not changing .gitignore"
do {
  # corrupt index: rev-parse works, check-ignore dies with 128
  let d = (fresh j --git)
  "garbage\n" | save --force ($d | path join .git index)
  "foo\n" | save ($d | path join .gitignore)
  let r = (run-di $d ($d | path join .data))
  assert equal $r.exit_code 0
  assert equal $r.stdout ""
  assert equal ($r.stderr | lines | where $it == $failed | length) 1 $"stderr: ($r.stderr)"
  assert equal (open --raw ($d | path join .gitignore)) "foo\n"
}
do {
  # GIT_DIR pointing at a non-repo inside a git checkout
  let d = (fresh k --git)
  mkdir ($d | path join plain)
  let r = (with-env {GIT_DIR: ($d | path join plain)} { run-di $d ($d | path join .data) })
  assert equal $r.exit_code 0
  assert equal $r.stdout ""
  assert ($r.stderr | str contains $failed) $"stderr: ($r.stderr)"
  assert (not ($d | path join .gitignore | path exists)) "no .gitignore written"
}

rm -rf $tmp
print "data-ignore tests passed"
