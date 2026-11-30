# Live BigCommerce test. Only touches templates named zz-test-*, always deleted.
use std/assert
use bc.nu

let name = $"zz-test-(random chars --length 8)"
let schema = [{type: "tab", label: "Content", sections: [{settings: [{type: "input", label: "Heading", id: "heading", default: "Hi"}]}]}]
let good = '<h2>{{heading}}</h2>'
let query = 'query { site { settings { storeName } } }'
let broken = '{{#if heading}}<h2>{{heading}}</h2>'

let c = (bc template create --name $name --template $good --schema $schema --query $query)
if not $c.ok {
  error make {msg: $"create failed: ($c | to json --raw)"}
}
let uuid = $c.data.uuid
print $"created ($name) ($uuid)"

let outcome = try {
  let v0 = $c.data.current_version_uuid

  let l = (bc template list)
  assert $l.ok $"list: ($l | to json --raw)"
  assert ($l.data | any {|t| $t.uuid == $uuid}) "created template missing from list"
  print "ok template list contains the new template"

  let p = (bc template preview $uuid {heading: "Hello Live"})
  assert $p.ok $"preview: ($p | to json --raw)"
  assert ($p.data | str contains "Hello Live")
  assert (not ($p.data | str contains "data-widget-id")) "wrapper not stripped"
  print "ok preview renders, wrapper stripped"

  # Observed: an empty widget_configuration record is accepted (200); the 422 is
  # for a body missing widget_configuration entirely, so use the raw request.
  let p422 = (bc request POST $"/widget-templates/($uuid)/preview" "preview" {})
  assert equal $p422.status 422
  assert equal $p422.ok false
  print $"ok preview body {} -> 422 - ($p422.error)"
  let pempty = (bc template preview $uuid {})
  print $"info preview with empty config record -> status ($pempty.status)"

  let u1 = (bc template update $uuid --template '<h3>{{heading}}</h3>')
  assert $u1.ok $"update: ($u1 | to json --raw)"
  assert equal $u1.data.current_version_uuid $v0
  print "ok forced update keeps current_version_uuid"
  let g1 = (bc template get $uuid)
  assert $g1.ok $"get after update: ($g1 | to json --raw)"
  assert equal ($g1.data | get --optional storefront_api_query) $query
  print "ok query kept after update without --query"

  let u2 = (bc template update $uuid --template '<h4>{{heading}}</h4>' --new-version --query $query)
  assert $u2.ok
  assert ($u2.data.current_version_uuid != $v0) "new version expected"
  print "ok --new-version changes current_version_uuid"
  let g2 = (bc template get $uuid)
  assert $g2.ok $"get after --new-version: ($g2 | to json --raw)"
  assert equal ($g2.data | get --optional storefront_api_query) $query
  print "ok query kept after --new-version with --query"

  let ub = (bc template update $uuid --template $broken)
  assert $ub.ok $"broken update: ($ub | to json --raw)"
  let pb = (bc template preview $uuid {heading: "x"})
  assert equal $pb.status 502
  assert equal $pb.ok false
  assert equal $pb.error (bc explain 502 "preview")
  print "ok broken template -> preview 502"
  null
} catch {|e|
  $e.msg
}

let d = (bc template delete $uuid)
print $"delete status ($d.status)"
if $outcome != null {
  error make {msg: $"live test failed: ($outcome)"}
}
assert equal $d.status 204
let g = (bc template get $uuid)
assert equal $g.status 404
print "ok delete 204, get 404"
print "bc.live.nu: all passed"
