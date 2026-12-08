# Contributing

Thanks for helping. [AGENTS.md](AGENTS.md) holds the rules every change
follows; this file is the short version.

```sh
bin/setup   # installs the git hooks
bin/check   # leak check + tests; the pre-commit hook runs it
```

- English only, in code, comments, tests, docs and commit messages.
- Safety over savings: when the map cannot explain a change, select more
  tests, never fewer. A rule that can skip a test comes with a test showing
  the case it skips and why that is safe.
- Every new test is proven red first: break the code it guards, watch it
  fail, restore.
- Runtime dependencies: the Ruby standard library and `minitest` only.
- Fixtures are fictional (`app/models/widget.rb`, `config/labels.yml`), never
  a real project's paths or names.
