local U = require("plugin_tools.util")
local uv = vim.uv
local M = { filename = "plugin-tools.json", size_limit = 65536 }

function M.decode(data, label)
  local ok, value = pcall(vim.json.decode, data)
  U.check(ok and type(value) == "table" and not vim.islist(value), "expected a JSON object in " .. label)
  for key in pairs(value) do
    U.check(key == "dependencies", label .. ": unknown field " .. key)
  end
  if value.dependencies == nil then
    return {}
  end
  U.check(vim.islist(value.dependencies), label .. ": dependencies must be an array")
  for _, dep in ipairs(value.dependencies) do
    U.check(type(dep) == "table" and not vim.islist(dep), label .. ": expected a dependency object")
    for key in pairs(dep) do
      U.check(key == "id" or key == "source", label .. ": unknown dependency field " .. key)
    end
    U.check(type(dep.id) == "string" and dep.id:match("^[%w][%w_.-]*$"), label .. ": invalid dependency id")
    local source = dep.source
    U.check(
      type(source) == "string"
        and not source:find("[%c%s]")
        and (
          source:match("^[%w][%w_.-]*/[%w][%w_.-]*$")
          or source:match("^https://[%w%[][^/]*/.+")
          or source:match("^ssh://[%w%[][^/]*/.+")
        ),
      label .. ": invalid source for dependency " .. dep.id .. " (expected owner/repo or an HTTPS/SSH URL)"
    )
  end
  return value.dependencies
end

-- A fixed path check for each reachable package. Missing files incur no open.
function M.read(package)
  local path = package.dir .. "/" .. M.filename
  local stat, err, code = uv.fs_lstat(path)
  if not stat then
    U.check(code == "ENOENT" or code == "ENOTDIR", "cannot inspect " .. path .. ": " .. tostring(err))
    return {}
  end
  U.check(stat.type == "file" and stat.size <= M.size_limit, "expected a regular manifest up to 64 KiB: " .. path)
  local file = U.check(io.open(path, "rb"), "cannot read " .. path)
  local data = file:read(M.size_limit + 1) or ""
  file:close()
  U.check(#data <= M.size_limit, "manifest exceeds 64 KiB: " .. path)
  return M.decode(data, path)
end

-- Read the exact Git blob, including during a preview with no worktree checkout.
function M.at_revision(git, checkout, id, revision)
  local listing = git(checkout, "ls-tree", "-l", revision, "--", M.filename)
  if listing == "" then
    return {}
  end
  local label = id .. "@" .. revision .. ":" .. M.filename
  local mode, size = listing:match("^(%d+) blob %x+%s+(%d+)\t")
  U.check(
    (mode == "100644" or mode == "100755") and tonumber(size) <= M.size_limit,
    "expected a regular manifest up to 64 KiB: " .. label
  )
  return M.decode(git(checkout, "show", revision .. ":" .. M.filename), label)
end

-- Walk requirements in batches so operations can inspect target commits with
-- the same worker pool they use to stage checkouts. Startup reads local files.
function M.discover(base, inspect, seeds)
  local requirements, implicit, added, seen = {}, {}, {}, {}
  local batch = {}
  local function enqueue(package, next_batch)
    if not seen[package.id] then
      seen[package.id] = true
      next_batch[#next_batch + 1] = package
    end
  end
  if seeds then
    for _, package in ipairs(seeds) do
      if not base.packages[package.id] then
        implicit[package.id] = package
        added[#added + 1] = package
      end
      enqueue(package, batch)
    end
  else
    for _, id in ipairs(base.package_order) do
      enqueue(base.packages[id], batch)
    end
  end
  while #batch > 0 do
    local manifests, next_batch = inspect(batch), {}
    for _, package in ipairs(batch) do
      for _, dep in ipairs(manifests[package.id]) do
        local id, explicit = dep.id, base.nodes[dep.id]
        local target = explicit and explicit.package or implicit[id]
        if not explicit then
          U.check(not base.disabled[id], package.id .. ": required dependency " .. id .. " is disabled")
          local source = U.git_source(dep.source, base.url_format)
          if target then
            U.check(
              target.source == source,
              id
                .. ": conflicting dependency sources in "
                .. target.required_by
                .. " and "
                .. package.id
                .. "; declare an explicit source or dir"
            )
          else
            target =
              { id = id, dir = base.root .. "/" .. id, source = source, managed = true, required_by = package.id }
            implicit[id], added[#added + 1] = target, target
          end
        end
        local deps = requirements[package.id] or {}
        requirements[package.id], deps[id] = deps, false
        enqueue(target, next_batch)
      end
    end
    batch = next_batch
  end
  return { requirements = requirements, added = added }
end

function M.inspect_checkouts(batch)
  local manifests = {}
  for _, package in ipairs(batch) do
    manifests[package.id] = M.read(package)
  end
  return manifests
end

return M
