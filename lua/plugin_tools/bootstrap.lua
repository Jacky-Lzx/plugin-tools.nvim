local M = {}
local uv = vim.uv

function M.fail(message)
  error("plugin-tools: " .. message, 0)
end

function M.check(ok, message)
  if not ok then
    M.fail(message)
  end
  return ok
end

function M.path(path)
  M.check(type(path) == "string" and path ~= "", "expected a nonempty path")
  local normalized = vim.fs.normalize(path)
  if not normalized:match("^/") and not normalized:match("^%a:/") then
    normalized = vim.fs.normalize(uv.cwd() .. "/" .. normalized)
  end
  return normalized
end

function M.git_source(source, url_format)
  if source and source:match("^[%w_.-]+/[%w_.-]+$") then
    return (url_format or "https://github.com/%s.git"):format(source)
  elseif source and (source:match("^[./~$]") or source:match("^%a:[/\\]")) then
    return M.path(source)
  end
  return source
end

function M.exists(path)
  return uv.fs_stat(path) ~= nil
end

function M.directory(path)
  local stat = uv.fs_stat(path)
  return stat and stat.type == "directory" or false
end

-- Shared by standalone bootstrap (via dofile) and ordinary package resolution.
function M.dev_directory(id, dev)
  M.check(type(dev) == "table" and type(dev.path) == "string", id .. ": dev.path is required")
  local candidate = M.path(dev.path) .. "/" .. id
  if M.directory(candidate) then
    return candidate
  end
  M.check(dev.fallback ~= false, id .. ": development directory missing: " .. candidate)
end

function M.read_json(path, default)
  local file = io.open(path, "rb")
  if not file then
    M.check(not uv.fs_lstat(path), "cannot read " .. path)
    return default
  end
  local data = file:read("*a")
  file:close()
  local ok, value = pcall(vim.json.decode, data)
  M.check(ok and type(value) == "table", "invalid JSON in " .. path)
  return value
end

function M.lock_data(lockfile)
  local data = M.read_json(lockfile, { version = 1, plugins = {} })
  M.check(data.version == 1 and type(data.plugins) == "table", "unsupported lockfile " .. lockfile)
  for id, entry in pairs(data.plugins) do
    M.check(
      type(id) == "string"
        and type(entry) == "table"
        and type(entry.source) == "string"
        and type(entry.commit) == "string"
        and entry.commit:match("^%x+$")
        and #entry.commit == 40,
      "invalid lockfile entry " .. tostring(id)
    )
  end
  return data
end

function M.revision(git, checkout, id, ref)
  M.check(not ref:match("^-"), id .. ": version cannot begin with '-' ")
  -- Git clone stores remote branches under refs/remotes/origin; prefer an
  -- explicit branch/tag and only then accept a commit-ish.
  if ref ~= "HEAD" and not (#ref == 40 and ref:match("^%x+$")) and not ref:match("^refs/") then
    local branch = "refs/remotes/origin/" .. ref
    local refs = git(checkout, "for-each-ref", "--format=%(refname)", branch, "refs/tags/" .. ref)
    if vim.list_contains(vim.split(refs, "\n", { plain = true }), branch) then
      ref = branch
    end
  end
  return git(checkout, "rev-parse", "--verify", ref .. "^{commit}")
end

-- vim.opt.runtimepath:get() splits escaped commas as well. Parse the raw
-- option so plugin directories may contain commas without losing entries.
function M.runtime_paths()
  local raw = vim.o.runtimepath
  if not raw:find("\\", 1, true) then
    return vim.split(raw, ",", { plain = true })
  end
  local paths, chars, i = {}, {}, 1
  while i <= #raw do
    local char = raw:sub(i, i)
    if char == "\\" and i < #raw then
      i = i + 1
      chars[#chars + 1] = raw:sub(i, i)
    elseif char == "," then
      paths[#paths + 1], chars = table.concat(chars), {}
    else
      chars[#chars + 1] = char
    end
    i = i + 1
  end
  paths[#paths + 1] = table.concat(chars)
  return paths
end

return M
