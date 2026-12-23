// Carrel app: stands in for window.claude when index.html runs inside the app's web view. Loaded as a user script
// (started only where the app's "carrel" message handler exists) and by app/shim.test.mjs through require().
//
// post(message) returns a promise of the app's reply, or rejects with the code ("missing", "offline", "rate_limited",
// "refused", "cancelled", "failed"; a string, or an Error whose message is the code, as WebKit rejects).
//   {op: "hello"}                              -> {claude: true | false}   (false: no relay is set)
//   {op: "list", path}                         -> {"<id>": "<the document as JSON text>", …}  ({} for an empty collection)
//   {op: "set" | "update", path, json}, {op: "delete", path}             -> nothing
//   {op: "ask", id, messages: "<JSON text>", explain}                    -> nothing, once the answer has ended
//   {op: "stop", id}, {op: "openPDF", file, name, page}, {op: "library"} -> nothing
//   {op: "shareLog"}, {op: "pageError", line, column}                    -> nothing   (the app's log; no text of the error)
// While an answer streams, the app calls CarrelApp._piece(id, text) with each new piece (only the new text, not
// all so far). After a sync it calls CarrelApp._changed([<collection path>, …]) with the collections that changed.
// openPDF: file is the course file's id ("<course>/<name>"), page counts from 1, null leaves the reader's place.
(function (root) {
  "use strict";

  const MAX = 3;   // tool rounds for one answer
  const NEXT = "Now answer the student's question, or open more slides the same way.";
  const LAST = "Now answer the student's question. Do not ask for more slides.";
  // a block: spaces allowed before the name, \r\n after it, and no closing fence at the end of the reply
  const FENCE = /```[ \t]*([\w-]+)[ \t]*\r?\n([\s\S]*?)(?:\r?\n)?(?:```|$)/g;
  const OPEN = /```[ \t]*([\w-]*)/g;

  // Where the first tool block opens in text, or a ``` at its end that may still become one; else text.length.
  function blockAt(text, names) {
    for (const m of text.matchAll(OPEN)) {
      if (names.includes(m[1]) || (m.index + m[0].length === text.length && names.some((n) => n.startsWith(m[1])))) return m.index;
    }
    return text.length;
  }

  // The instructions added to the end of the first turn: the relay has no tools, so Claude replies with a block.
  function toolPrompt(tools) {
    const blocks = tools.map((t) => "```" + t.name + "\n{" + Object.entries((t.inputSchema || {}).properties || {})
      .map(([k, p]) => JSON.stringify(k) + ": " + (p.type === "string" ? '"<' + k + '>"' : "<" + k + ">")).join(", ") + "}\n```");
    return "# Tools\nYou have " + (tools.length === 1 ? "one tool, " : tools.length + " tools: ") + tools.map((t) => t.name + ": " + t.description).join("\n") +
      "\nTo use it, reply with only this block and nothing else:\n" + blocks.join("\n") +
      "\nThe slides come back in the next message; then answer. Use it at most " + MAX + " times for one answer.";
  }

  // The first fenced block whose language is a tool's name and whose body is a JSON object.
  function toolCall(text, tools) {
    for (const m of text.matchAll(FENCE)) {
      const tool = tools.find((t) => t.name === m[1]);
      if (!tool) continue;
      let input; try { input = JSON.parse(m[2]); } catch { continue; }
      if (input && typeof input === "object" && !Array.isArray(input)) return { tool, input };
    }
    return null;
  }
  function cutBlocks(text, tools) {
    const c = text.replace(FENCE, (all, lang) => (tools.some((t) => t.name === lang) ? "" : all));
    return c === text ? text : c.trim();
  }

  function make(post) {
    const fail = (code) => Object.assign(new Error(code), { code });
    const call = (m) => post(m).catch((e) => { throw fail(typeof e === "string" ? e : (e && (e.code || e.message)) || "failed"); });

    // ---------- db: documents are JSON text in the app; an unchanged one is the same object as last time ----------
    const cache = new Map(), listeners = new Set();
    async function get(path) {
      const r = (await call({ op: "list", path })) || {};
      return { docs: Object.keys(r).sort().map((id) => {
        const key = path + "/" + id, text = r[id], old = cache.get(key);
        if (old && old.text === text) return old.doc;
        const doc = { id, data: () => JSON.parse(text) };
        cache.set(key, { text, doc });
        return doc;
      }) };
    }
    const changed = (paths) => { for (const l of listeners) if (paths.includes(l.path)) l.fire(); };
    const write = async (m) => { await call(m); changed([m.path.slice(0, m.path.lastIndexOf("/"))]); };
    const doc = (path) => ({
      set: (data) => write({ op: "set", path, json: JSON.stringify(data) }),
      update: (patch) => write({ op: "update", path, json: JSON.stringify(patch) }),
      delete: () => write({ op: "delete", path }),
    });
    const collection = (path) => ({
      doc: (id) => doc(path + "/" + id),
      async add(data) {
        const id = "c" + Date.now().toString(36) + Math.random().toString(36).slice(2, 6).padEnd(4, "0");
        await doc(path + "/" + id).set(data);
        return { id };
      },
      get: () => get(path),
      onSnapshot(cb, onError) {
        let n = 0, live = true;
        const l = { path, async fire() {   // only the latest list is passed on
          const k = ++n;
          try { const snap = await get(path); if (live && k === n) cb(snap); } catch (e) { if (live && onError) onError(e); }
        } };
        listeners.add(l); l.fire();
        return () => { live = false; listeners.delete(l); };
      },
    });
    const db = { doc, collection };

    // ---------- sample: one answer, with up to MAX rounds of the tool block ----------
    const streams = new Map();
    let hello = null, asked = 0;
    function ask(messages, explain, signal, onPiece) {
      const id = "q" + Date.now().toString(36) + "-" + ++asked;
      return new Promise((ok, bad) => {
        const onAbort = () => { streams.delete(id); post({ op: "stop", id }).catch(() => {}); bad(fail("cancelled")); };
        if (signal) { if (signal.aborted) return bad(fail("cancelled")); signal.addEventListener("abort", onAbort, { once: true }); }
        streams.set(id, onPiece);
        call({ op: "ask", id, messages: JSON.stringify(messages), explain }).then(ok, bad)
          .finally(() => { streams.delete(id); if (signal) signal.removeEventListener("abort", onAbort); });
      });
    }
    async function sample(input, opts = {}) {
      const tools = opts.tools || [], signal = opts.signal, explain = opts.modelTier === "complex";
      const names = tools.map((t) => t.name);
      const messages = input.map((t) => ({ ...t }));
      if (tools.length) messages[0].content += "\n\n" + toolPrompt(tools);
      for (let round = 0; ; round++) {
        if (signal && signal.aborted) throw fail("cancelled");
        let text = "";
        await ask(messages, explain, signal, (piece) => {
          text += piece;
          const t = text.trimStart();   // a reply that is (or may become) a tool block is held back
          if (!opts.onText || (names.length && ("```".startsWith(t) || blockAt(t, names) === 0))) return;
          opts.onText({ text: text.slice(0, blockAt(text, names)) });   // a tool block later in the reply is never shown, nor the start of one
        });
        const found = round < MAX && toolCall(text, tools);
        if (!found) {   // nothing left once a block not run is cut: the page would save an empty answer
          const out = cutBlocks(text, tools);
          if (!out.trim()) throw fail("failed");
          return { text: out, truncated: false };
        }
        let result;
        try { result = await found.tool.execute(found.input); } catch (e) { result = "Error: " + ((e && e.message) || e); }
        messages.push({ role: "assistant", content: text },
          { role: "user", content: '<tool_result name="' + found.tool.name + '">\n' + result + "\n</tool_result>\n" + (round === MAX - 1 ? LAST : NEXT) });
      }
    }
    sample.limits = async () => ({ tools: true, images: false });

    return {
      claude: {
        async use(name) {
          if (name === "db") return db;
          if (name !== "sample") return null;
          const h = await (hello ||= call({ op: "hello" }).catch(() => ({})));
          return h && h.claude ? sample : null;
        },
      },
      app: {
        openPDF: (file, name, page) => call({ op: "openPDF", file, name, page: page ?? null }),
        library: () => call({ op: "library" }),
        shareLog: () => call({ op: "shareLog" }),
        _piece(id, text) { const f = streams.get(id); if (f) f(text); },
        _changed(list) { changed(list || []); },
      },
    };
  }

  const api = { make, toolPrompt, toolCall };
  if (typeof module !== "undefined" && module.exports) module.exports = api;
  const h = root.webkit && root.webkit.messageHandlers && root.webkit.messageHandlers.carrel;
  if (h) {
    const s = make((m) => h.postMessage(m)); root.claude = s.claude; root.CarrelApp = s.app;
    root.addEventListener("error", (e) => h.postMessage({ op: "pageError", line: e.lineno || 0, column: e.colno || 0 }).catch(() => {}));
    root.addEventListener("unhandledrejection", (e) => h.postMessage({ op: "pageError", line: 0, column: 0 }).catch(() => {}));
  }
})(typeof globalThis !== "undefined" ? globalThis : this);
