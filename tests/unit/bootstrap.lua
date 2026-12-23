local H = dofile("tests/helpers.lua")
local U = require("plugin_tools.util")
local source = H.repo("manager-source")
local unsupported = H.git(source, "rev-parse", "HEAD")
-- A real standalone repository containing the working tree implementation.
for _, pattern in ipairs({ "lua/**/*.lua", "doc/*.txt", "plugin-tools.json", "bootstrap.lua", ".gitignore" }) do
  for _, file in ipairs(vim.fn.glob(pattern, false, true)) do
    H.write(source .. "/" .. file, table.concat(vim.fn.readfile(file), "\n"))
  end
end
H.write(source .. "/lua/plugin_tools/session_probe.lua", "return { version = 'old' }")
-- Both the seed and the selected entry point may use base-tools at file scope.
local entry = source .. "/lua/plugin_tools/init.lua"
H.write(entry, 'assert(require("base_tools.config").new)\n' .. table.concat(vim.fn.readfile(entry), "\n"))
local checkout = H.base
local mirror = H.root .. "/mirror"
vim.fn.mkdir(mirror .. "/Jacky-Lzx", "p")
-- Exercise the shallow dependency checkout used by the remote test runner.
H.git(mirror, "clone", "-q", "--no-local", "--depth=1", "--", checkout, "Jacky-Lzx/base-tools.nvim")
local initial = H.commit(source, "bootstrap implementation")
local dependency = H.repo("dependency")
H.write(dependency .. "/plugin/native.lua", "_G.bootstrap_native = (_G.bootstrap_native or 0) + 1")
H.commit(dependency, "native startup fixture")
local root, lockfile = H.root .. "/packages, 中文", H.root .. "/lock.json"
local target = root .. "/plugin-tools.nvim"
local original_lock = { version = 1, plugins = { ["plugin-tools.nvim"] = { source = source, commit = initial } } }
U.write_json(lockfile, original_lock)
-- Seed HEAD differs from the locked installation; the installed code must win.
H.write(source .. "/lua/plugin_tools/session_probe.lua", "return { version = 'seed' }")
local latest = H.commit(source, "new seed")

local readme = table.concat(vim.fn.readfile("README.md"), "\n")
local template = assert(readme:match("```lua\n(.-)\n```"))
local function replace(text, before, after)
  local first, last = assert(text:find(before, 1, true))
  return text:sub(1, first - 1) .. after .. text:sub(last + 1)
end
template = replace(template, "https://github.com/Jacky-Lzx/plugin-tools.nvim.git", source)
template = replace(template, "local root =", ("opts.url_format = %q; local root ="):format(mirror .. "/%s"))
local loader = replace(
  template,
  'local opts = require("plugins")',
  ("local opts = { root = %q, lockfile = %q, self = { source = %q }, specs = {{ id = 'dependency', source = %q }} }"):format(
    root,
    lockfile,
    source,
    dependency
  )
)

local function run(body, extra_loader, expected_error, cached)
  local init = H.root .. "/init.lua"
  local probe = H.root .. "/result.json"
  vim.fn.delete(probe)
  H.write(
    init,
    ("local ok, err = pcall(function()\n%s\n%s\nend)\n"):format(extra_loader or loader, body or "")
      .. ("vim.fn.writefile({vim.json.encode({ok = ok, error = tostring(err), seed_exists = _G.bootstrap_seed and vim.uv.fs_stat(_G.bootstrap_seed) ~= nil})}, %q)\n"):format(
        probe
      )
      .. "if not ok then vim.cmd('cquit 1') end\n"
  )
  local result = vim
    .system({
      "nvim",
      "--headless",
      "--cmd",
      "lua vim.loader.enable(" .. tostring(cached ~= false) .. ")",
      "-u",
      init,
      "-i",
      "NONE",
      "+qa!",
    }, { text = true })
    :wait(30000)
  local report = U.read_json(probe, {})
  if expected_error then
    assert(result.code ~= 0 and report.error:find(expected_error, 1, true), vim.inspect({ result, report }))
    assert(report.seed_exists ~= true, "Failed bootstrap left its temporary seed")
  else
    assert(result.code == 0 and report.ok, vim.inspect({ result, report }))
  end
end

