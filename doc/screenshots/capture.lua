-- Capture Neovim's composed UI grid, with no desktop or display server.
local dir = vim.fs.dirname(vim.fn.fnamemodify(arg[0], ":p"))
local repo = vim.fs.dirname(vim.fs.dirname(dir))
local cols, rows = 120, 40
local opts = { output = dir, font = "Menlo, DejaVu Sans Mono, monospace", nvim = vim.env.NVIM_BIN or vim.v.progpath }
for i = 1, #arg, 2 do
  local key = arg[i]:match("^%-%-(%w+)$")
  assert(
    opts[key] and arg[i + 1],
    "Usage: nvim -l doc/screenshots/capture.lua [--output DIR] [--font FAMILY] [--nvim PATH]"
  )
  opts[key] = arg[i + 1]
end
opts.nvim = vim.fn.exepath(opts.nvim)
assert(opts.nvim ~= "" and vim.fn.executable("rsvg-convert") == 1, "Requires Neovim and rsvg-convert")
vim.fn.mkdir(opts.output, "p")
local work = assert(vim.uv.fs_mkdtemp("/tmp/plugin-tools-demo-XXXXXX"))
local base =
  vim.fs.normalize(vim.fn.fnamemodify(vim.env.BASE_TOOLS_PATH or vim.fs.dirname(repo) .. "/base-tools.nvim", ":p"))
local env = vim.fn.environ()
for _, key in ipairs({ "NVIM", "NVIM_LISTEN_ADDRESS", "NVIM_APPNAME", "VIMINIT", "EXINIT", "VIMRUNTIME", "VIM" }) do
  env[key] = nil
end
for _, name in ipairs({ "DATA", "CONFIG", "STATE", "CACHE" }) do
  env["XDG_" .. name .. "_HOME"] = work .. "/" .. name:lower()
end
env.PLUGIN_TOOLS_CAPTURE_ROOT, env.PLUGIN_TOOLS_CAPTURE_REPO, env.BASE_TOOLS_PATH = work, repo, base
env.TMPDIR, env.NVIM_LOG_FILE = work, work .. "/nvim.log"
env.GIT_CONFIG_GLOBAL, env.GIT_CONFIG_NOSYSTEM, env.GIT_TERMINAL_PROMPT = "/dev/null", "1", "0"

local grid, attrs, cursor, fg, bg = {}, { [0] = {} }, { 0, 0 }, 0xc0caf5, 0x161923
local function redraw(name, a)
  if name == "default_colors_set" then
    fg, bg = a[1], a[2]
  elseif name == "hl_attr_define" then
    attrs[a[1]] = a[2]
  elseif name == "grid_resize" then
    assert(a[1] == 1 and a[2] == cols and a[3] == rows, "Unexpected grid size")
  elseif name == "grid_clear" then
    grid = {}
  elseif name == "grid_cursor_goto" then
    cursor = { a[3], a[2] }
  elseif name == "grid_line" then
    local row, col, attr = a[2], a[3], 0
    grid[row] = grid[row] or {}
    for _, cell in ipairs(a[4]) do
      attr = cell[2] or attr
      for _ = 1, cell[3] or 1 do
        grid[row][col] = { cell[1], attr }
        col = col + 1
      end
    end
  elseif name == "grid_scroll" then
    local _, top, bottom, left, right, delta, horizontal = unpack(a)
    assert(horizontal == 0)
    local old = vim.deepcopy(grid)
    for row = top, bottom - 1 do
      grid[row] = grid[row] or {}
      local source = row + delta
      for col = left, right - 1 do
        grid[row][col] = source >= top and source < bottom and old[source] and old[source][col] or nil
      end
    end
  end
end

local child, failure, response
local sequence = 0
local decode = vim.mpack.Unpacker()
local function receive(data)
  local pos = 1
  while pos <= #data do
    local message
    message, pos = decode(data, pos)
    if not message then
      break
    end
    if message[1] == 1 then
      response = message
    elseif message[1] == 2 and message[2] == "redraw" then
      for _, event in ipairs(message[3]) do
        for i = 2, #event do
          redraw(event[1], event[i])
        end
      end
    end
  end
end

-- Requests are serialized so all preceding redraw notifications are applied
-- before the caller reads the grid.
local function rpc(method, ...)
  sequence = sequence + 1
  response = nil
  child:write(vim.mpack.encode({ 0, sequence, method, { ... } }))
  assert(
    vim.wait(20000, function()
      return failure or response ~= nil
    end, 5),
    "RPC timeout: " .. method
  )
  assert(not failure, failure)
  local reply = assert(response, "Missing RPC response")
  assert(reply[2] == sequence and reply[3] == vim.NIL, vim.inspect(reply))
  return reply[4]
end
local function lua(code)
  return rpc("nvim_exec_lua", code, {})
end
local function wait(condition)
  assert(
    vim.wait(20000, function()
      return lua("return " .. condition) == true
    end, 25),
    "Timed out: " .. condition .. " " .. lua("return vim.v.errmsg")
  )
end

local function escape(s)
  return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;"))
end

