// Run: CARREL_RELAY=<the relay's address> node --test app/relay.test.mjs   (skipped without it; spends real usage)
// shim.js and the real lib.js against the relay, as the app asks it but not streamed: a made-up concept, two made-up
// course files in the index, nothing attached, and a question only the second file's slides answer.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
const require = createRequire(import.meta.url);
const { make } = require("./Carrel/Web/shim.js");
const L = require("../lib.js");

const RELAY = process.env.CARREL_RELAY;
// askSystem (CarrelCore's Page.swift) and claudeModel (MarginCore), read from the Swift files so the two stay in step
const swift = (path, name) => readFileSync(new URL(path, import.meta.url), "utf8").match(new RegExp(name + ' = "(.*)"'))[1];
const SYSTEM = swift("./CarrelCore/Sources/CarrelCore/Page.swift", "askSystem");
const MODEL = swift("../../Margin/app/Core/Sources/MarginCore/Request.swift", "claudeModel");

const files = {
  "growth/lecture-1": "## Slide 1 — The Solow model\nOutput is $Y = K^\\alpha L^{1-\\alpha}$.\n\n## Slide 2 — Capital accumulation\nCapital grows by investment and shrinks by depreciation: $\\dot K = sY - \\delta K$.",
  "growth/lecture-2": "## Slide 1 — Calibration\nWe pick parameters to match long-run data.\n\n## Slide 2 — Capital share\nWe set $\\alpha = 0.3$.\n\n## Slide 3 — Depreciation\nIn this course we set the depreciation rate to $\\delta = 0.07$ per year.",
};
const index = { files: [
  { id: "growth/lecture-1", course: "Growth", title: "Lecture 1", sections: [{ n: 1, title: "The Solow model" }, { n: 2, title: "Capital accumulation" }] },
  { id: "growth/lecture-2", course: "Growth", title: "Lecture 2", sections: [{ n: 1, title: "Calibration" }, { n: 2, title: "Capital share" }, { n: 3, title: "Depreciation" }] },
] };

test("the relay: Claude opens the second file's slides with the block, then answers without it", { skip: !RELAY, timeout: 300000 }, async () => {
  let s = null, rounds = 0;
  const post = async (m) => {
    if (m.op === "hello") return { claude: true };
    if (m.op !== "ask") return;
    rounds++;
    const body = { model: MODEL, max_tokens: 16000, output_config: { effort: m.explain ? "high" : "medium" }, system: SYSTEM, messages: JSON.parse(m.messages) };
    let r;
    try {
      r = await fetch(RELAY.replace(/\/$/, "") + "/v1/messages", { method: "POST", body: JSON.stringify(body), headers: {
        "content-type": "application/json", "x-api-key": "relay", "anthropic-version": "2026-10-21", "anthropic-beta": "server-side-fallback-2026-07-01" } });
    } catch { throw new Error("offline"); }   // never fetch's own error: it names the address
    if (!r.ok) throw new Error("failed: HTTP " + r.status);
    const j = await r.json();
    s.app._piece(m.id, j.content.filter((c) => c.type === "text").map((c) => c.text).join(""));
  };
  s = make(post);
  const sample = await s.claude.use("sample");
  assert.ok(sample);

  const calls = [];
  const readSlides = {   // the page's tool (index.html), with made-up files
    name: "read_slides",
    description: "Read slides from one course file. Returns the Markdown-with-LaTeX text of slides numbered from..to of the file with this id (omit from and to for the whole file; long results are cut). File ids, slide numbers and titles are listed under \"Other material\".",
    inputSchema: { type: "object", properties: { file: { type: "string" }, from: { type: "integer" }, to: { type: "integer" } }, required: ["file"] },
    async execute(input) {
      calls.push(input);
      if (!files[input.file]) throw new Error("No such file: " + input.file);
      return L.sliceSections(files[input.file], input.from, input.to) || "No such slides in " + input.file + ".";
    },
  };
  const concept = { title: "Depreciation rate", course: "Growth" };
  const input = L.buildInput({ concept, sourceTexts: [], indexText: L.courseIndexText(index, concept.course, []), explanation: null, turns: [],
    question: "Which value of the depreciation rate does this course use? Check the slides." });
  const t0 = Date.now();
  const { text } = await sample(input, { tools: [readSlides] });
  console.log(`rounds ${rounds}, ${((Date.now() - t0) / 1000).toFixed(1)} s, execute got ${JSON.stringify(calls)}, answer holds 0.07: ${text.includes("0.07")}`);
  assert.ok(calls.some((c) => c.file === "growth/lecture-2"), "execute was not called with the second file");
  assert.ok(text.trim().length > 0);
  assert.ok(!text.includes("read_slides"));
});
