local U = require("plugin_tools.util")
local Declarations = require("plugin_tools.graph.declarations")
local Packages = require("plugin_tools.graph.packages")

local M = {}

---@class plugin_tools.Graph
---@field root string
---@field nodes table<string, table>
---@field order string[]
---@field activation_order? string[]
---@field packages table<string, table>
---@field package_order string[]
---@field disabled table<string, boolean>
---@field inactive table<string, plugin_tools.Explanation>
---@field url_format? string

---@return plugin_tools.Graph
function M.prepare(specs, opts)
  opts = opts or {}
  local graph = Declarations.resolve(specs)
  graph.packages, graph.package_order, graph.root = Packages.resolve(graph.nodes, graph.order, opts)
  graph.url_format = opts.url_format
  return graph
end

function M.compose(base, discovery)
  local graph = vim.tbl_extend("force", {}, base)
  if discovery and next(discovery.requirements) then
    graph.nodes = vim.tbl_extend("force", {}, base.nodes)
    graph.packages = vim.tbl_extend("force", {}, base.packages)
    graph.inactive = vim.tbl_extend("force", {}, base.inactive)
    graph.order = vim.list_slice(base.order)
    graph.package_order = vim.list_slice(base.package_order)
    for _, package in ipairs(discovery.added) do
      local id = package.id
      graph.packages[id] = package
      graph.package_order[#graph.package_order + 1] = id
      graph.order[#graph.order + 1] = id
      graph.inactive[id] = nil
      graph.nodes[id] = {
        id = id,
        owner = id,
        dir = package.dir,
        package = package,
        mount = "startup",
        start = false,
        roots = true,
        parents = {},
        dependencies = {},
        after = {},
        ft = {},
        opts = {},
        option_history = {},
        declarations = {
          {
            origin = package.required_by .. "/plugin-tools.json",
            position = "dependencies[" .. id .. "]",
            index = 1,
            enabled = true,
            optional = false,
            selection = "selected",
            fields = { "source" },
          },
        },
      }
    end
    for id, deps in pairs(discovery.requirements) do
      local node = graph.nodes[id]
      graph.nodes[id] =
        vim.tbl_extend("force", node, { dependencies = vim.tbl_extend("force", node.dependencies, deps) })
    end
  end

  local nodes = graph.nodes
  for _, id in ipairs(graph.order) do
    for dep, optional in pairs(nodes[id].dependencies) do
      local inactive = graph.inactive[dep]
      U.check(
        optional or nodes[dep],
        id
          .. ": required dependency "
          .. dep
          .. (base.disabled[dep] and " is disabled" or inactive and " is optional and not selected" or " is undeclared")
      )
    end
  end

  -- Only explicit initialization constraints are edges in this graph.
  local sorted, visiting, visited, stack = {}, {}, {}, {}
  local function visit(id)
    U.check(nodes[id], "after references undeclared or disabled plugin " .. id)
    U.check(not visiting[id], "initialization cycle: " .. table.concat(stack, " -> ") .. " -> " .. id)
    if visited[id] then
      return
    end
    visiting[id], stack[#stack + 1] = true, id
    for _, before in ipairs(nodes[id].after) do
      visit(before)
    end
    stack[#stack], visiting[id], visited[id] = nil, nil, true
    sorted[#sorted + 1] = id
  end
  for _, id in ipairs(graph.order) do
    visit(id)
  end
  graph.activation_order = sorted
  return graph
end

function M.resolve(specs, opts)
  return M.compose(M.prepare(specs, opts))
end

return M
