# Working on minitest-crystalball

This library may become open source. Write every change as if it were public
today.

## Rules

1. **English only**: code, comments, tests, docs, commit messages.
2. **No private details.** Never name a product, company, customer, internal
   host, ticket, person or file path from any project that uses this library.
   Examples use neutral names (`app/models/widget.rb`, `config/labels.yml`).
   Project-specific settings live in the consuming project's
   `.crystalball.yml`, never here.
3. **Safety over savings.** When the map cannot explain a change, the predictor
   selects more tests, never fewer. A rule that can skip a test needs a test
   showing the case it skips and why that is safe.
4. **Every new test is proven red first**: break the code it guards, watch it
   fail, restore.
5. **Runtime dependencies:** the Ruby standard library and `minitest` only.
6. **Before committing:** `bin/check` (leak check + suite). The pre-commit hook
   runs it; install hooks once with `bin/setup`.
7. **Releases.** The license is MIT. Only the owner pushes to RubyGems (MFA
   required); a release is a version bump, a CHANGELOG entry and a signed tag.

## Enforcement

- `bin/leak-check` fails on personal home paths, email addresses outside
  example domains, accented Latin letters (non-English prose), and any term in
  the private, git-ignored `.leak-terms` file.
- `.githooks/pre-commit` runs `bin/check`.
- `.github/workflows/ci.yml` runs `bin/check` on every push and pull request.

## Layout

| Path | What |
|---|---|
| `lib/minitest/crystalball.rb` | entry point, Minitest plugin hooks, public API |
| `lib/minitest/crystalball/recorder.rb` | per-test recording, one JSONL file per process |
| `lib/minitest/crystalball/strategies/` | coverage, Rails notifications, translation keys, file reads |
| `lib/minitest/crystalball/map.rb` | merging records into a map, indexes |
| `lib/minitest/crystalball/predictor.rb` | diff → test files, with reasons |
| `lib/minitest/crystalball/cli.rb` | `merge`, `predict`, `compare`, `stats` |
| `docs/design.md` | signals, rules, safety, how misses are measured |
