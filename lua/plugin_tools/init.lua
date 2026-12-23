---@class plugin_tools.API
---@field version string
---@field dispose fun(): boolean?, string?
---@field start fun(): plugin_tools.Manager
---@field has fun(id: string): boolean
---@field mount fun(id: string, cause?: plugin_tools.Trigger): plugin_tools.Manager
---@field activate fun(id: string, cause?: plugin_tools.Trigger): plugin_tools.Manager
---@field use fun(id: string, cause?: plugin_tools.Trigger): any
---@field status fun(opts?: plugin_tools.StatusOptions): plugin_tools.Status[]
---@field profile fun(): plugin_tools.Profile
---@field diagnostics fun(): plugin_tools.Diagnostic[]
---@field open fun(opts?: plugin_tools.OpenOptions): table
---@field explain fun(id: string): plugin_tools.Explanation
---@field install fun(opts?: plugin_tools.OperationOptions): plugin_tools.Task Install absent managed packages at locked revisions.
---@field update fun(opts?: plugin_tools.OperationOptions): plugin_tools.Task Stage and publish source revisions, or apply a reviewed plan.
---@field restore fun(opts?: plugin_tools.OperationOptions): plugin_tools.Task Restore selected packages to locked revisions.
---@field freeze fun(opts?: plugin_tools.OperationOptions): plugin_tools.Task Record current clean checkout revisions in the lockfile.
---@field clean fun(opts?: plugin_tools.OperationOptions): plugin_tools.Task Preview unused managed packages; dry_run=false removes them.
---@field plan fun(opts?: plugin_tools.OperationOptions): plugin_tools.Task Preview exact update revisions, builds and Git changes.
---@field recover fun(opts?: plugin_tools.OperationOptions): plugin_tools.Task Preview an interrupted transaction; dry_run=false applies recovery.
local M = {}
M.version = require("plugin_tools.version")
local current

---Create an isolated manager; call :start() when packages should be mounted.
---@param opts? plugin_tools.Options
---@return plugin_tools.Manager
function M.new(opts)
  return require("plugin_tools.manager").new(opts)
end

---Configure the default manager once, register its command and start it.
---@param opts? plugin_tools.Options
---@return plugin_tools.Manager
function M.setup(opts)
  assert(opts == nil or type(opts) == "table", "plugin-tools.nvim: setup expects a table")
  assert(not current or current.disposed, "plugin-tools: setup() may only be called once; dispose() first or use new()")

  local manager = M.new(opts)
  require("plugin_tools.manager.lifecycle").register(manager)

  -- Keep diagnostics and repair operations available after a startup failure.
  current = manager
  manager:start()

  return manager
end

---Release the default manager without unloading third-party plugins.
---@return boolean? success
---@return string? error
function M.dispose()
  if current then
    local ok, err = current:dispose()
    if not ok then
      return nil, err
    end
    current = nil
  end
  return true
end

for _, method in ipairs({
  "start",
  "has",
  "activate",
  "mount",
  "use",
  "status",
  "profile",
  "diagnostics",
  "open",
  "explain",
  "install",
  "update",
  "restore",
  "freeze",
  "clean",
  "plan",
  "recover",
}) do
  M[method] = function(...)
    assert(current and not current.disposed, "plugin-tools: call setup() first, or use new()")
    return current[method](current, ...)
  end
end

return M
