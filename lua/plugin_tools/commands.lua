local user_command = require("base_tools.user_command")
local context = require("plugin_tools.context")
local M = {}
local registry = user_command.new({ context = context })

function M.run(manager, args)
  local action = args[1]
  if action == "status" or action == "log" or action == "profile" then
    manager:open({ mode = action })
  elseif action == "cancel" then
    assert(#args == 1, "usage: PluginTools cancel")
    if not manager.operation or not manager.operation:cancel() then
      context:notify("No cancellable operation", vim.log.levels.INFO)
    end
  elseif action == "explain" then
    assert(args[2], "usage: PluginTools explain {id}")
    manager:open({ id = args[2] })
  else
    local plan, rebuild
    if action == "rebuild" then
      action, rebuild = "restore", true
    end
    if action == "apply" then
      assert(#args == 1 and manager.last_plan, "run PluginTools plan first; apply takes no arguments")
      action, plan = "update", manager.last_plan
    end
    assert(
      vim.list_contains({ "install", "update", "restore", "freeze", "clean", "plan", "recover" }, action),
      "plugin-tools: unknown action " .. action
    )
    local ids = #args > 1 and vim.list_slice(args, 2) or nil
    local dry_run
    if action == "clean" or action == "recover" then
      assert(not args[2] or (#args == 2 and args[2] == "--apply"), "usage: PluginTools " .. action .. " [--apply]")
      dry_run, ids = args[2] ~= "--apply", nil
    end
    local task = manager[action](manager, {
      ids = ids,
      dry_run = dry_run,
      plan = plan,
      rebuild = rebuild,
      on_complete = function(result, err)
        if manager.disposed then
          return
        end
        if not err and (action == "plan" or action == "recover") then
          manager:open()
          return
        end
        context:notify(
          err or vim.inspect(result),
          err and vim.log.levels.ERROR or vim.log.levels.INFO,
          { title = "PluginTools " .. action, filetype = err and "text" or "lua" }
        )
      end,
    })
    if action == "plan" or action == "recover" then
      manager:open()
    elseif package.loaded["plugin_tools.ui"] then
      require("plugin_tools.ui").track(manager, task)
    end
  end
end

---@param manager plugin_tools.Manager
---@return fun() unregister
function M.register(manager)
  local actions = {}
  local function add(name, label, nargs, complete)
    local function run(args)
      if not manager.disposed then
        M.run(manager, args and args.fargs or { name })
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
