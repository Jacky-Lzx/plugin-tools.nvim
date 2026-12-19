local test = require("base_tools.test")
local H = dofile("tests/helpers.lua")

local function startup()
  vim.o.loadplugins = true
  local root = vim.env.FIXTURE
  local specs = {
    {
      id = "notes",
      dir = root .. "/optional, 中文",
      optional = true,
      main = "optional_backend",
      opts = { answer = 1 },
    },
  }
  vim.list_extend(specs, dofile(root .. "/.nvim-plugins.lua"))
  require("plugin_tools").setup({ specs = specs })
  vim.cmd("filetype plugin on")
end

for _, enabled in ipairs({ false, true }) do
  test.it("optional project selection: " .. tostring(enabled), function(t)
    local root = t:tempdir()
    local dir = root .. "/optional, 中文"
    H.write(dir .. "/plugin/optional.lua", "vim.g.native = true")
    H.write(dir .. "/after/plugin/optional.lua", "vim.g.after = true")
    H.write(
      dir .. "/ftdetect/optional.lua",
      [[
      vim.g.detect = true
      vim.filetype.add({extension = {ptoptional = "ptoptional"}})
    ]]
    )
    H.write(dir .. "/ftplugin/ptoptional.lua", "vim.b.ftplugin = true")
    H.write(dir .. "/lua/optional_backend.lua", "return {setup = function(opts) vim.g.answer = opts.answer end}")
    H.write(root .. "/sample.ptoptional", "project selection")
    H.write(root .. "/.nvim-plugins.lua", enabled and "return {{id='notes', opts={answer=42}}}" or "return {}")
    local term = t:terminal({ init = startup, args = { root .. "/sample.ptoptional" }, env = { FIXTURE = root } })
    local actual = term:lua(function(path)
      return {
        selected = require("plugin_tools").has("notes"),
        mounted = vim.list_contains(require("plugin_tools.util").runtime_paths(), path),
        native = vim.g.native == true,
        after = vim.g.after == true,
        detect = vim.g.detect == true,
        ftplugin = vim.b.ftplugin == true,
        module = package.loaded.optional_backend ~= nil,
        answer = vim.g.answer or 0,
        ft = vim.bo.filetype,
        errors = vim.v.errmsg,
      }
    end, dir)
    test.eq({
      selected = enabled,
      mounted = enabled,
      native = enabled,
      after = enabled,
      detect = enabled,
      ftplugin = enabled,
      module = enabled,
      answer = enabled and 42 or 0,
      ft = enabled and "ptoptional" or "",
      errors = "",
    }, actual)
  end)
end
test.run()
