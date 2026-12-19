local M = {}
local sequence = 0

---@param manager plugin_tools.Manager
function M.register(manager)
  require("plugin_tools.requirements").prepare(manager)
  if manager.options.commands then
    manager.unregister = require("plugin_tools.commands").register(manager)
  end
end

---@param manager plugin_tools.Manager
function M.watch(manager)
  local waiting, count = {}, 0
  for _, id in ipairs(manager.graph.activation_order) do
    local n, state = manager.graph.nodes[id], manager.states[id]
    if #n.ft > 0 and state.phase ~= "ready" and state.phase ~= "missing" then
      waiting[id], count = true, count + 1
    end
  end
  if count == 0 then
    return
  end
  sequence = sequence + 1
  ---@type integer?
  local group = vim.api.nvim_create_augroup("PluginToolsFiletypes" .. sequence, { clear = true })
  manager.stop_watching = function()
    if group then
      vim.api.nvim_del_augroup_by_id(group)
      group = nil
    end
  end
  local function activate(buf)
    if not group or not vim.api.nvim_buf_is_valid(buf) then
      return
    end
    local ft = vim.bo[buf].filetype
    if ft == "" then
      return
    end
    for _, id in ipairs(manager.graph.activation_order) do
      local state = manager.states[id]
      if waiting[id] and state.phase ~= "initializing" then
        if state.phase == "ready" or state.phase == "failed" then
          waiting[id], count = nil, count - 1
        elseif manager.graph.nodes[id].ft_set[ft] then
          waiting[id], count = nil, count - 1
          manager:activate(id, { kind = "filetype", filetype = ft })
        end
      end
    end
    if count == 0 then
      manager.stop_watching()
    end
  end
  vim.api.nvim_create_autocmd("FileType", {
    group = group,
    callback = function(ev)
      activate(ev.buf)
    end,
  })
  -- setup() can also run after the first FileType, or on an existing session.
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) then
      activate(buf)
    end
  end
end

-- Installed plugin scripts and their runtime paths belong to the session.
function M.dispose(manager)
  if manager.disposed then
    return true
  end
  if manager.operation or manager.starting or #manager.stack > 0 then
    return nil, "Wait for startup or the active package operation to finish"
  end
  if manager.unregister then
    manager.unregister()
  end
  if manager.stop_watching then
    manager.stop_watching()
  end
  if manager._profile then
    manager._profile:finish("disposed")
  end
  if manager.runtime and manager.runtime.guard_group then
    vim.api.nvim_del_augroup_by_id(manager.runtime.guard_group)
    manager.runtime.guard_group = nil
  end
  if package.loaded["plugin_tools.ui"] then
    require("plugin_tools.ui").close(manager)
  end
  manager.disposed, manager.started = true, false
  return true
end

return M
