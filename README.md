# Carrel

A single-page study companion that runs as a [claude.ai](https://claude.ai) Artifact. You keep a list of concepts from
your courses (items): things you missed, things you are learning for the first time, problem sets, recitations,
papers. Each item has a saved explanation and a branching chat with Claude, grounded in your own course material.

- **Sections** per course, with drag-and-drop to reorder items, move them between sections, or reorder the sections,
  and rename.
- **Status** per item: New or Got it, with a filter.
- **Explain / In full / Regenerate** writes a saved explanation (concise by default) (intuition first, then the in-depth treatment, every
  equation explained in words). Quick buttons: Simpler, More rigorous, Worked example, Quiz me.
- **Course material**: attach lecture slides (by slide range) to a concept; Claude can also open other slides itself
  with a `read_slides` tool.
- **Plots** inside answers: Claude writes a small JSON `plot` block; the page draws it, with a slider and Play for a
  parameter.
- **Requests queue**: ask in several concepts at once; they run one after another.
- **PDFs open in place** in the reader (`reader/`), so you can ask about a passage of the original slides or paper. The sidebar lists Papers, in
  subsections you name, and a folded Course files group for slides that items point to.
- **A map** of the open item's chat tree, or of the open PDF's boxes.
- **Export everything** saves one JSON file with every document of the page's database and every uploaded PDF, for
  the Carrel app's import.

## Files

- `index.html` – the page.
- `reader/` – the PDF reader and the branching chat (`reader/README.md`); publish `reader/reader.js`,
  `reader/reader.css`, `reader/tree.js` as `reader.js`, `reader.css`, `tree.js` beside the page, and `reader/py/`,
  `reader/fonts/` as `py/`, `fonts/`.
- `lib.js` – its pure logic (prompt building, slide slicing, plot sampling, chat storage); `node --test lib.test.mjs`.
- `app/Carrel/Web/shim.js` – in the Carrel app, stands in for `window.claude` (database, Claude through the relay) and
  sets `window.CarrelApp`, which the page uses to open a PDF or the Library in the app's reader;
  `node --test app/shim.test.mjs`. Without it (on claude.ai) the page runs as before.
- `tools/clean-check.sh`, `tools/pre-push` – nothing personal goes into this repository
  (`ln -s ../../tools/pre-push .git/hooks/pre-push`).

## What you publish next to it

The page reads, by relative path:

- `materials/index.json` – `{ "files": [{ "id", "course", "title", "pdf"?, "sections": [{ "n", "title", "page"? }] }] }`
- `materials/<id>.md` – each lecture as Markdown + LaTeX, one `## Slide N — title` section per printed slide.
- `materials/<id>.pdf` – the original PDF (optional), opened in the reader.
- `animations/*.mp4` – optional videos attached to a concept.

Course material is not part of this repository: convert your own.

## Capabilities

`db` (concepts in `concepts/{id}`, chats in `concepts/{id}/chat/…`, PDFs in `papers/{id}` with optional `shelf` and
`section`), `sample` (Claude, with images), and for the
reader also `user`, `assets`, `downloads`.

## License

MIT.
