// Run: node --test lib.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";
const L = createRequire(import.meta.url)("./lib.js");

const md = "---\ntitle: T\n---\n## Slide 1 — A\none\n## Slide 2\ntwo\n## Slide 15 — Law of large numbers\n$\\bar X_n \\to \\mu$\n";

test("splitSections", () => {
  const s = L.splitSections(md);
  assert.deepEqual(s.map(x => x.n), [1, 2, 15]);
  assert.equal(s[2].title, "Law of large numbers");
});

test("sliceSections range, reversed, out of bounds", () => {
  assert.match(L.sliceSections(md, 15, 15), /bar X/);
  assert.doesNotMatch(L.sliceSections(md, 1, 2), /bar X/);
  assert.equal(L.sliceSections(md, 20, 3), "");
  assert.equal(L.sliceSections(md, 999, 999), "");
  assert.match(L.sliceSections(md), /one[\s\S]*two[\s\S]*bar X/);
});

test("resolveSources reports missing ids", () => {
  const index = { files: [{ id: "stats/lecture-3", course: "Stats", title: "Lecture 3", sections: [] }] };
  const r = L.resolveSources([{ file: "stats/lecture-3", from: 15, to: 15 }, { file: "stats/gone" }], index);
  assert.equal(r.found.length, 1);
  assert.equal(r.found[0].title, "Lecture 3");
  assert.deepEqual(r.missing, ["stats/gone"]);
});

test("courseIndexText lists only that course's files with slide titles", () => {
  const index = { files: [
    { id: "stats/lecture-3", course: "Stats", title: "Lecture 3", sections: [{ n: 14, title: "Recap" }, { n: 15, title: "Law of large numbers" }] },
    { id: "calculus/review", course: "Calculus", title: "Review", sections: [{ n: 1, title: "Intro" }] },
  ] };
  const t = L.courseIndexText(index, "Stats");
  assert.match(t, /stats\/lecture-3 — Lecture 3: 14 Recap; 15 Law of large numbers/);
  assert.doesNotMatch(t, /calculus/);
  assert.match(L.courseIndexText(index, "Studying", [{ file: "calculus/review" }]), /calculus\/review/);
});

test("buildInput starts and ends on user and keeps rules under the limit", () => {
  const turns = Array.from({ length: 400 }, (_, i) => ({ role: i % 2 ? "assistant" : "user", content: "x".repeat(2000) + i }));
  const input = L.buildInput({ concept: { title: "Chain rule", course: "Calculus", note: "" },
    sourceTexts: [{ label: "calculus/review", text: "SRC" }], indexText: "IDX",
    explanation: "EXPL", turns, question: "why?", maxBytes: 240000 });
  assert.equal(input[0].role, "user");
  assert.equal(input.at(-1).role, "user");
  assert.equal(input.at(-1).content, "why?");
  assert.ok(input[0].content.includes(L.RULES) && input[0].content.includes("SRC") && input[0].content.includes("IDX"));
  assert.ok(new TextEncoder().encode(input.map(t => t.content).join("")).length <= 240000);
  assert.ok(!input.some(t => t.content.endsWith("x0")));   // oldest turn dropped
  assert.ok(input.some(t => t.content.endsWith("399")));   // newest kept
  assert.ok(input.some(t => t.role === "assistant" && t.content === "EXPL"));
});

test("buildInput without explanation or turns is one instruction turn plus the question", () => {
  const input = L.buildInput({ concept: { title: "Convex set", course: "Calculus", note: "contains every segment" },
    sourceTexts: [], indexText: "", explanation: null, turns: [], question: "Explain this concept." });
  assert.deepEqual(input.map(t => t.role), ["user", "user"]);
  assert.ok(input[0].content.includes("Convex set") && input[0].content.includes("contains every segment"));
});

test("buildInput adds the concise rule only when asked", () => {
  const arg = { concept: { title: "T", course: "C", note: "" }, sourceTexts: [], indexText: "", explanation: null, turns: [], question: "q" };
  assert.ok(!L.buildInput(arg)[0].content.includes(L.CONCISE));
  assert.ok(L.buildInput({ ...arg, concise: true })[0].content.includes(L.CONCISE));
});

test("protectMath round-trips math untouched", () => {
  const src = "a_b $a_i^* \\\\ b_j < c$ and $$\\begin{aligned} x &= 1 \\\\ y &= 2 \\end{aligned}$$ and \\(z_1\\) costs $5";
  const p = L.protectMath(src);
  assert.equal(p.math.length, 3);
  assert.ok(!p.text.includes("a_i") && p.text.includes("a_b") && p.text.includes("$5"));
  assert.equal(L.restoreMath(p.text, p.math), src);
});

