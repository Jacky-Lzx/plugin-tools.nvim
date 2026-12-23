local U = require("plugin_tools.util")
---@class plugin_tools.Manager
---@field options plugin_tools.Options
---@field declared_graph plugin_tools.Graph
---@field graph plugin_tools.Graph
---@field checkout_graph plugin_tools.Graph
---@field runtime? plugin_tools.Runtime
---@field stack string[]
---@field start_error? string
---@field manifest_error? string
---@field started boolean
---@field starting? boolean
---@field disposed? boolean
---@field dependency_version? string
---@field unregister? fun()
---@field release_trigger? fun(id: string)
---@field clear_keys? fun()
---@field key_cleanup? function[]
---@field stop_watching? fun()
---@field lockfile string
---@field timings plugin_tools.Timings
---@field last_operation? plugin_tools.Task
---@field operation? plugin_tools.Task
---@field last_plan? plugin_tools.OperationReport
---@field install fun(self: plugin_tools.Manager, opts?: plugin_tools.OperationOptions): plugin_tools.Task Install absent managed packages at locked revisions.
---@field update fun(self: plugin_tools.Manager, opts?: plugin_tools.OperationOptions): plugin_tools.Task Stage and publish source revisions, or apply a reviewed plan.
---@field restore fun(self: plugin_tools.Manager, opts?: plugin_tools.OperationOptions): plugin_tools.Task Restore selected packages to locked revisions.
---@field freeze fun(self: plugin_tools.Manager, opts?: plugin_tools.OperationOptions): plugin_tools.Task Record current clean checkout revisions in the lockfile.
---@field clean fun(self: plugin_tools.Manager, opts?: plugin_tools.OperationOptions): plugin_tools.Task Preview unused managed packages; dry_run=false removes them.
---@field plan fun(self: plugin_tools.Manager, opts?: plugin_tools.OperationOptions): plugin_tools.Task Preview exact update revisions, builds and Git changes.
---@field recover fun(self: plugin_tools.Manager, opts?: plugin_tools.OperationOptions): plugin_tools.Task Preview an interrupted transaction; dry_run=false applies recovery.
local Manager = {}
Manager.__index = Manager

---Create an isolated manager without mounting plugins or registering commands.
---@param opts? plugin_tools.Options
---@return plugin_tools.Manager
function Manager.new(opts)
  assert(require("plugin_tools.requirements").editor())
  opts = require("plugin_tools.config.bootstrap").resolve(opts)
  local started = vim.uv.hrtime()
  local self = setmetatable({ options = opts, states = {}, stack = {}, started = false }, Manager)
  local Graph = require("plugin_tools.graph")
  self.declared_graph = Graph.prepare(opts.specs, opts)
  local ok, err = pcall(self._read_checkout_graph, self)
  if not ok then
    -- Keep package operations available if an installed manifest needs repair.
    self:_set_checkout_graph(Graph.compose(self.declared_graph))
    self.manifest_error = err
  end
  self.timings = { resolve_ms = (vim.uv.hrtime() - started) / 1e6 }
  self.lockfile = U.path(opts.lockfile or (vim.fn.stdpath("config") .. "/plugin-tools-lock.json"))
  return self
end

function Manager:_set_checkout_graph(graph)
  self.checkout_graph = graph
  self.manifest_error = nil
  if not self.started then
    local states = {}
    for _, id in ipairs(graph.order) do
      states[id] = self.states[id] or { phase = "registered", count = 0 }
    end
    self.graph, self.states = graph, states
  end
end

function Manager:_read_checkout_graph()
  local Graph = require("plugin_tools.graph")
  local Manifests = require("plugin_tools.graph.manifests")
  local base = self.declared_graph
  self:_set_checkout_graph(Graph.compose(base, Manifests.discover(base, Manifests.inspect_checkouts)))
end

---Check availability without activation.
---@param id string
---@return boolean
function Manager:has(id)
  return require("plugin_tools.manager.status").has(self, id)
end

