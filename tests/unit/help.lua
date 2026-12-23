local H = dofile("tests/helpers.lua")
H.root = assert(vim.uv.fs_realpath(H.root))
local Tools = require("plugin_tools")
local Help = require("plugin_tools.runtime.help")
local U = require("plugin_tools.util")
local original = U.runtime_paths()

local function manager(directory, opts)
  U.set_runtime_paths(original)
  local spec = vim.tbl_extend("force", { id = "help-fixture", dir = directory, start = false }, opts or {})
  return Tools.new({ specs = { spec } }):start()
end

local function jump(tag, file)
  vim.cmd.help(tag)
  H.eq(vim.bo.buftype, "help")
  H.eq(vim.api.nvim_buf_get_name(0), file)
  vim.cmd.helpclose()
end

H.case("missing local tags are cached and help jumps into the original read-only checkout", function()
  local dir = H.root .. "/read-only, 中文 space"
  local file = dir .. "/doc/local-help.txt"
  H.write(file, "*local-help.txt*\tFixture\n\n*local-help-root*\n")
  assert(vim.uv.fs_chmod(file, 292)) -- 0444
  assert(vim.uv.fs_chmod(dir .. "/doc", 365)) -- 0555
  local m = manager(dir, { children = { { id = "same-root" } } })
  H.eq(m.states["help-fixture"].phase, "mounted")
  jump("local-help-root", file)
  jump("local-help.txt", file)
  assert(not vim.uv.fs_stat(dir .. "/doc/tags"))
  H.eq(vim.fn.readdir(dir .. "/doc"), { "local-help.txt" })
  H.eq(vim.uv.fs_stat(file).mode % 512, 292)
  local cache = assert(m.runtime.roots[dir].help)
  local count = 0
  for _, path in ipairs(U.runtime_paths()) do
    count = count + (path == cache and 1 or 0)
  end
  H.eq(count, 1)
  assert(vim.uv.fs_chmod(dir .. "/doc", 493)) -- 0755
end)

H.case("stale checkout tags do not hide new tags and cache reuse avoids regeneration", function(t)
  local dir = H.root .. "/stale"
  local file = dir .. "/doc/stale.txt"
  local stale = "old-help\tstale.txt\t/*old-help*"
  H.write(file, "*new-help*\n")
  H.write(dir .. "/doc/tags", stale)
  local m = manager(dir)
  jump("new-help", file)
  H.eq(vim.fn.readfile(dir .. "/doc/tags"), { stale })
  local cmd = vim.api.nvim_cmd
  local calls = 0
  local nvim_cmd_stub = t:stub(vim.api, "nvim_cmd", function(command, options)
    if command.cmd == "helptags" then
      calls = calls + 1
    end
    return cmd(command, options)
  end)
  local cache = Help.prepare(dir)
  H.eq(cache, m.runtime.roots[dir].help)
  H.eq(calls, 0)
  nvim_cmd_stub:restore()
  assert(vim.uv.fs_unlink(cache .. "/doc/tags"))
  Help.prepare(dir)
  jump("new-help", file)
end)

