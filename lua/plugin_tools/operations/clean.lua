local U = require("plugin_tools.util")
local uv = vim.uv
local M = {}
local owned = require("plugin_tools.operations.packages").owned

local function find_unused(root, checkout_graph, lock, git)
  local unused = {}
  local scan = uv.fs_scandir(root)
  while scan do
    local name, kind = uv.fs_scandir_next(scan)
    if not name then
      break
    end
    if kind == "directory" and not name:match("^%.") and not checkout_graph.packages[name] then
      local dir = root .. "/" .. name
      local marker = U.read_json(dir .. "/.git/plugin-tools-owner.json", {})
      if marker.id == name and type(marker.source) == "string" then
        local p = { id = name, dir = dir, source = marker.source }
        owned(p)
        U.check(git(dir, "status", "--porcelain", "--untracked-files=normal") == "", "local modifications in " .. dir)
        local entry = lock.plugins[name]
        U.check(
          (not entry or entry.source == marker.source)
            and (entry and entry.commit or marker.commit) == git(dir, "rev-parse", "HEAD"),
          name .. ": checkout differs from recorded revision; preserve local commits before cleaning"
        )
        unused[#unused + 1] = p
      end
    end
  end
  table.sort(unused, function(a, b)
    return a.id < b.id
  end)
  return unused
end

function M.run(runner, checkout_graph, lock, opts)
  local task, transaction = runner.task, runner.transaction
  local root, git = runner.root, runner.git
  local swaps = transaction.data.swaps
  U.check(not opts.ids, "clean operates on the complete graph; ids are not supported")
  local unused = find_unused(root, checkout_graph, lock, git)
  task:select(unused)
  task:seal()
  if opts.dry_run == false then
    for _, p in ipairs(unused) do
      runner.worker_ids[coroutine.running()] = p.id
      task:emit("removing", p.id)
      local temp = assert(uv.fs_mkdtemp(root .. "/.stage-clean-XXXXXX"))
      runner.staging[#runner.staging + 1] = temp
      transaction:stage(temp)
      local backup = temp .. "/previous"
      swaps[#swaps + 1] = {
        id = p.id,
        source = p.source,
        dir = p.dir,
        backup = backup,
        before_commit = git(p.dir, "rev-parse", "HEAD"),
        clean = true,
      }
      transaction:phase("publishing")
      U.check(uv.fs_rename(p.dir, backup), "cannot remove " .. p.dir)
      lock.plugins[p.id] = nil
    end
    transaction:target(lock)
    U.write_json(transaction.manager.lockfile, lock)
  end
  transaction:phase("committed")
  for _, p in ipairs(unused) do
    task:complete(p.id, opts.dry_run == false and "removed" or "previewed")
  end
  return {
    action = "clean",
    dry_run = opts.dry_run ~= false,
    packages = vim.tbl_map(function(p)
      return p.id
    end, unused),
  }
end

return M
