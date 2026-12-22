local M = {}

function M.editor()
  if vim.fn.has("nvim-0.13") == 0 then
    return nil, "Neovim 0.13+ is required"
  end
  return true
end

---@return string? version
---@return string? error
function M.check()
  local ok, err = M.editor()
  if not ok then
    return nil, err
  end
  local loaded, dependency = pcall(require, "base_tools.dependency")
  if not loaded then
    return nil, "Could not load base-tools.nvim. " .. tostring(dependency)
  end
  local version, reason = dependency.check("base_tools", "^0.1.32")
  if not version then
    return nil, "base-tools.nvim " .. reason
  end
  return version
end

-- A manager may supply its own dependency through a manifest or a dev spec.
-- Package installation must work before any base-tools module can be loaded.
---@param manager plugin_tools.Manager
function M.prepare(manager)
  if manager.dependency_version then
    return
  end
  local previous = vim.o.runtimepath
  local base = manager.graph.packages["base-tools.nvim"]
  if base then
    if base.managed and manager.options.auto_install and not vim.uv.fs_lstat(base.dir) then
      local task = manager:install({ ids = { base.id } })
      local result, err
      repeat
        result, err = task:wait()
      until task.done
      assert(result, err)
    end
    if
      vim.uv.fs_stat(base.dir .. "/lua/base_tools/dependency.lua")
      and not vim.list_contains(require("plugin_tools.util").runtime_paths(), base.dir)
    then
      vim.o.runtimepath = vim.fn.escape(base.dir, ",\\") .. "," .. vim.o.runtimepath
    end
  end
  local version, err = M.check()
  if not version then
    if vim.o.runtimepath ~= previous then
      vim.o.runtimepath = previous
    end
    error("plugin-tools.nvim: " .. err, 0)
  end
  manager.dependency_version = version
end

return M