H.case("README init loader installs locked self and plugins, discards seed and uses native startup", function()
  run([[
    local U = require('plugin_tools.util')
    assert(manager.graph.packages['plugin-tools.nvim'].managed)
    assert(manager.graph.packages['base-tools.nvim'].managed)
    assert(require("base_tools.version") == manager.dependency_version)
    assert(debug.getinfo(require("base_tools.config").new, "S").source == "@" .. root .. "/base-tools.nvim/lua/base_tools/config.lua")
    assert(manager.graph.packages['plugin-tools.nvim'].version == nil)
    assert(require('plugin_tools.session_probe').version == 'old', 'Seed version leaked')
    assert(debug.getinfo(require('plugin_tools').setup, 'S').source == '@' .. path .. '/lua/plugin_tools/init.lua')
    assert(seed and not vim.uv.fs_stat(seed), 'Seed was not removed')
    for _, runtime in ipairs(U.runtime_paths()) do assert(runtime ~= seed, 'Seed runtime survived') end
    assert(manager.states['plugin-tools.nvim'].count == 1)
    assert(manager.options.self == nil)
    vim.api.nvim_create_autocmd('VimEnter', { once = true, callback = function()
      if _G.bootstrap_native ~= 1 then vim.cmd('cquit 1') end
    end })
  ]])
  H.eq(H.git(root .. "/base-tools.nvim", "remote", "get-url", "origin"), mirror .. "/Jacky-Lzx/base-tools.nvim")
  H.eq(H.git(target, "rev-parse", "HEAD"), initial)
  H.eq(U.read_json(lockfile).plugins["plugin-tools.nvim"].commit, initial)
  H.eq(U.read_json(target .. "/.git/plugin-tools-owner.json").source, source)
  assert(vim.uv.fs_stat(root .. "/dependency/.git"))
end)

H.case("dev self wins before cloning, stays unmanaged and preserves the lock", function()
  local dev = H.root .. "/dev, 中文"
  local local_path = dev .. "/plugin-tools.nvim"
  vim.fn.mkdir(dev, "p")
  H.git(dev, "clone", "-q", "--", source, local_path)
  local before = vim.fn.readfile(lockfile)
  local selected = replace(loader, "self = {", ("dev = { path = %q }, self = { dev = true,"):format(dev))
  local check = [[
    local package = manager.graph.packages['plugin-tools.nvim']
    assert(not seed and not package.managed and package.dir == path)
    assert(require('plugin_tools.session_probe').version == 'seed')
    assert(debug.getinfo(require('plugin_tools').setup, 'S').source == '@' .. path .. '/lua/plugin_tools/init.lua')
  ]]
  run(check, "vim.system = function() error('Unexpected Git') end\n" .. selected)
  H.write(local_path .. "/user-edit", "preserve")
  run(check .. [[
    for _, action in ipairs({ "install", "update", "restore", "freeze" }) do
      local task = manager[action](manager, { ids = { "plugin-tools.nvim" } })
      local result, err = task:wait(10000)
      assert(result, err)
      assert(not task.items["plugin-tools.nvim"])
    end
  ]], selected)
  H.eq(vim.fn.readfile(local_path .. "/user-edit"), { "preserve" })
  local fresh = H.root .. "/dev-first"
  run(check, replace(selected, root, fresh), nil, false)
  assert(not vim.uv.fs_lstat(fresh .. "/plugin-tools.nvim"))
  assert(not vim.uv.fs_stat(local_path .. "/.git/plugin-tools-owner.json"))
  H.eq(H.git(local_path, "rev-parse", "HEAD"), latest)
  H.eq(vim.fn.readfile(lockfile), before)
  local explicit = replace(loader, ("self = { source = %q }"):format(source), ("self = { dir = %q }"):format(source))
  run(check .. "assert(not manager.started)", replace(explicit, ".setup(opts)", ".new(opts)"))
  local absent = replace(selected, dev, dev .. "/missing")
  run("assert(manager.graph.packages['plugin-tools.nvim'].managed)", absent)
  local strict = replace(absent, "dev = {", "dev = { fallback = false,")
  run("", replace(strict, root, fresh), "development directory missing")
  run(
    ("dofile(%q).setup(opts)"):format(local_path .. "/bootstrap.lua"),
    strict:match("^(.-)local root ="),
    "development directory missing"
  )
  run(
    ("dofile(%q).setup({ self = { dev = 1 } })"):format(local_path .. "/bootstrap.lua"),
    "",
    "self.dev must be boolean"
  )
end)

