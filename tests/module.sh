#!/usr/bin/env bash
# Manual/dev check for devshellModules.lilcommerce, using examples/consumer.
# Runs `nix develop` (not part of `nix flake check`: Nix-in-Nix).
# Usage: tests/module.sh   (new files must be known to git: run `jj st` first)
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
consumer="$here/examples/consumer"
cd "$consumer"
unset LILCOMMERCE_WIDGETS_DIR LILCOMMERCE_PORT LILCOMMERCE_STORE_LIVE LILCOMMERCE_PREVIEW_CSS PRJ_ROOT PRJ_DATA_DIR || true

fail() { echo "FAIL: $*" >&2; exit 1; }
dev() { nix develop --no-write-lock-file "$consumer" -c "$@" 2>/dev/null; }

# 1. commands on PATH; module env defaults (widgets dir under PRJ_ROOT, not live)
out=$(dev sh -c 'command -v lilcommerce && command -v lilcommerce:start && command -v lilcommerce:stop && echo "$LILCOMMERCE_WIDGETS_DIR $LILCOMMERCE_STORE_LIVE"') || fail "nix develop failed"
echo "$out"
last=$(printf '%s\n' "$out" | tail -n 1)
[ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = 4 ] || fail "expected 3 command paths + env line"
[ "$last" = "$consumer/widgets false" ] || fail "env: got '$last', want '$consumer/widgets false'"
echo "ok: commands on PATH, LILCOMMERCE_WIDGETS_DIR/STORE_LIVE defaults"

# 2. caller env wins, and the launcher treats it as live
live=$(LILCOMMERCE_STORE_LIVE=yes dev sh -c 'echo $LILCOMMERCE_STORE_LIVE')
[ "$live" = yes ] || fail "caller LILCOMMERCE_STORE_LIVE: got '$live', want 'yes'"
echo "ok: caller LILCOMMERCE_STORE_LIVE=yes wins"

settings=$(LILCOMMERCE_STORE_LIVE=yes dev sh -c '
  pkg=$(dirname "$(dirname "$(readlink -f "$(command -v lilcommerce)")")")
  nu=$(grep -o "/nix/store/[^\" :]*/bin/nu" "$pkg/bin/lilcommerce" | head -n 1)
  "$nu" -n -c "use $pkg/share/lilcommerce/lib/launch.nu; launch settings | select store_live widgets_dir | to json -r"')
echo "$settings"
[ "$settings" = "{\"store_live\":true,\"widgets_dir\":\"$consumer/widgets\"}" ] || fail "launch settings: got '$settings'"
echo "ok: launch settings sees store_live=true"

# 3. LILCOMMERCE_PORT is not exported when lilcommerce.port is null
port=$(dev sh -c 'echo "${LILCOMMERCE_PORT-unset}"')
[ "$port" = unset ] || fail "LILCOMMERCE_PORT: got '$port', want unset"
echo "ok: LILCOMMERCE_PORT unset by default"

echo "PASS"
