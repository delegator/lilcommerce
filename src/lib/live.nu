# LILCOMMERCE_STORE_LIVE interpretation, shared by the pipeline and the views.

# true for true / "true" / "1" / "yes" (case-insensitive, trimmed).
export def truthy [v: any]: nothing -> bool {
  if $v == null { return false }
  ($v | into string | str trim | str lowercase) in ["true" "1" "yes"]
}

# true when the store is marked live: auto-push and forced Push are disabled.
export def store-live []: nothing -> bool {
  truthy ($env | get --optional LILCOMMERCE_STORE_LIVE)
}
