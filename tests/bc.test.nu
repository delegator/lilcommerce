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

# collect-pages: fake fetch closures; any call beyond the expected pages returns status 999
def page-result [items: list, page: int, total_pages: int]: nothing -> record {
  {ok: true, status: 200, error: "", data: {data: $items, meta: {pagination: {total: 0, count: ($items | length), per_page: 250, current_page: $page, total_pages: $total_pages}}}}
}
let two = (bc collect-pages {|p|
  match $p {
    1 => (page-result (1..250 | each {|i| {id: $i}}) 1 2)
    2 => (page-result (1..3 | each {|i| {id: $i}}) 2 2)
    _ => {ok: false, status: 999, data: null, error: "unexpected page"}
  }
} 250)
assert equal $two.ok true
assert equal ($two.data | length) 253

let bad = (bc collect-pages {|p|
  match $p {
    1 => (page-result (1..250 | each {|i| {id: $i}}) 1 3)
    _ => {ok: false, status: 401, data: null, error: "nope"}
  }
} 250)
assert equal $bad.ok false
assert equal $bad.status 401

let one = (bc collect-pages {|p|
  match $p {
    1 => (page-result (1..250 | each {|i| {id: $i}}) 1 1)
    _ => {ok: false, status: 999, data: null, error: "unexpected page"}
  }
} 250)
assert equal $one.ok true
assert equal ($one.data | length) 250

hide-env --ignore-errors BC_STORE_HASH
let l = (bc template list)
assert equal $l.ok false
assert equal $l.status 0
assert ($l.error | str contains "BC_STORE_HASH")

# A null --query (what the pipeline passes for widgets without one) is accepted: no throw, no credentials -> ok false.
let cn = (bc template create --name x --template y --schema [] --query null)
assert equal $cn.ok false
assert equal $cn.status 0
let un = (bc template update u --name x --template y --schema [] --query null)
assert equal $un.ok false
assert equal $un.status 0

assert equal (bc explain 502 "preview") "BigCommerce could not render this template, usually a Handlebars error the local check missed."
assert equal (bc explain 502 "get") "BigCommerce had a server error. Try again; if it persists, check status.bigcommerce.com."
assert equal (bc explain 401 "get") "BigCommerce rejected the API token. Check BC_ACCESS_TOKEN (needs Content: modify)."
assert equal (bc explain 403 "get") (bc explain 401 "get")
assert equal (bc explain 404 "get") "BigCommerce has no template with this uuid (it may have been deleted)."
assert equal (bc explain 422 "create") "BigCommerce rejected the request: a field is missing or invalid. See details."
assert equal (bc explain 0 "get") "Could not reach BigCommerce (network error or timeout)."
assert equal (bc explain 409 "get") "BigCommerce returned HTTP 409."
let str_body = (bc collect-pages {|p| {ok: true, status: 200, error: "", data: "<html>oops</html>"} } 250)
assert equal $str_body.ok false
assert equal $str_body.status 200
assert equal $str_body.data null
assert ($str_body.error | str contains "unexpected response")
print "bc.test.nu: ok"