H.case("bootstrap.new mounts a local dev base before loading the manager without Git", function()
  local dev = H.root .. "/base-dev"
  vim.fn.mkdir(dev, "p")
  H.git(dev, "clone", "-q", "--", checkout, "base-tools.nvim")
  local local_loader = replace(
    loader,
    "specs = {{",
    ("dev = {path = %q}, specs = {{id = 'base-tools.nvim', source = 'Jacky-Lzx/base-tools.nvim', dev = true}, {"):format(
      dev
    )
  )
  run(
    ([[
    assert(not manager.started and manager.dependency_version)
    assert(not manager.graph.packages["base-tools.nvim"].managed)
    assert(debug.getinfo(require("base_tools.config").new, "S").source == %q)
  ]]):format("@" .. dev .. "/base-tools.nvim/lua/base_tools/config.lua"),
    "vim.system = function() error('Unexpected Git') end\n" .. replace(local_loader, ".setup(opts)", ".new(opts)")
  )
end)

H.case("bootstrap.new repairs a missing base at its locked revision before startup", function()
  local fresh = H.root .. "/base-missing"
  local local_loader =
    replace(loader, ("self = { source = %q }"):format(source), ("self = { dir = %q }"):format(source))
  local_loader = replace(replace(local_loader, root, fresh), ".setup(opts)", ".new(opts)")
  local_loader = replace(
    local_loader,
    "specs = {{",
    "auto_install = false, specs = {{id = 'base-tools.nvim', source = 'Jacky-Lzx/base-tools.nvim', version = 'missing-ref'}, {"
  )
  run("assert(not manager.started and manager.dependency_version)", local_loader)
  H.eq(H.git(fresh .. "/base-tools.nvim", "rev-parse", "HEAD"), U.read_json(lockfile).plugins["base-tools.nvim"].commit)
  assert(not vim.uv.fs_stat(fresh .. "/dependency"))
end)

H.case("a disabled base fails before cloning or mounting a manager", function()
  local disabled = replace(loader, "specs = {{", "specs = {{id = 'base-tools.nvim', enabled = false}, {")
  run(
    "",
    "vim.system = function() error('Unexpected Git') end\n" .. disabled,
    "required dependency base-tools.nvim is disabled"
  )
end)

H.case("an incompatible base seed leaves no checkout, loaded modules or runtime path", function()
  local bad = H.repo("bad-base")
  H.write(bad .. "/lua/base_tools/version.lua", 'return "0.1.32"')
  H.write(bad .. "/lua/base_tools/config.lua", "return {new = function() end}")
  H.write(
    bad .. "/lua/base_tools/dependency.lua",
    table.concat(vim.fn.readfile(checkout .. "/lua/base_tools/dependency.lua"), "\n")
  )
  H.commit(bad, "incompatible version")
  local fresh = H.root .. "/incompatible-base"
  run(
    ([[
    local previous = vim.o.runtimepath
    local ok, err = pcall(dofile(%q).new, {
      root = %q, lockfile = %q, self = {dir = %q},
      specs = {{id = "base-tools.nvim", source = %q}},
    })
    assert(not ok and tostring(err):find("0.1.33", 1, true), tostring(err))
    assert(previous == vim.o.runtimepath and not package.loaded.plugin_tools)
    assert(not package.loaded["base_tools.config"] and not package.loaded["base_tools.dependency"])
  ]]):format(source .. "/bootstrap.lua", fresh, fresh .. "/lock.json", source, bad),
    ""
  )
  assert(not vim.uv.fs_stat(fresh))
end)

H.case("README options module configures the manager and forwards nested plugin options", function()
  local configuration = assert(readme:match("```lua\n%-%- lua/plugins.lua\n(.-)\n```"))
  local file_tools = H.repo("file_tools")
  H.write(
    file_tools .. "/lua/file_tools.lua",
    "return { setup = function(opts) _G.readme_tree_width = opts.tree.width end }"
  )
  H.commit(file_tools, "README configuration fixture")
  local preload = ("package.preload.plugins = function()\nlocal opts = (function()\n%s\nend)()\n"):format(configuration)
    .. ("opts.root = %q; opts.lockfile = %q; opts.self.source = %q; opts.specs[1].source = %q\nreturn opts\nend\n"):format(
      root,
      lockfile,
      source,
      file_tools
    )
  run(
    [[
    assert(manager.options.auto_install == true and manager.options.strict == true)
    assert(manager.options.profile == true and manager.options.commands == true)
    assert(manager.options.concurrency == 4 and manager.options.git_timeout == 120000)
    assert(manager.graph.packages['plugin-tools.nvim'].version == 'main')
    assert(manager.states['file-tools.nvim'].phase == 'ready')
    assert(_G.readme_tree_width == 36)
  ]],
    preload .. template
  )
end)

