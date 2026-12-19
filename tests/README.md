# Testing

Use Neovim 0.13+, Git and Python 3.9+ on macOS or Linux. The terminal tests
drive real Neovim processes through a PTY. The default runner uses the sibling
`../base-tools.nvim` checkout. Set `BASE_TOOLS_PATH` to another Git checkout
of base-tools.nvim 0.1.28 or a compatible 0.1.x release.

```sh
nvim -l tests/run.lua
nvim -l tests/run.lua unit
nvim -l tests/run.lua unit/bootstrap
nvim -l tests/run.lua tui
nvim -l tests/run.lua all
nvim -l tests/run.lua all --remote
nvim -l tests/run.lua --list
nvim -l tests/run.lua --check
nvim -l tests/run.lua all --output /tmp/plugin-tools-results
stylua --check bootstrap.lua lua tests examples doc/screenshots
```

The default suites are `unit` and `tui`. Each file runs in an isolated editor.
Select a file to repeat a sequence that shares a Git checkout. The bootstrap
tests clone the base-tools fixture locally and exercise the README loader.
Only `--remote` and explicit fixture installation need network access. CI uses
a temporary remote checkout and records the resolved revision in the summary.
Use a new output directory to keep logs and results after a successful run.

Optional checks use `nvim -u NONE -i NONE -l tests/lsp.lua` with
`lua-language-server` on PATH and `python3 tests/benchmark.py` for timings.

The Python runner, its regression tests and the documentation checker remain
the canonical sources for sibling repositories using `scripts/sync-test-runner.py`.
The Lua suite runs their checks in `unit/docs`. The plugin's own test entry
point is `tests/run.lua`. Refresh the generated bootstrap from base-tools.nvim
with its `scripts/update-bootstrap.lua`.
