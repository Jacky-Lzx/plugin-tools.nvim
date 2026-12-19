local H = dofile("tests/helpers.lua")
local Tools = require("plugin_tools")
local U = require("plugin_tools.util")
local original_rtp = vim.o.runtimepath

local function repo(id)
  return H.repo("remotes/" .. id)
end

local function manifest(dir, ...)
  local dependencies = {}
  for _, id in ipairs({ ... }) do
    dependencies[#dependencies + 1] = { id = id, source = "remotes/" .. id }
  end
  U.write_json(dir .. "/plugin-tools.json", { dependencies = dependencies })
  return H.commit(dir, "declare dependencies")
end

local function options(name, ...)
  return {
    root = H.root .. "/" .. name .. "-packages",
    lockfile = H.root .. "/" .. name .. "-lock.json",
    url_format = H.root .. "/%s",
    specs = { ... },
  }
end

H.case("first startup installs shared and cyclic requirements before configuration", function(t)
  local app, extra, backend, bridge = repo("app"), repo("extra"), repo("backend"), repo("bridge")
  manifest(app, "backend", "bridge")
  manifest(extra, "backend")
  H.write(
    backend .. "/lua/manifest_backend.lua",
    "return { value = 42, setup = function() error('unexpected setup') end }"
  )
  manifest(backend, "bridge")
  manifest(bridge, "backend")
  local calls = 0
  local opts = options("startup", {
    id = "app",
    source = app,
    config = function(ctx)
      assert(ctx.has("backend") and ctx.has("bridge"))
      assert(package.loaded.manifest_backend == nil)
      H.eq(require("manifest_backend").value, 42)
      calls = calls + 1
    end,
  }, { id = "extra", source = extra })
  local manager = Tools.new(opts):start()
  H.eq(manager.last_operation.result.packages, { "app", "extra", "backend", "bridge" })
  H.eq(manager.states.backend.phase, "mounted")
  H.eq(manager.states.backend.count, 0)
  H.eq(manager:explain("backend").referenced_by, { "app", "extra", "bridge" })
  H.eq(manager:explain("backend").declarations[1].origin, "app/plugin-tools.json")
  H.eq(vim.tbl_count(U.read_json(opts.lockfile).plugins), 4)
  H.eq(calls, 1)
  vim.o.runtimepath, package.loaded.manifest_backend = original_rtp, nil

  local open = io.open
  local system_stub = t:stub(vim, "system", function()
    error("unexpected process during ready startup")
  end)
  local open_stub = t:stub(io, "open", function(path, ...)
    assert(path ~= opts.lockfile, "unexpected startup lockfile read")
    return open(path, ...)
  end)
  local fresh = Tools.new(opts):start()
  system_stub:restore()
  open_stub:restore()
  H.eq(fresh.last_operation, nil)
  H.eq(calls, 2)
  vim.o.runtimepath, package.loaded.manifest_backend = original_rtp, nil

  H.write(opts.root .. "/app/local-note", "keep this checkout")
  H.eq(vim.fn.delete(opts.root .. "/backend", "rf"), 0)
  local repaired = Tools.new(opts):start()
  H.eq(repaired.last_operation.result.packages, { "backend" })
  H.eq(vim.fn.readfile(opts.root .. "/app/local-note"), { "keep this checkout" })
  vim.o.runtimepath, package.loaded.manifest_backend = original_rtp, nil
end)

H.case("preview and apply pin new dependencies, and restore resolves locked manifests", function()
  local app, dep, leaf = repo("planned-app"), repo("planned-dep"), repo("planned-leaf")
  local opts = options("plan", { id = "app", source = app })
  local manager = Tools.new(opts):start()
  local dep_commit = manifest(dep, "planned-leaf")
  local app_commit = manifest(app, "planned-dep")
  local plan = H.wait(manager:plan({ ids = { "app" } }))
  H.eq(plan.packages, { "app", "planned-dep", "planned-leaf" })
  H.eq(plan.details[2].before_commit, nil)
  H.eq(plan.details[2].after_commit, dep_commit)
  H.eq(vim.uv.fs_stat(opts.root .. "/planned-dep"), nil)
  local view = manager:open()
  local panel = table.concat(vim.api.nvim_buf_get_lines(view.buf, 0, -1, false), "\n")
  assert(panel:find("Dependency planned-dep", 1, true) and panel:find("Dependency planned-leaf", 1, true))
  vim.api.nvim_win_close(view.win, true)
  H.eq(vim.fn.delete(dep .. "/plugin-tools.json"), 0)
  H.commit(dep, "remove leaf dependency")
  H.eq(vim.fn.delete(app .. "/plugin-tools.json"), 0)
  H.commit(app, "remove all dependencies")

  local report = H.wait(manager:update({ plan = plan }))
  H.eq(report.restart_required, true)
  H.eq(manager:has("planned-dep"), false)
  H.eq(H.wait(manager:clean()).packages, {})
  local lock = U.read_json(opts.lockfile)
  H.eq(lock.plugins.app.commit, app_commit)
  H.eq(lock.plugins["planned-dep"].commit, dep_commit)
  H.eq(lock.plugins["planned-leaf"].commit, H.git(leaf, "rev-parse", "HEAD"))

  local restored_opts = options("restore", opts.specs[1])
  U.write_json(restored_opts.lockfile, lock)
  local restored = Tools.new(restored_opts)
  H.eq(H.wait(restored:restore({ ids = { "app" } })).packages, { "app", "planned-dep", "planned-leaf" })
  H.eq(restored.graph.nodes.app.dependencies["planned-dep"], false)
  H.eq(H.git(restored_opts.root .. "/planned-dep", "rev-parse", "HEAD"), dep_commit)

  H.eq(H.wait(manager:update()).packages, { "app" })
  H.eq(H.wait(manager:clean()).packages, { "planned-dep", "planned-leaf" })
  H.eq(H.wait(manager:clean({ dry_run = false })).packages, { "planned-dep", "planned-leaf" })
  H.eq(vim.uv.fs_stat(opts.root .. "/planned-dep"), nil)
  H.eq(vim.tbl_count(U.read_json(opts.lockfile).plugins), 1)
  vim.o.runtimepath = original_rtp
end)

H.case("explicit declarations win over manifest sources and may disable a requirement", function()
  local a, b, local_dep = repo("explicit-a"), repo("explicit-b"), repo("local-dep")
  manifest(a, "shared")
  U.write_json(b .. "/plugin-tools.json", { dependencies = { { id = "shared", source = "remotes/other" } } })
  H.commit(b, "declare a different source")
  local a_spec, b_spec = { id = "a", source = a }, { id = "b", source = b }
  local conflicting = Tools.new(options("conflict", a_spec, b_spec))
  H.wait(conflicting:install(), "shared: conflicting dependency sources in a and b")
  H.eq(vim.uv.fs_stat(conflicting.lockfile), nil)
  local disabled = Tools.new(options("disabled", a_spec, { id = "shared", enabled = false }))
  H.wait(disabled:install(), "a: required dependency shared is disabled")
  H.eq(vim.uv.fs_stat(disabled.graph.packages.a.dir), nil)
  local explicit = Tools.new(options("override", a_spec, b_spec, { id = "shared", dir = local_dep, start = false }))
  H.eq(H.wait(explicit:install()).packages, { "a", "b" })
  H.eq(explicit.graph.packages.shared.dir, local_dep)
  H.eq(explicit.graph.nodes.a.dependencies.shared, false)
  H.eq(explicit.graph.nodes.b.dependencies.shared, false)
end)

H.case("failed discovery rolls back the managed set and can be retried", function()
  local app = repo("missing-app")
  manifest(app, "missing-dep")
  local opts = options("missing", { id = "app", source = app })
  opts.auto_install = false
  local manager = Tools.new(opts)
  H.raises(function()
    manager:start()
  end, "missing plugin directories")
  H.wait(manager:install(), "missing-dep")
  H.eq(vim.uv.fs_stat(opts.root .. "/app"), nil)
  H.eq(vim.uv.fs_stat(opts.lockfile), nil)
  H.eq(vim.fn.glob(opts.root .. "/.stage-*", false, true), {})
  repo("missing-dep")
  H.eq(H.wait(manager:install()).packages, { "app", "missing-dep" })
  manager:start()
  H.eq(manager.states["missing-dep"].phase, "mounted")
  vim.o.runtimepath = original_rtp
end)

H.case("a targeted update rejects a new source for an installed dependency", function()
  local app = repo("changed-app")
  repo("changed-dep")
  local original = manifest(app, "changed-dep")
  local opts = options("changed", { id = "app", source = app })
  local manager = Tools.new(opts)
  H.wait(manager:install())
  U.write_json(app .. "/plugin-tools.json", { dependencies = { { id = "changed-dep", source = "remotes/other" } } })
  H.commit(app, "change dependency source")
  H.wait(manager:update({ ids = { "app" } }), "ownership/source mismatch")
  H.eq(U.read_json(opts.lockfile).plugins.app.commit, original)
  H.eq(H.git(opts.root .. "/app", "rev-parse", "HEAD"), original)
end)

H.case("manifest validation protects operation publication", function()
  local source = repo("invalid")
  local opts = options("invalid", { id = "invalid", source = source })
  local manager = Tools.new(opts)
  H.wait(manager:install())
  local original = U.read_json(opts.lockfile)
  local path = source .. "/plugin-tools.json"
  H.write(path, '{"dependencies":[{"id":"dep","source":"remotes/dep","build":["example"]}]}')
  H.commit(source, "invalid field")
  H.wait(manager:update(), "unknown dependency field build")
  H.write(path, '{"dependencies":[{"id":"dep","source":"/tmp/dep"}]}')
  H.commit(source, "invalid source")
  H.wait(manager:plan(), "invalid source for dependency dep")
  H.eq(vim.fn.delete(path), 0)
  assert(vim.uv.fs_symlink("target", path))
  H.commit(source, "symlink manifest")
  H.wait(manager:update(), "expected a regular manifest")
  H.eq(U.read_json(opts.lockfile), original)
  local checkout = opts.root .. "/invalid"
  H.eq(H.git(checkout, "rev-parse", "HEAD"), original.plugins.invalid.commit)
  H.git(checkout, "fetch", source, "HEAD")
  H.git(checkout, "checkout", "-q", "--detach", "FETCH_HEAD")
  local repair = Tools.new(opts)
  H.raises(function()
    repair:start()
  end, "expected a regular manifest")
  H.wait(repair:restore({ ids = { "invalid" } }))
  H.eq(H.git(checkout, "rev-parse", "HEAD"), original.plugins.invalid.commit)
  H.eq(repair:start().states.invalid.phase, "ready")
  vim.o.runtimepath = original_rtp
end)

H.finish()
