# Builder UI components (http-nu/html DSL). Every component returns an {__html} record.
#
# Stable element ids targeted by SSE patches (see stream.nu):
#   #notifications #check #pane-local #pane-bc #raw-local #raw-bc #widget-header #busy #widget
#
# http-nu/html escapes text children and attribute values (& " ' < >), so
# user/widget content is always passed as plain strings, never as {__html}.

use http-nu/html *
use http-nu/datastar *
use live.nu [store-live]
use admin.nu [signal-key error-id valid-uuid]

# Served by serve.nu from $env.LILCOMMERCE_PICO_CSS (Pico 2.1.1, fetched by Nix).
const PICO_CSS = "/static/pico.min.css"
const AUTO_DISMISS = "setTimeout(() => el.remove(), 4000)"
const UNSTYLED_NOTE = "Unstyled: set the previewCss module option or LILCOMMERCE_PREVIEW_CSS (see Help: /help/getting-started)"
const LEADER_NOTICE = "This widget is open in a newer tab — pushes and notifications happen there."
const SLUG_HINT = "lowercase letters, numbers and dashes; becomes the folder name "
const NAME_HINT = "shown to merchants in Page Builder under Custom"

def preview-css []: nothing -> list<string> {
  $env | get --optional LILCOMMERCE_PREVIEW_CSS | default "" | split row --regex '\s+' | where $it != ""
}

def text [v: any]: nothing -> string {
  if $v == null { "" } else { $v | into string }
}

# HH:MM:SS for a datetime (or a string already formatted).
def clock [at: any]: nothing -> string {
  if ($at | describe) == "datetime" { $at | date to-timezone local | format date "%H:%M:%S" } else { text $at }
}

# Full page: Pico + Datastar + builder.css.
export def page [title: string ...content: any]: nothing -> record {
  HTML {lang: en} [
    (HEAD [
      (META {charset: "utf-8"})
      (META {name: viewport, content: "width=device-width, initial-scale=1"})
      (TITLE $"($title) · Widget Builder")
      (LINK {rel: stylesheet, href: $PICO_CSS})
      (LINK {rel: stylesheet, href: "/builder.css"})
      (SCRIPT-DATASTAR)
    ])
    (BODY [
      (HEADER {class: container} [
        (NAV [
          (UL [(LI [(A {href: "/"} [(STRONG "Widget Builder")])])])
          (UL [(LI [(A {href: "/help/getting-started"} "Getting started")])])
        ])
      ])
      (MAIN {class: container} $content)
    ])
  ]
}

# The verbatim single-developer warning (global constraints).
export def single-dev-warning []: nothing -> record {
  P {class: single-dev-warning, role: note} [
    (STRONG "One developer at a time.")
    " Each widget maps to one template on the store and every push overwrites it. If two people work on the same widget at once, their pushes overwrite each other; if two people create the same new widget before either commits, BigCommerce gets duplicate templates."
  ]
}

def plural [n: int, word: string]: nothing -> string {
  if $n == 1 { $"1 ($word)" } else { $"($n) ($word)s" }
}

# Check results panel (#check).
export def check-panel [issues: list]: nothing -> record {
  let errors = ($issues | where {|i| ($i | get --optional level) == "error" } | length)
  let warnings = ($issues | length) - $errors
  let summary = if ($issues | is-empty) {
    "No problems found."
  } else {
    [(plural $errors error) (plural $warnings warning)] | str join ", "
  }
  let status = if $errors > 0 { "check-error" } else if $warnings > 0 { "check-warning" } else { "check-ok" }
  SECTION {id: check, class: [check $status]} [
    (H2 ["Check " (SMALL $summary)])
    ...($issues | each {|i|
      let level = (text ($i | get --optional level))
      let help = (text ($i | get --optional help))
      ARTICLE {class: [issue $"issue-($level)"]} [
        (P [
          (STRONG $level) " · " (CODE (text ($i | get --optional file))) " · " (text ($i | get --optional where))
        ])
        (P {class: issue-message} (text ($i | get --optional message)))
        (P [(SMALL ["Fix: " (text ($i | get --optional fix))])])
        (if $help != "" { P [(A {href: $"/help/($help)"} "Help")] } else { "" })
      ]
    })
  ]
}

