#!/bin/sh
# Make sure the devshell data dir (PRJ_DATA_DIR) is ignored by the project.
# Reads PRJ_ROOT and PRJ_DATA_DIR. Always exits 0 so shell entry never fails.
#   1. data dir not inside the root -> nothing to do
#   2. git checkout: `git check-ignore` says ignored -> nothing to do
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

if command -v git >/dev/null 2>&1 && git -C "$root" rev-parse --git-dir >/dev/null 2>&1; then
  git -C "$root" check-ignore -q -- "$rel/" 2>/dev/null && exit 0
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
