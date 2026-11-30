// Pure validators for a widget's template.html, schema.json and config.json.
// Every function returns Issue objects: {level, file, where, message, fix, help}.
import { createRequire } from "node:module";

// handlebars 4.7.8 comes from Nix: LILCOMMERCE_HANDLEBARS is the unpacked package directory.
const HANDLEBARS_DIR = process.env.LILCOMMERCE_HANDLEBARS;
if (!HANDLEBARS_DIR) {
  throw new Error("LILCOMMERCE_HANDLEBARS is not set (path to the handlebars package directory)");
}
const Handlebars = createRequire(import.meta.url)(HANDLEBARS_DIR);

export const BUILTIN_HELPERS = ["if", "unless", "each", "with", "lookup", "log"];
export const SETTING_TYPES = [
  "alignment", "boolean", "boxModel", "code", "color", "imageManager", "input",
  "number", "productId", "productImage", "range", "regexInput", "select", "text", "toggle",
];

// Blocks that change the data context; if/unless do not.
const CONTEXT_BLOCKS = new Set(["each", "with"]);

const issue = (level, file, where, message, fix, help) => ({ level, file, where, message, fix, help });

// ---------- template ----------

function parseError(err, src) {
  const msg = String(err.message || err);
  const first = msg.split("\n")[0];
  let line = 1;
  let column = null;
  const m = /line (\d+)/.exec(msg);
  if (m) line = Number(m[1]);
  const lc = /- (\d+):(\d+)/.exec(msg);
  if (lc) {
    line = Number(lc[1]);
    column = Number(lc[2]);
  }
  const where = column === null ? `line ${line}` : `line ${line}, column ${column}`;

  // Unclosed block: name it so the author knows what to close.
  const opens = [...src.matchAll(/\{\{~?#\s*([\w.-]+)/g)].map((x) => x[1]);
  const closes = [...src.matchAll(/\{\{~?\/\s*([\w.-]+)/g)].map((x) => x[1]);
  const count = (arr, n) => arr.filter((x) => x === n).length;
  const unclosed = opens.find((n) => count(opens, n) > count(closes, n));
  if (unclosed) {
    return issue(
      "error", "template.html", where,
      `{{#${unclosed}}} is never closed (${first})`,
      `Add {{/${unclosed}}} where the {{#${unclosed}}} block should end.`,
      unclosed === "each" ? "handlebars#each" : "handlebars#syntax",
    );
  }
  const mism = /^(\S+) doesn't match (\S+)/.exec(msg);
  return issue(
    "error", "template.html", where,
    `Template syntax error: ${first}`,
    mism
      ? `Close the {{#${mism[1]}}} block with {{/${mism[1]}}}, not {{/${mism[2]}}}.`
      : "Check the Handlebars tag at that position for a missing }} or an unbalanced block.",
    mism && (mism[1] === "each" || mism[2] === "each") ? "handlebars#each" : "handlebars#syntax",
  );
}

export function checkTemplate(src) {
  src = String(src);
  let ast;
  try {
    ast = Handlebars.parse(src);
  } catch (err) {
    return { issues: [parseError(err, src)], helpers: [], paths: [] };
  }

  const issues = [];
  const helpers = new Map(); // name -> location of first use
  const paths = new Set();

  const at = (node) => (node.loc ? `line ${node.loc.start.line}, column ${node.loc.start.column}` : "line 1");

  // depth = number of context-changing blocks we are inside; `../` climbs back out.
  const addPath = (p, depth) => {
    if (p.data || !p.parts.length) return;
    if (depth - (p.depth || 0) <= 0) paths.add(p.parts[0]);
  };

  const walkExpr = (e, depth) => {
    if (!e) return;
    if (e.type === "PathExpression") addPath(e, depth);
    else if (e.type === "SubExpression") callHelper(e, depth);
  };

  const walkArgs = (node, depth) => {
    for (const p of node.params || []) walkExpr(p, depth);
    for (const pair of node.hash ? node.hash.pairs : []) walkExpr(pair.value, depth);
  };

  const callHelper = (node, depth) => {
    const name = node.path.original;
    if (!helpers.has(name)) helpers.set(name, at(node));
    walkArgs(node, depth);
  };

  const walkProgram = (prog, depth) => {
    if (!prog) return;
    for (const s of prog.body) {
      if (s.type === "PartialStatement" || s.type === "PartialBlockStatement" ||
          s.type === "Decorator" || s.type === "DecoratorBlock") {
        const isDecorator = s.type.startsWith("Decorator");
        const nm = isDecorator ? s.path.original : (s.name.original ?? "partial");
        issues.push(issue(
          "warning", "template.html", at(s),
          `${isDecorator ? "Decorator" : "Partial"} "${nm}" is not supported in BigCommerce widget templates`,
          `Inline the content of "${nm}" into template.html instead of using ${isDecorator ? "decorators" : "partials"}.`,
          "handlebars#scope",
        ));
        walkArgs(s, depth);
        walkProgram(s.program, depth);
        continue;
      }
      if (s.type === "MustacheStatement") {
        if (s.params.length || (s.hash && s.hash.pairs.length)) callHelper(s, depth);
        else walkExpr(s.path, depth);
      } else if (s.type === "BlockStatement") {
        const name = s.path.original;
        callHelper(s, depth);
        if (name === "each" && s.params.length === 0) {
          issues.push(issue(
            "error", "template.html", at(s),
            "{{#each}} needs something to loop over",
            "Write {{#each cards}} where cards is an array setting id from schema.json.",
            "handlebars#each",
          ));
        }
        walkProgram(s.program, CONTEXT_BLOCKS.has(name) ? depth + 1 : depth);
        walkProgram(s.inverse, depth);
      }
    }
  };

  walkProgram(ast, 0);

  for (const [h, where] of helpers) {
    if (BUILTIN_HELPERS.includes(h)) continue;
    issues.push(issue(
      "warning", "template.html", where,
      `Helper {{${h}}} is not rendered locally; check the BigCommerce pane`,
      `The local preview only supports ${BUILTIN_HELPERS.join(", ")}. Push the widget and verify {{${h}}} in the BigCommerce preview.`,
      "handlebars#scope",
    ));
  }

  return { issues, helpers: [...helpers.keys()], paths: [...paths] };
}

// ---------- schema ----------

const isObj = (v) => v !== null && typeof v === "object" && !Array.isArray(v);

// Walks one id scope, pushing issues and recording the scope's ids in `ids`.
function walkScope(items, base, issues, ids) {
  const seen = new Set();
  const checkId = (item, where) => {
    if (typeof item.id !== "string" || !item.id) {
      issues.push(issue(
        "error", "schema.json", `${where}.id`,
        "Missing id (must be a non-empty string)",
        'Add an "id" string; the template reads this setting by that name.',
        "schema-reference#schema",
      ));
      return;
    }
    if (seen.has(item.id)) {
      issues.push(issue(
        "error", "schema.json", `${where}.id`,
        `Duplicate id "${item.id}" in the same settings scope`,
        `Rename one of the "${item.id}" settings so every id is unique within its scope (array item schemas are their own scope).`,
        "schema-reference#schema",
      ));
    }
    seen.add(item.id);
    ids.add(item.id);
  };

  const settings = (list, where) => {
    if (!Array.isArray(list)) {
      issues.push(issue("error", "schema.json", where, "settings must be an array",
        'Use "settings": [ ... ].', "schema-reference#schema"));
      return;
    }
    list.forEach((s, i) => {
      const w = `${where}[${i}]`;
      if (!isObj(s)) {
        issues.push(issue("error", "schema.json", w, "A setting must be an object",
          'Use { "type": "text", "id": "title", "label": "Title" }.', "schema-reference#schema"));
        return;
      }
      if (!SETTING_TYPES.includes(s.type)) {
        issues.push(issue(
          "error", "schema.json", `${w}.type`,
          `Unknown setting type ${JSON.stringify(s.type)}. Valid types: ${SETTING_TYPES.join(", ")}`,
          `Change type to one of: ${SETTING_TYPES.join(", ")}.`,
          "schema-reference#schema",
        ));
      }
      checkId(s, w);
    });
  };

  items.forEach((item, i) => {
    const w = `${base}[${i}]`;
    if (!isObj(item)) {
      issues.push(issue("error", "schema.json", w, "Each schema entry must be an object",
        'Use { "type": "tab" | "array" | "hidden", ... }.', "schema-reference#schema"));
      return;
    }
    if (item.type === "tab") {
      if (!Array.isArray(item.sections)) {
        issues.push(issue("error", "schema.json", `${w}.sections`, 'A "tab" needs a "sections" array',
          'Add "sections": [{ "settings": [ ... ] }].', "schema-reference#tab"));
        return;
      }
      item.sections.forEach((sec, si) => {
        const sw = `${w}.sections[${si}]`;
        if (!isObj(sec)) {
          issues.push(issue("error", "schema.json", sw, "A section must be an object",
            'Use { "settings": [ ... ] }.', "schema-reference#tab"));
        } else if (sec.settings !== undefined) {
          settings(sec.settings, `${sw}.settings`);
        }
      });
    } else if (item.type === "hidden") {
      settings(item.settings, `${w}.settings`);
    } else if (item.type === "array") {
      checkId(item, w);
      if (!Array.isArray(item.schema)) {
        issues.push(issue("error", "schema.json", `${w}.schema`, 'An "array" needs a "schema" array describing each entry',
          'Add "schema": [{ "type": "tab", "sections": [...] }].', "schema-reference#array"));
      } else {
        walkScope(item.schema, `${w}.schema`, issues, new Set());
      }
    } else {
      issues.push(issue(
        "error", "schema.json", `${w}.type`,
        `Unknown schema entry type ${JSON.stringify(item.type)}. Valid: tab, array, hidden`,
        'Change type to "tab", "array" or "hidden".',
        "schema-reference#schema",
      ));
    }
  });
}

function collect(schema) {
  const issues = [];
  const ids = new Set();
  const arrayIds = new Set();
  if (!Array.isArray(schema)) {
    issues.push(issue("error", "schema.json", "$", "schema.json must be a JSON array",
      "Wrap the schema in [ ... ]; each entry is a tab, array or hidden group.", "schema-reference#schema"));
    return { issues, ids, arrayIds, valid: false };
  }
  walkScope(schema, "", issues, ids);
  for (const s of schema) if (isObj(s) && s.type === "array" && typeof s.id === "string") arrayIds.add(s.id);
  return { issues, ids, arrayIds, valid: true };
}

export function checkSchema(schema) {
  return collect(schema).issues;
}

// ---------- config ----------

export function checkConfig(schema, config, templatePaths = []) {
  const issues = [];
  if (!isObj(config)) {
    return [issue("error", "config.json", "$", "config.json must be a JSON object",
      'Use an object keyed by setting id, e.g. { "title": "Hello" }.', "schema-reference#config")];
  }
  const keys = Object.keys(config);
  if (!keys.length) {
    return [issue("warning", "config.json", "$",
      "config.json is empty — previews will render with no settings",
      "Add a value for at least one setting id from schema.json.", "schema-reference#config")];
  }

  const { ids, arrayIds, valid } = collect(schema);
  for (const id of arrayIds) {
    if (id in config && !Array.isArray(config[id])) {
      issues.push(issue("error", "config.json", id, `\`${id}\` must be an array`,
        `Set "${id}" to a list of entries, e.g. "${id}": [ { ... } ].`, "schema-reference#config"));
    }
  }
  if (valid) {
    for (const k of keys) {
      if (!ids.has(k)) {
        issues.push(issue("warning", "config.json", k, `\`${k}\` is in config.json but not in schema.json`,
          `Add a setting with id "${k}" to schema.json, or remove it from config.json.`, "schema-reference#config"));
      }
    }
  }
  for (const p of templatePaths) {
    if (!(p in config) && !ids.has(p)) {
      issues.push(issue("warning", "config.json", p, `\`${p}\` is used by the template but not in schema or config`,
        `Add a setting with id "${p}" to schema.json and a value in config.json, or remove it from the template.`,
        "schema-reference#config"));
    }
  }
  return issues;
}

// ---------- render ----------

// Isolated Handlebars environment; unknown helpers are no-ops returning ""
// (mirrors BigCommerce). The global Handlebars is never mutated.
export function render(template, config) {
  try {
    const hb = Handlebars.create();
    hb.registerHelper("helperMissing", function () {
      // Only `options` passed: an ambiguous {{name}} / {{#name}} that is a plain
      // (absent) data path, so behave like default Handlebars (empty / skip block).
      if (arguments.length === 1) return undefined;
      return "";
    });
    const html = hb.compile(template, { strict: false })(config ?? {});
    return { html, error: null };
  } catch (err) {
    return { html: null, error: String((err && err.message) || err) };
  }
}