# Placeholder #check before the first run.
export def check-pending []: nothing -> record {
  SECTION {id: check, class: check} [(H2 ["Check " (SMALL {aria-busy: "true"} "checking…")])]
}

# The srcdoc document: theme CSS links + rendered widget html.
def preview-doc [html: string]: nothing -> string {
  let links = (preview-css | each {|u| LINK {rel: stylesheet, href: $u} })
  (HTML [
    (HEAD [(META {charset: "utf-8"}) ...$links])
    (BODY {__html: $html})
  ]).__html
}

# A preview pane (#pane-local / #pane-bc): notes, then an iframe of the html.
export def preview-frame [id: string, html?: any, note?: any]: nothing -> record {
  let notes = ([$note (if (preview-css | is-empty) { $UNSTYLED_NOTE })] | compact | where $it != "")
  DIV {id: $id, class: pane} [
    ...($notes | each {|n| P {class: pane-note} [(SMALL $n)] })
    (if $html != null {
      IFRAME {title: $"($id) preview", sandbox: "allow-scripts allow-popups", srcdoc: (preview-doc $html)} ""
    } else { "" })
  ]
}

# Raw rendered html (#raw-local / #raw-bc).
export def raw-view [id: string, html?: any]: nothing -> record {
  PRE {id: $id, class: raw} [(CODE (text $html))]
}

def close-button []: nothing -> record {
  BUTTON {class: [close outline secondary], aria-label: "Dismiss", "data-on:click": "el.closest('article').remove()"} "×"
}

# Toast for a pipeline push event (appended to #notifications).
export def notification [ev: record]: nothing -> record {
  let result = ($ev | get --optional result)
  match $result {
    "ok" => {
      let op = ($ev | get --optional op)
      let head = match $op {
        "create" => "Created in BigCommerce"
        "publish" => "Published new version"
        _ => "Saved to BigCommerce"
      }
      let line = ([
        $head
        (clock ($ev | get --optional at))
        $"template (text ($ev | get --optional template_uuid))"
        $"version ($ev | get --optional version_uuid | default '—')"
      ] | str join " · ")
      let detail = (text ($ev | get --optional detail))
      ARTICLE {data-kind: push, class: [notice notice-ok], role: status, data-init: $AUTO_DISMISS} [
        (P $line)
        (if $op == "publish" { P [(SMALL "Placed widgets stay on their old version until upgraded.")] } else { "" })
        (if $detail != "" { P [(SMALL $detail)] } else { "" })
      ]
    }
    "failed" => {
      let status = ($ev | get --optional status)
      let head = if $status == null { "Push failed (no HTTP response)" } else { $"Push failed \(HTTP ($status))" }
      let bc_error = (text ($ev | get --optional bc_error))
      ARTICLE {data-kind: push, class: [notice notice-failed], role: alert} [
        (close-button)
        (P [(STRONG $head)])
        (P (text ($ev | get --optional detail)))
        (if $bc_error != "" { P [(SMALL ["BigCommerce said: " $bc_error])] } else { "" })
      ]
    }
    _ => {
      ARTICLE {data-kind: push, class: [notice notice-skipped], role: status, data-init: $AUTO_DISMISS} [
        (P (text ($ev | get --optional reason | default "Not pushed.")))
      ]
    }
  }
}

# Persistent failure toast for an unexpected builder error.
export def error-notification [message: string]: nothing -> record {
  ARTICLE {data-kind: error, class: [notice notice-failed], role: alert} [
    (close-button)
    (P $"Builder error: ($message)")
  ]
}

