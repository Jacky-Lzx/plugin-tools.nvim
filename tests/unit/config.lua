local test = require("base_tools.test")
local plugin = require("plugin_tools")

test.it("loads the runtime resolver only after a standalone manager starts", function()
  local manager = plugin.new({ profile = false })
  assert(not package.loaded["plugin_tools.config"])
  local before = manager.options
  manager:start()
  assert(package.loaded["plugin_tools.config"] and package.loaded["base_tools.config"])
  assert(manager.options ~= before and vim.deep_equal(manager.options, before))
  local other = plugin.new()
  other:start()
  assert(other.options.profile and not manager.options.profile)
  assert(other.options.specs ~= manager.options.specs)
end)

test.it("both resolvers preserve defaults, overrides and nested caller data", function()
  local bootstrap = require("plugin_tools.config.bootstrap")
  local runtime = require("plugin_tools.config")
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
  assert(vim.deep_equal(bootstrap.resolve(), runtime.resolve()))
  for _, resolver in ipairs({ bootstrap, runtime }) do
    local resolved = resolver.resolve(opts)
    assert(vim.deep_equal(opts, resolved))
    resolved.dev.path = "changed"
    resolved.specs[1].opts.nested = false
    assert(opts.dev.path == "dev" and opts.specs[1].opts.nested)
    local defaults = resolver.resolve()
    defaults.specs[1] = {}
    assert(vim.tbl_isempty(resolver.resolve().specs))
  end
end)

test.it("rejects invalid fields consistently before installation and at startup", function()
  local bootstrap = require("plugin_tools.config.bootstrap")
  local runtime = require("plugin_tools.config")
  for _, opts in ipairs({
    { auto_instal = true },
    { profile = 0 },
    { git_timeout = 1.5 },
    { lockfile = "" },
    { specs = { invalid = true } },
    { dev = {} },
    { dev = { path = "dev", fallback = 1 } },
  }) do
    for _, resolver in ipairs({ bootstrap, runtime }) do
      local ok, err = pcall(resolver.resolve, opts)
      assert(not ok and tostring(err):find(vim.tbl_keys(opts)[1], 1, true), vim.inspect(opts))
    end
  end
end)

test.run()
