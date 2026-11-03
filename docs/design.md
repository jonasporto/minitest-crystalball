# Design

## The question

Given a change, which test files can it affect? Answer with a superset that is
small, and never with a subset: a skipped test that would have failed is the one
outcome a selector must not produce.

## What the evidence says

- **Select test files, not test methods.** Production systems for large Ruby
  suites select files; a file costs seconds to run, and runners take files.
- **Record what tests did instead of guessing what they might do.** Static
  analysis of Ruby misses dynamic dispatch, configuration-dependent branches
  and non-Ruby inputs. A published study of static regression test selection
  (Legunsen et al., FSE 2016) found class-level static selection comparable to
  dynamic selection, method-level static selection poor, and reflection the
  only cause of missed tests. Stripe's selective test execution (2026) records
  the files each test opens at the syscall level.
- **Some changes cannot be attributed to a test.** Files read during boot, and
  tests that discover files by listing directories, have no per-test signal.
  Treat the first as "run everything" and the second as always-run tests.

## Signals

| Signal | Captures | Misses |
|---|---|---|
| Coverage diff per test | Ruby files whose lines ran | class bodies run at load time; subprocesses |
| Render notifications | every template, partial and layout render | templates rendered outside Rails instrumentation |
| SQL table names | tables a test queried, which links fixtures and schema | data written by one test and read by another |
| Translation lookups | keys, resolved at runtime | text not looked up through the translation API |
| File reads | runtime reads of project files | reads by subprocesses |
| Marks | anything the suite declares | what nobody declared |
| Boot snapshot | files executed before the first test | nothing: it is the conservative fallback |

## Rules

Each changed path goes through, in order: ignore, full-suite triggers, test
files, boot files, formatting-only edits, translation keys, fixtures, schema
tables, marks, the map. If nothing explains it, the default is to run
everything. `unmapped_ok` exists for files another suite owns (a JavaScript
test runner), so they do not force a full Ruby run.

A pure rename is never treated as formatting: it changes the path a loader
resolves, and with it the constant.

## Measuring misses

Escape: a test file that fails in a full run and that the prediction for the
breaking change did not select. Report escapes together with savings (the share
of test files skipped), because a selector that runs everything never escapes.

Before a failure counts against the selector, classify it: not selected
(an escape), selected but merged anyway (process), two changes that only break
together (the full run exists for this), flaky or order-dependent (fix the
test), environment.

Zero escapes in n breaks still allows a true miss rate up to about 3/n at 95%
confidence (the rule of three), so sample sizes matter.

## Possible next steps

- Line-level boot detection: a change that touches only lines not executed at
  boot (method bodies) need not run everything.
- Allocation tracking for persisted models (as Crystalball's allocated-objects
  strategy does), to cover class-body changes under lazy loading.
- A static, class-level layer for new files the map has not seen yet.
