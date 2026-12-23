local context = require("plugin_tools.context")
local M = {}

function M.register(view)
  local manager = view.manager
  local function map(key, callback, desc)
    -- Keep bindings on the panel buffer even if its window changes buffers.
    require("base_tools.keymap").install("n", key, callback, {
      context = context,
      buffer = view.buf,
      silent = true,
      nowait = true,
      desc = "PluginTools: " .. desc,
    })
  end
  local function close()
    view:close()
  end
  map("q", close, "Close")
  map("<Esc>", close, "Close")
  map("j", function()
    view:move(1)
  end, "Next plugin")
  map("k", function()
    view:move(-1)
  end, "Previous plugin")
  map("?", function()
    if view.mode == "help" then
      view.mode = view.return_mode or "status"
    else
      view.return_mode, view.mode = view.mode, "help"
    end
    view:render()
  end, "Help")
  map("r", function()
    view:attach(manager.last_operation)
  end, "Refresh")
  map("/", function()
    vim.ui.input({ prompt = "Plugin filter: ", default = view.filter }, function(value)
      if value and view:valid() then
        view.filter = value
        view:render()
      end
    end)
  end, "Filter")
  map("<Space>", function()
    local id = view:current()
    if id then
      view.selected[id] = not view.selected[id] or nil
      view:render()
    end
  end, "Select")
  map("<CR>", function()
    local id = view:current()
    if id then
      view.expanded[id] = not view.expanded[id]
      view:render()
    end
  end, "Details")
  map("o", function()
    local id = view:current()
    if id then
      view.expanded[id], view.full[id] = true, not view.full[id]
      view:render()
    end
  end, "Full configuration")
  map("I", function()
    view.include_inactive = not view.include_inactive
    view:render()
  end, "Toggle inactive declarations")
  map("P", function()
    view.mode = view.mode == "profile" and "status" or "profile"
    view:render()
  end, "Startup profile")
  map("t", function()
    if view.mode ~= "profile" then
      view.mode, view.sort = "profile", "time"
    else
      view.sort = view.sort == "name" and "time" or "name"
    end
    view:render()
  end, "Sort profile by time or name")
  map("l", function()
    view.mode = view.mode == "log" and "status" or "log"
    view:render()
  end, "Toggle operation log")
  for key, action in pairs({ u = "update", i = "install", s = "restore", f = "freeze", p = "plan" }) do
    map(key, function()
      view:operate(action)
    end, action)
  end
  map("x", function()
    if manager.operation then
      manager.operation:cancel()
    end
  end, "Cancel active operation")
  map("c", function()
    view:operate("clean")
  end, "Preview cleanup")
  map("a", function()
    if not manager.last_plan then
      context:warn("create a plan with p first")
      return
    end
    view:operate("update", { plan = manager.last_plan })
  end, "Apply reviewed plan")
  map("R", function()
    view:operate("recover")
  end, "Preview crash recovery")
  map("C", function()
    view:operate("clean", { dry_run = false })
  end, "Apply cleanup")
end

return M
