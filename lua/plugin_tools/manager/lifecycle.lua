local M = {}

---@param manager plugin_tools.Manager
function M.register(manager)
  require("plugin_tools.requirements").prepare(manager)
  if manager.options.commands then
    manager.unregister = require("plugin_tools.commands").register(manager)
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
  if manager.clear_keys then
    manager.clear_keys()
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
