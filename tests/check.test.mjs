import { test } from "node:test";
import assert from "node:assert/strict";
import {
  checkTemplate,
  checkSchema,
  checkConfig,
  BUILTIN_HELPERS,
  SETTING_TYPES,
} from "../src/lib/check.mjs";

const ANCHORS = /^(handlebars#(scope|each|syntax)|schema-reference#.+)$/;

test("constants", () => {
  assert.deepEqual(BUILTIN_HELPERS, ["if", "unless", "each", "with", "lookup", "log"]);
  assert.equal(SETTING_TYPES.length, 15);
  assert.ok(SETTING_TYPES.includes("imageManager"));
});

test("unclosed each is an error with line and each in message", () => {
  const { issues } = checkTemplate("<p>{{#each cards}}x</p>");
  assert.equal(issues.length, 1);
  const i = issues[0];
  assert.equal(i.level, "error");
  assert.equal(i.file, "template.html");
  assert.match(i.where, /line/);
  assert.match(i.message, /each/);
  assert.ok(i.fix.length > 0);
  assert.match(i.help, ANCHORS);
});

test("generic syntax error uses handlebars#syntax", () => {
  const { issues } = checkTemplate("{{title");
  assert.equal(issues.length, 1);
  assert.equal(issues[0].level, "error");
  assert.equal(issues[0].help, "handlebars#syntax");
  assert.match(issues[0].where, /line/);
});

test("mismatched close tag names the opener to close", () => {
  const { issues } = checkTemplate("{{#if a}}{{#each b}}{{/if}}{{/each}}");
  assert.equal(issues.length, 1);
  assert.equal(issues[0].level, "error");
  assert.match(issues[0].fix, /Close the \{\{#each\}\} block with \{\{\/each\}\}, not \{\{\/if\}\}/);
  assert.equal(issues[0].help, "handlebars#each");
});

test("partials and decorators warn but are still walked", () => {
  const r = checkTemplate("{{> part x}}\n{{#> blk y}}{{z}}{{/blk}}");
  const w = r.issues.filter((i) => i.level === "warning");
  assert.equal(r.issues.length, 2);
  assert.equal(w.length, 2);
  for (const i of w) {
    assert.equal(i.help, "handlebars#scope");
    assert.match(i.where, /line \d+, column \d+/);
    assert.match(i.message, /not supported/);
    assert.ok(i.fix.length > 0);
  }
  assert.equal(w[1].where.startsWith("line 2"), true);
  assert.deepEqual(r.paths.sort(), ["x", "y", "z"]);
});

test("each without argument is an error", () => {
  const { issues } = checkTemplate("{{#each}}x{{/each}}");
  assert.equal(issues.length, 1);
  assert.equal(issues[0].help, "handlebars#each");
});

test("clean each template: helpers and top-level paths", () => {
  const r = checkTemplate("{{#each cards}}<li>{{title}}</li>{{/each}}<p>{{msg}}</p>");
  assert.deepEqual(r.issues, []);
  assert.deepEqual(r.helpers, ["each"]);
  assert.ok(r.paths.includes("cards"));
  assert.ok(r.paths.includes("msg"));
  assert.ok(!r.paths.includes("title"));
});

test("paths: first segment, unique, skips @data and this; if keeps scope", () => {
  const r = checkTemplate(
    "{{image.src}}{{image.alt}}{{#if show}}{{title}}{{/if}}{{#each a}}{{@index}}{{this}}{{../up}}{{/each}}",
  );
  assert.deepEqual(r.paths.sort(), ["a", "image", "show", "title", "up"]);
});

test("non-builtin helper is a warning with handlebars#scope", () => {
  const r = checkTemplate("{{getImage img}}");
  assert.equal(r.issues.length, 1);
  const i = r.issues[0];
  assert.equal(i.level, "warning");
  assert.match(i.message, /getImage/);
  assert.match(i.message, /not rendered locally; check the BigCommerce pane/);
  assert.equal(i.help, "handlebars#scope");
  assert.match(i.where, /line 1, column \d+/);
  assert.deepEqual(r.helpers, ["getImage"]);
  assert.ok(r.paths.includes("img"));
});

test("checkSchema: non-array", () => {
  const issues = checkSchema({});
  assert.equal(issues.length, 1);
  assert.equal(issues[0].level, "error");
  assert.equal(issues[0].file, "schema.json");
  assert.match(issues[0].message, /schema\.json must be a JSON array/);
  assert.match(issues[0].help, ANCHORS);
});

test("checkSchema: bad setting type lists valid types", () => {
  const issues = checkSchema([{ type: "tab", sections: [{ settings: [{ type: "txt", id: "a" }] }] }]);
  assert.equal(issues.length, 1);
  assert.equal(issues[0].where, "[0].sections[0].settings[0].type");
  for (const t of SETTING_TYPES) assert.ok(issues[0].message.includes(t) || issues[0].fix.includes(t));
  assert.equal(issues[0].help, "schema-reference#schema");
});

test("checkSchema: duplicate id in same scope; array scope is separate", () => {
  const dup = checkSchema([
    { type: "tab", sections: [{ settings: [{ type: "text", id: "a" }, { type: "text", id: "a" }] }] },
  ]);
  assert.equal(dup.length, 1);
  assert.equal(dup[0].level, "error");
  assert.match(dup[0].message, /a/);

  const ok = checkSchema([
    { type: "tab", sections: [{ settings: [{ type: "text", id: "title" }] }] },
    { type: "array", id: "cards", schema: [{ type: "tab", sections: [{ settings: [{ type: "text", id: "title" }] }] }] },
  ]);
  assert.deepEqual(ok, []);
});

test("checkSchema: array item and hidden", () => {
  assert.deepEqual(checkSchema([{ type: "array", id: "cards", schema: [{ type: "tab", sections: [] }] }]), []);
  assert.deepEqual(checkSchema([{ type: "hidden", settings: [{ type: "text", id: "h" }] }]), []);
  const bad = checkSchema([{ type: "array", id: "cards" }]);
  assert.equal(bad.length, 1);
  assert.equal(bad[0].help, "schema-reference#array");
});

test("checkSchema: unknown top-level type and missing id", () => {
  const a = checkSchema([{ type: "nope" }]);
  assert.equal(a[0].where, "[0].type");
  const b = checkSchema([{ type: "tab", sections: [{ settings: [{ type: "text" }] }] }]);
  assert.equal(b.length, 1);
  assert.equal(b[0].where, "[0].sections[0].settings[0].id");
});

const schemaMsg = [{ type: "tab", sections: [{ settings: [{ type: "text", id: "msg" }] }] }];
const schemaCards = [{ type: "array", id: "cards", schema: [{ type: "tab", sections: [] }] }];

test("checkConfig: empty config", () => {
  const issues = checkConfig(schemaMsg, {}, ["msg"]);
  assert.equal(issues.length, 1);
  assert.equal(issues[0].level, "warning");
  assert.equal(issues[0].file, "config.json");
  assert.equal(issues[0].message, "config.json is empty — previews will render with no settings");
  assert.equal(issues[0].help, "schema-reference#config");
});

test("checkConfig: template path missing from schema and config", () => {
  const issues = checkConfig(schemaMsg, { msg: "x" }, ["msg", "nope"]);
  assert.equal(issues.length, 1);
  assert.equal(issues[0].level, "warning");
  assert.match(issues[0].message, /nope/);
  assert.match(issues[0].message, /not in schema or config/);
});

test("checkConfig: array id must be an array", () => {
  const issues = checkConfig(schemaCards, { cards: "x" }, []);
  assert.equal(issues.length, 1);
  assert.equal(issues[0].level, "error");
  assert.equal(issues[0].where, "cards");
  assert.match(issues[0].message, /cards.*array/);
});

test("checkConfig: key not in schema warns; non-object errors", () => {
  const w = checkConfig(schemaMsg, { msg: "x", extra: 1 }, ["msg"]);
  assert.equal(w.length, 1);
  assert.equal(w[0].level, "warning");
  assert.equal(w[0].where, "extra");
  const e = checkConfig(schemaMsg, [], []);
  assert.equal(e[0].level, "error");
});

// ---------- render + CLI ----------
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { render } from "../src/lib/check.mjs";

const cliPath = fileURLToPath(new URL("../src/lib/cli.mjs", import.meta.url));
const runCli = (input) => {
  const r = spawnSync(process.execPath, [cliPath], { input: typeof input === "string" ? input : JSON.stringify(input) });
  return { status: r.status, out: JSON.parse(r.stdout.toString()) };
};

test("render basic and missing path", () => {
  assert.equal(render("<p>{{msg}}</p>", { msg: "hi" }).html, "<p>hi</p>");
  assert.equal(render("<p>{{nope}}</p>", {}).html, "<p></p>");
});

test("render unknown helper is a no-op", () => {
  assert.equal(render("{{nosuch x}}", { x: 1 }).html, "");
  assert.equal(render("{{#nosuch x}}a{{/nosuch}}", { x: 1 }).html, "");
});

test("render each over array", () => {
  assert.equal(render("{{#each cards}}<i>{{t}}</i>{{/each}}", { cards: [{ t: "a" }, { t: "b" }] }).html, "<i>a</i><i>b</i>");
});

test("cli renders array cards", () => {
  const { status, out } = runCli({
    template: "<ul>{{#each cards}}<li>{{title}}</li>{{/each}}</ul>",
    schema: [], config: { cards: [{ title: "a" }, { title: "b" }] },
  });
  assert.equal(status, 0);
  assert.equal((out.html.match(/<li>/g) || []).length, 2);
  assert.equal(out.renderError, null);
  assert.ok(Array.isArray(out.helpers));
});

test("cli broken template: html null, one error", () => {
  const { status, out } = runCli({ template: "<p>{{#each cards}}x</p>", schema: [], config: { cards: [] } });
  assert.equal(status, 0);
  assert.equal(out.html, null);
  assert.equal(out.issues.filter((i) => i.level === "error").length, 1);
});

test("cli malformed stdin exits 0 with stdin error", () => {
  const { status, out } = runCli("not json");
  assert.equal(status, 0);
  assert.equal(out.issues[0].where, "stdin");
  assert.equal(out.html, null);
});

// ---------- fix round 1 ----------
test("render unknown block helper without params renders nothing", () => {
  assert.equal(render("{{#nosuch}}x{{/nosuch}}", {}).html, "");
  assert.equal(render("{{#nosuch x}}x{{/nosuch}}", { x: 1 }).html, "");
});

test("render data-path blocks behave like default Handlebars", () => {
  assert.equal(render("{{#cards}}<b>{{t}}</b>{{/cards}}", { cards: [{ t: "a" }, { t: "b" }] }).html, "<b>a</b><b>b</b>");
  assert.equal(render("{{#flag}}y{{/flag}}", { flag: true }).html, "y");
  assert.equal(render("{{#flag}}y{{/flag}}", { flag: false }).html, "");
});

test("cli handles large piped output without truncation", () => {
  const { status, out } = runCli({
    template: "{{#each cards}}<li>{{title}} ................................................</li>{{/each}}",
    schema: [], config: { cards: Array.from({ length: 5000 }, (_, i) => ({ title: `card ${i}` })) },
  });
  assert.equal(status, 0);
  assert.ok(out.html.length > 200000);
});

// ---------- final fix wave ----------
import { mkdtempSync, copyFileSync, readFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

test("cli emits the JSON contract when the checker cannot load (exit 0)", () => {
  // cli.mjs alone, without check.mjs / handlebars next to it: the import fails.
  const dir = mkdtempSync(join(tmpdir(), "wb-cli-"));
  const lone = join(dir, "cli.mjs");
  copyFileSync(cliPath, lone);
  const r = spawnSync(process.execPath, [lone], { input: JSON.stringify({ template: "", schema: [], config: {} }) });
  assert.equal(r.status, 0);
  const out = JSON.parse(r.stdout.toString());
  assert.equal(out.issues.length, 1);
  assert.equal(out.issues[0].level, "error");
  assert.equal(out.issues[0].where, "checker");
  assert.match(out.issues[0].message, /check\.mjs|Cannot find/);
  assert.match(out.issues[0].fix, /LILCOMMERCE_HANDLEBARS/);
  assert.equal(out.html, null);
  assert.deepEqual(out.helpers, []);
});

for (const folder of ["src/starter/card"]) {
  test(`${folder} passes the checker with no issues`, () => {
    const root = fileURLToPath(new URL("../", import.meta.url));
    const read = (f) => readFileSync(join(root, folder, f), "utf8");
    const { status, out } = runCli({
      template: read("template.html"), schema: JSON.parse(read("schema.json")), config: JSON.parse(read("config.json")),
    });
    assert.equal(status, 0);
    assert.deepEqual(out.issues, []);
    assert.ok(out.html.length > 0);
    // The annotations are Handlebars comments: none reach the rendered HTML.
    assert.ok(!out.html.includes("{{!--"));
  });
}

// ---------- handlebars from LILCOMMERCE_HANDLEBARS (no node_modules) ----------
import { cpSync } from "node:fs";

// check.mjs + cli.mjs copied into a fresh temp dir: no node_modules on any parent path.
const isolatedCli = () => {
  const dir = mkdtempSync(join(tmpdir(), "lc-hb-"));
  for (const f of ["cli.mjs", "check.mjs"]) cpSync(fileURLToPath(new URL(`../src/lib/${f}`, import.meta.url)), join(dir, f));
  return join(dir, "cli.mjs");
};
const runIsolated = (env) => {
  const r = spawnSync(process.execPath, [isolatedCli()], {
    input: JSON.stringify({ template: "<ul>{{#each cards}}<li>{{title}}</li>{{/each}}</ul>", schema: [], config: { cards: [{ title: "a" }] } }),
    env,
  });
  return { status: r.status, out: JSON.parse(r.stdout.toString()) };
};

test("checker loads handlebars from LILCOMMERCE_HANDLEBARS", () => {
  assert.ok(process.env.LILCOMMERCE_HANDLEBARS, "LILCOMMERCE_HANDLEBARS must be set for the test run");
  const { status, out } = runIsolated({ PATH: process.env.PATH ?? "", LILCOMMERCE_HANDLEBARS: process.env.LILCOMMERCE_HANDLEBARS });
  assert.equal(status, 0);
  assert.equal(out.issues.filter((i) => i.level === "error").length, 0);
  assert.match(out.html, /<li>/);
});

test("missing LILCOMMERCE_HANDLEBARS -> JSON contract with one error issue, exit 0", () => {
  const { status, out } = runIsolated({ PATH: process.env.PATH ?? "" });
  assert.equal(status, 0);
  assert.equal(out.issues.length, 1);
  assert.equal(out.issues[0].level, "error");
  assert.match(`${out.issues[0].message} ${out.issues[0].fix}`, /LILCOMMERCE_HANDLEBARS/);
  assert.equal(out.html, null);
});
