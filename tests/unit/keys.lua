local test = require("base_tools.test")
local tools = require("plugin_tools")
test.it("first mapped key runs once, further keys remain usable and replacements survive", function(t)
  local calls = 0
  local m = tools
    .new({
      specs = {
        {
          id = "keys",
          dir = t:tempdir(),
          keys = {
            {
              "gzp",
              function()
                calls = calls + 1
              end,
              mode = { "n", "x" },
            },
          },
        },
      },
    })
    :start()
  assert(m.states.keys.phase == "registered")
  vim.cmd("normal gzpgzp")
  assert(calls == 2 and m.states.keys.count == 1 and m.states.keys.trigger.lhs == "gzp")
  vim.keymap.set("n", "gzp", "abc")
  m:dispose()
  assert(vim.fn.maparg("gzp", "n") == "abc" and vim.fn.maparg("gzp", "x") == "")
  vim.keymap.del("n", "gzp")
end)
test.it("external mappings preserve arguments and multiple returns", function(t)
  local m = tools.new({ specs = { { id = "ext", dir = t:tempdir(), mount = "on-demand" } } }):start()
  local cb = m:lazy("ext", function(...)
    return ...
  end)
  local a, b = cb(1, 2)
  assert(a == 1 and b == 2 and m.states.ext.count == 1)
  m:dispose()
  assert(not pcall(cb))
end)
test.it("lazy key registration refuses an existing mapping without replacing it", function(t)
  vim.keymap.set("n", "gzp", "abc")
  local m = tools.new({ specs = { { id = "busy", dir = t:tempdir(), keys = { { "gzp", function() end } } } } })
  assert(not pcall(m.start, m))
  m:dispose()
  assert(vim.fn.maparg("gzp", "n") == "abc")
  vim.keymap.del("n", "gzp")
end)
test.run()
