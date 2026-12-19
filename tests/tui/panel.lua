local test = require("base_tools.test")
local H = dofile("tests/helpers.lua")

local function startup()
  local root = vim.env.FIXTURE
  _G.original = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(original, 0, -1, false, { "original unsaved text" })
  _G.manager = require("plugin_tools").setup({
    auto_install = false,
    strict = false,
    root = root .. "/packages",
    lockfile = root .. "/lock.json",
    specs = {
      { id = "panel", source = vim.env.SOURCE, build = vim.json.decode(vim.env.PANEL_BUILD) },
      { id = "optional-template", optional = true, origin = "test.optional" },
    },
  })
end

test.it("selection, progress, resize, preview, cancellation and unsaved source", function(t)
  local source = H.repo("panel")
  local root = t:tempdir()
  local term = t:terminal({
    width = 120,
    height = 35,
    init = startup,
    env = { FIXTURE = root, SOURCE = source, PANEL_BUILD = vim.json.encode(H.build("output", "PTY_BUILD", "200")) },
    timeout = 12000,
  })
  local function wait(condition)
    term:wait(function()
      return term:lua("return " .. condition)
    end, condition)
  end
  local function wait_line(text)
    -- The log and preview can extend below the visible viewport.
    term:wait(function()
      return term:lua(function(needle)
        return table.concat(vim.api.nvim_buf_get_lines(view.buf, 0, -1, false), "\n"):find(needle, 1, true) ~= nil
      end, text)
    end, "Missing panel text " .. text)
  end
  term:type(":PluginTools status\r")
  wait("vim.bo.filetype == 'plugin-tools'")
  term:lua(function()
    _G.view = manager:open()
    vim.api.nvim_win_set_cursor(view.win, { assert(view.by_id.panel), 0 })
    assert(manager.timings.complete and manager.timings.boundary == "VimEnter")
  end)
  term:type(" ")
  wait("view.selected.panel")
  term:type("i")
  wait("manager.last_operation and manager.last_operation.done")
  term:lua("assert(not manager.last_operation.error,manager.last_operation.error)")
  term:press("<CR>")
  term:wait_text("Referenced by")
  term:type("l")
  term:wait_text("Operation log")
  wait_line("PTY_BUILD")
  term:type("P")
  term:wait_text("Startup stages")
  term:type("t")
  wait("view.sort == 'name'")
  term:type("?")
  wait("view.mode == 'help'")
  term:resize(62, 24)
  wait("vim.o.columns == 62 and vim.api.nvim_win_get_width(view.win) <= 58")
  term:lua(function()
    assert(view.selected.panel, "selection was lost during resize")
    for _, line in ipairs(vim.api.nvim_buf_get_lines(view.buf, 0, -1, false)) do
      assert(vim.fn.strdisplaywidth(line) <= vim.api.nvim_win_get_width(view.win) - 2, "narrow panel overflow")
    end
  end)
  term:resize(120, 35)
  wait("vim.o.columns == 120")
  term:type("?")
  wait("view.mode == 'profile'")
  term:type("P")
  wait("view.mode == 'status'")
  H.write(source .. "/next", "next")
  H.commit(source, "PTY update summary")
  term:type("p")
  wait("manager.last_operation.action == 'plan' and manager.last_operation.done")
  wait_line("forward")
  wait_line("PTY update summary")
  term:type("I")
  wait("view.include_inactive and view.by_id['optional-template'] ~= nil")
  term:lua("vim.api.nvim_win_set_cursor(view.win,{view.by_id['optional-template'],0})")
  term:wait_text("optional-template")
  term:lua(function(build)
    vim.api.nvim_win_set_cursor(view.win, { view.by_id.panel, 0 })
    manager.graph.packages.panel.build = build
  end, H.build("block", root .. "/ready"))
  term:type("u")
  term:wait(function()
    return vim.uv.fs_stat(root .. "/ready") ~= nil
  end, "update build did not start")
  term:type("x")
  wait(
    "not manager.operation and manager.last_operation.cancelled and manager.last_operation.report.status == 'cancelled'"
  )
  term:wait_text("Operation cancelled")
  term:type("q")
  wait("not vim.api.nvim_buf_is_valid(view.buf)")
  term:lua(function()
    assert(vim.api.nvim_get_current_buf() == original and vim.bo.modified)
    assert(vim.api.nvim_buf_get_lines(original, 0, 1, false)[1] == "original unsaved text")
    assert(vim.v.errmsg == "", vim.v.errmsg)
  end)
end)
test.run()
