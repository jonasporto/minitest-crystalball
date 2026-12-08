# minitest-crystalball

Regression test selection for Minitest: run only the test files a change can
affect, and run everything when the change is one the map cannot explain.

> **Successor.** The author is working on flows-affected, its successor
> (minitest, RSpec and Varar, a Spinel predictor, a per-project model).

Status: early, not on RubyGems. Inspired by
[Crystalball](https://github.com/toptal/crystalball), which does this for
RSpec; not affiliated with it.

## How it works

1. **Record.** A full run with `CRYSTALBALL_RECORD=<dir>` writes, for every
   test, what it touched:
   - project files whose lines ran (Ruby `Coverage`, before and after each test);
   - templates, partials and layouts rendered, and tables queried (Rails
     notifications, when present);
   - translation keys looked up (key level, without the locale);
   - files opened for reading inside the project;
   - marks set by the test suite for dependencies nothing else sees.
   The files executed while the application booted are recorded too.
2. **Merge.** `minitest-crystalball merge <dir>` joins the per-process records
   into one map, keyed by test file. It also prints what recording cost, per
   strategy, in seconds summed over the workers (`recording_cost_seconds` in the
   map's metadata), so a growing suite shows where recording time goes.
3. **Predict.** `minitest-crystalball predict --map map.json` compares the
   working tree (or `--head REV`) with the merge base of `--base` and prints
   the test files to run.
4. **Compare.** A full run with `CRYSTALBALL_FAILURES=<path>` writes its
   failures; `minitest-crystalball compare` lists failing tests a prediction
   left out (escapes). Run both side by side for a while before trusting the
   selection alone.
5. **Ledger.** Append one row per full run (the prediction, `compare`'s
   `failing` and `changed_files`, the escapes) to a JSON Lines file;
   `minitest-crystalball ledger <file>` reports the recall (selective runs with
   failures whose selection held a failing test), the fallback rate (runs that
   selected everything, by reason) and the median share selected. Each escape is
   triaged: the change touched no file; the test also failed in a whole run on
   main (a row with `"kind": "main"`); or it failed, without escaping, on
   another branch within two days. It exits 1 only for an unexplained escape.

## Safety rules

The predictor selects **more** when in doubt:

| Change | Result |
|---|---|
| A file in `full_suite_on` | everything |
| A file executed during boot | everything (`boot_files: run_all`) |
| A line that ran while the test files loaded, outside any test (a helper's module body, a constant, a `setup do` registered at include time) | everything for files in `load_line_files` (`boot_files: run_all`); a change inside one of its methods selects the tests that ran it |
| A file the map does not know | everything (`unmapped: run_all`), unless it matches `unmapped_ok` |
| A file added or removed after the recording, with `follow_new_files: true` | tests whose recorded directory listings (`Dir.glob`, `Dir[]`, `Dir.children`) match it; for Ruby under `autoload_roots`, the tests of every file naming its constant, and everything when a file naming it is one no test touched; nothing found leaves it to `unmapped` |
| A file matching `data_files` (YAML, JSON read once and kept in memory) | tests that ran the file whose line loaded it (a cache around the load runs that line in the first test only), plus tests that load it themselves; everything when it was loaded while booting, outside a method, by nothing the recording saw, or when the recording could not see data loads |
| More than `max_changed_files` files | everything |
| A locale file that does not parse | everything |
| A map that does not name its recording commit, or whose commit git cannot find | everything |
| A test file the map never recorded (added after the recording) | that file, on every prediction |
| A test file edited between the recording and the base | that file, on every prediction |
| An `inputs` file added or edited between the recording and the base | what it generates (the class, or the whole file when the map never recorded the class), on every prediction |
| A test file | that file |
| A translation file | tests that looked up a changed key |
| A fixture file | tests that queried its table |
| `db/schema.rb` (when not in `full_suite_on`) | tests that queried a changed table |
| A file matching a mark's globs | tests carrying the mark |
| A file matching a `proxies` glob | tests that touched the proxy's target files |
| A file matching an `inputs` glob | the listed test files or classes |
| A Ruby edit whose changed lines all sit inside method bodies | tests that ran any line of those methods |
| Any other recorded file | tests that executed, rendered or read it |
| Whitespace or comments only (`.rb`, `.erb`) | nothing |
| A boot file, but no line that ran at boot changed | mapped like any other file |

`always_run` globs are added to every selection.

**A map ages.** It describes the commit it was recorded at (`metadata.commit`,
written by `merge`). When the base has moved on, recorded line numbers are read
against the recorded version of the file, not the base: the diff from the
recorded commit also carries the base's own edits since then, which selects
more, never fewer. Re-recording brings the selection back to its size.

**Units.** A unit is a test file, or `file#Class` for one class of a large file
that generates many classes (set `Minitest::Crystalball.test_file_resolver`). A
whole file wins over its classes. `predict --format commands` prints the commands
that run a selection (`-n '/^(ClassA|ClassB)#/'` for classes).

**Replay.** `minitest-crystalball replay --map map.json --merges 300` predicts
each past merge against its first parent and reports how much would have been
skipped, by test file and weighted by test count.

## Setup

```ruby
# test/test_helper.rb, before the application is loaded
require "minitest/crystalball"
Minitest::Crystalball.start_coverage! if ENV["CRYSTALBALL_RECORD"]
Minitest::Crystalball.watch_data_loads! if ENV["CRYSTALBALL_RECORD"]  # for data_files

require_relative "../config/environment"
Minitest::Crystalball.boot_snapshot! if ENV["CRYSTALBALL_RECORD"]
```

Record with eager loading off, so application files load inside the tests
that use them rather than at boot. With bootsnap, record with
`DISABLE_BOOTSNAP_COMPILE_CACHE=1`: its YAML cache answers `Psych.load_file`
without calling it, and the map then marks its data loads incomplete (every
`data_files` change runs everything).

```yaml
# .crystalball.yml
test_globs: ["test/**/*_test.rb"]
full_suite_on: ["Gemfile.lock", "test/test_helper.rb", "db/migrate/**", ".crystalball.yml"]
always_run: ["test/lib/conventions_test.rb"]
unmapped_ok: ["app/javascript/**"]
data_files: ["config/*.yml", "config/*.json"]   # loaded once, kept in memory
follow_new_files: true
autoload_roots: ["app/*", "app/*/concerns"]   # where a path names its constant
marks:
  renderer: ["vendor/renderer/**"]
proxies:
  "vendor/engine/**": ["app/services/engine_runner.rb"]   # sources run in a subprocess
inputs:
  "spec_data/*.md": ["test/data_test.rb#Generated_{path_ident}"]  # data-driven tests
```

```bash
CRYSTALBALL_RECORD=tmp/crystalball bin/rails test
minitest-crystalball merge tmp/crystalball --out tmp/crystalball-map.json
minitest-crystalball predict --map tmp/crystalball-map.json --base origin/main --format explain
```

## Known limits

- A class body (associations, validations, constants) runs once, when the class
  is first loaded; only the test that loaded it records those lines. Lines that
  ran while the test files loaded (before the first test) are kept apart, and a
  change to one runs everything.
- Work done in a subprocess is invisible to coverage; use a mark.
- A data file's values copied somewhere else after the load (into a constant
  of another class, a cache) reach tests that never run the loading method.
  A load at boot is treated as reaching everything; a lazy load copied into a
  constant is not detected.
- Recording assumes one test at a time per process (process-based parallelism).

## Development

```bash
bin/setup   # installs the git hooks
bin/check   # leak check + tests; the pre-commit hook runs it
```

See [AGENTS.md](AGENTS.md) for the rules every change follows, and
[docs/design.md](docs/design.md) for the reasoning behind the design.

## License

MIT. See [LICENSE](LICENSE).
