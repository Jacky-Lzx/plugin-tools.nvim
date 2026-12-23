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

  local version, reason = dependency.check("base_tools", "^0.1.33")
  if not version then
    return nil, "base-tools.nvim " .. reason
  end

  return version
end

return M
