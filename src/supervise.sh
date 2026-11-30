# Supervisor for the lilcommerce launcher (bash >= 5.1, for `wait -n -p`).
# usage: bash supervise.sh <n> <watcher argv: n words> <server argv...>
#
# Runs the server and the watcher together. If either exits, the other is
# stopped and this exits 1 naming it. SIGINT/SIGTERM/SIGHUP (Ctrl-C) stop both
# and exit 0. Stopping sends TERM, waits up to 5s, then KILLs survivors.
# LILCOMMERCE_LOCK (set by the launcher): the instance lock, removed on exit
# if it still names this process.
# Kept in bash because a Nushell script cannot recover from Ctrl-C: once
# interrupted, every later block fails with "Operation interrupted".

# Version guard first, in syntax bash 3.2 (macOS /bin/bash) can parse.
if [ "${BASH_VERSINFO[0]}" -lt 5 ] || { [ "${BASH_VERSINFO[0]}" -eq 5 ] && [ "${BASH_VERSINFO[1]}" -lt 1 ]; }; then
  echo "lilcommerce: needs bash >= 5.1 (got $BASH_VERSION); set LILCOMMERCE_BASH" >&2
  [ -n "${LILCOMMERCE_LOCK:-}" ] && [ "$(head -n 1 "$LILCOMMERCE_LOCK" 2>/dev/null)" = "$$" ] && rm -f "$LILCOMMERCE_LOCK"
  exit 1
fi

set -u
n=$1
shift
watcher=("${@:1:$n}")
server=("${@:$((n + 1))}")

server_pid=""
watcher_pid=""

stop() {
  local pids=() p i
  for p in $server_pid $watcher_pid; do
    kill -0 "$p" 2>/dev/null && pids+=("$p")
  done
  [ ${#pids[@]} -eq 0 ] && return
  kill -TERM "${pids[@]}" 2>/dev/null
  for i in $(seq 1 50); do
    local alive=0
    for p in "${pids[@]}"; do kill -0 "$p" 2>/dev/null && alive=1; done
    [ "$alive" -eq 0 ] && break
    sleep 0.1
  done
  kill -KILL "${pids[@]}" 2>/dev/null
  wait "${pids[@]}" 2>/dev/null
}

# Remove the instance lock, but only our own (pid on its first line).
unlock() {
  local lock=${LILCOMMERCE_LOCK:-} owner
  [ -n "$lock" ] || return 0
  owner=$(head -n 1 "$lock" 2>/dev/null) || return 0
  [ "$owner" = "$$" ] && rm -f "$lock"
  return 0
}
trap unlock EXIT

# Installed before the children start, so an early Ctrl-C still stops both.
trap 'stop; echo "lilcommerce: stopped" >&2; exit 0' INT TERM HUP

"${server[@]}" &
server_pid=$!
"${watcher[@]}" &
watcher_pid=$!

done_pid=""
wait -n -p done_pid "$server_pid" "$watcher_pid"
code=$?
if [ "$done_pid" = "$server_pid" ]; then
  name=server other=watcher
else
  name=watcher other=server
fi
stop
echo "lilcommerce: $name exited (code $code); stopped the $other" >&2
exit 1
