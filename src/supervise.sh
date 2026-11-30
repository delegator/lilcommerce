# Supervisor for the lilcommerce launcher (bash >= 5.1, for `wait -n -p`).
# usage: bash supervise.sh <n> <watcher argv: n words> <server argv...>
#
# Runs the server and the watcher together. If either exits, the other is
# stopped and this exits 1 naming it. SIGINT/SIGTERM (Ctrl-C) stop both and
# exit 0. Kept in bash because a Nushell script cannot recover from Ctrl-C:
# once interrupted, every later block fails with "Operation interrupted".
set -u
n=$1
shift
watcher=("${@:1:$n}")
server=("${@:$((n + 1))}")

"${server[@]}" &
server_pid=$!
"${watcher[@]}" &
watcher_pid=$!

stop() {
  kill -TERM "$server_pid" "$watcher_pid" 2>/dev/null
  wait "$server_pid" "$watcher_pid" 2>/dev/null
}

trap 'stop; echo "lilcommerce: stopped" >&2; exit 0' INT TERM HUP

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
