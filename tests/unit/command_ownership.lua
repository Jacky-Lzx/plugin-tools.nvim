local H = dofile("tests/helpers.lua")
local plugin = require("plugin_tools")
H.case("registration conflict leaves setup retryable and disposal respects replacements", function()
  local function user() end
  vim.api.nvim_create_user_command("PluginTools", user, {})
  assert(not pcall(plugin.setup))
  vim.api.nvim_del_user_command("PluginTools")
  local manager = plugin.setup()
  local select = vim.ui.select
  local choose
  vim.ui.select = function(items, _, callback)
    assert(items[1].id == "status")
    choose = function()
      callback(items[1])
    end
  end
  vim.cmd("PluginTools")
  vim.ui.select = select
  choose()
  local buf = vim.api.nvim_get_current_buf()
  H.eq(vim.bo[buf].filetype, "plugin-tools")
  vim.api.nvim_create_user_command("PluginTools", user, {})
  local replacement = vim.api.nvim_get_commands({}).PluginTools
  assert(plugin.dispose() and plugin.dispose())
  assert(not vim.api.nvim_buf_is_valid(buf))
  choose()
  assert(not pcall(manager.start, manager))
  H.eq(vim.api.nvim_get_commands({}).PluginTools, replacement)
  vim.api.nvim_del_user_command("PluginTools")
  plugin.setup()
  assert(plugin.dispose())
  H.eq(vim.fn.exists(":PluginTools"), 0)
end)
H.finish()
