# Carrel — rules for agents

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