# Persistent notice for a stream that lost leadership to a newer tab.
export def leader-notice []: nothing -> record {
  ARTICLE {data-kind: notice, class: [notice notice-info], role: status} [
    (close-button)
    (P $LEADER_NOTICE)
  ]
}

# Replaces #widget when the folder is gone.
export def missing-widget [slug: string]: nothing -> record {
  SECTION {id: widget} [
    (P $"Widget '($slug)' not found in widgets/")
    (P [(A {href: "/"} "← All widgets")])
  ]
}

def check-label [status: any]: nothing -> string {
  let c = ($status | get --optional check)
  if $c == null { return "not checked yet" }
  if ($c | get --optional ok) == true {
    if ($c | get --optional warnings | default 0) > 0 { $"ok, (plural $c.warnings warning)" } else { "ok" }
  } else {
    plural ($c | get --optional errors | default 0) error
  }
}

def push-label [status: any]: nothing -> string {
  let p = ($status | get --optional push)
  if $p == null { return "none yet" }
  let at = (text ($p | get --optional at))
  match ($p | get --optional result) {
    "ok" => $"($p | get --optional op | default 'update') ok at ($at)"
    "failed" => $"failed \(HTTP ($p | get --optional status | default '?')) at ($at)"
    _ => $"skipped at ($at)"
  }
}

# Widget page header (#widget-header), holding the busy indicator (#busy).
# w: {slug, name, template_uuid, storefront_api_query?}; status: the stored status.<slug> meta or null.
export def widget-header [w: record, status?: any]: nothing -> record {
  let uuid = ($w | get --optional template_uuid)
  HEADER {id: widget-header} [
    (HGROUP [
      (H1 [(text $w.name) " " (SPAN {id: busy, aria-busy: "false"} "")])
      (P [
        (CODE $w.slug) " · "
        (if ($uuid | describe) == "string" { ["BigCommerce " (CODE $uuid)] } else { "not pushed" })
      ])
    ])
    (if ($w | get --optional storefront_api_query | describe) == "string" and ($w.storefront_api_query != "") {
      P [(SMALL "Uses a Storefront GraphQL query. LilCommerce keeps it and sends it on every push, but the local preview won't have its data.")]
    } else { [] })
    (P [(SMALL $"Check: (check-label $status) · Last push: (push-label $status)")])
  ]
}

# One row on the index.
export def widget-row [w: record]: nothing -> record {
  let uuid = ($w | get --optional template_uuid)
  TR [
    (TD (text $w.name))
    (TD [(CODE $w.slug)])
    (TD (check-label ($w | get --optional status)))
    (TD (if ($uuid | describe) == "string" { "pushed" } else { "not pushed" }))
    (TD [(A {href: $"/w/($w.slug)"} "Open") " " (A {href: $"/w/($w.slug)/delete"} "Delete")])
  ]
}

def field-error [id: string, message?: any]: nothing -> record {
  SMALL {id: $id, class: field-error} (text $message)
}

# Inline errors for the New widget form (patched by POST /new).
export def new-form-errors [slug_error?: any, name_error?: any]: nothing -> list<record> {
  [(field-error slug-error $slug_error) (field-error name-error $name_error)]
}

const HELP_DIR = (path self ../help)

# Collapsible embed of a help page (Markdown rendered inline) with a link to the full page.
def help-details [title: string, name: string]: nothing -> record {
  let file = ($HELP_DIR | path join $"($name).md")
  let body = if ($file | path exists) { {__html: (open --raw $file)} | .md } else { "" }
  DETAILS {class: help-embed} [
    (SUMMARY $title)
    (P [(A {href: $"/help/($name)"} "Open as a page")])
    (ARTICLE {class: help} [$body])
  ]
}

