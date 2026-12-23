local U = require("plugin_tools.util")
local Declarations = require("plugin_tools.graph.declarations")

local M = {}

function M.resolve(nodes, order, opts)
  local packages, package_order = {}, {}
  local root = U.path(opts.root or (vim.fn.stdpath("data") .. "/plugin-tools"))
  for _, id in ipairs(order) do
    local n = nodes[id]
    Declarations.validate(n)
    if n.owner == id then
      U.check(n.source or n.dir, id .. ": a top-level package needs source or dir")
      U.check(not n.path, id .. ": path belongs on same-package children")
      local dir, managed = n.dir and U.path(n.dir) or (root .. "/" .. id), n.dir == nil
      if n.dev then
        local candidate = U.dev_directory(id, opts.dev)
        if candidate then
          dir, managed = candidate, false
        end
      end
      local source = U.git_source(n.source, opts.url_format)
      n.package = { id = id, dir = dir, source = source, managed = managed, version = n.version, build = n.build }
      packages[id], package_order[#package_order + 1] = n.package, id
    end
  end
  for _, id in ipairs(order) do
    local n = nodes[id]
    local package = packages[n.owner]
    U.check(package, id .. ": missing package owner " .. n.owner)
    n.package = package
    if n.owner ~= id then
      U.check(not n.mount, id .. ": mount belongs on the package owner")
      U.check(not n.version and not n.dev and not n.build, id .. ": version/dev/build belong on the package owner")
    end
    if n.path then
      local normalized = vim.fs.normalize(n.path)
      U.check(
        not normalized:match("^/")
          and not normalized:match("^%.%.$")
          and not normalized:match("^%.%./")
          and not normalized:match("^%a:"),
        id .. ": path must stay inside its package"
      )
      n.path = normalized
    end
    n.mount = nodes[n.owner].mount or "startup"
    n.dir = package.dir .. (n.path and ("/" .. n.path) or "")
  end
  return packages, package_order, root
end

return M
