local test = require("base_tools.test")
local plugin = require("plugin_tools")

test.it("resolves each manager once with base_tools before startup", function()
  local manager = plugin.new({ profile = false })
  assert(package.loaded["plugin_tools.config"] and package.loaded["base_tools.config"])
  local before = manager.options
  manager:start()
  assert(manager.options == before)
  local other = plugin.new()
  other:start()
  assert(other.options.profile and not manager.options.profile)
  assert(other.options.specs ~= manager.options.specs)
end)

test.it("base_tools.config preserves defaults, overrides and nested caller data", function()
  local resolver = require("plugin_tools.config")
  local opts = {
    root = "packages",
    lockfile = "lock.json",
    url_format = "mirror/%s",
    auto_install = false,
    strict = false,
    commands = false,
    profile = false,
    concurrency = 2,
    git_timeout = 100,
    dev = { path = "dev", fallback = false },
    specs = { { id = "example", opts = { nested = true }, config = function() end } },
  }
  local resolved = resolver.resolve(opts)
  assert(vim.deep_equal(opts, resolved))
  resolved.dev.path = "changed"
  resolved.specs[1].opts.nested = false
  assert(opts.dev.path == "dev" and opts.specs[1].opts.nested)
  local defaults = resolver.resolve()
  defaults.specs[1] = { id = "other" }
  assert(vim.tbl_isempty(resolver.resolve().specs))
end)

test.it("rejects invalid fields at manager creation", function()
  for _, opts in ipairs({
    { auto_instal = true },
    { profile = 0 },
    { git_timeout = 1.5 },
    { lockfile = "" },
    { specs = { invalid = true } },
    { dev = {} },
    { dev = { path = "dev", fallback = 1 } },
  }) do
    local ok, err = pcall(plugin.new, opts)
    assert(not ok and tostring(err):find(vim.tbl_keys(opts)[1], 1, true), vim.inspect(opts))
  end
end)

test.run()
