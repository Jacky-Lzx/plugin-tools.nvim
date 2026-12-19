local test = require("base_tools.test")
local H = dofile("tests/helpers.lua")

-- Runs in the child editor before native loading. The terminal helper launches
-- with -u NONE, so re-enable the native startup scan explicitly.
local function startup()
  vim.o.loadplugins = true
  local root = vim.env.FIXTURE
  local automatic = vim.env.INSTALL == "yes"
  local front = {
    id = "front",
    dependencies = { "backend" },
    config = function(ctx)
      if automatic then
        assert(ctx.has("required"))
      end
      vim.api.nvim_create_user_command("PluginToolsTestUse", function()
        if automatic then
          assert(require("terminal_required").answer == 42)
        end
        assert(ctx.use("backend").render() == "rendered")
        vim.g.uses = (vim.g.uses or 0) + 1
      end, {})
    end,
    children = { { id = "backend", main = "terminal_backend", opts = { answer = 42 } } },
  }
  front[automatic and "source" or "dir"] = root .. "/package, 中文"
  local manager = require("plugin_tools").setup({
    root = root .. "/managed, 中文",
    lockfile = root .. "/lock.json",
    url_format = root .. "/%s",
    specs = { front },
  })
  assert((manager.last_operation ~= nil) == automatic)
  if automatic then
    assert(manager.last_operation.result and not manager.last_operation.result.restart_required)
    assert(manager.states.front.phase == "ready")
    assert(manager.states.required.phase == "mounted" and manager.states.required.count == 0)
  end
  vim.cmd("filetype plugin on")
end

local function snapshot()
  local profile = require("plugin_tools").profile()
  local states = {}
  for _, plugin in ipairs(profile.plugins) do
    states[plugin.id] = plugin.state
  end
  return {
    timing = profile.timings,
    front = states.front,
    backend = states.backend,
    loaded = {
      native = vim.g.native_count,
      after = vim.g.after_count,
      backend = package.loaded.terminal_backend ~= nil,
      heavy = package.loaded.terminal_heavy ~= nil,
      setup = vim.g.backend_setup or 0,
      answer = vim.g.answer or 0,
      required_native = vim.g.required_native or 0,
      required_module = package.loaded.terminal_required ~= nil,
      ft = vim.bo.filetype,
      ftplugin = vim.b.ptspec_loaded == true,
      errors = vim.v.errmsg,
    },
  }
end

for _, automatic in ipairs({ false, true }) do
  test.it(
    automatic and "first installation with manifest dependencies" or "native startup from a local checkout",
    function(t)
      local root = t:tempdir()
      local dir = root .. "/package, 中文"
      H.write(dir .. "/plugin/entry.lua", "vim.g.native_count = (vim.g.native_count or 0) + 1")
      H.write(dir .. "/after/plugin/entry.lua", "vim.g.after_count = (vim.g.after_count or 0) + 1")
      H.write(dir .. "/ftdetect/example.lua", "vim.filetype.add({ extension = { ptspec = 'ptspec' } })")
      H.write(dir .. "/ftplugin/ptspec.lua", "vim.b.ptspec_loaded = true")
      H.write(
        dir .. "/lua/terminal_backend.lua",
        [[
      return {
        setup = function(opts)
          vim.g.backend_setup = (vim.g.backend_setup or 0) + 1
          vim.g.answer = opts.answer
        end,
        render = function() return require("terminal_heavy").render() end,
      }
    ]]
      )
      H.write(dir .. "/lua/terminal_heavy.lua", "return { render = function() return 'rendered' end }")
      H.write(root .. "/sample.ptspec", "native filetype test")
      if automatic then
        local required = root .. "/remotes/required"
        H.write(required .. "/lua/terminal_required.lua", "return { answer = 42 }")
        H.write(required .. "/plugin/required.lua", "vim.g.required_native = (vim.g.required_native or 0) + 1")
        H.write(
          dir .. "/plugin-tools.json",
          vim.json.encode({ dependencies = { { id = "required", source = "remotes/required" } } })
        )
        for _, path in ipairs({ required, dir }) do
          H.init_repo(path)
          H.commit(path, "native startup fixture")
        end
      end
      local term = t:terminal({
        init = startup,
        args = { root .. "/sample.ptspec" },
        env = { FIXTURE = root, INSTALL = automatic and "yes" or "no" },
        timeout = 15000,
      })
      local before = term:lua(snapshot)
      local timing = before.timing
      assert(timing.enabled and timing.complete and timing.boundary == "VimEnter")
      assert(timing.total_ms >= timing.manager_ms and timing.manager_ms > 0)
      assert(before.front.startup_config_ms > 0 and not before.backend.startup_ms)
      for _, file in ipairs({ "/plugin/entry.lua", "/after/plugin/entry.lua", "/ftdetect/example.lua" }) do
        assert(
          vim.iter(before.front.scripts):any(
            ---@param item {file:string}
            function(item)
              return vim.endswith(item.file, file)
                and (file ~= "/plugin/entry.lua" or not item.file:find("/after/", 1, true))
            end
          ),
          file
        )
      end
      local expected = {
        native = 1,
        after = 1,
        backend = false,
        heavy = false,
        setup = 0,
        answer = 0,
        required_native = automatic and 1 or 0,
        required_module = false,
        ft = "ptspec",
        ftplugin = true,
        errors = "",
      }
      test.eq(expected, before.loaded)
      expected.backend, expected.heavy, expected.setup, expected.answer, expected.required_module =
        true, true, 1, 42, automatic
      local backend
      for i = 1, 2 do
        term:type(":PluginToolsTestUse\r")
        term:wait(function()
          return term:eval("get(g:, 'uses', 0)") == i
        end)
        local after = term:lua(snapshot)
        test.eq(expected, after.loaded)
        test.eq(timing, after.timing)
        assert(
          after.backend.activation == "on demand" and after.backend.deferred_ms > 0 and not after.backend.startup_ms
        )
        if backend then
          test.eq(backend, after.backend)
        end
        backend = after.backend
      end
    end
  )
end
test.run()
