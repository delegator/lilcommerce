// JSON-in / JSON-out contract for the Nushell caller. Always exits 0.
// Never call process.exit(): it can truncate large piped stdout.
// check.mjs (and handlebars) load lazily inside main(), so a missing or
// unset LILCOMMERCE_HANDLEBARS still produces the JSON contract with an error issue.

function out(obj) {
  process.stdout.write(JSON.stringify(obj));
}

function failure(where, message, fix) {
  return {
    issues: [{ level: "error", file: "template.html", where, message, fix, help: "handlebars#syntax" }],
    helpers: [], html: null, renderError: null,
  };
}

async function main() {
  const chunks = [];
  for await (const c of process.stdin) chunks.push(c);
  const raw = Buffer.concat(chunks).toString("utf8");

  let input;
  try {
    input = JSON.parse(raw);
    if (input === null || typeof input !== "object" || Array.isArray(input)) throw new Error("input must be a JSON object");
  } catch (err) {
    out(failure("stdin", `Could not read the checker input: ${err.message}`,
      'Send JSON on stdin shaped like {"template": "...", "schema": ..., "config": ...}.'));
    return;
  }

  const { checkTemplate, checkSchema, checkConfig, render } = await import("./check.mjs");
  const { template, schema, config } = input;
  const src = String(template ?? "");
  const t = checkTemplate(src);
  const helpers = (t.helpers ?? []).map((h) => (typeof h === "string" ? h : h.name));
  const issues = [
    ...t.issues,
    ...checkSchema(schema),
    ...checkConfig(schema, config, t.paths),
  ];

  let html = null;
  let renderError = null;
  if (!t.issues.some((i) => i.level === "error")) {
    const r = render(src, config && typeof config === "object" ? config : {});
    html = r.html;
    renderError = r.error;
  }
  out({ issues, helpers, html, renderError });
}

process.exitCode = 0;
try {
  await main();
} catch (err) {
  const msg = String(err?.message ?? err).split("\n")[0];
  out(failure("checker", `The local checker failed: ${msg}`,
    "Run the builder through LilCommerce so LILCOMMERCE_HANDLEBARS points at the handlebars package, then save again; if it persists, report this bug."));
}
