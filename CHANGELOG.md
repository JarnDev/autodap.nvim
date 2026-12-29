# Changelog

All notable changes to this project are documented here. The format is based on
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and this project adheres
to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- Django: the test under the cursor runs through `manage.py test` (`tests.py` and
  classes not named `Test*` included) unless the project configures pytest or has
  `pytest-django`, and the picker offers `runserver` and all tests.
- The `launch.json` of the current file's project is offered when Neovim was
  opened in another directory.
- Nearest-test detection is Treesitter-based wherever a parser for the buffer's
  language is installed: the test resolved is the innermost one the cursor is
  actually inside — by row *and* column, so a collapsed
  `it('a', fn); it('b', fn);` debugs the test you are on rather than stitching
  its neighbour into the filter. Nested `describe`s join the `-t` pattern, a
  cursor on a `@pytest.mark.parametrize` decorator resolves to the test it
  decorates, nested `class Test*` produce the full `Outer::Inner::test_x` node
  id, a `def` nested inside a test is no longer mistaken for a test, and
  parametrised titles
  (`it.each`'s `%s` / `$column`, `${}` in template literals) become wildcards so
  every row matches instead of none. Treesitter is not a dependency — with no
  parser autodap falls back to the previous regex scanner, and
  `:checkhealth autodap` reports which of the two a buffer is getting.
- End-to-end suite (`make test-e2e`): drives real debugpy and js-debug sessions
  from a throwaway Neovim config — breakpoint, locals, run to completion — and
  runs in CI alongside the config-generation tests.
- The end-to-end suite now covers C/C++ with real codelldb sessions, in both
  shapes autodap handles: a built project it discovers the executable in, and a
  lone `.c` file it compiles itself. Skipped with a printed reason when no
  compiler is present; CI runs it and caches the codelldb download.
- Single-file C/C++ auto-compile honors the nearest `compile_flags.txt` (the clangd convention):
  its flags (for example `-std=c++20` or `-Iinc`) are passed to the compiler, with relative paths
  resolved from that file's directory. The `-g -O0` debug flags still come last.
- TypeScript "Launch current file" works without `tsx`/`ts-node`: when neither is found (locally,
  hoisted or on PATH) and `node` is 22.18+ or 23.6+, the file runs on plain `node`, which strips
  types natively and keeps line/column positions, so breakpoints bind without source maps. A
  project with `tsx`/`ts-node` still uses it; older Node keeps the "install tsx" hint.

### Changed
- `:help autodap` no longer shows a "Last change" date on its title line. The
  date was the generation date, so `make docs` and the CI staleness check
  compared the documentation *and* a value that changes with the day or with
  which commit CI happens to check out. The vimdoc is now a function of
  `README.md` alone. Nothing else in the help text changed; the generator
  (panvimdoc) is pinned to v6.0.0, which also drops trailing whitespace from
  blank lines inside code blocks.

### Fixed
- `launch.json` entries with `"type": "debugpy"` no longer fail with "missing
  adapter", and Python entries naming no interpreter use the project's virtualenv
  instead of debugpy's own.
- Debugging TypeScript through a distro-packaged runner (Debian/Ubuntu
  `ts-node` in `/usr/share/nodejs`, picked from `PATH` when the project has no
  tsx/ts-node) no longer floods the output with `Could not read source map ...
  ENOENT`: the Node configs set `resolveSourceMapLocations` to skip only
  system-installed packages (`/usr/share/nodejs`, `/usr/lib/node_modules`).
  Your project, its `node_modules` and monorepo siblings resolve exactly as
  before.
- `continue()` and `debug_test()` no longer refuse to start when *you* registered
  the adapter: the install guard only applies to adapters autodap registered itself.
- The "installing the adapter — run again once it finishes" notice is now only
  shown when an install actually started. With `auto_install = false`, or without
  mason, autodap names the package to install by hand instead.
- `:checkhealth autodap` inspected its own report buffer, so its "current buffer"
  section never described the file you were editing. It now reports on the file
  you came from, including the test under the cursor.
- `:checkhealth autodap` no longer describes the wrong file when you run it
  straight after opening one, or with two files open side by side. It picked the
  most recently used buffer, but Vim's `lastused` is only accurate to the second,
  so two buffers used within the same second tied and the report kept whichever
  the buffer list happened to yield first — language, project root and test under
  the cursor all belonged to the other file. autodap now remembers the order in
  which you enter file buffers, and the report follows that, so it names the file
  you were actually in whether or not the clock, the window layout or the buffer
  numbers can tell the candidates apart.
- `:checkhealth autodap` reports adapters owned by your own config as such, and
  distinguishes "will install on first use" from "will never be installed".

## [0.2.1] - 2026-10-02

### Fixed
- nvim-dap-ui no longer closes automatically when the debuggee exits. It opened
  and then immediately closed on the program finishing, hiding the final scopes,
  stack and REPL output. It now stays open for inspection; close it yourself
  with `require('dapui').close()`.

## [0.2.0] - 2026-10-02

### Added
- Auto-open [nvim-dap-ui](https://github.com/rcarriga/nvim-dap-ui) when a debug
  session starts and close it when the session ends, if it is installed. New
  `ui` option (`'auto'` by default; `false` to leave the UI to you). autodap
  does not call `dapui.setup()` for you.

## [0.1.0] - 2026-09-17

### Added
- Zero-config debugging over nvim-dap via a config _provider_ (composes with
  `launch.json` and user configs instead of overwriting).
- Node / JS / TS, Python, and C / C++ support with monorepo-aware roots
  (nearest `package.json` / `pyproject` / `CMakeLists`; hoisted `node_modules`
  and virtualenvs).
- C/C++ target discovery via the CMake File API with a bounded scan fallback,
  and auto-compilation of a lone `.c`/`.cpp` with `-g` when there is no build system.
- Lazy, on-demand adapter installation through mason (optional).
- Debug the test under the cursor for jest, vitest, and pytest
  (`require('autodap').debug_test()` / `:AutodapTest`).
- `:checkhealth autodap`.
- `python.venv` to pin the interpreter.

[Unreleased]: https://github.com/JarnDev/autodap.nvim/compare/v0.2.1...HEAD
[0.2.1]: https://github.com/JarnDev/autodap.nvim/releases/tag/v0.2.1
[0.2.0]: https://github.com/JarnDev/autodap.nvim/releases/tag/v0.2.0
[0.1.0]: https://github.com/JarnDev/autodap.nvim/releases/tag/v0.1.0
