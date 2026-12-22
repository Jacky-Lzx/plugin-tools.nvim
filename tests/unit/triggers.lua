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
test.it("one event publishes one final help bundle and preserves activation order", function(t)
  local paths = require("plugin_tools.runtime.help_bundle")
  local calls, original = 0, paths.paths
  local m = tools
    .new({
      specs = {
        { id = "first", dir = t:tempdir(), event = "InsertEnter" },
        { id = "second", dir = t:tempdir(), event = "InsertEnter", after = { "first" } },
      },
    })
    :start()
  t:stub(paths, "paths", function(...)
    calls = calls + 1
    return original(...)
  end)
  vim.api.nvim_exec_autocmds("InsertEnter", {})
  assert(calls == 1 and m.states.first.count == 1 and m.states.second.count == 1)
  m:dispose()
end)
test.it("idle yields between activations, respects earlier triggers and stops on disposal", function(t)
  local yielded = false
  local m = tools
    .new({
      specs = {
        { id = "early", dir = t:tempdir(), idle = 10, event = "InsertEnter" },
        {
          id = "one",
          dir = t:tempdir(),
          idle = 10,
          config = function()
            vim.schedule(function()
              yielded = true
            end)
          end,
        },
        {
          id = "two",
          dir = t:tempdir(),
          idle = 10,
          after = { "one" },
          config = function()
            assert(yielded)
          end,
        },
        { id = "later", dir = t:tempdir(), idle = 100 },
      },
    })
    :start()
  assert(m.states.one.waiting == "Idle 10ms")
  vim.api.nvim_exec_autocmds("InsertEnter", {})
  if vim.v.vim_did_enter == 0 then
    vim.api.nvim_exec_autocmds("VimEnter", {})
  end
  assert(vim.wait(500, function()
    return m.states.two.phase == "ready"
  end))
  assert(m.states.early.trigger.kind == "event" and m.states.early.count == 1)
  assert(m.states.one.trigger.kind == "idle")
  m:dispose()
  vim.wait(120)
  assert(m.states.later.phase == "registered")
  for _, value in ipairs({ 0, -1, 1.5, true }) do
    assert(not pcall(tools.new, { specs = { { id = "bad", dir = t:tempdir(), idle = value } } }))
  end
end)
test.run()
