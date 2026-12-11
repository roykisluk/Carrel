# The reader

The PDF reader inside Carrel: draw a box around anything on the page, ask Claude about it, and keep the questions
and answers as a branching chat with that box. Margin notes and an export of the PDF with them come with it.

- `reader.js`, `reader.css` – the reader, mounted by the page with `MarginReader.mount(host, options)`.
- `tree.js` – the branching chat (pure functions and the view), also used by the page for each item's chat.
- `py/worker.js` – runs Python in a web worker for plots in answers.
- `fonts/` – the font margin notes are exported in.
- `tools/pack.py` – builds the packed Python runtime (`py/pyodide*`, `py/data/`) and `fonts/note-font.json`; they
  are git-ignored. Publish them, with `reader.js`, `reader.css`, `tree.js` and `py/worker.js`, beside the page.
- Tests: `node --test reader/tools/*.test.mjs` from the repository root.

It comes from the Margin project, which is now a separate iPad and Mac app for any PDF. `NOTICE` lists the third-party code it loads; `LICENSE` is MIT.
