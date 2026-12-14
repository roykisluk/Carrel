# Carrel as an iPad + Mac app: design

Status: approved 2026-12-14, with the five proposed choices (decisions 1 to 3, the web view, system fonts). Building has begun.

## Why

Carrel runs only as a page on claude.ai. Its sibling Margin (the PDF reader) became an iPad and Mac app on 2026-12-11
to 13, and reading there is now much better than in the page. Wanted: the same for Carrel. The items, their
explanations and chats, the slides and the papers in one app that opens at once, works with the Pencil, and reads
saved explanations with no connection. If it opens slower than the page does today, or scrolls worse, it has failed.

This reverses one line of Margin's design of 2026-12-11 ("Carrel stays the course companion on claude.ai").

## What it does

    +----------------------+-------------------------------------------+
    | Carrel               |  Stochastic dominance            New  Got |
    | 12 of 38 closed      |  Intuition ... In depth ...               |
    | > Course A      9    |  [Simpler] [More rigorous] [Quiz me]      |
    |   Item one           |  Material: Lecture 4, slides 15-17  [PDF] |
    |   Item two           |  --------------------------------------   |
    | > Course B     11    |  "why equal means?"                       |
    | Papers  [Library]    |    The definition compares spread ...     |
    | Map                  |  [ask a follow-up                      ]  |
    +----------------------+-------------------------------------------+
      [PDF] and [Library] open Margin's reader: box, Pencil, Ask Claude

- **Items.** The page as it is today: sections, drag to reorder, status, the saved explanation, quick buttons, plots
  with a slider, the requests queue, the branching chat, the map. Nothing in it is redrawn or rewritten. One thing
  looks different: the page's web fonts are not loaded, so text is in the system's fonts, as in Margin's chat panel.
- **Slides and papers.** "Open the PDF" on an item opens the slides in the native reader, at the slide. Papers live in
  the reader's Library, one tap from the list. A question about a box on a PDF is the reader's own chat, as today.
- **Claude.** Asked through the relay on the person's Claude subscription, as in Margin. No API key.
- **Two devices.** Items, explanations and chats are files in the folder already picked for Margin's chats (iCloud
  Drive). The iPad and the Mac show the same things.
- **Offline.** Everything saved can be read. Asking needs the relay.

## How

- **One code base for the reader.** The Carrel app is built in this repository. It compiles Margin's Swift files and
  its `MarginCore` package from the Margin repository cloned beside this one (`../Margin`): no copy, no moved package,
  no pinned version. Carrel adds its own first screen, and Margin's library and reader come with it unchanged. Margin
  needs three small hooks (the first screen can be replaced; a PDF can be opened at a page; an alert names the app from
  the bundle).
- **Carrel's own screens are the page.** A web view shows `index.html` with `lib.js` and `tree.js`, served from inside
  the app under its own address scheme (`carrel://app/`). The Markdown, math and plot libraries are files in the app,
  so nothing loads from the network. A small script, `shim.js`, stands in for `window.claude`:
  - `db` becomes files (next point); `sample` becomes a request to the relay, with the answer streamed back;
  - "Open the PDF" and "Library" call the app, which pushes the native reader.
  The page changes by about six lines, all behind `if (window.CarrelApp)`, so the same file still works on claude.ai.
  It also gets an Export button (see Old data, below).
- **Data.** One small file per document, as in Margin: `Carrel/db/concepts/<id>.json` and
  `Carrel/db/concepts/<id>/chat/<chunk>.json`, inside the app and in the shared folder. Every save goes to the app's
  own copy first, then to the folder. On launch and on coming to the front the two are merged, document by document,
  the later change winning; a deletion is kept as a small file so it cannot come back. The page already writes a chat
  in chunks that belong to one page load, so two devices never overwrite each other's turns.
- **Course material.** "Sync catch-up" stops publishing to claude.ai. Its last step becomes one command that copies
  `index.json`, the Markdown lectures and the source PDFs into `Carrel/materials/` in the shared folder. The app keeps
  its own copy of the index and the Markdown (about 1 MB), so the page never waits for iCloud. A PDF is opened from the
  folder when asked for.