# Index page body. deleted: from ?deleted= (after a local delete).
export def index-page [widgets: list, deleted?: any]: nothing -> record {
  page "Widgets" [
    (if $deleted != null { P {role: status} $"Deleted (text $deleted)." } else { [] })
    (single-dev-warning)
    (help-details "Getting started" getting-started)
    (SECTION [
      (H1 "Widgets")
      (if ($widgets | is-empty) {
        P "No widgets yet. Create one below."
      } else {
        TABLE [
          (THEAD [(TR [(TH Name) (TH Slug) (TH Check) (TH BigCommerce) (TH "")])])
          (TBODY ($widgets | each {|w| widget-row $w }))
        ]
      })
    ])
    (P [(A {href: "/import", role: button, class: secondary} "Import from store")])
    (ARTICLE {id: new-widget} [
      (H2 "New widget")
      (FORM {data-signals: "{slug: '', name: ''}", "data-on:submit__prevent": "@post('/new')"} [
        (LABEL [
          "Slug"
          (INPUT {type: text, name: slug, placeholder: "summer-cards", "data-bind:slug": "", aria-describedby: slug-hint})
          (SMALL {id: slug-hint} [$SLUG_HINT (CODE "widgets/<slug>")])
          (field-error slug-error)
        ])
        (LABEL [
          "Name"
          (INPUT {type: text, name: name, placeholder: "Summer cards", "data-bind:name": "", aria-describedby: name-hint})
          (SMALL {id: name-hint} $NAME_HINT)
          (field-error name-error)
        ])
        (BUTTON {type: submit} "Create widget")
      ])
    ])
  ]
}

const QUERY_NOTE = "Uses a Storefront GraphQL query. LilCommerce keeps it and sends it on every push, but the local preview won't have its data."

# Local "YYYY-MM-DD HH:MM" for a BigCommerce timestamp (raw text if it does not parse).
def modified [at: any]: nothing -> string {
  try { $at | into datetime | date to-timezone local | format date "%Y-%m-%d %H:%M" } catch { text $at }
}

# One store template on the Import page. The slug signal is pre-filled with
# `to json`, so names and slugs never become JS source.
def import-row [r: record, channels: bool]: nothing -> record {
  let key = (signal-key $r.uuid)
  TR {data-signals: ({($key): $r.slug} | to json --raw)} [
    (TD (text $r.name))
    (TD (modified $r.date_modified))
    (if $channels { TD (text $r.channel_id) } else { [] })
    (TD [
      (INPUT {type: text, aria-label: $"Slug for (text $r.name)", ($"data-bind:($key)"): ""})
      (field-error (error-id $r.uuid))
      (if $r.has_query { SMALL $QUERY_NOTE } else { [] })
    ])
    (TD [
      (BUTTON {"data-on:click": $"@post\('/import/($r.uuid)')"} "Import")
      " "
      (A {href: $"/import/($r.uuid)/delete"} "Delete")
    ])
  ]
}

# Inline error for an Import row (patched by POST /import/:uuid).
export def import-error [uuid: string, message: string]: nothing -> record {
  field-error (error-id $uuid) $message
}

# Import page. result: `admin unmanaged`; deleted/note: from ?deleted= and ?note=.
export def import-page [result: record, deleted?: any, note?: any]: nothing -> record {
  let body = if not $result.ok {
    [(ARTICLE {class: [notice notice-failed], role: alert} [
      (P (text $result.error))
      (if ($result | get --optional detail) != null { P [(SMALL (text $result.detail))] } else { [] })
    ])]
  } else if $result.total == 0 {
    [(P "The store has no custom widget templates.")]
  } else {
    let managed = ($result.managed | length)
    let names = if $managed > 0 { $" \(($result.managed | str join ', '))" } else { "" }
    let footer = (P [(SMALL $"($result.total) custom templates on the store; ($managed) already managed($names).")])
    if ($result.rows | is-empty) {
      [(P "Every custom widget template on the store is already in widgets/.") $footer]
    } else {
      let channels = ($result.rows | get channel_id | uniq | length) > 1
      [
        (P "Custom widget templates on the store that no widget in widgets/ manages.")
        (TABLE [
          (THEAD [(TR [
            (TH Name) (TH "Last modified") (if $channels { TH Channel } else { [] }) (TH Slug) (TH "")
          ])])
          (TBODY ($result.rows | each {|r| import-row $r $channels }))
        ])
        $footer
      ]
    }
  }
  page "Import from store" [
    (if $deleted != null {
      P {role: status} ([$"Deleted (text $deleted)." (text $note)] | where $it != "" | str join " ")
    } else { [] })
    (single-dev-warning)
    (SECTION [(H1 "Import from store") ...$body])
  ]
}