test("restoreMath escapes HTML characters inside math", () => {
  const p = L.protectMath("$a < b$ & more");
  assert.equal(L.restoreMath(p.text, p.math, true), "$a &lt; b$ & more");
});

test("buildInput cuts oversized attached material instead of exceeding the limit", () => {
  const input = L.buildInput({ concept: { title: "T", course: "Stats", note: "" },
    sourceTexts: [{ label: "stats/a", text: "s".repeat(200000) }, { label: "stats/b", text: "t".repeat(200000) }],
    indexText: "IDX", explanation: null, turns: [], question: "q", maxBytes: 240000 });
  assert.ok(new TextEncoder().encode(input.map(t => t.content).join("")).length <= 240000);
  assert.ok(input[0].content.includes(L.RULES) && input[0].content.includes("[material cut to fit]"));
  assert.ok(input[0].content.includes("stats/a") && input[0].content.includes("stats/b"));
});

// ---- final-review fixes ----
function fakeDb() {
  const docs = new Map();
  const collection = (coll) => ({
    doc: (id) => ({
      set: async (d) => { docs.set(coll + "/" + id, JSON.parse(JSON.stringify(d))); },
      delete: async () => { docs.delete(coll + "/" + id); },
    }),
    get: async () => ({ docs: [...docs.keys()].filter((k) => k.startsWith(coll + "/") && !k.slice(coll.length + 1).includes("/")).sort()
      .map((k) => ({ id: k.slice(coll.length + 1), data: () => docs.get(k) })) }),
  });
  return { collection, docs };
}

test("two devices appending to one chat never overwrite each other", async () => {
  const db = fakeDb();
  const laptop = L.chatStore(db, "c1", "laptop"), phone = L.chatStore(db, "c1", "phone");
  await laptop.append({ role: "user", content: "q1", at: 1 });
  await laptop.append({ role: "assistant", content: "a1", at: 2 });
  await laptop.load();                                    // laptop's view is now stale
  await phone.append({ role: "user", content: "q2", at: 3 });
  await phone.append({ role: "assistant", content: "a2", at: 4 });
  await laptop.append({ role: "user", content: "q3", at: 5 });
  assert.deepEqual((await phone.load()).map((t) => t.content), ["q1", "a1", "q2", "a2", "q3"]);
});

test("chatStore starts a new chunk before one passes the byte limit, and removeAll clears them", async () => {
  const db = fakeDb(), s = L.chatStore(db, "c1", "s", 1000);
  for (let i = 0; i < 6; i++) await s.append({ role: "user", content: "ש".repeat(150) + i, at: i });   // Hebrew: 2 bytes per char
  assert.ok(db.docs.size > 1);
  for (const d of db.docs.values()) assert.ok(new TextEncoder().encode(JSON.stringify(d.turns)).length <= 1000);
  assert.equal((await s.load()).length, 6);
  await s.removeAll();
  assert.equal(db.docs.size, 0);
});

test("restoreMath with escape cannot break out of an HTML attribute", () => {
  const p = L.protectMath('![$x" onerror="alert(1)//$](nope)');
  const html = L.restoreMath('<img alt="' + p.text.slice(2, p.text.indexOf("]")) + '">', p.math, true);
  assert.ok(!/"\s*onerror=/.test(html.replace(/^<img alt="/, "")));
  assert.ok(html.includes("&quot;"));
});

test("capToolResult keeps the JSON-encoded result under the tool limit", () => {
  const long = "\\alpha_{i}\n".repeat(6000);
  const out = L.capToolResult(long, 30000);
  assert.ok(new TextEncoder().encode(JSON.stringify(out)).length <= 30000);
  assert.ok(out.endsWith("ask for a narrower range]"));
  assert.equal(L.capToolResult("short", 30000), "short");
});

test("withReads adds earlier tool reads after sources, without exact duplicates", () => {
  const out = L.withReads([{ file: "a", from: 1, to: 2 }], [{ file: "a", from: 1, to: 2 }, { file: "b", from: 10 }, { file: "b", from: 10 }, null]);
  assert.deepEqual(out, [{ file: "a", from: 1, to: 2 }, { file: "b", from: 10, to: undefined, read: true }]);
  assert.deepEqual(L.withReads(undefined, undefined), []);
});

test("niceTicks", () => {
  assert.deepEqual(L.niceTicks(0, 1), [0, 0.2, 0.4, 0.6, 0.8, 1]);
  assert.deepEqual(L.niceTicks(-3, 7), [-2, 0, 2, 4, 6]);
});

