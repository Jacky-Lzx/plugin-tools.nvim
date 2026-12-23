-- Standalone entry point: usable from a temporary clone before any module loads.
local M = {}
local id = "plugin-tools.nvim"
local checkout = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))

local function prepend(path)
  vim.o.runtimepath = vim.fn.escape(path, ",\\") .. "," .. vim.o.runtimepath
end

local base_id = "base-tools.nvim"
local U = dofile(checkout .. "/lua/plugin_tools/bootstrap.lua")

-- Only the base package's location is needed before normal config resolution.
local function base_package(opts)
  local spec, selected, disabled = {}, false, false
  for _, item in ipairs(opts.specs) do
    if item.id == base_id then
      if type(item.enabled) == "function" then
        item.enabled = item.enabled()
      end
      if item.enabled == false then
        disabled = true
      else
        selected = selected or not item.optional
        for _, key in ipairs({ "dev", "dir", "source", "version" }) do
          if item[key] ~= nil then
            U.check(spec[key] == nil or spec[key] == item[key], base_id .. ": conflicting " .. key)
            spec[key] = item[key]
          end
        end
      end
    end
  end
  if not selected then
    U.check(not disabled, "required dependency " .. base_id .. " is disabled")
    spec = {}
  end
  local dir = spec.dev and U.dev_directory(base_id, opts.dev) or spec.dir and U.path(spec.dir)
  return {
    id = base_id,
    dir = dir or opts.root .. "/" .. base_id,
    managed = not dir,
    implicit = not selected,
    source = U.git_source(spec.source, opts.url_format),
    version = spec.version,
  }
end

-- The temporary checkout supplies config and package APIs during installation.
-- The transaction clones it locally, retaining the original remote and lock entry.
local function clone_base(base, opts, dir)
  if base.implicit then
    for _, dep in ipairs(U.read_json(checkout .. "/plugin-tools.json").dependencies) do
      if dep.id == base_id then
        base.source = U.git_source(dep.source, opts.url_format)
      end
    end
  end
  local lock = U.lock_data(U.path(opts.lockfile or (vim.fn.stdpath("config") .. "/plugin-tools-lock.json")))
  local entry = lock.plugins[base_id]
  U.check(
    base.source and (not entry or entry.source == base.source),
    base_id .. ": missing source or lockfile source differs from spec"
  )
  local function git(cwd, ...)
    local result = vim
      .system({ "git", ... }, { cwd = cwd, text = true, env = { GIT_TERMINAL_PROMPT = "0" } })
      :wait(opts.git_timeout or 120000)
    U.check(result.code == 0, base_id .. ": git failed: " .. (result.stderr or ""))
    return vim.trim(result.stdout or "")
  end
  git(nil, "clone", "--quiet", "--no-checkout", "--", base.source, dir)
  local commit = U.revision(git, dir, base_id, entry and entry.commit or base.version or "HEAD")
  git(dir, "checkout", "--quiet", "--detach", commit)
  return { id = base_id, dir = dir, source = base.source, commit = commit }
end

local function install(opts, installing, base, temporary)
  local seed = temporary and clone_base(base, opts, temporary)
  prepend(seed and seed.dir or base.dir)
  prepend(checkout)
  local manager = require("plugin_tools").new(opts)
  local ids
  if not installing then
    ids = { base_id }
  elseif opts.auto_install == false then
    ids = { id }
  end
  local task = require("plugin_tools.operations").run(manager, "install", { ids = ids }, seed)
  local result, failure
  repeat
    result, failure = task:wait()
  until task.done
  assert(result, failure)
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
  local stat = external and vim.uv.fs_stat(target) or vim.uv.fs_lstat(target)
  local installing = not external and not stat
  U.check(installing or (stat and stat.type == "directory"), "refusing non-directory self package " .. target)
  local base = base_package(opts)
  local temporary = base.managed and not vim.uv.fs_lstat(base.dir) and vim.fn.tempname() or nil
  if installing or temporary then
    local loaded = vim.tbl_extend("force", {}, package.loaded)
    local ok, err = pcall(install, opts, installing, base, temporary)
    vim.o.runtimepath = runtimepath
    for name in pairs(package.loaded) do
      if
        name == "plugin_tools"
        or name:match("^plugin_tools%.")
        or (temporary and (name == "base_tools" or name:match("^base_tools%.")) and not loaded[name])
      then
        package.loaded[name] = nil
      end
    end
    if vim.loader then
      vim.loader.reset(checkout)
      if temporary then
        vim.loader.reset(temporary)
      end
    end
    if temporary then
      vim.fn.delete(temporary, "rf")
    end
    if not ok then
      error(err, 0)
    end
  end
  if installing then
    assert(
      vim.uv.fs_stat(target .. "/bootstrap.lua"),
      "plugin-tools: installed revision lacks bootstrap.lua; select a bootstrap-compatible revision"
    )
  end

  -- The selected checkout supplies every module used by the running manager.
  if not vim.list_contains(U.runtime_paths(), base.dir) then
    prepend(base.dir)
  end
  prepend(target)
  if (installing or temporary) and vim.loader and vim.loader.enabled then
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
