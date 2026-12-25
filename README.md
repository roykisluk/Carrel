# Carrel

> Retired on 25 December 2026 and no longer developed. The code stays here to read.

A single-page study companion that runs as a [claude.ai](https://claude.ai) Artifact. You keep a list of concepts from
your courses (items): things you missed, things you are learning for the first time, problem sets, recitations,
papers. Each item has a saved explanation and a branching chat with Claude, grounded in your own course material.
The page shows one screen at a time: the list, or one open item (or PDF) under a bar with "‹ Items", its status, a
map of its chat and a ⋯ menu (course material, explain again, delete).

- **Sections** per course, with drag-and-drop to reorder items, move them between sections, or reorder the sections,
  and rename.
- **Status** per item: New or Got it, with a filter.
- **Explain / Explain in full** writes a saved explanation (concise by default) (intuition first, then the in-depth
  treatment, every equation explained in words); ⋯ has Explain again. Once there is an explanation, quick buttons:
  Simpler, More rigorous, Worked example, Quiz me.
- **Course material**: attach lecture slides (by slide range) to a concept; Claude can also open other slides itself
  with a `read_slides` tool.
- **Plots** inside answers: Claude writes a small JSON `plot` block; the page draws it, with a slider and Play for a
  parameter.
- **Requests queue**: ask in several concepts at once; they run one after another.
- **PDFs open in place** in the reader (`reader/`), so you can ask about a passage of the original slides or paper. The list screen shows Papers
  under the items, in subsections you name, and a folded Course files group for slides that items point to (in the
  app, the header's Library button opens the app's library instead).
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

## The app

An iPad and Mac (Mac Catalyst) app in `app/` that shows this page from files on disk, opens slides and papers in
Margin's native reader, and asks Claude through a relay. Build it on a Mac with Xcode and XcodeGen.

### What it needs

- Margin, the native PDF reader, cloned beside this repository (`../Margin`): the app compiles its reader, library,
  chat and relay client.
- `app/Local.xcconfig` (git-ignored): copy `app/Local.example.xcconfig` and fill in the team ID, a bundle ID of your
  own and the relay address.
- `xcodegen -s app/project.yml` makes `app/Carrel.xcodeproj` and fetches the web libraries (`tools/web-libs.sh`). Run
  it again after adding a file.

### Tests

    DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path app/CarrelCore
    node --test lib.test.mjs app/shim.test.mjs reader/tools/*.test.mjs
    timeout 900 xcodebuild -project app/Carrel.xcodeproj -scheme Carrel -destination "id=<booted iPad simulator>" -derivedDataPath app/build.noindex test

The UI tests run in an iPad simulator only (`xcrun simctl list devices available | grep iPad`). Never run them, or a
Debug build with their launch flags, on the Mac: the Mac build shares the real app's settings.

### Building

The iPad:

    xcodebuild -project app/Carrel.xcodeproj -scheme Carrel -destination generic/platform=iOS -configuration Release -allowProvisioningUpdates -derivedDataPath app/build.noindex build
    xcrun devicectl device install app --device <iPad UDID> app/build.noindex/Build/Products/Release-iphoneos/Carrel.app

The Mac:

    xcodebuild -project app/Carrel.xcodeproj -scheme Carrel -destination 'platform=macOS,variant=Mac Catalyst' -configuration Release -allowProvisioningUpdates -derivedDataPath app/build.noindex build
    ditto app/build.noindex/Build/Products/Release-maccatalyst/Carrel.app /Applications/Carrel.app

The build folder is `app/build.noindex`, so Spotlight does not list every build product as an app.

### Updating

- **The Mac copy** is not updated by itself: run the two Mac commands above again (after `git pull` here and in
  `../Margin`), with the app quit.
- **The iPad** gets a free account's 7-day signing, so `tools/reinstall.sh --install` sets up a daily job that builds
  what is pushed to both repositories and installs it when the iPad is reachable.

## License

MIT.