test("samplePlot: functions, points, auto y range, broken values", () => {
  const compile = (e) => (e === "bad" ? () => { throw new Error("x"); } : (s) => (e === "sq" ? s.x * s.x : 1 / (s.x - 0.5)));
  const p = L.samplePlot({ x: [0, 1], curves: [{ f: "sq", label: "$x^2$" }, { f: "bad" }, { points: [[0, 2], [1, 3]] }] }, compile, 4);
  assert.equal(p.curves[0].pts.length, 5);
  assert.deepEqual(p.curves[0].pts[2], [0.5, 0.25]);
  assert.ok(p.curves[1].pts.every(([, y]) => Number.isNaN(y)));
  assert.ok(p.y[0] < 0 && p.y[1] > 3);
  assert.throws(() => L.samplePlot({ x: [1, 0] }, compile), /x/);
  const pole = L.samplePlot({ x: [0, 1], y: [-5, 5], curves: [{ f: "pole" }] }, compile, 2);
  assert.ok(Number.isNaN(pole.curves[0].pts[1][1]) || !Number.isFinite(pole.curves[0].pts[1][1]));
});

test("RULES plot example is valid JSON", () => {
  const block = L.RULES.split("```plot\n")[1].split("\n```")[0];
  const spec = JSON.parse(block);
  assert.equal(spec.curves.length, 2);
  assert.equal(L.plotParam(spec).name, "b");
});

test("param: slider value reaches functions and lines; y range holds still", () => {
  const compile = (e) => (s) => (e === "x - b" ? s.x - s.b : e === "b" ? s.b : NaN);
  const spec = { x: [0, 1], param: { name: "b", from: 0, to: 1, value: 0.2 }, curves: [{ f: "x - b" }], vlines: [{ x: "b" }] };
  const p = L.samplePlot(spec, compile, 2, 0.5);
  assert.deepEqual(p.curves[0].pts.map(([, y]) => y), [-0.5, 0, 0.5]);
  assert.equal(p.vlines[0].x, 0.5);
  assert.equal(L.samplePlot(spec, compile, 2).vlines[0].x, 0.2);   // default value
  const y = L.plotYRange(spec, compile);
  assert.ok(y[0] <= -1 && y[1] >= 1);
  assert.equal(L.plotParam({ param: { name: "x", from: 0, to: 1 } }), null);
  assert.equal(L.plotParam({ param: { name: "b", from: 1, to: 0 } }), null);
});

test("readerUrl names the PDF, its title, the page and the way back", () => {
  const q = (u) => new URLSearchParams(u.split("#")[1]);
  const u = L.readerUrl("macro/x", "Lecture 1 · slides 3–5", 19);
  assert.ok(u.startsWith("reader.html#"));
  assert.deepEqual(Object.fromEntries(q(u)), { file: "materials/macro/x.pdf", name: "Lecture 1 · slides 3–5", page: "19", back: "index.html" });
  assert.equal(q(L.readerUrl("macro/x", "A & B")).has("page"), false);
  assert.equal(q(L.readerUrl("macro/x", "A & B")).get("name"), "A & B");
});

test("exportAll holds every document and every uploaded PDF", async () => {
  const db = fakeDb(), set = (p, d) => db.collection(p.slice(0, p.lastIndexOf("/"))).doc(p.slice(p.lastIndexOf("/") + 1)).set(d);
  await set("concepts/c1", { title: "Envelope theorem", explanation: "$V'(a) = \\partial f / \\partial a$ — façade" });
  await set("concepts/c2", { title: "Slutsky equation" });
  await set("concepts/c1/chat/s-00", { turns: [{ role: "user", content: "q1", at: 1 }] });
  await set("concepts/c1/chat/t-00", { turns: [{ role: "user", content: "q2", at: 2 }] });
  await set("papers/p1", { name: "A textbook chapter", assetId: "a1", createdAt: 1 });
  await set("papers/p2", { name: "Course slides", file: "materials/demo/lecture-1.pdf" });
  await set("notes/n1", { paperId: "p1", figures: [{ assetId: "a2" }] });
  await set("margins/m1", { paperId: "p1", text: "ρ = 1/β − 1" });
  const bytes = { a1: new Uint8Array([37, 80, 68, 70, 0, 255]), a2: new Uint8Array([137, 80, 78, 71]) };
  const asked = [];
  const out = await L.exportAll(db, async (id) => { asked.push(id); return new Response(bytes[id], { headers: { "content-type": id === "a1" ? "application/pdf" : "image/png" } }); });
  assert.equal(out.carrelExport, 1);
  assert.ok(out.exportedAt > 0);
  assert.deepEqual(Object.keys(out.docs).sort(), ["concepts/c1", "concepts/c1/chat/s-00", "concepts/c1/chat/t-00", "concepts/c2",
    "margins/m1", "notes/n1", "papers/p1", "papers/p2"]);
  assert.equal(out.docs["concepts/c1"].explanation, "$V'(a) = \\partial f / \\partial a$ — façade");
  assert.deepEqual(out.docs["concepts/c1/chat/t-00"], { turns: [{ role: "user", content: "q2", at: 2 }] });
  assert.deepEqual(asked.sort(), ["a1", "a2"]);
  assert.deepEqual(out.assets.a1, { type: "application/pdf", base64: Buffer.from(bytes.a1).toString("base64") });
  assert.deepEqual(out.assets.a2, { type: "image/png", base64: Buffer.from(bytes.a2).toString("base64") });
  await assert.rejects(L.exportAll(db, async () => new Response("gone", { status: 404 })));   // a lost PDF stops the export
});

