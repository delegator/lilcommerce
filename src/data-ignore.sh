#!/bin/sh
# Make sure the devshell data dir (PRJ_DATA_DIR) is ignored by the project.
# Reads PRJ_ROOT and PRJ_DATA_DIR. Always exits 0 so shell entry never fails.
#   1. data dir not inside the root -> nothing to do
#   2. git checkout: `git check-ignore` says ignored (exit 0) -> nothing to do;
#      it fails (exit 128: bad GIT_DIR, corrupt index...) -> warn, change nothing
#   3. no git: .gitignore already lists the data dir -> nothing to do
#   4. otherwise append "/<rel>/" to $PRJ_ROOT/.gitignore and say so
#   5. write failure -> warn

root=${PRJ_ROOT:-}
data=${PRJ_DATA_DIR:-}
[ -n "$root" ] && [ -n "$data" ] || exit 0

root=${root%/}
case "$data" in
  "$root"/?*) rel=${data#"$root"/} ;;
  *) exit 0 ;;
esac
rel=${rel%/}
gi="$root/.gitignore"

# A git checkout: git works there, or the root has a .git (even if git is
# broken, e.g. a bad GIT_DIR or a corrupt index).
if command -v git >/dev/null 2>&1 &&
  { git -C "$root" rev-parse --git-dir >/dev/null 2>&1 || [ -e "$root/.git" ]; }; then
  git -C "$root" check-ignore -q -- "$rel/" 2>/dev/null
  case $? in
    0) exit 0 ;; # ignored
    1) ;;        # not ignored: append below
    *)
      echo "data-ignore: git check-ignore failed; not changing .gitignore" >&2
      exit 0
      ;;
  esac
else
  if [ -f "$gi" ]; then
    for form in "$rel" "$rel/" "/$rel" "/$rel/"; do
      grep -Fxq -- "$form" "$gi" 2>/dev/null && exit 0
    done
  fi
fi

if [ -s "$gi" ] && [ -n "$(tail -c 1 "$gi" 2>/dev/null)" ]; then
  # no trailing newline: put the entry on its own line
  prefix='\n'
else
  prefix=''
fi

if { printf "$prefix"; printf '# devshell state (added by lilcommerce data-ignore)\n/%s/\n' "$rel"; } >>"$gi" 2>/dev/null; then
  echo "data-ignore: added /$rel/ to .gitignore — commit it"
else
  echo "data-ignore: could not update .gitignore; add /$rel/ yourself" >&2
fi
exit 0
