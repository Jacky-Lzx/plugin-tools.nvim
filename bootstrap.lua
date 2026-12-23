-- Standalone entry point: usable from a temporary clone before any module loads.
local M = {}
local id = "plugin-tools.nvim"
local checkout = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))

local function prepend(path)
  vim.o.runtimepath = vim.fn.escape(path, ",\\") .. "," .. vim.o.runtimepath
end

local function prepare(options)
  assert(dofile(checkout .. "/lua/plugin_tools/requirements.lua").editor())
  assert(options == nil or type(options) == "table", "plugin-tools: bootstrap expects a table")
  for name in pairs(package.loaded) do
    assert(
      name ~= "plugin_tools" and not name:match("^plugin_tools%."),
      "plugin-tools: bootstrap must run before loading plugin_tools"
    )
  end

  local opts = vim.deepcopy(options or {})
  local self_spec = opts.self == nil and {} or opts.self
  assert(type(self_spec) == "table", "plugin-tools: self expects a table")
  for key in pairs(self_spec) do
    assert(
      key == "source" or key == "version" or key == "dev" or key == "dir",
      "plugin-tools: unknown self option " .. tostring(key)
    )
  end

  opts.self = nil
  local U = dofile(checkout .. "/lua/plugin_tools/util.lua")
  U.check(self_spec.dev == nil or type(self_spec.dev) == "boolean", "self.dev must be boolean")
  opts.root = U.path(opts.root or (vim.fn.stdpath("data") .. "/plugin-tools"))
  local source = self_spec.source
  local external
  if self_spec.dir ~= nil then
    U.check(not self_spec.dev and source == nil and self_spec.version == nil, "self.dir requires a local checkout only")
    external = U.path(self_spec.dir)
  else
    source = source == nil and "Jacky-Lzx/plugin-tools.nvim" or source
    external = self_spec.dev and U.dev_directory(id, opts.dev)
  end
  local target = external or (opts.root .. "/" .. id)
  if external then
    U.check(U.exists(target .. "/lua/plugin_tools/init.lua"), "invalid local manager: " .. target)
  end

  local function reserved(specs)
    for _, spec in ipairs(specs) do
      assert(spec.id ~= id, "plugin-tools: bootstrap reserves the id " .. id)
      reserved(spec.children or {})
    end
  end

  opts.specs = opts.specs or {}
  reserved(opts.specs)

  table.insert(opts.specs, 1, {
    id = id,
    source = source,
    dir = self_spec.dir,
    version = self_spec.version,
    dev = self_spec.dev or false,
    config = false,
  })

  local runtimepath = vim.o.runtimepath
  local installing = not external and not vim.uv.fs_lstat(target)

  -- Use the seed only to install; no seed module or runtime path survives setup.
  if installing then
    prepend(checkout)
    local ok, err = pcall(function()
      local manager = require("plugin_tools").new(opts)
      local task = manager:install({ ids = opts.auto_install == false and { id } or nil })

      local result, failure
      repeat
        result, failure = task:wait()
      until task.done
      assert(result, failure)
    end)

    vim.o.runtimepath = runtimepath
    for name in pairs(package.loaded) do
      if name == "plugin_tools" or name:match("^plugin_tools%.") then
        package.loaded[name] = nil
      end
    end

    if vim.loader then
      vim.loader.reset(checkout)
    end

    if not ok then
      error(err, 0)
    end

    assert(
      vim.uv.fs_stat(target .. "/bootstrap.lua"),
      "plugin-tools: installed revision lacks bootstrap.lua; select a bootstrap-compatible revision"
    )
  end

  local stat = external and vim.uv.fs_stat(target) or vim.uv.fs_lstat(target)
  assert(stat and stat.type == "directory", "plugin-tools: refusing non-directory self package " .. target)

  -- The selected checkout supplies every module used by the running manager.
  prepend(target)
  if installing and vim.loader and vim.loader.enabled then
    -- The seed still exists until the init.lua loader removes it. Refresh the
    -- cached runtime paths even if the old path still resolves this module.
    vim.loader.find("plugin_tools", { all = true })
  end

  return opts
end

---Prepare the manager for package operations without starting plugin features.
---@param options? plugin_tools.BootstrapOptions
---@return plugin_tools.Manager
function M.new(options)
  local opts = prepare(options)
  return require("plugin_tools").new(opts)
end

---Load the selected checkout before any plugin_tools module is required.
---@param options? plugin_tools.BootstrapOptions
---@return plugin_tools.Manager
function M.setup(options)
  local opts = prepare(options)
  return require("plugin_tools").setup(opts)
end

return M
