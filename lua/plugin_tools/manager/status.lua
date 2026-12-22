local U = require("plugin_tools.util")
local M = {}

---@param self plugin_tools.Manager
---@param id string
---@return boolean
function M.has(self, id)
  local state = self.states[id]
  return state ~= nil and state.phase ~= "missing"
end

---@param self plugin_tools.Manager
---@param opts? plugin_tools.StatusOptions
---@return plugin_tools.Status[]
function M.status(self, opts)
  local out = {}
  for _, id in ipairs(self.graph.order) do
    local n = self.graph.nodes[id]
    local parents = vim.tbl_keys(n.parents)
    table.sort(parents)
    out[#out + 1] = {
      id = id,
      package = n.owner,
      dir = n.dir,
      managed = n.package.managed,
      parents = parents,
      root = n.roots,
      state = vim.deepcopy(self.states[id]),
    }
  end
  if opts and opts.include_inactive then
    local ids = vim.tbl_keys(self.graph.inactive)
    table.sort(ids)
    for _, id in ipairs(ids) do
      out[#out + 1] = vim.deepcopy(self.graph.inactive[id])
    end
  end
  return out
end

---@param self plugin_tools.Manager
---@param id string
---@return plugin_tools.Explanation
function M.explain(self, id)
  local n = self.graph.nodes[id]
  if not n and self.graph.inactive[id] then
    return vim.deepcopy(self.graph.inactive[id])
  end
  U.check(n, "unknown plugin " .. tostring(id))
  local users = {}
  for _, other in ipairs(self.graph.order) do
    if self.graph.nodes[other].dependencies[id] ~= nil then
      users[#users + 1] = other
    end
  end
  local parents = vim.tbl_keys(n.parents)
  table.sort(parents)
  return {
    id = id,
    package = n.owner,
    dir = n.dir,
    source = n.package.source,
    managed = n.package.managed,
    root = n.roots,
    parents = parents,
    referenced_by = users,
    dependencies = vim.deepcopy(n.dependencies),
    after = vim.deepcopy(n.after),
    start = n.start,
    mount = n.mount,
    ft = vim.deepcopy(n.ft),
    opts = vim.deepcopy(n.opts),
    declarations = vim.deepcopy(n.declarations),
    option_history = vim.deepcopy(n.option_history),
    state = vim.deepcopy(self.states[id]),
  }
end

return M
