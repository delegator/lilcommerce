use std/assert
use bc.nu

assert equal (bc strip-wrapper '<div data-widget-id="abc"><p>x</p></div>') '<p>x</p>'
assert equal (bc strip-wrapper '<p>x</p>') '<p>x</p>'
assert equal (bc strip-wrapper "<div data-widget-id=\"abc\">\n<p>x</p>\n</div>\n") "<p>x</p>"

hide-env --ignore-errors BC_STORE_HASH
let r = (bc template get "x")
assert equal $r.ok false
assert equal $r.status 0
assert ($r.error | str contains "BC_STORE_HASH")

assert equal (bc explain 502 "preview") "BigCommerce could not render this template, usually a Handlebars error the local check missed."
assert equal (bc explain 502 "get") "BigCommerce had a server error. Try again; if it persists, check status.bigcommerce.com."
assert equal (bc explain 401 "get") "BigCommerce rejected the API token. Check BC_ACCESS_TOKEN (needs Content: modify)."
assert equal (bc explain 403 "get") (bc explain 401 "get")
assert equal (bc explain 404 "get") "BigCommerce has no template with this uuid (it may have been deleted)."
assert equal (bc explain 422 "create") "BigCommerce rejected the request: a field is missing or invalid. See details."
assert equal (bc explain 0 "get") "Could not reach BigCommerce (network error or timeout)."
assert equal (bc explain 409 "get") "BigCommerce returned HTTP 409."
print "bc.test.nu: ok"
