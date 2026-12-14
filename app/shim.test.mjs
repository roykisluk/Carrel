// Run: node --test app/shim.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";
const { make, toolPrompt, toolCall } = createRequire(import.meta.url)("./Carrel/Web/shim.js");

const tick = () => new Promise((r) => setImmediate(r));

// A fake app: documents in a Map (path -> JSON text), answers from a script of replies.
// A reply of null never ends on its own: only stop ends it.
function fakeApp({ claude = true, replies = [] } = {}) {
  const docs = new Map(), sent = [], asks = [];
  let s = null;
  const fail = (code) => Promise.reject(new Error(code));   // as WebKit rejects: an Error whose message is the code
  const post = async (m) => {
    sent.push(m);
    switch (m.op) {
      case "hello": return { claude };
      case "list": {
        const out = {};
        for (const [k, v] of docs) if (k.startsWith(m.path + "/") && !k.slice(m.path.length + 1).includes("/")) out[k.slice(m.path.length + 1)] = v;
        return out;
      }
      case "set": docs.set(m.path, m.json); return;
      case "update":
        if (!docs.has(m.path)) return fail("missing");
        docs.set(m.path, JSON.stringify({ ...JSON.parse(docs.get(m.path)), ...JSON.parse(m.json) })); return;
      case "delete": docs.delete(m.path); return;
      case "ask": {
        asks.push(m);
        const reply = replies.shift();
        if (reply instanceof Error) return fail(reply.message);
        if (reply == null) return new Promise((_, bad) => { asks.at(-1).stop = () => bad(new Error("cancelled")); });
        for (let i = 0; i < reply.length; i += 4) { await tick(); s.app._piece(m.id, reply.slice(i, i + 4)); }
        return;
      }
      case "stop": { const a = asks.find((x) => x.id === m.id); if (a && a.stop) a.stop(); return; }
      default: return;
    }
  };
  s = make(post);
  return { s, docs, sent, asks };
}

const slides = {
  name: "read_slides", description: "Read slides from one course file.",
  inputSchema: { type: "object", properties: { file: { type: "string" }, from: { type: "integer" }, to: { type: "integer" } }, required: ["file"] },
};
const block = (o) => "```read_slides\n" + JSON.stringify(o) + "\n```";

// ---------- db ----------
test("db: doc set, update, delete and collection get", async () => {
  const { s, docs, sent } = fakeApp();
  const db = await s.claude.use("db");
  await db.doc("concepts/c2").set({ title: "Slutsky equation" });
  await db.collection("concepts").doc("c1").set({ title: "Envelope theorem", status: "new" });
  await db.doc("concepts/c1").update({ status: "got" });
  assert.deepEqual(JSON.parse(docs.get("concepts/c1")), { title: "Envelope theorem", status: "got" });
  assert.deepEqual(sent.find((m) => m.op === "set"), { op: "set", path: "concepts/c2", json: '{"title":"Slutsky equation"}' });
  const r = await db.collection("concepts").get();
  assert.deepEqual(r.docs.map((d) => d.id), ["c1", "c2"]);
  assert.equal(r.docs[0].data().status, "got");
  await db.doc("concepts/c2").delete();
  assert.deepEqual((await db.collection("concepts").get()).docs.map((d) => d.id), ["c1"]);
});

test("db: update of a missing document rejects with its code", async () => {
  const { s } = fakeApp();
  const db = await s.claude.use("db");
  await assert.rejects(db.doc("concepts/none").update({ a: 1 }), (e) => e.code === "missing");
});

test("db: add makes an id, and onSnapshot sees the new document", async () => {
  const { s } = fakeApp();
  const db = await s.claude.use("db");
  const seen = [];
  db.collection("concepts").onSnapshot((snap) => seen.push(snap.docs.map((d) => d.id)));
  await tick();
  assert.deepEqual(seen, [[]]);
  const ref = await db.collection("concepts").add({ title: "Shephard's lemma" });
  assert.match(ref.id, /^c[0-9a-z]+$/);
  await tick();
  assert.deepEqual(seen.at(-1), [ref.id]);
});

