# Carrel — rules for agents

## Rules

- This repository and `../Margin` are public: no names, e-mails, home paths, team ID, bundle ID, device names, relay
  address, course names or artifact links in a file or a commit message. `tools/pre-push` is the hook
  (`ln -s ../../tools/pre-push .git/hooks/pre-push`); `tools/clean-check.sh` must pass before every commit (it exits 0
  for a path that does not exist: check the paths). Commit under the no-reply address the history uses
  (`git log -1 --format=%ae`).
- Course material and the person's items never enter either repository, not even as test data. Test data is made up
  from textbook examples.
- Before the first edit in a repository: `git pull --rebase --autostash`. A task ends with its tests passing, a
  lesson-log entry (symptom, root cause, fix) below if something non-obvious was learned, a commit to `main`, and
  `git sync`. Never a bare push, a branch, a pull request or a force-push.
- Claude: `claude-opus-5-6` (`claudeModel` in MarginCore), streaming, effort `medium` for chat and `high` for the saved
  explanation. No API key anywhere: asking goes through the relay named by `MARGIN_RELAY` in `app/Local.xcconfig`.
- A PDF file is never written to. Nothing in the shared folder is deleted by the app or by a tool.
- The app compiles `../Margin/app/Margin/*.swift` and `../Margin/app/Core` (MarginCore): clone Margin beside this
  repository. Private values (team ID, bundle ID, relay) live only in the git-ignored `app/Local.xcconfig` (copy
  `app/Local.example.xcconfig`; Carrel's bundle ID differs from Margin's). Its web libraries are not in git:
  `tools/web-libs.sh` fetches them (xcodegen runs it first).
- Build folder: `app/build.noindex` (Spotlight skips it). UI tests run in an iPad simulator only, under `timeout 900`;
  a timeout is a failure (XCTest can hang for good on a failed assertion). Never run a Debug build on the Mac with test
  flags: it shares the real app's settings. Never uninstall the app from the iPad (that loses the picked folder):
  install over it.

## Building and checking