const STORE_WARNING = "This deletes the template from BigCommerce. Any placed widgets that use it on storefront pages may stop rendering. BigCommerce does not say where it is used. This cannot be undone."
const LIVE_WARNING = " LILCOMMERCE_STORE_LIVE is set, so shoppers see any storefront page that breaks."
const LOCAL_NOTE = "Deleting the folder removes local files; if they were committed you can restore them from git."

# Inline error on a confirmation page (patched by its POST).
export def confirm-error [message?: any]: nothing -> record {
  field-error confirm-error $message
}

# The store-delete warning, plus the live-store line when LILCOMMERCE_STORE_LIVE is set.
def store-warning [attrs: record = {}]: nothing -> record {
  ARTICLE ({class: [notice notice-failed], role: alert} | merge $attrs) [
    (P $STORE_WARNING)
    (if (store-live) { P [(STRONG "Store is live.") $LIVE_WARNING] } else { [] })
  ]
}

# Typed-name confirmation page for a destructive delete.
# kind "store": target {uuid, name, date_modified?, channel_id?, storefront_api_query?};
#   the uuid must already be `admin valid-uuid` (it goes into the @post URL).
# kind "local": target {slug, name, dir, template_uuid}; the slug must already
#   be valid (it goes into the @post URL). The "also delete from BigCommerce"
#   checkbox (signal also_store) is offered only for a valid template uuid.
# The expected text reaches Datastar only through `to json` in data-signals;
# the disabled expression compares signals, never the text itself.
export def confirm-page [kind: string, target: record, error?: any]: nothing -> record {
  let c = match $kind {
    "store" => {
      let q = ($target | get --optional storefront_api_query)
      {
        title: "Delete store template"
        expected: (text $target.name)
        action: $"/import/($target.uuid)/delete"
        cancel: "/import"
        details: [
          [Name (text $target.name)]
          ["Template uuid" (CODE $target.uuid)]
          ["Last modified" (modified ($target | get --optional date_modified))]
          [Channel (text ($target | get --optional channel_id))]
        ]
        notes: (if ($q | describe) == "string" and $q != "" { [$QUERY_NOTE] } else { [] })
        warning: (store-warning)
        signals: {}
        options: []
      }
    }
    "local" => {
      let uuid = ($target | get --optional template_uuid)
      let store_option = (valid-uuid $uuid)
      {
        title: "Delete widget"
        expected: $target.slug
        action: $"/w/($target.slug)/delete"
        cancel: "/"
        details: [
          [Name (text $target.name)]
          [Slug (CODE $target.slug)]
          [Folder (CODE (text $target.dir))]
          [BigCommerce (if ($uuid | describe) == "string" { CODE $uuid } else { "not pushed" })]
        ]
        notes: [$LOCAL_NOTE]
        warning: []
        signals: (if $store_option { {also_store: false} } else { {} })
        options: (if $store_option {
          [
            (LABEL [
              (INPUT {type: checkbox, "data-bind:also_store": ""})
              " Also delete the template from BigCommerce"
            ])
            (store-warning {"data-show": "$also_store", style: "display: none"})
          ]
        } else { [] })
      }
    }
    _ => { error make {msg: $"confirm-page: unknown kind ($kind)"} }
  }
  page $c.title [
    (SECTION [
      (H1 $c.title)
      (TABLE [(TBODY ($c.details | each {|d| TR [(TH {scope: row} $d.0) (TD $d.1)] }))])
      ...($c.notes | each {|n| P [(SMALL $n)] })
      $c.warning
      (FORM {data-signals: ({confirm: "", expected: $c.expected} | merge $c.signals | to json --raw), "data-on:submit__prevent": $"@post\('($c.action)')"} [
        ...$c.options
        (LABEL [
          "Type " (CODE $c.expected) " to confirm"
          (INPUT {type: text, autocomplete: off, spellcheck: "false", "data-bind:confirm": "", aria-describedby: confirm-error})
          (confirm-error $error)
        ])
        (BUTTON {type: submit, class: contrast, disabled: true, "data-attr:disabled": "$confirm !== $expected"} "Delete permanently")
        " "
        (A {href: $c.cancel, role: button, class: [secondary outline]} "Cancel")
      ])
    ])
  ]
}