test("db: an unchanged document keeps its identity, a changed one does not", async () => {
  const { s } = fakeApp();
  const db = await s.claude.use("db");
  await db.doc("concepts/a").set({ title: "Jensen's inequality" });
  await db.doc("concepts/b").set({ title: "Bayes' rule" });
  const one = (await db.collection("concepts").get()).docs;
  await db.doc("concepts/b").update({ status: "got" });
  const two = (await db.collection("concepts").get()).docs;
  assert.equal(two[0], one[0]);
  assert.notEqual(two[1], one[1]);
  assert.equal(two[1].data().status, "got");
});

test("db: a snapshot comes again on _changed for its collection only, and not for a write in a subcollection", async () => {
  const { s, docs } = fakeApp();
  const db = await s.claude.use("db");
  let n = 0;
  db.collection("concepts").onSnapshot(() => n++);
  await tick();
  await db.collection("concepts/c1/chat").doc("s-00").set({ turns: [] });
  await tick();
  assert.equal(n, 1);
  docs.set("concepts/c9", '{"title":"from the other device"}');
  s.app._changed(["papers"]);
  await tick();
  assert.equal(n, 1);
  let last = null;
  db.collection("concepts").onSnapshot((snap) => { last = snap; });
  s.app._changed(["concepts"]);
  await tick(); await tick();
  assert.equal(n, 2);
  assert.deepEqual(last.docs.map((d) => d.id), ["c9"]);
});

// ---------- the app's own calls ----------
test("app: openPDF and library post their messages", async () => {
  const { s, sent } = fakeApp();
  await s.app.openPDF("demo/lecture-1", "Lecture 1", 2);
  await s.app.openPDF("demo/lecture-1", "Lecture 1", undefined);
  await s.app.library();
  assert.deepEqual(sent, [{ op: "openPDF", file: "demo/lecture-1", name: "Lecture 1", page: 2 },
    { op: "openPDF", file: "demo/lecture-1", name: "Lecture 1", page: null }, { op: "library" }]);
});

// ---------- sample ----------
test("sample is null without a relay; other capabilities are null", async () => {
  assert.equal(await fakeApp({ claude: false }).s.claude.use("sample"), null);
  assert.equal(await fakeApp().s.claude.use("downloads"), null);
});

test("sample streams, resolves, and asks with the turns and the effort", async () => {
  const { s, asks } = fakeApp({ replies: ["The envelope theorem says $V'(a) = f_a$.", "Second."] });
  const sample = await s.claude.use("sample");
  assert.deepEqual(await sample.limits(), { tools: true, images: false });
  const texts = [];
  const input = [{ role: "user", content: "rules" }, { role: "user", content: "Explain this concept." }];
  const r = await sample(input, { modelTier: "complex", onText: ({ text }) => texts.push(text) });
  assert.deepEqual(r, { text: "The envelope theorem says $V'(a) = f_a$.", truncated: false });
  assert.ok(texts.length > 3 && texts.every((t, i) => i === 0 || t.startsWith(texts[i - 1]) && t.length > texts[i - 1].length));
  assert.equal(asks[0].explain, true);
  assert.deepEqual(JSON.parse(asks[0].messages), input);
  await sample(input, { modelTier: "default" });
  assert.equal(asks[1].explain, false);
});

test("sample: an error from the app rejects with its code", async () => {
  const { s } = fakeApp({ replies: [new Error("offline")] });
  const sample = await s.claude.use("sample");
  await assert.rejects(sample([{ role: "user", content: "q" }], {}), (e) => e.code === "offline");
});

test("sample: abort sends stop and rejects with cancelled", async () => {
  const { s, sent } = fakeApp({ replies: [null] });
  const sample = await s.claude.use("sample");
  const ctl = new AbortController();
  const p = sample([{ role: "user", content: "q" }], { signal: ctl.signal });
  await tick();
  ctl.abort();
  await assert.rejects(p, (e) => e.code === "cancelled");
  const ask = sent.find((m) => m.op === "ask");
  assert.ok(sent.some((m) => m.op === "stop" && m.id === ask.id));
});

