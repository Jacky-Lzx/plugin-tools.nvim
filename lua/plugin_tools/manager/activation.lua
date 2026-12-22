local U = require("plugin_tools.util")
local M = {}

local context_options = setmetatable({}, { __mode = "k" })
local context_meta = {
  __index = function(ctx, key)
    if key == "opts" then
      local options = vim.deepcopy(context_options[ctx])
      context_options[ctx] = nil
      rawset(ctx, key, options)
      return options
    end
  end,
}

---@param self plugin_tools.Manager
---@return plugin_tools.Context
local function context(self, n)
  local ctx = {
    id = n.id,
    dir = n.dir,
    trigger = vim.deepcopy(self.states[n.id].trigger),
    has = function(id)
      U.check(n.dependencies[id] ~= nil, n.id .. ": undeclared dependency " .. id)
      return self:has(id)
    end,
    use = function(id)
      U.check(n.dependencies[id] ~= nil, n.id .. ": undeclared dependency " .. id)
      return self:use(id, { kind = "dependency", parent = n.id, action = "use" })
    end,
    mount = function(id)
      U.check(n.dependencies[id] ~= nil, n.id .. ": undeclared dependency " .. id)
      return self:mount(id, { kind = "dependency", parent = n.id, action = "mount" })
    end,
    activate = function(id)
      U.check(n.dependencies[id] ~= nil, n.id .. ": undeclared dependency " .. id)
      return self:activate(id, { kind = "dependency", parent = n.id, action = "activate" })
    end,
  }
  if not next(n.opts) then
    ctx.opts = {}
    return ctx
  end
  context_options[ctx] = n.opts
  return setmetatable(ctx, context_meta)
end

local function trigger(manager, id, cause)
  cause = vim.deepcopy(cause or { kind = "explicit" })
  local parent = cause.parent and manager.states[cause.parent]
  local previous = parent and parent.trigger
  cause.chain = vim.deepcopy(previous and previous.chain or (cause.parent and { cause.parent } or {}))
  cause.chain[#cause.chain + 1] = id
  local reason = cause.kind == "dependency" and ("ctx." .. cause.action .. " from " .. cause.parent)
    or cause.kind == "after" and ("after prerequisite of " .. cause.parent)
    or cause.kind == "filetype" and ("FileType " .. cause.filetype)
    or cause.kind == "key" and ("Key " .. cause.lhs)
    or cause.kind == "command" and (":" .. cause.command)
    or cause.kind == "event" and (cause.event .. " " .. (cause.match or ""))
    or cause.kind == "file" and ("File " .. cause.path)
    or cause.kind
  return cause, reason
end

---@param self plugin_tools.Manager
---@param id string
---@param cause? plugin_tools.Trigger
---@return plugin_tools.Manager
function M.mount(self, id, cause)
  U.check(self.started, "call start() before mounting")
  local runtime = assert(self.runtime)
  local ok, err = pcall(runtime.mount, runtime, id)
  if not ok then
    local state = self.states[id]
    if state and state.phase ~= "missing" then
      state.phase, state.error = "failed", err
    end
    error(err, 0)
  end
  local state = self.states[id]
  if not state.mount_trigger then
    state.mount_trigger, state.mount_reason = trigger(self, id, cause or state.trigger)
    state.mount_reason = cause and state.mount_reason or state.reason or "explicit mount"
  end
  return self
end

---@param self plugin_tools.Manager
---@param id string
---@param cause? plugin_tools.Trigger
---@return plugin_tools.Manager
function M.activate(self, id, cause)
  U.check(self.started, "call start() before activation")
  local n, state = self.graph.nodes[id], self.states[id]
  U.check(n, "unknown plugin " .. tostring(id))
  if state.phase == "ready" then
    return self
  end
  U.check(state.phase ~= "missing", id .. ": plugin directory is missing")
  U.check(state.phase ~= "initializing", "activation cycle: " .. table.concat(self.stack, " -> ") .. " -> " .. id)
  U.check(state.phase ~= "failed", id .. ": previous initialization failed: " .. tostring(state.error))
  state.trigger, state.reason = trigger(self, id, cause)
  state.phase, self.stack[#self.stack + 1] = "initializing", id
  local frame = self._profile and self._profile:begin("config", id)
  local ok, err = xpcall(function()
    if self.release_trigger then
      self.release_trigger(id)
    end
    for _, before in ipairs(n.after) do
      self:activate(before, { kind = "after", parent = id })
    end
    self:mount(id)
    if n.config then
      n.config(context(self, n))
    elseif n.config ~= false and n.main then
      local module = require(n.main)
      U.check(
        type(module) == "table" and type(module.setup) == "function",
        id .. ": main has no setup(); supply config or config=false"
      )
      module.setup(vim.deepcopy(n.opts))
    end
  end, debug.traceback)
  self.stack[#self.stack] = nil
  if frame then
    self._profile:leave(frame)
  end
  state.phase, state.error = ok and "ready" or "failed", not ok and err or nil
  if not ok then
    U.fail(id .. ": initialization failed: " .. err)
  end
  state.count = state.count + 1
  return self
end

---@param self plugin_tools.Manager
---@param id string
---@param callback function
---@param lhs? string
---@return function
function M.lazy(self, id, callback, lhs)
  U.check(self.graph.nodes[id] ~= nil, "unknown plugin " .. tostring(id))
  U.check(type(callback) == "function", "lazy requires a callback")
  return function(...)
    self:activate(id, lhs and { kind = "key", lhs = lhs } or { kind = "callback" })
    return callback(...)
  end
end

---@param self plugin_tools.Manager
---@param id string
---@param cause? plugin_tools.Trigger
---@return any
function M.use(self, id, cause)
  self:activate(id, cause)
  local n = self.graph.nodes[id]
  U.check(n.main, id .. ": use() requires a main module")
  return require(n.main)
end

return M
