local test = require("base_tools.test")
local requirements = require("plugin_tools.requirements")

test.it("reports unsupported editors before loading dependencies", function()
  local has = vim.fn.has
  vim.fn.has = function()
    return 0
  end
  local version, err = requirements.check()
  vim.fn.has = has
  assert(not version and err:find("0.13", 1, true))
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
  package.loaded["base_tools.version"] = "0.1.1"
  local ok, err = pcall(require("plugin_tools").setup)
  package.loaded["base_tools.version"] = nil
  assert(not ok and err:find("0.1.28", 1, true))
end)
test.run()
