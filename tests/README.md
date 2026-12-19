# Testing

Use Neovim 0.13+ and Git on macOS or Linux. The terminal tests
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
`lua-language-server` on PATH and `nvim -l tests/benchmark.lua` for timings.

The benchmark runs each sample in a fresh Neovim process. Set `BENCH_SAMPLES`
to change the default of 15 measured runs per size and `BENCH_OUTPUT` to
choose the JSON output file.

Terminal tests use `base_tools.test.terminal` for PTY input and live RPC
inspection. Documentation checks use `base_tools.test.docs`. Refresh the
generated bootstrap with `scripts/update-bootstrap.lua` in base-tools.nvim.
Older sibling repositories keep their own copies of the previous runner.