- Build Carrel (also after changing Margin's Swift files or MarginCore):
  `xcodegen -s app/project.yml`, then `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project
  app/Carrel.xcodeproj -scheme Carrel -destination "id=<iPad simulator>" -derivedDataPath app/build.noindex build`
  (`xcrun simctl list devices available | grep iPad` lists the simulators). Run xcodegen again after adding a file.
- Swift: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer timeout 600 swift test --package-path app/CarrelCore`
- Node: `node --test lib.test.mjs app/shim.test.mjs reader/tools/*.test.mjs`
- UI: `timeout 900 xcodebuild -project app/Carrel.xcodeproj -scheme Carrel -destination "id=<booted iPad simulator>"
  -derivedDataPath app/build.noindex test` (with Xcode's `DEVELOPER_DIR`). Screenshots: `xcrun xcresulttool export
  attachments`.
- Launch arguments (Debug only): `-demo` (Margin's: empties its library and chats, opens a generated three-page PDF,
  never a picked folder), `-stub` (Margin's: answers without the relay), `-items` (Carrel's: back to the items page;
  made-up folders under the temporary directory, seeded with four items in two sections, a lecture of three slides
  and its PDF; the web view's saved data cleared), `-keep` (with `-items`: keep all that from the last launch). The
  tests use `-demo -stub -items`. They drive the page by typing JavaScript into the text field `js` (Return evaluates
  it in the page; helpers in `T`) and read `js-out` ("=" and the value, or "!" and the error).
- **The app's log** (`Diagnostics.swift` in CarrelCore; the other apps hold the same file, change them together): launches
  (version, build date, system), front and background, each sync's counts, a database call, copy or answer that failed,
  an error in the page (line and column), crash and hang reports from the system. At most 256 KB, never uploaded, no
  title, text or file name in it. In the app: "Share the diagnostics log" under the list. From the Mac, run in this
  repository (iPad unlocked, reachable):
  ```
  B=$(sed -n 's/^PRODUCT_BUNDLE_IDENTIFIER *= *//p' app/Local.xcconfig)
  xcrun devicectl device copy from --device "$(cat ~/.config/carrel/device)" --domain-type appDataContainer \
    --domain-identifier "$B" --source "Library/Application Support/Carrel/diagnostics.log" --destination /tmp/carrel.log
  ```
  The Mac app writes `~/Library/Application Support/Carrel/diagnostics.log`. A frame `Carrel+0x…` of a crash line:
  `xcrun atos -arch arm64 -o <Carrel.app.dSYM of that build>/Contents/Resources/DWARF/Carrel -offset 0x…`.

## Lesson log

Newest at the bottom. Each entry: symptom → root cause → fix.

- 2026-12-14. The page's side of the app (`app/Carrel/Web/shim.js`, the guarded lines in `index.html`, Export).
  Symptom: the first Export test listed chat chunks under `concepts` too. Root cause: `fakeDb` in `lib.test.mjs`
  returned every key under a collection's prefix, subcollections included; the real database (and the app's
  `DocStore`) lists direct children only. Fix: `fakeDb.get` lists direct children; the older chat tests are
  unchanged by it.
- 2026-12-14. Symptom: `node --test app/shim.test.mjs` hung with no output. Root cause: a test asked the fake app
  for one more answer than its script held, and the fake's "never ends until stop" answer kept the run waiting.
  Fix: one reply per ask in each test. To find such a test, run with `--test-timeout=3000`: the stuck one is
  reported by name.
- 2026-12-14. Contracts Task 4 and Task 6 build on (also at the top of `shim.js`): `_piece(id, text)` gets each new
  piece of the answer, not all of it so far (MarginCore's `ask` yields deltas); a rejected `post` is an Error whose
  message is the code; `openPDF` gets the course file's id (`demo/lecture-1`, not `materials/….pdf`) and a page that
  counts from 1, or `null` to leave the reader's place; `list` of an empty or missing collection answers `{}` (the
  page draws the Library button only after `list papers` answers).
- 2026-12-14. CarrelCore (Task 1). Decision: a write (set, update, delete) never replaces a copy that is newer, in
  the app or in the shared folder; update and delete stamp max(at, existing + 1 ms), so a change made here never
  ties. So the import may write with an old `at` and never overwrites an app change. `list` and `update` read this
  device's copy only: a document that is only in the shared folder is `.missing` until `sync`. Trap:
  `tools/clean-check.sh` exits 0 when a path given to it does not exist (grep's error is swallowed); in zsh, `$F`
  holding several paths is passed as one argument.
- 2026-12-14. Symptom: `swift test` hung for good once a test file held `{"data": null, "updatedAt": 1}`. Root
  cause: `JSONSerialization.data(withJSONObject:)` raises an Objective-C exception for a top-level null, string or
  number; `try?` does not catch it, and XCTest hangs on the crash. Fix (e4fe226): `list` takes `data` only as an
  object. Run `swift test` under `timeout` too.
- 2026-12-14. The import (Task 7), `carrel-import`. Decisions: the report's outcome per document is read off the
  folder's file before and after the sync (bytes changed = written; else deleted = left alone; equal data = same;
  else different, listed), not from `sync()`'s return, which counts only files copied to the temporary side.
  `--replace` stamps documents only; a note's question keeps the note's own times, as the plan says, so the move
  never overwrites turns added in the native reader. A library entry, once named in `library.json` (or removed), is
  never touched, with or without `--replace`. Symptom: every test run left an empty
  `~/Library/Preferences/carrel-import-<uuid>.plist`. Root cause: `UserDefaults(suiteName:)` makes a plist that
  `removePersistentDomain` empties but never deletes. Fix: one fixed suite name, `carrel-import`. Also: `Recents.sync()`
  rewrites `library.json` every time, so the import calls it only when it added an entry (a second run writes nothing).
  Since review F1, `--replace` also marks deleted each document of `concepts`, `concepts/*/chat`, `papers`, `notes`
  and `margins` that an earlier import brought in and this export lacks (the page deleted it): a tombstone written in
  the temporary store at `exportedAt` (not `DocStore.delete` on the folder's copy, which would stamp past a later app
  change), moved in by `sync`, so an app change after the export wins and a second run ties and writes nothing.
  "Brought in" is `Carrel/imported.json`, a sorted JSON array of every path any export held, added to on each run
  and never shrunk (written only when it grows; outside `Carrel/db`, so `sync` never sees it; a placeholder of it
  stops the import like any `.json`; one that does not parse stops it too, so it is never overwritten). Documents
  made only in the app are never in it, so never marked; with no manifest (a folder imported before it existed)
  nothing is marked and the report says so. Files stay on disk.
- 2026-12-14. The import stops (throws, writes nothing) when any `.json` in the folder is an iCloud placeholder
  (`.<name>.json.icloud`): a `library.json` or question file not downloaded would read as absent, and the import's
  new entries (stamped now) would win over the person's own. A damaged document file in the folder, which `sync`
  skips, is listed under "Not in the folder after the import" and the tool exits 1, instead of being counted.
- 2026-12-14. The app's shell (Task 4), checked in the iPad Pro 11-inch (M5) simulator, iOS 27.2. Check 1 passed: the
  page's `localStorage` under `carrel://app/` survives the app being ended and started again (the open item came
  back; `testRestartKeepsOpenItemAndStatus` waits 3 s before ending the app as a precaution, and passed once with
  no wait as well). Check 2
  passed: with the web view hidden from accessibility (`accessibilityElementsHidden`), XCTest does not hang on the
  page's `<details>`; the tests drive it through the `js` field. Contract confirmed in the web view: a reply with an
  error string rejects the page's `postMessage` promise with an `Error` whose message is that string
  (`testRejectedPost`). Xcode took MarginCore as a local package twice (once in `project.yml`, once through
  CarrelCore's `Package.swift`): no `@_exported import` fallback needed.
- 2026-12-14. Symptom: the UI test bundle "couldn't be loaded because its executable couldn't be located". Root cause:
  the project was generated while `app/UITests` was empty, so the test target had no sources. Fix: run xcodegen again
  after adding a file.
- 2026-12-14. Symptom: the "Open the PDF" and "Library" tests failed to find the `js` field. Root cause: the test typed
  the click and then waited for `js-out`, which leaves the screen with the page when the reader or the library is
  pushed, so the helper typed the click again into a field that was gone. Fix: `run()` types a click that leaves the
  page without waiting for its value; the test first waits until the button is drawn.
- 2026-12-14. Decisions in the shell: every `DocStore` call (and `sync`) runs in order on one serial queue, the reply
  on the main thread, so a slow iCloud sync never blocks the screen and `sync` always runs before the first `list`.
  The app makes `<folder>/Carrel/db` when the picked folder is there (a `DocStore` never makes its shared folder, so
  nothing would reach it before the first import). Every `carrel:` navigation is allowed (a reload after the material
  changed, or after the web content process ended); anything else is cancelled, and a link the person taps opens in the
  browser. Not checked by a test: links opening in the browser, the folder alert, the foreground sync, the reload
  after the web content process ends. No network (review focus 4) rests on `PageTests` (no outside address in the
  served page), the `carrel-page` rule list, and MathJax and math.js drawing with every other load blocked. Dead end:
  `performance.getEntriesByType('resource')` lists no `carrel:` loads at all, so a check built on it passes on nothing.
- 2026-12-14. Task 5 Steps 1 and 3. The probe is `app/Carrel/Probe.swift` plus three lines marked `// PROBE` (Step 7
  deletes the file, restores those lines, runs xcodegen). Its coordinated PDF read runs off the store's queue: on that
  queue a PDF still in iCloud would hold back the page's first `list` and spoil the very time it measures. Signing:
  `xcodebuild -allowProvisioningUpdates` on the free account registered Carrel's new app ID and made its 7-day
  profile from the command line, no Xcode click (the team was already picked for Margin). Symptom: the first
  `devicectl device install` over Wi-Fi failed with error 4000 ("connection could not be established", NWError 54
  reset by peer) while the iPad showed `paired`, tunnel `disconnected`. Root cause: not known; the tunnel had not come
  up yet. Fix: the same command again installed it (Margin's log saw the first call connect the device too).
- 2026-12-14. Task 8, the weekly reinstall: `tools/reinstall.sh`, a copy of Margin's, run daily at 11:20 by the launchd
  agent `app.carrel.reinstall` (Margin's runs at 11:00). The job builds from two clones, `Carrel` and `Margin` side by
  side under `~/.local/state/carrel/src/` (the project compiles `../../Margin`), both set to `origin/main` on every run,
  so only pushed work in either repository is built. Margin's web libraries reach the app because Carrel's
  `tools/web-libs.sh` runs Margin's (checked: `marked`, `purify`, `tex-svg-full` and `math.min.js` are in the built
  bundle). Checked through launchd: iPad `available (paired)` over Wi-Fi, it built and installed on the first try
  (exit 0, a cold build of about 5 minutes); "away", simulated with a made-up UDID in `~/.config/carrel/device`, it
  failed quietly (6 days left, exit 1, no notification). Not exercised: the branch that renews a profile with under 6
  days left, and the notification (Margin's job showed both work).
- 2026-12-14. Asking (Task 6). `ItemsBridge` runs one `Task` per ask id (`ItemsController.asks`): CarrelCore's
  `askBody`, then MarginCore's `ask` with `ReaderController.relay`/`.session` (which `-stub` swaps), each piece awaited
  into `CarrelApp._piece` so pieces keep their order, then the reply (or `askCode`'s code); Stop cancels the task,
  which ends the stream without throwing, and the reply is then "cancelled". New material found while an answer
  streams reloads the page 2 s after the last answer ends, through the store's queue, so the page's save of that
  answer lands first (`ponytail:` comment; no test). Symptom: the first UI tests failed with "Can't find variable: S".
  Root cause: the page's script is one closure; `S`, `askChat` and `chatOf` cannot be reached from the `js` field.
  Fix: the tests click the page's own buttons (a quick button under the explanation asks from it) and read what it
  saved through `window.claude` and `CatchupLib.chatStore`. Trap: `typeText` takes about 13 s for 350 characters,
  longer than the stub's whole answer, so a watcher that must catch an answer mid-stream (Stop) is typed before the
  question. The relay for real (`app/relay.test.mjs`, which reads `askSystem` and `claudeModel` from the Swift files):
  2 rounds, 20 s, `execute` got the second file. Symptom, once: every `xcodebuild` in this tree failed "failed to read
  asset tags" (actool: Margin's `Contents.json` "Operation not permitted") while the same actool from the shell read
  it. Not explained; half an hour later the same command built and tested. A copy of both repositories outside
  Downloads built meanwhile.
- 2026-12-14. Task 5 Step 2, the page with its Export button published. Symptom: the served `index.html` was about
  540 bytes longer than the file in git, while `lib.js` and the reader's files matched byte for byte. Root cause: the
  host serves the page inside a document of its own (a doctype, a small style block, `<body>`), put there by the
  earlier publishes; a whole-file publish of `index.html` would drop it, and the page's look rests on it (the course
  repository's log has the `hidden` case). Fix: `lib.js` went up as a file; `index.html` was changed in place, with
  the same lines as the commit (eight text replacements), so the wrapper stayed. Checked in a browser: the items
  load and the button is there. The version before it is kept by the host if it has to go back.
- 2026-12-14. Task 9, the Mac. The Mac Catalyst Release build (the command in `README.md`) succeeded on the first try,
  no change to Carrel's or Margin's files, signed with the team from `Local.xcconfig` (a development signature, no
  sandbox: the Mac copy shares the real app's settings, so never run test flags on it). The web libraries are in its
  `Contents/Resources`. Copied with `ditto` to `/Applications/Carrel.app`; opened once hidden (`open -gj`), it ran
  and quit on `osascript … quit` with no crash report. Its folder alert was left unanswered: the person picks the
  folder in Task 11. Not checked: anything on screen (the page drawing, the reader, asking) on the Mac.
- 2026-12-14. Review fixes (F3-F6, F12, B1, B2). F6, symptom: new material reloaded the page 2 s after the last
  answer ended, and the page saves an answer only after drawing it (Markdown, MathJax), which can take longer, so
  the save could be lost. Fix: `ask` sets `awaitingSave` when an answer ends without an error (each tool round is an
  ask of its own, so a counter of ended asks overcounts: one save follows two to four rounds); the next write the
  page sends clears it; the reload waits for no answer streaming and no save due, or 30 s. Untested: it needs new
  material during a stream and a slow drawing, which a UI test cannot set up. F5: this reverses the Task 1 decision
  for `set`, which now stamps max(at, this device's copy + 1 ms) like `update`; `testOlderNeverOverwrites` lost the
  two lines that asserted the old behaviour on one store. The import is unaffected: it writes each document once
  into a fresh temporary store and relies on `sync`, which still never moves an older copy over a newer one. F12,
  trap: `fakeApp` settles an ask at once on `stop`, so a "piece after Stop" test passes with or without the fix; it
  needs an app that replies later. F3: a reply that is empty once its blocks are cut now rejects with `failed`.
- 2026-12-14. F13 left: an over-long prompt cannot be told apart. In stream mode the relay answers 200 first; any
  failure of `claude -p` arrives as an SSE `error` event of type `api_error` carrying `claude -p`'s own text, which
  MarginCore turns into `AskError.other(message)`. No 400 and no stable code reach the app; only a message string
  whose wording is Claude Code's and is not in either repository. A fix needs the relay (or MarginCore) to send a
  distinct type for it.
- 2026-12-14. Symptom: `xcodebuild` in the Downloads tree failed "failed to read asset tags" again (actool:
  Margin's `Contents.json` "Operation not permitted"). Root cause: not known; macOS file protection on Downloads for
  the build service is the likely one. Fix: `rsync` both repositories (without `build.noindex`) to a folder outside
  Downloads and build and test there; it built at once.
- 2026-12-14. Where the app stands at the end of its first day. Done: Tasks 1 to 4 and 6 to 10, and the review's
  fixes. Open, all with the person (Task 5 Steps 4 to 7, then Tasks 11 and 12): the export has not been made yet; the
  iPad still holds an earlier build, because the last reinstall could not reach it, so install the current `main`
  before the checks; the probe is still in the code (Step 7 removes it; then rebuild the Mac copy as in Task 9). To
  look at on the real export before trusting the import, from the review, whose findings file was kept outside the
  repository: whether any note answer holds a figure (the import writes a paper's PDF but not those images, so the
  export file would be their only copy once the page is deleted); whether the export holds a lone half of an emoji
  (the import then stops, and says where); whether any edit-mode notes exist (each would become a reader question
  with one unanswered turn). Left as it is: an over-long prompt shows the general "interrupted" line, since the relay
  reports every failure the same way while streaming.

- 2026-12-15. Carrel has its own icon (asked for by the person): Margin's icon on both apps made them look alike on
  the iPad. `tools/icon.swift` draws it (a stack of index cards on library green, the top one a checklist) into
  `app/Carrel/Assets.xcassets`; edit the script, not the PNG. `project.yml` excludes Margin's `Assets.xcassets` from
  the Margin source path, so only Carrel's catalog is compiled (checked: one AppIcon in the built `Assets.car`).
- 2026-12-15. Task 5, the real export and the iPad sitting. The export (146 KB, 56 documents, no uploaded PDFs)
  held none of the three risks: no figure in a note answer, no lone surrogate, no edit-mode note. The shared folder
  was backed up with `ditto` first; `carrel-import` wrote 38 concepts, 6 chats, 6 notes, 6 papers, nothing missing
  (5 papers added to the library, the sixth's PDF and entry were there already). The first "export" the person
  brought was the artifact's own file download (page code and materials, a zip): the export is only the page's
  "Export everything" button, at the bottom of the left column.
- 2026-12-15. Symptom: on the iPad, after picking the folder, the page said "Still loading…" for over 40 minutes.
  Root cause: iPadOS 27 lists files iCloud has not brought down under their real names (the probe: "0 begin with a
  dot"), so `DocStore.sync` and `Materials.refresh` take the coordinated-read path for each, which waits for that
  file's download, one file at a time, on the serial queue the page's first `list` waits behind. The 56 documents
  came in about 3.7 s each; then one 1.4 KB lecture note never came (35 minutes, no progress), and everything
  behind it waited. Fix for the sitting: the person set the shared folder to "Keep Downloaded" in Files (iPad and
  iPhone); after a relaunch, sync took 0 s, the refresh 0.149 s (35 notes copied), a PDF read 0.004 s, the first
  snapshot 0.421 s after `viewDidLoad`. Open: the app still lets a file iCloud is slow to bring down hold the whole
  list back; the design's answer (check 3) is copying material over the cable, and the page's reads should not
  wait for sync at all.
- 2026-12-15. Task 5 checks on the iPad (the person): 3 passed (items and material there without opening Files;
  "Open the PDF" lands on the slide); 4 partly: the list is readable within a second of reopening, the keyboard does
  not cover "Add an item"; failed: dragging (a section dragged onto another looks as if it would go inside it; an
  item cannot be put at the bottom of the list), and scrolling a PDF jumps now and then and drifts sideways with a
  finger drawn down not quite straight. Both sent to be fixed (the PDF part is Margin's reader).
- 2026-12-15. Drag to reorder the item list, reported buggy on the iPad. Symptoms: a section header dropped on
  another section showed a dashed outline ("into") while the code moved it to that place, above or below depending on
  the drag's direction; an item could not go to the end of a section or of the list; an item dropped on a section
  header kept its old `order`, so the whole target section could jump up. Root cause: separate row and section
  handlers, each with its own idea of the target, and the section drop saved `course` without renumbering. Fix:
  `CatchupLib.reorder` (pure, Node-tested) and one `spot()` in the page that both the line and the drop use (line
  above/below a row or a section by the finger's height; a folded section keeps the outline and takes the item at its
  end). Trap: XCUITest's `press(forDuration:thenDragTo:)` on the web view gives a `touchstart` but never a
  `dragstart` in the simulator (tried 1.2 s and 2.5 s, slow), so the UI tests drive drags with synthetic
  `DragEvent`s (`T.drag`); WebKit honours `dataTransfer` in the `DragEvent` constructor. Not checked: autoscroll of
  the sidebar during a long drag on the device.
- 2026-12-15. Task 5 Step 7: the probe (`Probe.swift` and every `// PROBE` line) is out; `materials.refresh(from:)` is
  called directly again. Its log was read and written up above. Tests after the removal: CarrelCore, the Node tests and
  the iPad simulator's UI tests pass; two of the 12 UI tests (`testExplainStreamsAndKeeps`, "no keyboard focus", and
  `testLibraryAndBack`) failed once in a full run that shared the Mac with a second Xcode build and passed alone, so
  run the UI tests with nothing else building.
- 2026-12-15. Symptom: the list waited behind iCloud (one undownloaded file stalled it 35 min). Root cause: the page's
  database calls and the sync shared one serial queue, and `DocStore.sync` held the store's lock across every coordinated
  read of the shared folder, so even `list` (this device's copy only) waited. Fix: the sync has its own queue
  (`syncQueue`); `DocStore.sync` takes the lock only around this device's copy (reads the shared file first, then locks,
  re-reads the local one, compares, writes; the shared write is outside it); a shared file whose
  `ubiquitousItemDownloadingStatus` is not `current` (a placeholder or a real name iPadOS 27 lists before the download)
  is skipped, asked to download, and counted (`DocStore.waiting`, `Materials.report(from:).waiting`); the controller
  looks again after 30 s, up to 20 times. `awaitingDownload` is a variable so tests can name the files still in the
  cloud. Not checked on the device. Left: a file that stays "not current" for good (offline) is retried 20 times, then
  at the next foreground. Trap: rsync of the repo into the scratchpad brings the old `Carrel.xcodeproj` along; run
  `xcodegen -s app/project.yml` in the copy.

- 2026-12-15. Task 10, the review (report kept outside the repository). Fixed: on an upright iPad the folded "List
  and map" bar was 501 pt tall before an item was open (a 450 pt blank band). Root cause: `.shell` is a grid with
  `min-height: 100dvh`, and in one column its two auto rows share the spare height. Fix: `.shell.narrow` is a block.
  Controls under 44 pt (section pencil, a source's ×, the chat's buttons) get 44 pt under `(pointer: coarse)`, which
  the iPad web view matches. `lib.test.mjs` held two real course-file ids, a real slide title and two real item
  titles (since 2026-11-24, so also in history, left there: rewriting needs a force-push); now made-up ones. Dead
  end: "the bar scrolls away when the page scrolls" was the test's own keyboard (the `js` field): with the keyboard
  hidden (`app.keyboards.buttons["Hide keyboard"]`) the bar stays at the top. Measure layout with it hidden.
- 2026-12-15. One screen at a time (the page). Symptom: on an upright iPad the folded "List and map" bar took half
  the screen with nothing in it, and the item screen was crowded (title twice, mono labels, nine bordered controls).
  Root cause: the list and the item shared one layout (a grid with a sidebar), so each width needed its own fold-out
  rules, and in one column the grid's rows shared the spare height. Fix: `#app[data-screen]` is `list`, `item` or
  `doc`, and CSS shows the list (`.home`) or `main` (a sticky bar, then the item or the PDF), never both, at any width;
  `show()` keeps the list's scroll place; `.narrow` now only picks the chat's look. Status, map, course material,
  explain again and delete moved into the bar and its ⋯ menu (HTML `popover`). `testOneScreenAtATime` measures the
  item's top in both orientations (52 pt). Traps: `reader/tree.js` appends its `<style>` after the page's, so a page
  rule of the same specificity loses; every override is prefixed `.concept `, with the tree's full compound selector
  (`.concept .tq-acts .tq-btn.go`). A `display` rule on a `[popover]` element beats the browser's hiding of a closed
  one, so the map and menu get `display` only under `:popover-open`. The test field (`js`) moved to the top centre,
  300 pt wide, so it covers neither end of the bar. `#lib` is in the markup, so its test waits for `hidden` to be
  false, not for a count. Not run on claude.ai (papers list, "+ Add PDF", the in-page PDF view and its Back, Export):
  checked by reading the code only.
- 2026-12-15. Symptom: `testOneScreenAtATime` failed once in landscape with "Neither element nor any descendant has
  keyboard focus" on the `js` field. Root cause: the field was tapped while the simulator was still rotating. Fix: wait
  2 s after setting `XCUIDevice.shared.orientation`. The test also checks the list's scroll place survives an item
  (a padded list scrolled to 400) and that nothing is wider than the window in either orientation.
- 2026-12-15. Symptom: in the list, every "Got it" row showed "○ " before its title. Root cause: the bar's status
  button rules (`.got::before`, `.got[aria-pressed="true"]`) also matched a list row, which carries the class `got`
  (`updateRow`). Fix: the three rules are scoped to `.btn.got`; `testRestartKeepsOpenItemAndStatus` checks the row's
  `::before` is `none` and the bar button's holds "✓" (both checks failed on the page before the fix).
- 2026-12-15. Symptom: at 1000 px and wider, an item with no branch open showed its explanation about 150 characters
  a line (1170 pt in the landscape simulator). Root cause: `.shell:not(.narrow) .main` is 78rem for the side-by-side
  chat, and once the empty "Pick a branch" column was hidden the one column left took all of it. Fix:
  `.main:has(#view .tq-cols > .tq-empty)` is 44rem, so the page is wide only while two columns show (no chat at all and a
  chat with no branch in focus both draw `.tq-empty`). `testOneScreenAtATime` checks the explanation is at most 704
  pt in landscape, asks "Simpler" (the page focuses the new branch) and checks the page widens past 704 pt, then
  taps the first crumb (no branch in focus) and checks it is back to 704 pt. `#view` in the selector keeps the rule off
  the in-page PDF view, whose reader is not checked for a side-by-side tree.
  Trap: a project generated while `Probe.swift` existed still lists it; run xcodegen before building.
- 2026-12-23. The app's log (the person's request: a log in every app, to help fix bugs). Why a file: on iOS
  `OSLogStore` reads only the running process, so nothing is left after a crash or a relaunch; MetricKit brings the crash
  and hang reports at the next launch and the log writes them down. The iCloud stall of 2026-12-15 would now show as
  `synced … waiting=N retry=N` lines, and a failed copy to the shared folder, ignored until now, has its own line. The
  page's uncaught errors reached nobody; `shim.js` now sends their line and column (never the message, which can quote an
  item). It starts in `CarrelScene.init`, the first code of Carrel's own: a hang before that, or in Margin's files, is
  only in MetricKit's report. Checked: Swift and Node tests, and by hand in the iPad simulator (the log, a forced page
  error, the share sheet); the 14 UI tests passed on 2026-12-24.
- 2026-12-25. `tools/reinstall.sh` said "Installing failed: unlock …" for any install error; the real cause was lost connections on
  weak Wi-Fi. It now tries up to 6 times and says so. A locked device takes an install (measured with Margin on the iPad).
- 2026-12-25: **Retired.** Barely used, and LearnHarness covers the teaching. The records (concepts, explanations, chats, PDF notes) were exported to Markdown beside the app's data; the daily install job on the Mac is off (its plist is kept in `~/.local/state/carrel/`). To bring it back: `gh repo unarchive`, put the plist back, load it with `launchctl bootstrap`.
