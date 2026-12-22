local user_command = require("base_tools.user_command")
local context = require("plugin_tools.context")
local M = {}
local registry = user_command.new({ context = context })

local function get_ids(args)
  return #args > 1 and vim.list_slice(args, 2) or nil
end

local function parse_dry_run(args)
  assert(not args[2] or args[2] == "--apply", "usage: PluginTools " .. args[1] .. " [--apply]")
  return args[2] ~= "--apply"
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

local handlers = {}

function handlers.status(manager)
  manager:open({ mode = "status" })
end

function handlers.profile(manager)
  manager:open({ mode = "profile" })
end

function handlers.log(manager)
  manager:open({ mode = "log" })
end

function handlers.explain(manager, args)
  manager:open({ id = args[2] })
end

function handlers.install(manager, args)
  run_operation(manager, "install", { ids = get_ids(args) })
end

function handlers.plan(manager, args)
  run_operation(manager, "plan", { ids = get_ids(args) })
end

function handlers.apply(manager)
  assert(manager.last_plan, "run PluginTools plan first; apply takes no arguments")
  run_operation(manager, "update", { plan = manager.last_plan })
end

function handlers.update(manager, args)
  run_operation(manager, "update", { ids = get_ids(args) })
end

function handlers.restore(manager, args)
  run_operation(manager, "restore", { ids = get_ids(args) })
end

function handlers.rebuild(manager, args)
  run_operation(manager, "restore", { ids = get_ids(args), rebuild = true })
end

function handlers.freeze(manager, args)
  run_operation(manager, "freeze", { ids = get_ids(args) })
end

function handlers.clean(manager, args)
  run_operation(manager, "clean", { dry_run = parse_dry_run(args) })
end

function handlers.recover(manager, args)
  run_operation(manager, "recover", { dry_run = parse_dry_run(args) })
end

function handlers.cancel(manager)
  if not manager.operation or not manager.operation:cancel() then
    context:info("No cancellable operation")
  end
end

---@param manager plugin_tools.Manager
---@return fun() unregister
function M.register(manager)
  local actions = {}
  local function add(name, label, nargs, complete)
    local handler = assert(handlers[name])
    local function run(args)
      if not manager.disposed then
        handler(manager, args and args.fargs or { name })
      end
    end
    actions[#actions + 1] = {
      name = name,
      nargs = nargs,
      complete = complete,
      run = run,
      menu = { label = label, run = nargs ~= 1 and run or nil },
    }
  end
  add("status", "Show plugin status", 0)
  add("profile", "Show startup profile", 0)
  add("log", "Show operation log", 0)
  add("explain", "Explain a plugin…", 1, {
    function()
      local ids = vim.list_slice(manager.graph.order)
      vim.list_extend(ids, vim.tbl_keys(manager.graph.inactive))
      table.sort(ids)
      return ids
    end,
  })
  -- Package actions accept an arbitrary number of IDs.
  local ids = setmetatable({}, {
    __index = function()
      return function()
        return manager.checkout_graph.order
      end
    end,
  })
  add("install", "Install missing packages", "*", ids)
  add("plan", "Preview updates", "*", ids)
  add("apply", "Apply reviewed plan", 0)
  add("update", "Update packages", "*", ids)
  add("restore", "Restore locked revisions", "*", ids)
  add("rebuild", "Rebuild locked revisions", "*", ids)
  add("freeze", "Record installed revisions", "*", ids)
  add("clean", "Preview unused packages", "?", { { "--apply" } })
  add("recover", "Preview recovery", "?", { { "--apply" } })
  add("cancel", "Cancel current operation", 0)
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