H.case("fresh processes reuse signatures with either JSON object key order", function()
  local dir = H.root .. "/cross-process"
  local file = dir .. "/doc/process.txt"
  H.write(file, "*cross-process-help*\n")
  H.write(dir .. "/doc/extra.txt", "*cross-process-extra*\n")
  local cache = assert(Help.prepare(dir))
  local child = H.root .. "/help-child.lua"
  H.write(
    child,
    ([=[
vim.opt.runtimepath:prepend(%q)
vim.opt.runtimepath:prepend(%q)
local Help = require("plugin_tools.runtime.help")
local directory, cache, file = %q, %q, %q
local metadata = cache .. "/index.json"
local command, calls = vim.api.nvim_cmd, 0
vim.api.nvim_cmd = function(cmd, opts)
  if cmd.cmd == "helptags" then calls = calls + 1 end
  return command(cmd, opts or {})
end
for _, order in ipairs({ { "name", "stamp" }, { "stamp", "name" } }) do
  local index = vim.json.decode(table.concat(vim.fn.readfile(metadata), "\n"))
  local entries = vim.json.decode(index.signature)
  local encoded = {}
  for _, entry in ipairs(entries) do
    local fields = {}
    for _, key in ipairs(order) do
      fields[#fields + 1] = vim.json.encode(key) .. ":" .. vim.json.encode(entry[key])
    end
    encoded[#encoded + 1] = "{" .. table.concat(fields, ",") .. "}"
  end
  index.signature = "[" .. table.concat(encoded, ",") .. "]"
  local before = { vim.json.encode(index) }
  assert(vim.fn.writefile(before, metadata) == 0)
  assert(Help.prepare(directory) == cache)
  assert(calls == 0, "unchanged documentation regenerated helptags")
  assert(vim.deep_equal(vim.fn.readfile(metadata), before), "cache hit rewrote metadata")
end
vim.opt.runtimepath:prepend(cache)
vim.cmd.help("cross-process-help")
assert(vim.api.nvim_buf_get_name(0) == file, "cached help did not jump into the original checkout")
]=]):format(vim.fn.getcwd(), H.base, dir, cache, file)
  )
  for _ = 1, 3 do
    local result = vim
      .system({ vim.v.progpath, "--headless", "-u", "NONE", "-i", "NONE", "--noplugin", "-l", child }, {
        text = true,
      })
      :wait(10000)
    assert(result.code == 0, result.stdout .. result.stderr)
    assert(result.stderr == "", result.stderr)
  end
end)

H.case("invalid cached signatures regenerate indexes without losing help", function()
  local dir = H.root .. "/invalid-signature"
  local file = dir .. "/doc/valid.txt"
  H.write(file, "*valid-signature-help*\n")
  local cache = assert(Help.prepare(dir))
  local metadata = cache .. "/index.json"
  for _, signature in ipairs({ "{", "null", {}, false }) do
    local index = vim.json.decode(table.concat(vim.fn.readfile(metadata), "\n"))
    index.signature = signature
    H.write(metadata, vim.json.encode(index))
    H.eq(Help.prepare(dir), cache)
    local refreshed = vim.json.decode(table.concat(vim.fn.readfile(metadata), "\n"))
    assert(type(refreshed.signature) == "string")
    assert(type(vim.json.decode(refreshed.signature)) == "table")
  end
  U.set_runtime_paths(vim.list_extend({ cache }, original))
  jump("valid-signature-help", file)
end)

H.case("changed, added and removed documentation refreshes cached indexes", function()
  local dir = H.root .. "/refresh"
  local file = dir .. "/doc/refresh.txt"
  H.write(file, "*before-refresh*\n")
  local m = manager(dir)
  local cache = assert(m.runtime.roots[dir].help)
  local before = assert(vim.uv.fs_stat(file))
  H.write(file, "*after-refresh-longer*\n")
  assert(vim.uv.fs_utime(file, before.atime.sec, before.mtime.sec))
  H.write(dir .. "/doc/extra.txt", "*added-help*\n")
  Help.prepare(dir)
  jump("after-refresh-longer", file)
  jump("added-help", dir .. "/doc/extra.txt")
  local tags = table.concat(vim.fn.readfile(cache .. "/doc/tags"), "\n")
  assert(not tags:find("before-refresh", 1, true))
  assert(vim.uv.fs_unlink(dir .. "/doc/extra.txt"))
  Help.prepare(dir)
  tags = table.concat(vim.fn.readfile(cache .. "/doc/tags"), "\n")
  assert(not tags:find("added-help", 1, true))
end)

H.case("translated help gets native language indexes and removed translations disappear", function()
  local dir = H.root .. "/translated"
  H.write(dir .. "/doc/translated.txt", "*translated-help*\n")
  H.write(dir .. "/doc/translated.frx", "*translated-help*\n")
  local m = manager(dir)
  local cache = assert(m.runtime.roots[dir].help)
  jump("translated-help@fr", dir .. "/doc/translated.frx")
  assert(vim.uv.fs_unlink(dir .. "/doc/translated.frx"))
  Help.prepare(dir)
  assert(not vim.uv.fs_stat(cache .. "/doc/tags-fr"))
end)

H.case("nested documentation follows native helptags discovery", function()
  local dir = H.root .. "/nested"
  local file = dir .. "/doc/reference/nested.txt"
  H.write(file, "*nested-help*\n")
  manager(dir)
  jump("nested-help", file)
end)

H.case("on-demand documentation is indexed on mount without initializing the plugin", function()
  local dir = H.root .. "/on-demand"
  H.write(dir .. "/doc/cold.txt", "*cold-help*\n")
  local m = manager(dir, {
    mount = "on-demand",
    config = function()
      error("help indexing initialized the plugin")
    end,
  })
  H.eq(m.runtime.roots[dir].help, nil)
  m:mount("help-fixture")
  jump("cold-help", dir .. "/doc/cold.txt")
  H.eq(m.states["help-fixture"].phase, "mounted")
end)

H.case("the manager's own help is indexed even when it is not a declared package", function()
  local m = manager(H.root .. "/on-demand")
  assert(m.runtime.help, "Existing doc/tags must not mask a missing manager help index")
  jump("plugin-tools-api", vim.fn.getcwd() .. "/doc/plugin-tools.txt")
end)

H.case("malformed documentation warns without preventing runtime startup", function(t)
  local dir = H.root .. "/bad-help"
  H.write(dir .. "/doc/bad.txt", "*duplicate-help*\n*duplicate-help*\n")
  local warnings = {}
  local notify_stub = t:stub(vim, "notify", function(message)
    warnings[#warnings + 1] = message
  end)
  local m = manager(dir)
  H.eq(m.states["help-fixture"].phase, "mounted")
  assert(
    vim.wait(1000, function()
      return table.concat(warnings, "\n"):find("cannot index help", 1, true) ~= nil
    end),
    vim.inspect(warnings)
  )
  notify_stub:restore()
end)

H.case("combined help preserves duplicate priority, stale source tags and translations", function(t)
  local one, two = H.root .. "/bundle-one", H.root .. "/bundle-two"
  H.write(one .. "/doc/one.txt", "*bundle-one*\n*bundle-shared*\n")
  H.write(one .. "/doc/old.txt", "stale source marker\n")
  H.write(one .. "/doc/tags", "bundle-foreign\told.txt\t/stale source marker/\n")
  H.write(one .. "/doc/one.frx", "*bundle-translated*\n")
  H.write(two .. "/doc/two.txt", "*bundle-two*\n*bundle-shared*\n*bundle-foreign*\n")
  H.write(two .. "/doc/two.frx", "*bundle-translated*\n")
  local first, second = Help.prepare(one), Help.prepare(two)
  U.set_runtime_paths(vim.list_extend({ first, one, second, two }, vim.deepcopy(original)))
  -- Establish native results before combining any indexes.
  jump("bundle-shared", one .. "/doc/one.txt")
  jump("bundle-foreign", one .. "/doc/old.txt")
  jump("bundle-translated@fr", one .. "/doc/one.frx")
  U.set_runtime_paths(original)
  local m = Tools.new({
    specs = {
      { id = "one", dir = one, start = false },
      { id = "two", dir = two, start = false },
    },
  }):start()
  assert(next(m.runtime.help_views), "Adjacent help roots were not combined")
  local paths = U.runtime_paths()
  assert(not vim.list_contains(paths, first) and not vim.list_contains(paths, second))
  jump("bundle-shared", one .. "/doc/one.txt")
  jump("bundle-foreign", one .. "/doc/old.txt")
  jump("bundle-translated@fr", one .. "/doc/one.frx")
  jump("bundle-two", two .. "/doc/two.txt")
  H.write(one .. "/doc/one.txt", "*bundle-new-tag*\n*bundle-shared*\n")
  Help.prepare(one)
  vim.api.nvim_buf_delete(vim.fn.bufnr(one .. "/doc/one.txt"), { force = true })
  jump("bundle-new-tag", one .. "/doc/one.txt")
  local Bundle = require("plugin_tools.runtime.help_bundle")
  local source = { [first] = one, [second] = two }
  local owned = { [first] = true, [one] = true, [second] = true, [two] = true }
  local input = { first, one, second, two }
  local result = Bundle.paths(input, source, owned)
  local rename, writes = vim.uv.fs_rename, 0
  local fs_rename_stub = t:stub(vim.uv, "fs_rename", function(...)
    writes = writes + 1
    return rename(...)
  end)
  H.eq(Bundle.paths(input, source, owned), result)
  H.eq(writes, 0)
  fs_rename_stub:restore()
end)

H.case("user runtime roots remain barriers between combined help groups", function()
  local one, two = H.root .. "/bundle-one", H.root .. "/bundle-two"
  local first, second = Help.prepare(one), Help.prepare(two)
  local input = { first, one, H.root .. "/user-override", second, two }
  local result, views = require("plugin_tools.runtime.help_bundle").paths(
    input,
    { [first] = one, [second] = two },
    { [first] = true, [one] = true, [second] = true, [two] = true }
  )
  H.eq(result, input)
  H.eq(views, {})
end)

H.case("late mounts replace old help views while initialization stays cold", function()
  U.set_runtime_paths(original)
  local one, two, three = H.root .. "/bundle-one", H.root .. "/bundle-two", H.root .. "/bundle-three"
  H.write(three .. "/doc/three.txt", "*bundle-three*\n")
  local m = Tools.new({
    specs = {
      { id = "one", dir = one, start = false },
      { id = "two", dir = two, start = false },
      {
        id = "three",
        dir = three,
        mount = "on-demand",
        start = false,
        config = function()
          error("unexpected setup")
        end,
      },
    },
  }):start()
  local old = next(m.runtime.help_views)
  assert(old)
  m:mount("three")
  assert(not vim.list_contains(U.runtime_paths(), old), "Old combined view stayed mounted")
  jump("bundle-three", three .. "/doc/three.txt")
  H.eq(m.states.three.phase, "mounted")
end)

H.case("help bundle publication errors fall back to individual indexes", function(t)
  local one, three = H.root .. "/bundle-one", H.root .. "/bundle-three"
  local first, third = Help.prepare(one), Help.prepare(three)
  local input = { first, one, third, three }
  local warnings = {}
  local fs_rename_stub = t:stub(vim.uv, "fs_rename", function()
    return nil, "fixture help publication failure"
  end)
  local notify_stub = t:stub(vim, "notify", function(message)
    warnings[#warnings + 1] = message
  end)
  local result, views = require("plugin_tools.runtime.help_bundle").paths(
    input,
    { [first] = one, [third] = three },
    { [first] = true, [one] = true, [third] = true, [three] = true }
  )
  fs_rename_stub:restore()
  H.eq(result, input)
  H.eq(views, {})
  assert(vim.wait(1000, function()
    return #warnings > 0
  end))
  assert(warnings[1]:find("cannot combine help indexes", 1, true))
  notify_stub:restore()
  U.set_runtime_paths(vim.list_extend(result, vim.deepcopy(original)))
  jump("bundle-three", three .. "/doc/three.txt")
end)

U.set_runtime_paths(original)
H.finish()
