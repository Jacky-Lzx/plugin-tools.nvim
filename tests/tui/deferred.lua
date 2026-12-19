local test = require("base_tools.test")
local H = dofile("tests/helpers.lua")

local function startup()
  vim.o.loadplugins = true
  local case = vim.env.TRIGGER
  vim.filetype.add({ extension = { demandft = "demandft" } })
  vim.cmd("filetype plugin on")
  vim.api.nvim_create_autocmd("User", {
    pattern = "DemandNative",
    callback = function()
      vim.g.events = (vim.g.events or 0) + 1
    end,
  })
  local m = require("plugin_tools").setup({
    specs = {
      {
        id = "demand",
        dir = vim.env.FIXTURE,
        mount = "on-demand",
        ft = case == "filetype" and { "demandft" } or {},
        config = function()
          assert(vim.g.native == 1 and vim.g.after == 1)
          vim.g.setup = (vim.g.setup or 0) + 1
          vim.b.attached = true
        end,
      },
    },
  })
  if case == "early" then
    m:activate("demand")
  end
  vim.api.nvim_create_user_command("DemandUse", function()
    m:activate("demand")
    m:activate("demand")
    vim.g.used = 1
  end, {})
end

for _, case in ipairs({ "early", "filetype", "late" }) do
  test.it("mount on demand: " .. case, function(t)
    local root = t:tempdir()
    local dir = root .. "/package, 中文"
    H.write(
      dir .. "/plugin/entry.lua",
      [[
      vim.g.native = (vim.g.native or 0) + 1
      vim.api.nvim_exec_autocmds("User", {pattern="DemandNative"})
    ]]
    )
    H.write(dir .. "/after/plugin/entry.lua", "vim.g.after = (vim.g.after or 0) + 1")
    H.write(dir .. "/ftplugin/demandft.lua", "vim.b.demand_ftplugin = true")
    H.write(root .. "/sample.demandft", "first buffer")
    local term =
      t:terminal({ init = startup, args = { root .. "/sample.demandft" }, env = { FIXTURE = dir, TRIGGER = case } })
    test.eq("", term:eval("v:errmsg"))
    test.eq(case == "late" and 0 or 1, term:eval("get(g:, 'native', 0)"))
    local timing = term:lua("return require('plugin_tools').profile().timings")
    term:type(":DemandUse\r")
    term:wait(function()
      return term:eval("get(g:, 'used', 0)") == 1
    end)
    test.eq({ 1, 1, 1, 1, true, "" }, term:eval("[g:native, g:after, g:events, g:setup, b:attached, v:errmsg]"))
    local profile = term:lua("return require('plugin_tools').profile()")
    test.eq(timing, profile.timings)
    local state = profile.plugins[1].state
    assert(state.count == 1 and state.mounted)
    if case == "late" then
      assert(state.deferred_scripts_ms > 0)
    end
  end)
end
test.run()