H.case("warm bootstrap uses no Git or lockfile reads and preserves lazy modules", function()
  run(
    [[
    assert(seed == nil)
    assert(package.loaded['plugin_tools.operations'] == nil)
    assert(package.loaded['plugin_tools.operations.session'] == nil)
    assert(package.loaded['plugin_tools.ui'] == nil)
  ]],
    [[
    vim.system = function() error('Unexpected startup subprocess') end
    local open = io.open
    io.open = function(path, ...) assert(not path:find('lock.json', 1, true), 'Unexpected lock read'); return open(path, ...) end
  ]] .. loader
  )
  H.eq(H.git(target, "rev-parse", "HEAD"), initial)
end)

H.case("auto_install=false leaves newly declared packages for explicit installation", function()
  local later = replace(
    loader,
    "specs = {{",
    "auto_install = false, strict = false, specs = {{ id = 'later', source = 'example/later' }, {"
  )
  run(
    [[
    assert(manager.states.later.phase == 'missing')
    assert(not vim.uv.fs_stat(root .. '/later'))
  ]],
    "vim.system = function() error('Unexpected automatic installation') end\n" .. later
  )
end)

H.case("warm bootstrap automatically installs newly declared packages before configuring them", function()
  local later = H.repo("later_backend")
  local added =
    replace(loader, "specs = {{", ("specs = {{ id = 'later', source = %q, main = 'later_backend' }, {"):format(later))
  run(
    [[
    assert(seed == nil)
    assert(manager.options.auto_install == true)
    assert(manager.states.later.phase == 'ready')
    assert(manager.states.later.count == 1)
    assert(vim.uv.fs_stat(root .. '/later/.git'))
    assert(manager.last_operation.result.action == 'install')
    assert(vim.deep_equal(manager.last_operation.order, {'later'}))
  ]],
    added
  )
  H.eq(H.git(target, "rev-parse", "HEAD"), initial)
end)

H.case("auto_install=false bootstraps self without automatically installing other packages", function()
  local manual_root = H.root .. "/manual-install"
  local manual = replace(loader, root, manual_root)
  manual = replace(manual, "specs = {{", "auto_install = false, strict = false, specs = {{")
  run(
    [[
    assert(vim.uv.fs_stat(path .. '/.git'))
    assert(not vim.uv.fs_stat(root .. '/dependency'))
    assert(manager.states.dependency.phase == 'missing')
  ]],
    manual
  )
end)

H.case("self plan and apply keep old lazy modules until a fresh startup", function()
  run(([[
    assert(package.loaded['plugin_tools.session_probe'] == nil)
    assert(package.loaded['plugin_tools.ui'] == nil)
    vim.cmd('PluginTools plan plugin-tools.nvim')
    assert(vim.wait(10000, function() return not manager.operation end))
    assert(manager.last_plan, 'Self update plan failed')
    vim.cmd('PluginTools apply')
    assert(vim.wait(10000, function() return not manager.operation end))
    assert(manager.last_operation.result and manager.last_operation.result.restart_required)
    assert(require('plugin_tools.session_probe').version == 'old', 'Mixed self update modules')
    assert(require('plugin_tools.util').read_json(%q).plugins['plugin-tools.nvim'].commit == %q)
    vim.cmd('PluginTools status')
    assert(vim.bo.filetype == 'plugin-tools')
  ]]):format(lockfile, latest))
  H.eq(H.git(target, "rev-parse", "HEAD"), latest)
  run("assert(require('plugin_tools.session_probe').version == 'seed')")
end)

H.case("self restore and dirty checkout protection use normal package operations", function()
  original_lock.plugins["base-tools.nvim"] = U.read_json(lockfile).plugins["base-tools.nvim"]
  U.write_json(lockfile, original_lock)
  run([[
    local task = manager:restore({ ids = { 'plugin-tools.nvim' } })
    local report, err = task:wait(10000)
    assert(report and report.restart_required, err)
    assert(require('plugin_tools.session_probe').version == 'seed')
  ]])
  H.eq(H.git(target, "rev-parse", "HEAD"), initial)
  H.write(target .. "/user-edit", "preserve")
  run([[
    local report, err = manager:update({ ids = { 'plugin-tools.nvim' } }):wait(10000)
    assert(not report and err:find('local modifications', 1, true), tostring(err))
  ]])
  H.eq(vim.fn.readfile(target .. "/user-edit"), { "preserve" })
  vim.fn.delete(target .. "/user-edit")
end)

