local test = require("base_tools.test")
for _, script in ipairs({ "docs_checks", "docs_checks_test", "runner_checks" }) do
  test.it(script, function()
    local result = vim.system({ "python3", "-B", "tests/" .. script .. ".py" }, { text = true }):wait(90000)
    assert(result.code == 0, result.stdout .. result.stderr)
  end)
end
test.it("every contents link and registered action has a help target", function(t)
  local root = t:tempdir()
  vim.fn.mkdir(root .. "/doc")
  local lines = vim.fn.readfile("doc/plugin-tools.txt")
  vim.fn.writefile(lines, root .. "/doc/plugin-tools.txt")
  vim.cmd.helptags(root .. "/doc")
  vim.opt.rtp:prepend(root)
  local function jump(tag)
    vim.cmd.help(tag)
    assert(vim.api.nvim_get_current_line():find("*" .. tag .. "*", 1, true), tag)
    vim.cmd.helpclose()
  end
  for _, line in ipairs(lines) do
    if line:find("*plugin-tools-quickstart*", 1, true) then
      break
    end
    local tag = line:match("|(plugin%-tools%-[^|]+)|")
    if tag then
      jump(tag)
    end
  end
  local tools = require("plugin_tools")
  tools.setup()
  jump(":PluginTools")
  for _, action in ipairs(vim.fn.getcompletion("PluginTools ", "cmdline")) do
    if action ~= "menu" then
      jump(":PluginTools-" .. action)
    end
  end
  assert(tools.dispose())
end)
test.run()
