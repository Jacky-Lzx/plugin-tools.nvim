local test = require("base_tools.test")
local base = vim.json.decode(vim.env.BASE_TEST_PATHS)[1]
local function terminal(name, script, option)
  test.it(name, function()
    local result = vim
      .system({ "python3", "tests/" .. script .. ".py", option }, { text = true, env = { BASE_TOOLS_PATH = base } })
      :wait(120000)
    assert(result.code == 0, result.stdout .. result.stderr)
  end)
end
terminal("native startup", "startup")
terminal("first installation", "startup", "--auto-install")
terminal("optional packages", "optional_startup")
terminal("deferred packages", "deferred_startup")
terminal("panel input and progress", "panel_tui")
test.run()
