local test = require("base_tools.test")
local requirements = require("plugin_tools.requirements")

test.it("reports unsupported editors before loading dependencies", function(t)
  t:stub(vim.fn, "has", function()
    return 0
  end)
  local version, err = requirements.check()
  assert(not version and err and err:find("0.13", 1, true))
end)

test.it("health explains unavailable dependencies without setup", function()
  local rtp, health = vim.o.runtimepath, vim.health
  local message
  vim.o.runtimepath = vim.fn.getcwd()
  vim.health = {
    start = function() end,
    error = function(err)
      message = err
    end,
  }
  require("plugin_tools.health").check()
  vim.o.runtimepath, vim.health = rtp, health
  assert(message:find("base-tools.nvim", 1, true))
end)

test.it("rejects incompatible versions", function()
  package.loaded["base_tools.version"] = "0.1.31"
  local ok, err = pcall(require("plugin_tools").setup)
  package.loaded["base_tools.version"] = nil
  assert(not ok and tostring(err):find("0.1.32", 1, true))
end)
test.run()