H.case("bootstrap copies options and rejects reserved or already loaded managers", function()
  run(
    ([[
    local opts = {
      root = %q, lockfile = %q, self = { source = %q },
      dev = { path = %q }, specs = {},
    }
    local before = vim.deepcopy(opts)
    local manager = dofile(%q).setup(opts)
    assert(vim.deep_equal(opts, before), 'Bootstrap mutated caller options')
    assert(manager.graph.packages['plugin-tools.nvim'].managed, 'Global dev override affected self')
  ]]):format(root, lockfile, source, H.root, target .. "/bootstrap.lua"),
    ""
  )
  run(
    ([[
    dofile(%q).setup({specs = {{id='parent', children={{id='plugin-tools.nvim'}}}}})
  ]]):format(target .. "/bootstrap.lua"),
    "",
    "reserves the id"
  )
  run(
    ([[
    vim.o.runtimepath = vim.fn.escape(%q, ',\\') .. ',' .. vim.o.runtimepath
    vim.opt.rtp:prepend(%q)
    require('plugin_tools')
    dofile(%q).setup({})
  ]]):format(target, checkout, target .. "/bootstrap.lua"),
    "",
    "before loading plugin_tools"
  )
end)

H.case("failed first installation removes seed and leaves lock and existing packages intact", function()
  local failing_root = H.root .. "/failed-install"
  local checked = replace(loader, "seed = vim.fn.tempname()", "seed = vim.fn.tempname(); _G.bootstrap_seed = seed")
  local broken = replace(checked, root, failing_root)
  broken = replace(broken, dependency, H.root .. "/missing-source")
  local before = vim.fn.readfile(lockfile)
  run("", broken, "failed")
  H.eq(vim.uv.fs_stat(failing_root .. "/plugin-tools.nvim"), nil)
  H.eq(vim.uv.fs_stat(failing_root .. "/base-tools.nvim"), nil)
  H.eq(vim.fn.readfile(lockfile), before)
  H.eq(vim.fn.glob(failing_root .. "/.stage-*", false, true), {})
  H.eq(vim.uv.fs_stat(failing_root .. "/.operation-lock"), nil)
  local retry = replace(loader, root, failing_root)
  run("", retry)
  assert(vim.uv.fs_stat(failing_root .. "/plugin-tools.nvim/.git"))
  local clone_failure = replace(checked, root, H.root .. "/failed-clone")
  clone_failure =
    replace(clone_failure, ("%q, seed"):format(source), ("%q, seed"):format(H.root .. "/missing-seed-source"))
  run("", clone_failure, "does not exist")
end)

H.case("existing manual checkouts are not adopted by bootstrap", function()
  local unowned_root = H.root .. "/unowned"
  vim.fn.mkdir(unowned_root, "p")
  H.git(unowned_root, "clone", "-q", "--", source, unowned_root .. "/plugin-tools.nvim")
  local unowned = replace(loader, root, unowned_root)
  unowned = replace(unowned, "id = 'dependency'", "id = 'dependency', enabled = false")
  run(
    [[
    local report, err = manager:update({ids={'plugin-tools.nvim'}}):wait(10000)
    assert(not report and err:find('ownership/source mismatch', 1, true), tostring(err))
    assert(not vim.uv.fs_lstat(path .. '/.git/plugin-tools-owner.json'))
  ]],
    unowned
  )
end)

H.case("bootstrap also installs and starts with the native Lua loader", function()
  local native = replace(loader, root, H.root .. "/native-loader")
  run("assert(require('plugin_tools.session_probe').version == 'old')", native, nil, false)
end)

H.case("locked revisions without a bootstrap entry fail with a specific diagnostic", function()
  local incompatible_lock = H.root .. "/incompatible-lock.json"
  U.write_json(incompatible_lock, {
    version = 1,
    plugins = { ["plugin-tools.nvim"] = { source = source, commit = unsupported } },
  })
  local incompatible = replace(loader, root, H.root .. "/incompatible")
  incompatible = replace(incompatible, lockfile, incompatible_lock)
  run("", incompatible, "installed revision lacks bootstrap.lua")
end)

H.finish()
