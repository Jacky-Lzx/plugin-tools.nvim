local user_command = require("base_tools.user_command")
local context = require("plugin_tools.context")
local M = {}
local registry = user_command.new({ context = context })

local function get_ids(args)
  return #args > 0 and args or nil
end

local function run_operation(manager, action, opts)
  local show_panel = action == "plan" or action == "recover"
  opts.on_complete = function(result, err)
    if manager.disposed then
      return
    end
    local title = "PluginTools " .. action
    if err then
      context:error(err, { title = title, filetype = "text", compact = true })
    elseif show_panel then
      manager:open()
    else
      context:inspect(result, { title = title })
    end
  end

  local task = manager[action](manager, opts)
  if show_panel then
    manager:open()
  elseif package.loaded["plugin_tools.ui"] then
    require("plugin_tools.ui").track(manager, task)
  end
end

---@param manager plugin_tools.Manager
---@return fun() unregister
function M.register(manager)
  local actions = {}

  local function add(name, label, handler, nargs, complete)
    local function run(args)
      if not manager.disposed then
        handler(args and vim.list_slice(args.fargs, 2) or {})
      end
    end
    actions[#actions + 1] = {
      name = name,
      nargs = nargs or 0,
      complete = complete,
      run = run,
      menu = { label = label, run = nargs ~= 1 and run or nil },
    }
  end

  local function complete_plugins()
    local ids = vim.list_slice(manager.graph.order)
    vim.list_extend(ids, vim.tbl_keys(manager.graph.inactive))
    table.sort(ids)
    return ids
  end

  -- Package actions accept an arbitrary number of IDs.
  local ids = setmetatable({}, {
    __index = function()
      return function()
        return manager.checkout_graph.order
      end
    end,
  })

  local function add_view(name, label)
    add(name, label, function()
      manager:open({ mode = name })
    end)
  end

  local function add_package(name, label)
    add(name, label, function(args)
      run_operation(manager, name, { ids = get_ids(args) })
    end, "*", ids)
  end

  local function add_preview(name, label)
    add(name, label, function(args)
      assert(not args[1] or args[1] == "--apply", "usage: PluginTools " .. name .. " [--apply]")
      run_operation(manager, name, { dry_run = args[1] ~= "--apply" })
    end, "?", { { "--apply" } })
  end

  add_view("status", "Show plugin status")
  add_view("profile", "Show startup profile")
  add_view("log", "Show operation log")

  add("explain", "Explain a plugin…", function(args)
    manager:open({ id = args[1] })
  end, 1, { complete_plugins })

  add_package("install", "Install missing packages")
  add_package("plan", "Preview updates")

  add("apply", "Apply reviewed plan", function()
    assert(manager.last_plan, "run PluginTools plan first; apply takes no arguments")
    run_operation(manager, "update", { plan = manager.last_plan })
  end)

  add_package("update", "Update packages")
  add_package("restore", "Restore locked revisions")

  add("rebuild", "Rebuild locked revisions", function(args)
    run_operation(manager, "restore", { ids = get_ids(args), rebuild = true })
  end, "*", ids)

  add_package("freeze", "Record installed revisions")
  add_preview("clean", "Preview unused packages")
  add_preview("recover", "Preview recovery")

  add("cancel", "Cancel current operation", function()
    if not manager.operation or not manager.operation:cancel() then
      context:info("No cancellable operation")
    end
  end)

  return registry.create_group("PluginTools", {
    default = "menu",
    menu = true,
    actions = actions,
    on_unknown = function(args)
      error("plugin-tools: unknown action " .. args.fargs[1])
    end,
  }, { desc = "Manage plugin-tools packages" })
end

return M