# A page with one message and a link back (refusals, not-found).
export def message-page [title: string, message: string, back: string, back_label: string]: nothing -> record {
  page $title [(SECTION [(H1 $title) (P $message) (P [(A {href: $back} $back_label)])])]
}

# Widget page. The stream (data-init) lives outside #widget so a `missing`
# patch can replace #widget without closing it.
export def widget-page [w: record, status: any, autopush: bool]: nothing -> record {
  let slug = $w.slug
  let live = (store-live)
  # Auto-push is effectively off while the store is live; data-bind drives the
  # switch from this signal, so it must agree with `checked`.
  let autopush_on = ($autopush and not $live)
  page (text $w.name) [
    (DIV {id: notifications, aria-live: polite})
    (DIV {data-init: $"@get\('/w/($slug)/stream')"})
    (SECTION {id: widget} [
      (widget-header $w $status)
      (ARTICLE {class: controls} [
        (DIV {class: grid} [
          (DIV {"data-signals:autopush": ($autopush_on | into string)} [
            (LABEL [
              # http-nu/html renders boolean attrs only when true (false omits them).
              (INPUT {type: checkbox, role: switch, "data-bind:autopush": "", checked: $autopush_on, disabled: $live,
                "data-on:change": $"@post\('/w/($slug)/autopush')"})
              " Auto-push on save"
            ])
            (single-dev-warning)
          ])
          (DIV {class: actions} [
            (if $live {
              BUTTON {disabled: true} "Disabled: store is live"
            } else {
              BUTTON {"data-on:click": $"@post\('/w/($slug)/push')"} "Push"
            })
            " "
            (BUTTON {class: secondary, "data-on:click": $"@post\('/w/($slug)/publish')"} "Publish version")
          ])
        ])
      ])
      (check-pending)
      (DIV {class: grid} [
        (ARTICLE {class: preview} [
          (HEADER [(STRONG "Local")])
          (preview-frame pane-local null "Rendering…")
          (DETAILS [(SUMMARY "Raw HTML") (raw-view raw-local)])
        ])
        (ARTICLE {class: preview} [
          (HEADER [(STRONG "BigCommerce")])
          (preview-frame pane-bc null "Loading…")
          (DETAILS [(SUMMARY "Raw HTML") (raw-view raw-bc)])
        ])
      ])
    ])
    (help-details "Schema reference: every setting type" schema-reference)
    (help-details "Handlebars cheat sheet" handlebars)
  ]
}

export def missing-page [slug: string]: nothing -> record {
  page "Not found" [(missing-widget $slug)]
}

# Help page: rendered Markdown, or a placeholder if the page file is missing.
export def help-page [name: string, markdown?: any]: nothing -> record {
  let body = if $markdown == null {
    P $"Help is coming: the '($name)' page has not been written yet."
  } else {
    {__html: $markdown} | .md
  }
  page $"Help: ($name)" [(ARTICLE {class: help} [$body])]
}
