local U = require("plugin_tools.util")
local Graph = require("plugin_tools.graph")
local Manifests = require("plugin_tools.graph.manifests")
local owned = require("plugin_tools.operations.packages").owned
local M = {}

function M.components(graph, task, packages)
  local components = {}
  for _, id in ipairs(graph.order) do
    local owner = graph.nodes[id].owner
    components[owner] = components[owner] or {}
    table.insert(components[owner], id)
  end
  for _, package in ipairs(packages) do
    task.items[package.id].components = components[package.id] or { package.id }
  end
end

function M.stage(manager, runner, checkout, requested, all, action, lock)
  local base, task, reviewed = manager.declared_graph, runner.task, runner.reviewed
  local selected, staged, packages, results = {}, {}, {}, {}
  for _, package in ipairs(requested) do
    selected[package.id] = true
  end

  local function inspect(batch)
    local pending, manifests = {}, {}
    for _, package in ipairs(batch) do
      if package.managed and (all or selected[package.id] or action == "restore" or not U.directory(package.dir)) then
        U.check(
          not reviewed or reviewed.entries[package.id],
          package.id .. ": dependency selection changed since preview; create a new plan"
        )
        pending[#pending + 1] = package
        packages[#packages + 1] = package
      else
        if package.managed then
          owned(package)
        end
        manifests[package.id] = Manifests.read(package)
      end
    end
    if #pending > 0 then
      task:select(packages)
      M.components(manager.checkout_graph, task, pending)
      for _, result in
        ipairs(runner.map(pending, function(package)
          local keep_locked = not selected[package.id] and not U.directory(package.dir)
          return checkout(package, action, lock, keep_locked)
        end))
      do
        local id = result.package.id
        results[#results + 1], staged[id], manifests[id] = result, result, result.manifest
      end
    end
    return manifests
  end

  local discovery
  if all then
    discovery = Manifests.discover(base, inspect)
  else
    -- Discover the selected subgraph from its target revisions first. During
    -- the final walk the rest of the graph still uses installed revisions.
    Manifests.discover(base, inspect, requested)
    discovery = Manifests.discover(base, function(batch)
      local manifests = {}
      for _, package in ipairs(batch) do
        local result = staged[package.id]
        U.check(
          not result or result.package.source == package.source,
          package.id .. ": dependency source changed during resolution"
        )
        manifests[package.id] = result and result.manifest or Manifests.read(package)
      end
      return manifests
    end)
  end
  U.check(not reviewed or #reviewed.ids == #results, "dependency selection changed since preview; create a new plan")
  return results, packages, Graph.compose(base, discovery)
end

return M
