local test = require("base_tools.test")
local tools = require("plugin_tools")
test.it("native events honor patterns, explicit mounts and first trigger", function(t)
  local fired = {}
  local m = tools
    .new({
      specs = {
        {
          id = "probe",
          dir = t:tempdir(),
          event = { "InsertEnter", { event = "User", pattern = "ProbeReady" } },
          ft = { "probe" },
          config = function(ctx)
            table.insert(fired, ctx.trigger.match)
          end,
        },
        { id = "early", dir = t:tempdir(), mount = "startup", event = "InsertEnter" },
      },
    })
    :start()
  assert(m.states.probe.phase == "registered" and m.states.early.phase == "mounted")
  assert(m:explain("probe").state.waiting:find("User ProbeReady", 1, true))
  assert(m:profile().timings.trigger_ms >= 0)
  vim.api.nvim_exec_autocmds("User", { pattern = "Other" })
  assert(#fired == 0)
  vim.api.nvim_exec_autocmds("User", { pattern = "ProbeReady" })
  vim.api.nvim_exec_autocmds("InsertEnter", {})
  assert(not m.states.probe.waiting and m.states.probe.reason == "User ProbeReady")
  assert(#fired == 1 and fired[1] == "ProbeReady" and m.states.early.count == 1 and not m.stop_watching)
  m:dispose()
end)
test.it("file ignores directories, special buffers and unnamed buffers then catches up", function(t)
  local dir = t:tempdir()
  local function start()
    return tools.new({ specs = { { id = "probe", dir = dir, file = true } } }):start()
  end
  vim.cmd.enew()
  local m = start()
  vim.api.nvim_buf_set_name(0, dir)
  vim.bo.filetype = "directory"
  vim.bo.buftype = "nofile"
  vim.api.nvim_buf_set_name(0, dir .. "/dashboard")
  vim.bo.filetype = "ui_tools_dashboard"
  assert(m.states.probe.phase == "registered")
  vim.cmd.edit(vim.fn.fnameescape(dir .. "/new.lua"))
  assert(m.states.probe.trigger.kind == "file" and m.states.probe.count == 1)
  m:dispose()
  m = start()
  assert(m.states.probe.count == 1)
  m:dispose()
  vim.cmd.bwipeout()
end)
test.run()
