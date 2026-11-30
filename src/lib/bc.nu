# BigCommerce widget-template client. Every command returns
# {ok: bool, status: int, data: any, error: string} and never throws.

const MISSING_ENV = "BC_STORE_HASH / BC_ACCESS_TOKEN not set — enter the devshell (`nix develop` or direnv) with a working age key"

def result [ok: bool, status: int, data: any, error: string]: nothing -> record {
  {ok: $ok, status: $status, data: $data, error: $error}
}

# Plain-language explanation of an HTTP status for the UI.
export def explain [status: int, op: string]: nothing -> string {
  if $status in [401 403] {
    "BigCommerce rejected the API token. Check BC_ACCESS_TOKEN (needs Content: modify)."
  } else if $status == 404 {
    "BigCommerce has no template with this uuid (it may have been deleted)."
  } else if $status == 422 {
    "BigCommerce rejected the request: a field is missing or invalid. See details."
  } else if $status == 502 and $op == "preview" {
    "BigCommerce could not render this template, usually a Handlebars error the local check missed."
  } else if $status >= 500 {
    "BigCommerce had a server error. Try again; if it persists, check status.bigcommerce.com."
  } else if $status == 0 {
    "Could not reach BigCommerce (network error or timeout)."
  } else {
    $"BigCommerce returned HTTP ($status)."
  }
}

# Remove BigCommerce's outer <div data-widget-id="..."> wrapper.
export def strip-wrapper [html: string]: nothing -> string {
  let t = ($html | str trim)
  if ($t | parse --regex '(?s)^<div\s+data-widget-id="[^"]*"[^>]*>.*</div>$' | is-empty) {
    $html
  } else {
    $t
    | str replace --regex '(?s)^<div\s+data-widget-id="[^"]*"[^>]*>' ''
    | str replace --regex '(?s)</div>$' ''
    | str trim
  }
}

def error-text [body: any, status: int, op: string]: nothing -> string {
  let ex = (explain $status $op)
  let shape = ($body | describe)
  if not ($shape | str starts-with "record") {
    return $ex
  }
  let title = ($body | get --optional title | default "")
  let errs = ($body | get --optional errors | default {})
  if $status >= 500 and ($errs | is-empty) {
    return $ex
  }
  let errs_txt = if ($errs | is-empty) { "" } else { $errs | to json --raw }
  let parts = ([$title $errs_txt] | where {|s| ($s | into string) != "" } | each {|s| $s | into string })
  if ($parts | is-empty) { $ex } else { $parts | str join " " }
}

export def request [method: string, path: string, op: string, body?: any]: nothing -> record {
  let hash = ($env | get --optional BC_STORE_HASH | default "")
  let token = ($env | get --optional BC_ACCESS_TOKEN | default "")
  if $hash == "" or $token == "" {
    return (result false 0 null $MISSING_ENV)
  }
  let url = $"https://api.bigcommerce.com/stores/($hash)/v3/content($path)"
  let headers = {"X-Auth-Token": $token, "Accept": "application/json"}
  let resp = try {
    match $method {
      "GET" => (http get --full --allow-errors --max-time 20sec --headers $headers $url)
      "DELETE" => (http delete --full --allow-errors --max-time 20sec --headers $headers $url)
      "POST" => (http post --full --allow-errors --max-time 20sec --headers $headers --content-type application/json $url ($body | to json --raw))
      "PUT" => (http put --full --allow-errors --max-time 20sec --headers $headers --content-type application/json $url ($body | to json --raw))
    }
  } catch {
    null
  }
  if $resp == null {
    print --stderr $"bc ($method) ($path) 0"
    return (result false 0 null (explain 0 $op))
  }
  let status = $resp.status
  print --stderr $"bc ($method) ($path) ($status)"
  let raw = $resp.body
  let parsed = if ($raw | describe) == "string" {
    try { $raw | from json } catch { $raw }
  } else { $raw }
  if $status >= 200 and $status < 300 {
    let data = if ($parsed | describe | str starts-with "record") and ($parsed | get --optional data) != null { $parsed.data } else { $parsed }
    result true $status $data ""
  } else {
    result false $status null (error-text $parsed $status $op)
  }
}

def put-body [name?: string, template?: string, schema?: list]: nothing -> record {
  mut b = {}
  if $name != null { $b = ($b | insert name $name) }
  if $template != null { $b = ($b | insert template $template) }
  if $schema != null { $b = ($b | insert schema $schema) }
  $b
}

export def "template create" [--name: string, --template: string, --schema: list]: nothing -> record {
  request POST "/widget-templates" "create" (put-body $name $template $schema)
}

export def "template update" [uuid: string, --name: string, --template: string, --schema: list, --new-version]: nothing -> record {
  mut b = (put-body $name $template $schema)
  if $new_version { $b = ($b | insert create_new_version true) }
  request PUT $"/widget-templates/($uuid)" "update" $b
}

export def "template get" [uuid: string]: nothing -> record {
  request GET $"/widget-templates/($uuid)" "get"
}

export def "template delete" [uuid: string]: nothing -> record {
  request DELETE $"/widget-templates/($uuid)" "delete"
}

export def "template preview" [uuid: string, config: record]: nothing -> record {
  let r = (request POST $"/widget-templates/($uuid)/preview" "preview" {widget_configuration: $config})
  if $r.ok {
    let html = if ($r.data | describe | str starts-with "record") { $r.data | get --optional html | default "" } else { $r.data | into string }
    $r | update data (strip-wrapper $html)
  } else { $r }
}