test("readerUrl can lead back to another page", () => {
  assert.match(L.readerUrl("stats/lecture-3", "Lecture 3", 22, "next.html"), /&back=next\.html$/);
  assert.match(L.readerUrl("stats/lecture-3", "Lecture 3"), /&back=index\.html$/);
});

// the seed of the app's UI tests: Growth (c1, c2), Micro (c3, c4)
const seed = () => [["c1", "Growth"], ["c2", "Growth"], ["c3", "Micro"], ["c4", "Micro"]].map(([id, course], i) => ({ id, course, order: i + 1 }));
// applies reorder's saves and gives the list as it then shows: id:section, in order
const after = (items, m) => {
  const byId = new Map(items.map((c) => [c.id, { ...c }]));
  for (const { id, patch } of L.reorder(items, m)) Object.assign(byId.get(id), patch);
  const out = [...byId.values()].sort((a, b) => a.order - b.order);
  assert.deepEqual(out.map((c) => c.order), out.map((_, i) => i + 1), "orders are 1..N");
  return out.map((c) => c.id + ":" + c.course).join(" ");
};

test("reorder: an item before another, within and across sections", () => {
  assert.equal(after(seed(), { concept: "c2", to: "Growth", before: "c1" }), "c2:Growth c1:Growth c3:Micro c4:Micro");
  assert.equal(after(seed(), { concept: "c1", to: "Micro", before: "c4" }), "c2:Growth c3:Micro c1:Micro c4:Micro");
});

test("reorder: an item to the end of a section and of the list; the sections keep their order", () => {
  assert.equal(after(seed(), { concept: "c1", to: "Micro" }), "c2:Growth c3:Micro c4:Micro c1:Micro");
  assert.equal(after(seed(), { concept: "c4", to: "Growth" }), "c1:Growth c2:Growth c4:Growth c3:Micro");
  assert.equal(after(seed(), { concept: "c1", to: "Growth" }), "c2:Growth c1:Growth c3:Micro c4:Micro");
});

test("reorder: the last item of a section moved out leaves the section; moved to its own end, nothing changes", () => {
  const two = [{ id: "a", course: "X", order: 1 }, { id: "b", course: "Y", order: 2 }];
  assert.equal(after(two, { concept: "a", to: "Y" }), "b:Y a:Y");
  assert.deepEqual(L.reorder(two, { concept: "a", to: "X" }), []);
});

test("reorder: a section before or after another, to the first and the last place", () => {
  assert.equal(after(seed(), { section: "Micro", to: "Growth", after: false }), "c3:Micro c4:Micro c1:Growth c2:Growth");
  assert.equal(after(seed(), { section: "Growth", to: "Micro", after: true }), "c3:Micro c4:Micro c1:Growth c2:Growth");
  assert.deepEqual(L.reorder(seed(), { section: "Growth", to: "Micro", after: false }), []);   // already there
});

test("reorder: a drop on itself or on nothing saves nothing", () => {
  assert.deepEqual(L.reorder(seed(), { concept: "c1", to: "Growth", before: "c1" }), []);
  assert.equal(L.reorder(seed(), { concept: "c2", to: "Growth", before: "c1" }).length, 2);
  assert.deepEqual(L.reorder(seed(), { section: "Micro", to: "Micro" }), []);
  assert.deepEqual(L.reorder(seed(), { concept: "zz", to: "Micro" }), []);
  assert.deepEqual(L.reorder(seed(), { concept: "c1", to: "Nowhere" }), []);
  assert.deepEqual(L.reorder(seed(), { concept: "c1", to: "Micro", before: "c2" }), []);   // c2 is not in Micro
});

test("reorder: tied or far-apart orders (imported, or new items stamped with the time) come out 1..N", () => {
  const items = [{ id: "a", course: "X", order: 0 }, { id: "b", course: "X", order: 0 }, { id: "n", course: "X", order: 1765800000000 }];
  assert.equal(after(items, { concept: "n", to: "X", before: "a" }), "n:X a:X b:X");
  const r = L.reorder(items, { concept: "n", to: "X", before: "a" });
  assert.deepEqual(r.find((x) => x.id === "n").patch, { order: 1 });
});