---Check/install missing packages, mount runtimes and activate startup declarations once.
---@return plugin_tools.Manager
function Manager:start()
  U.check(not self.disposed and not self.starting, "manager is disposed or starting")
  U.check(not self.start_error, "previous startup failed: " .. tostring(self.start_error))
  if self.started then
    return self
  end
  require("plugin_tools.requirements").prepare(self)
  self.options = require("plugin_tools.config").resolve(self.options)
  self.starting = true
  self._start_at = vim.uv.hrtime()
  self.timings.enabled = self.options.profile ~= false
  self._profile = nil
  if self.timings.enabled then
    self._profile = require("plugin_tools.inspect.profile").new(self)
  end
  local ok, err = pcall(function()
    if self.manifest_error then
      self:_read_checkout_graph()
    end
    require("plugin_tools.runtime.startup").run(self)
  end)
  self.starting = false
  self.timings.start_ms = (vim.uv.hrtime() - self._start_at) / 1e6
  if not ok and not self.started then
    self.timings.mount_ms = self.timings.start_ms
  end
  if self._profile then
    self._profile:started(ok)
  end
  if not ok then
    error(err, 0)
  end
  return self
end

---Mount a runtime and its native scripts without calling plugin setup.
---@param id string
---@param cause? plugin_tools.Trigger
---@return plugin_tools.Manager
function Manager:mount(id, cause)
  return require("plugin_tools.manager.activation").mount(self, id, cause)
end

---Initialize a declared plugin once, after its explicit prerequisites.
---@param id string
---@param cause? plugin_tools.Trigger
---@return plugin_tools.Manager
function Manager:activate(id, cause)
  return require("plugin_tools.manager.activation").activate(self, id, cause)
end

---Wrap a callback for an external mapping registry without owning its keys.
---@param id string
---@param callback function
---@param lhs? string
---@return function
function Manager:lazy(id, callback, lhs)
  return require("plugin_tools.manager.activation").lazy(self, id, callback, lhs)
end

---Activate a plugin and return its declared main module.
---@param id string
---@param cause? plugin_tools.Trigger
---@return any
function Manager:use(id, cause)
  return require("plugin_tools.manager.activation").use(self, id, cause)
end

---Return copied plugin state; no Git commands or lockfile reads.
---@param opts? plugin_tools.StatusOptions
---@return plugin_tools.Status[]
function Manager:status(opts)
  return require("plugin_tools.manager.status").status(self, opts)
end

---Return copied startup timings and plugin states.
---@return plugin_tools.Profile
function Manager:profile()
  local timings = vim.deepcopy(self.timings)
  if timings.enabled and not timings.complete and self._start_at then
    timings.total_ms = timings.resolve_ms + (vim.uv.hrtime() - self._start_at) / 1e6
    timings.other_ms = math.max(
      0,
      timings.total_ms
        - timings.resolve_ms
        - (timings.mount_ms or 0)
        - (timings.trigger_ms or 0)
        - timings.config_ms
        - timings.native_ms
    )
  end
  return { timings = timings, plugins = self:status() }
end

---Inspect package/lock/recovery health without modifying checkouts.
---@return plugin_tools.Diagnostic[]
function Manager:diagnostics()
  return require("plugin_tools.inspect.diagnostics").collect(self)
end

---Open or focus the manager panel.
---@param opts? plugin_tools.OpenOptions
---@return table view
function Manager:open(opts)
  U.check(not self.disposed, "manager is disposed")
  return require("plugin_tools.ui").open(self, opts)
end

---Return a copied declaration, dependency and option merge explanation.
---@param id string
---@return plugin_tools.Explanation
function Manager:explain(id)
  return require("plugin_tools.manager.status").explain(self, id)
end

for _, operation in ipairs({ "install", "update", "restore", "freeze", "clean", "plan", "recover" }) do
  Manager[operation] = function(self, opts)
    U.check(not self.disposed, "manager is disposed")
    return require("plugin_tools.operations").run(self, operation, opts or {})
  end
end

---Release resources owned by this manager.
---@return boolean? success
---@return string? error
function Manager:dispose()
  return require("plugin_tools.manager.lifecycle").dispose(self)
end

return Manager