test("sample: a piece that arrives after Stop is not drawn", async () => {
  let id, end;   // the app replies to the ask only some time after stop; a piece may come in between
  const s = make(async (m) => m.op === "hello" ? { claude: true } : m.op === "ask" ? new Promise((ok) => { id = m.id; end = ok; }) : undefined);
  const sample = await s.claude.use("sample");
  const ctl = new AbortController(), texts = [];
  const p = sample([{ role: "user", content: "q" }], { signal: ctl.signal, onText: ({ text }) => texts.push(text) });
  await tick();
  s.app._piece(id, "before ");
  ctl.abort();
  await assert.rejects(p, (e) => e.code === "cancelled");
  s.app._piece(id, "after");
  end();
  assert.deepEqual(texts, ["before "]);
});

test("sample: a reply that is a block runs execute and asks again with both new turns; the block is never shown", async () => {
  const { s, asks } = fakeApp({ replies: [block({ file: "demo/lecture-2", from: 3, to: 4 }), "From slide 3: the budget line pivots."] });
  const sample = await s.claude.use("sample");
  const calls = [], texts = [];
  const tool = { ...slides, execute: async (input) => { calls.push(input); return "## Slide 3\nA price change pivots the budget line."; } };
  const input = [{ role: "user", content: "rules" }, { role: "user", content: "why?" }];
  const r = await sample(input, { tools: [tool], onText: ({ text }) => texts.push(text) });
  assert.deepEqual(calls, [{ file: "demo/lecture-2", from: 3, to: 4 }]);
  assert.equal(r.text, "From slide 3: the budget line pivots.");
  assert.ok(texts.length > 0 && texts.every((t) => !t.includes("read_slides")));
  const first = JSON.parse(asks[0].messages), second = JSON.parse(asks[1].messages);
  assert.equal(first[0].content, "rules\n\n" + toolPrompt([tool]));
  assert.equal(input[0].content, "rules");   // the page's own turns are not changed
  assert.equal(second.length, first.length + 2);
  assert.deepEqual(second.slice(0, first.length), first);
  assert.deepEqual(second.at(-2), { role: "assistant", content: block({ file: "demo/lecture-2", from: 3, to: 4 }) });
  assert.equal(second.at(-1).role, "user");
  assert.equal(second.at(-1).content, '<tool_result name="read_slides">\n## Slide 3\nA price change pivots the budget line.\n</tool_result>\n' +
    "Now answer the student's question, or open more slides the same way.");
});

test("sample: an error in execute is sent back as text", async () => {
  const { s, asks } = fakeApp({ replies: [block({ file: "nope" }), "No such file."] });
  const sample = await s.claude.use("sample");
  const tool = { ...slides, execute: async () => { throw new Error("No such file: nope"); } };
  await sample([{ role: "user", content: "q" }], { tools: [tool] });
  assert.match(JSON.parse(asks[1].messages).at(-1).content, /^<tool_result name="read_slides">\nError: No such file: nope\n<\/tool_result>/);
});

test("sample: a reply that begins with a plot block streams normally", async () => {
  const plot = '```plot\n{"x": [0, 1], "curves": [{"f": "x^2"}]}\n```\nA parabola.';
  const { s } = fakeApp({ replies: [plot] });
  const sample = await s.claude.use("sample");
  const texts = [];
  const r = await sample([{ role: "user", content: "q" }], { tools: [{ ...slides, execute: async () => "" }], onText: ({ text }) => texts.push(text) });
  assert.equal(r.text, plot);
  assert.equal(texts[0], plot.slice(0, 4));
  assert.equal(texts.at(-1), plot);
});