local function capture(name, required)
  rpc("nvim_command", "redraw!")
  rpc("nvim_eval", "1")
  local svg = {
    ('<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d"><rect width="100%%" height="100%%" fill="#%06x"/><g font-family="%s" font-size="20" xml:space="preserve">'):format(
      cols * 12,
      rows * 24,
      bg,
      escape(opts.font)
    ),
  }
  local glyphs, lines = {}, {}
  for row = 0, rows - 1 do
    local line = {}
    for col = 0, cols - 1 do
      local cell = grid[row] and grid[row][col] or { " ", 0 }
      local text, a = cell[1], attrs[cell[2]] or {}
      line[#line + 1] = text
      local front, back = a.foreground or fg, a.background or bg
      if a.reverse then
        front, back = back, front
      end
      local x, y = col * 12, row * 24
      if back ~= bg then
        svg[#svg + 1] = ('<rect x="%d" y="%d" width="12" height="24" fill="#%06x"/>'):format(x, y, back)
      end
      if text:find("%S") then
        local style = (a.bold and ' font-weight="bold"' or "") .. (a.italic and ' font-style="italic"' or "")
        glyphs[#glyphs + 1] = ('<text x="%d" y="%d" fill="#%06x"%s>%s</text>'):format(
          x,
          y + 19,
          front,
          style,
          escape(text)
        )
      end
      if a.underline or a.undercurl then
        glyphs[#glyphs + 1] = ('<path d="M%d %dh12" stroke="#%06x"/>'):format(x, y + 21, a.special or front)
      end
    end
    lines[#lines + 1] = table.concat(line)
  end
  local screen = table.concat(lines, "\n")
  for _, text in ipairs(required) do
    assert(screen:find(text, 1, true), name .. ": missing " .. text .. "\n" .. screen)
  end
  vim.list_extend(svg, glyphs)
  svg[#svg + 1] = ('<rect x="%d" y="%d" width="2" height="24" fill="#%06x"/></g></svg>'):format(
    cursor[1] * 12,
    cursor[2] * 24,
    fg
  )
  local path = opts.output .. "/" .. name .. ".png"
  local result = vim
    .system({ "rsvg-convert", "-o", path }, { stdin = table.concat(svg), env = { XDG_CACHE_HOME = work .. "/render-cache" } })
    :wait(20000)
  assert(result.code == 0, result.stderr)
  local file = assert(io.open(path, "rb"))
  local signature = file:read(8)
  file:close()
  assert(signature == "\137PNG\r\n\26\n", "Invalid PNG")
  print("Captured " .. path)
end

local function run()
  local result = vim
    .system(
      { opts.nvim, "--headless", "-u", "NONE", "-i", "NONE", "--noplugin", "-l", dir .. "/demo.lua", "prepare" },
      { cwd = work, env = env, clear_env = true }
    )
    :wait(40000)
  assert(result.code == 0, result.stdout .. result.stderr)
  local init = work .. "/init.lua"
  vim.fn.writefile({
    "vim.opt.rtp:prepend(vim.env.BASE_TOOLS_PATH)",
    "vim.opt.rtp:prepend(vim.env.PLUGIN_TOOLS_CAPTURE_REPO)",
    "dofile(vim.env.PLUGIN_TOOLS_CAPTURE_REPO .. '/doc/screenshots/demo.lua').start()",
  }, init)
  child = vim.system({ opts.nvim, "--embed", "-u", init, "-i", "NONE", "-n" }, {
    cwd = work,
    env = env,
    clear_env = true,
    stdin = true,
    stdout = function(err, data)
      if err then
        failure = err
      end
      if data then
        local ok, reason = pcall(receive, data)
        if not ok then
          failure = reason
        end
      end
    end,
  }, function(r)
    failure = r.stderr or "Editor exited"
  end)
  rpc("nvim_ui_attach", cols, rows, { rgb = true, ext_linegrid = true })
  wait("capture_ready == true and capture_manager.timings.complete")
  assert(lua("return vim.v.errmsg") == "")
  local function point(id)
    lua(("vim.api.nvim_win_set_cursor(capture_view.win,{assert(capture_view.by_id[%q]),0})"):format(id))
  end
  local function key(value, condition)
    rpc("nvim_input", value)
    wait(condition)
  end
  point("navigator.nvim")
  key(" ", "capture_view.selected['navigator.nvim'] == true")
  point("matcher.nvim")
  key(" ", "capture_view.selected['matcher.nvim'] == true")
  capture("overview", { "navigator.outline", "matcher.nvim", "2 selected", "registered" })
  key("<CR>", "capture_view.expanded['matcher.nvim'] == true")
  capture("details", { "Dependencies", "Referenced by", "Declared in" })
  key("<CR>", "capture_view.expanded['matcher.nvim'] == false")
  key("P", "capture_view.mode == 'profile'")
  capture("profile", { "Startup stages", "Plugin timings", "LATER" })
  key("P", "capture_view.mode == 'status'")
  point("navigator.nvim")
  key(" ", "capture_view.selected['navigator.nvim'] == nil")
  point("syntax.nvim")
  key(" ", "capture_view.selected['syntax.nvim'] == true")
  key("p", "capture_manager.last_plan ~= nil and capture_manager.operation == nil")
  capture("update-plan", { "Reviewed plan available", "forward", "ahead", "2/2 packages" })
  assert(lua("return vim.v.errmsg") == "")
end
local ok, err = xpcall(run, debug.traceback)
if child then
  pcall(child.write, child, vim.mpack.encode({ 2, "nvim_command", { "qa!" } }))
  child:wait(5000)
end
vim.fn.delete(work, "rf")
if not ok then
  error(err, 0)
end
