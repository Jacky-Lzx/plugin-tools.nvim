-- Usage: nvim --headless -u NONE -i NONE --noplugin -l examples/manage.lua manifest.lua install
local script = debug.getinfo(1, "S").source:sub(2)
local repo = vim.fn.fnamemodify(script, ":p:h:h")

local manifest = assert(arg[1], "expected a manifest Lua file")
local action = arg[2] or "install"
assert(
  vim.list_contains({ "install", "update", "restore", "freeze", "clean", "plan", "recover" }, action),
  "unknown package operation"
)
-- Even recovery must work without installing packages into a locked root.
vim.opt.rtp:prepend(vim.env.BASE_TOOLS_PATH or vim.fs.joinpath(repo, "..", "base-tools.nvim"))
vim.opt.rtp:prepend(repo)
local manager = require("plugin_tools").new(dofile(manifest))
assert(not arg[3] or ((action == "clean" or action == "recover") and arg[3] == "--apply"), "unexpected argument")
local result, err = manager[action](manager, { dry_run = arg[3] ~= "--apply" }):wait()
assert(result, err)
print(vim.inspect(result))
