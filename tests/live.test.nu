use std/assert
use live.nu *

for v in [true "true" "TRUE" "True" " true " "1" "yes" "YES" "Yes"] {
  assert (truthy $v) $"($v | to nuon) should be truthy"
}
for v in [null false "" "false" "0" "no" "off" "nope" "live"] {
  assert (not (truthy $v)) $"($v | to nuon) should not be truthy"
}

hide-env --ignore-errors LILCOMMERCE_STORE_LIVE
assert (not (store-live))
for v in ["true" "1" "yes" "Yes"] {
  $env.LILCOMMERCE_STORE_LIVE = $v
  assert (store-live) $"LILCOMMERCE_STORE_LIVE=($v) should be live"
}
for v in ["false" "" "0"] {
  $env.LILCOMMERCE_STORE_LIVE = $v
  assert (not (store-live)) $"LILCOMMERCE_STORE_LIVE=($v) should not be live"
}

print "live.test.nu: ok"