- **Opening other slides.** On claude.ai Claude has a `read_slides` tool. The relay has no tools. So the app tells
  Claude to reply with only a small block when it wants slides:

      ```read_slides
      {"file": "<file id>", "from": 2, "to": 4}
      ```

  `shim.js` sees the block, runs the page's own `read_slides` function, sends the slides back and asks again, at most
  three times per answer. The block is never shown. Tried on the relay on 2026-12-14 with a made-up lecture: the first
  reply was the block alone (2.4 s), the second a correct answer from the slides (8.1 s). The relay itself is unchanged.
- **What is sent.** The same turns the page builds today (`buildInput` in `lib.js`), plus the block's instructions.
  Model Opus 5.5; effort `medium` for a chat question, `high` for Explain, In full and Regenerate.
  The request carries a one-line system prompt: the relay answers 400 without one (found 2026-12-14).
- **Failures.** As in the page: a question is saved before it is asked, so it keeps its place and can be asked again.
  A cut-off answer is not kept (the page's rule today).
- **Old data.** The page gets a button, "Export everything": one JSON file with every document of its database and
  every uploaded PDF, saved straight from the browser. (The snapshot of 2026-12-03 was made by a Claude session with
  the database tools, and no script was kept. A model that retypes 150 KB of LaTeX can change it without anyone
  noticing, so this time the bytes do not pass through one.) A small tool, `carrel-import`, turns the file into the app's files: every document is
  kept as it is, chats and explanations character for character; a paper becomes a Library entry with its PDF; a box
  on a PDF becomes a question in the reader. Run again later, it only adds what is missing and lists what differs:
  it never overwrites a change made in the app. Until the move, the app is for looking and the page stays the place
  of record; on the day of the move the import runs once with `--replace`, so the page's last state wins.
- **Public repository.** Team ID, bundle ID, relay address, the shared folder's path and the course repository's path
  stay in git-ignored files or under `~/.config/carrel/`. Course material never enters this repository.
- **Weekly reinstall.** The same daily job as Margin's, for this app.

## Not in the first version

Its own icon (it uses Margin's); the page's web fonts (IBM Plex and STIX Two: about an hour to ship them in the app,
if they are missed); animation videos (no item has one today); the page's built-in web reader, margin
notes and Python plots (the native reader replaces them, as in Margin); keeping a cut-off answer; filing several
devices' edits of one item field by field (the later save of the whole item wins); a daily rebuild of the Mac app;
iPhone; the App Store.

## Approaches considered

| Approach | Why, or why not |
|---|---|
| **A Carrel app that hosts the page and compiles Margin's reader** (proposed) | Least new code: about 800 lines of Swift and 200 of JavaScript, tests aside. The page and the reader stay one copy each |
| Rewrite Carrel's screens in Swift | The explanation, the chat and the plots would still need a web view for math. Only the list would be native, for about three times the work |
| Add an Items screen to the Margin app, in Margin's repository | Less set-up, but the page lives here and its stand-in script would live there: every page change would touch two repositories |
| Share the reader as a Swift package | The reader's chat panel needs files that are not in git (MathJax trips the clean check), so a package fetched by address cannot carry it |
| Give the relay real tools | A stateful change in another repository, for one tool. The reply block needs none |
| Keep Carrel on claude.ai | No work, but it stays slow to open and its PDFs stay in the web reader |

## Carrel and Margin

Two repositories, as now. Margin holds the reader and stays a complete app for any PDF. Carrel holds the page, its
stand-in script, the app's first screen and the import. The Carrel app contains all of Margin, so on the person's
devices one of the two is enough (decision 1 below). A rule goes into Margin's `AGENTS.md`: after changing its Swift
files, build Carrel too.

## Check first, before building the rest

In the simulator (no person needed):

1. The page keeps its place: `localStorage` under `carrel://` is still there after the app restarts. If not: the
   three keys are kept by the app.
2. The UI tests can drive the page. Margin's tests hung when the web view held `<details>` rows, and Carrel's
   sections are `<details>`. The plan drives the page through a test-only text field and hides the web view from the
   test's view of the screen. If that hangs too: the page is tested in Node only, the app's native parts in the
   simulator.

On the real iPad (the person, about 20 minutes):

3. Files written on the Mac into the shared folder can be read on the iPad before iCloud has brought them down: the
   index, a lecture, a PDF. If not: material is copied over the cable after each sync.
4. The page feels right in the app: the list is readable within a second of opening, a long explanation scrolls
   smoothly, the keyboard does not cover the box being typed in, and a long press drags an item to a new place. If
   dragging fails: reorder on the Mac for now. If opening or scrolling fails: stop, and rethink the list as a native
   screen.

## Tests

- **Swift, no screen** (`swift test`): documents on disk (two devices, later wins, delete stays deleted, a damaged
  file, a missing folder), the copy of course material, the page as served (no address outside the app left in it),
  the request to the relay, the import on a made-up export.
- **Node** (`node --test`): `shim.js` against a fake app: the database calls the page makes, snapshots, the
  `read_slides` round trip, a held-back block, error codes. `lib.test.mjs` as now.
- **Simulator** (XCUITest): a seeded list shows; Explain streams and is saved; a follow-up and a branch; restart
  keeps the open item; "Open the PDF" lands on the slide's page; Library opens. Answers come from Margin's stub.
- **Only the person**: the four checks above, the Pencil in a course PDF, an item added on one device showing on the
  other, the Mac app.

## Needs

What Margin needs (Xcode signed in, the iPad paired, the relay reachable), plus one more app ID on the free Apple
account. Its limits, checked on Apple's membership page on 2026-12-14: 3 apps on a device, 10 app IDs in 7 days, and
each install lasts 7 days.

## Not verified

- How iCloud shows a file it has not brought down yet, in a picked folder on this iPadOS (Margin's lesson log leaves
  the same question open). Check 3 settles it.
- That `localStorage` lasts under an address scheme of the app's own, and that a web view can be hidden from the UI
  tests. Checks 1 and 2.
- Dragging by touch inside a web view in an app (the course repository's log of 2026-12-03 lists it as not checked).
  Check 4.
- That `xcodebuild` can register a second app ID on the free account without a click in Xcode (plan, Task 5).
- That the free-signed Mac app still opens after 7 days (still open in Margin's plan, Task 8).
- Whether PDFs were uploaded into the page since 2026-12-03 (then: six papers, all published files, none uploaded),
  and whether one download can carry them. The Export takes both kinds; if the file is refused for its size, each
  uploaded PDF is saved as its own download.
- The Messages API straight from Anthropic: there is no key, so only the relay was tried.

## Decisions for the person

1. **One icon or two.** Proposed: one. After a week of use the Carrel app takes Margin's place on both devices: it
   is installed under Margin's app ID, so the library, the chats and the picked folder carry over untouched, and
   Margin's daily reinstall job is retired. The other way: keep both (two of the three free slots, two daily jobs, an
   icon to draw). Until then the app runs beside Margin under its own app ID, so nothing is decided by building it.
2. **The page on claude.ai after the import.** Proposed: freeze it. Nothing more is published to it; it stays as a
   fallback for two weeks; then the import runs once more and it is deleted on the person's word. The other ways:
   keep both alive (they do not sync), or delete at once.
3. **What Claude is asked with.** Proposed: Opus 5.5, `medium` for chat and `high` for the saved explanation, and
   the `read_slides` block above. The other ways: `medium` everywhere, or no slide opening in the first version.

## Size

About 26 agent-hours over 12 tasks (`2026-12-14-app-plan.md`), and three sittings with the person: 20 minutes early
(the iPad checks and a first import), about 45 minutes at the end (the move, both devices), 5 minutes a week later
(decision 1).
