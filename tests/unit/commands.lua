local test = require("base_tools.test")
local tools = require("plugin_tools")
local api = vim.api
test.it("commands forward ranges, bang, modifiers and escaped arguments once", function(t)
  local seen = {}
  local m = tools
    .new({
      specs = {
        {
          id = "cmd",
          dir = t:tempdir(),
          cmd = { "Probe", "Sibling" },
          event = "InsertEnter",
          config = function()
            assert(vim.fn.exists(":Sibling") == 0)
            api.nvim_create_user_command("Probe", function(o)
              table.insert(seen, o)
            end, { range = true, bang = true, nargs = "*" })
          end,
        },
      },
    })
    :start()
  vim.cmd([[silent 1,1Probe! a\ b c]])
  vim.cmd("Probe two")
  assert(
    #seen == 2 and seen[1].smods.silent and seen[1].range == 2 and seen[1].bang and seen[1].fargs[1] == "a b",
    vim.inspect(seen)
  )
  assert(m.states.cmd.count == 1 and not m.stop_watching)
  m:dispose()
  api.nvim_del_user_command("Probe")
end)
test.it("first completion delegates to the real command", function(t)
  local m = tools
    .new({
      specs = {
        {
          id = "cmd",
          dir = t:tempdir(),
          cmd = "Probe",
          config = function()
            api.nvim_create_user_command("Probe", function() end, {
              nargs = "*",
              complete = function()
                return { "abc" }
              end,
            })
          end,
        },
      },
    })
    :start()
  assert(vim.fn.getcompletion("Probe a", "cmdline")[1] == "abc")
  m:dispose()
  api.nvim_del_user_command("Probe")
end)
test.it("large counts are preserved and replacements survive disposal", function(t)
  local count
  local m = tools
    .new({
      specs = {
        {
          id = "cmd",
          dir = t:tempdir(),
          cmd = { { name = "Probe", count = true } },
          config = function()
            api.nvim_create_user_command("Probe", function(o)
              count = o.count
            end, { count = 0 })
          end,
        },
        { id = "other", dir = t:tempdir(), cmd = "Replacement" },
      },
    })
    :start()
  vim.cmd("99Probe")
  assert(count == 99)
  local function replacement() end
  api.nvim_create_user_command("Replacement", replacement, {})
  m:dispose()
  assert(api.nvim_get_commands({}).Replacement.callback == replacement)
  api.nvim_del_user_command("Probe")
  api.nvim_del_user_command("Replacement")
end)
test.run()
