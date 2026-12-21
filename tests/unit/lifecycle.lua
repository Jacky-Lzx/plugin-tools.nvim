local test = require("base_tools.test")
local tools = require("plugin_tools")

test.it("disposal removes only the retiring manager's filetype handlers", function(t)
  local calls = 0
  local function start()
    return tools
      .new({
        specs = {
          {
            id = "probe",
            dir = t:tempdir(),
            ft = { "plugin_tools_probe" },
            start = false,
            config = function()
              calls = calls + 1
            end,
          },
        },
      })
      :start()
  end
  local first, other = start(), start()
  assert(first:dispose() and first:dispose())
  vim.bo.filetype = "plugin_tools_probe"
  assert(calls == 1 and other.states.probe.phase == "ready")
  assert(other:dispose())
end)

test.it("startup cannot dispose a manager inside its own configuration callback", function(t)
  local manager
  manager = tools.new({
    specs = {
      {
        id = "probe",
        dir = t:tempdir(),
        config = function()
          local ok, err = manager:dispose()
          assert(not ok and err and err:find("startup"))
        end,
      },
    },
  })
  manager:start()
  assert(manager:dispose())
end)
test.it("explicit activation retires the last filetype subscription", function(t)
  local m = tools.new({ specs = { { id = "probe", dir = t:tempdir(), ft = { "later" } } } }):start()
  assert(m.stop_watching)
  m:activate("probe")
  assert(not m.stop_watching and not m.release_trigger)
  assert(m:dispose())
end)
test.run()