test("sample: after three blocks a fourth is cut and the text returned", async () => {
  const b = block({ file: "demo/lecture-1", from: 1, to: 1 });
  const { s, asks } = fakeApp({ replies: [b, b, b, "Here is the answer.\n\n" + b] });
  const sample = await s.claude.use("sample");
  let n = 0;
  const texts = [];
  const r = await sample([{ role: "user", content: "q" }], { tools: [{ ...slides, execute: async () => "slide " + ++n }], onText: ({ text }) => texts.push(text) });
  assert.equal(n, 3);
  assert.ok(texts.length > 0 && texts.every((t) => !t.includes("```")));   // a block after the answer's text is not shown either
  assert.equal(texts.at(-1).trim(), "Here is the answer.");
  assert.equal(asks.length, 4);
  assert.equal(r.text, "Here is the answer.");
  assert.match(JSON.parse(asks[3].messages).at(-1).content, /\nNow answer the student's question\. Do not ask for more slides\.$/);
  assert.match(JSON.parse(asks[2].messages).at(-1).content, /or open more slides the same way\.$/);
});

test("sample: a reply left empty once its blocks are cut rejects with failed (a bad block, or a fourth one)", async () => {
  const bad = '```read_slides\n{"file": "demo/lecture-1", "from": 1,}\n```';
  const b = block({ file: "demo/lecture-1", from: 1, to: 1 });
  for (const replies of [[bad], [" \n" + bad + "\n "], [b, b, b, b]]) {
    const n0 = replies.length, { s, asks } = fakeApp({ replies });
    const sample = await s.claude.use("sample");
    let n = 0;
    await assert.rejects(sample([{ role: "user", content: "q" }], { tools: [{ ...slides, execute: async () => "slide " + ++n }] }),
      (e) => e.code === "failed");
    assert.equal(asks.length, n0);   // not asked again
  }
});

test("sample: a block with no closing fence, with \\r\\n, or with a space before the name is run, never shown", async () => {
  const body = '{"file": "demo/lecture-1", "from": 1, "to": 1}';
  for (const b of ["```read_slides\n" + body + "\n", "```read_slides\r\n" + body + "\r\n```", "``` read_slides\n" + body + "\n```",
                   "Let me look.\n\n``` read_slides\n" + body + "\n```"]) {
    const { s } = fakeApp({ replies: [b, "The answer."] });
    const sample = await s.claude.use("sample");
    const calls = [], texts = [];
    const r = await sample([{ role: "user", content: "q" }], { tools: [{ ...slides, execute: async (i) => { calls.push(i); return "slide"; } }],
      onText: ({ text }) => texts.push(text) });
    assert.deepEqual(calls, [{ file: "demo/lecture-1", from: 1, to: 1 }], JSON.stringify(b));
    assert.equal(r.text, "The answer.");
    assert.ok(texts.every((t) => !t.includes("```") && !t.includes("read_slides")), JSON.stringify(b));
  }
  // after the three rounds such a block is cut, not returned
  const b = block({ file: "demo/lecture-1", from: 1, to: 1 });
  const { s } = fakeApp({ replies: [b, b, b, "Here is the answer.\n\n``` read_slides\r\n" + body + "\r\n"] });
  const sample = await s.claude.use("sample");
  const r = await sample([{ role: "user", content: "q" }], { tools: [{ ...slides, execute: async () => "slide" }] });
  assert.equal(r.text, "Here is the answer.");
});

// ---------- the pieces ----------
test("toolPrompt names the tool, its description and the block to reply with", () => {
  const t = toolPrompt([slides]);
  assert.ok(t.startsWith("# Tools\nYou have one tool, read_slides: Read slides from one course file.\n"));
  assert.ok(t.includes('```read_slides\n{"file": "<file>", "from": <from>, "to": <to>}\n```'));
  assert.ok(t.includes("at most 3 times"));
});

test("toolCall finds a block whose language is a tool's name and whose body is an object", () => {
  assert.deepEqual(toolCall(block({ file: "a" }), [slides]).input, { file: "a" });
  assert.equal(toolCall(block({ file: "a" }), [slides]).tool, slides);
  assert.equal(toolCall("```read_slides\n[1, 2]\n```", [slides]), null);
  assert.equal(toolCall("```read_slides\nnot json\n```", [slides]), null);
  assert.equal(toolCall('```plot\n{"x": [0, 1]}\n```', [slides]), null);
  assert.equal(toolCall("no block", [slides]), null);
});
