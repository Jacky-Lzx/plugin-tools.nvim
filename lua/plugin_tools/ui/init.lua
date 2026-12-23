local context = require("plugin_tools.context")
local Float = require("base_tools.float")
local Window = require("base_tools.window")
local Render = require("plugin_tools.ui.render")
local Style = require("plugin_tools.ui.style")
local namespace = vim.api.nvim_create_namespace("plugin-tools-panel")
local M = {}
local views = setmetatable({}, { __mode = "k" })
local View = {}
View.__index = View

local function geometry()
  local available_width = math.max(1, vim.o.columns - 4)
  local available_height = math.max(1, vim.o.lines - vim.o.cmdheight - 4)
  local width = math.min(132, available_width, math.max(36, math.floor(vim.o.columns * 0.88)))
  local height = math.min(40, available_height, math.max(10, math.floor(available_height * 0.84)))
  return {
    relative = "editor",
    style = "minimal",
    border = "rounded",
    width = width,
    height = height,
    row = math.max(0, math.floor((vim.o.lines - vim.o.cmdheight - height - 2) / 2)),
    col = math.max(0, math.floor((vim.o.columns - width - 2) / 2)),
    title = " " .. Render.fit("Plugin Tools", math.max(1, width - 2)) .. " ",
    title_pos = "left",
    footer = " " .. Render.fit("q Close   P Profile   l Log   ? Help", math.max(1, width - 2)) .. " ",
    footer_pos = "right",
  }
end

function View:valid()
  return vim.api.nvim_buf_is_valid(self.buf)
end

function View:window()
  local win = self.win
  if win and vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == self.buf then
    return win
  end
  win = vim.fn.bufwinid(self.buf)
  return win ~= -1 and win or nil
end

function View:close()
  local win = self:window()
  if self.float and self.float:valid() and self.float.win == win then
    self.float:close()
  elseif win then
    vim.api.nvim_win_close(win, true)
  end
end

function View:render()
  if not self:valid() then
    return
  end
  local win = self:window()
  local cursor = win and vim.api.nvim_win_get_cursor(win)
  local viewport = win and vim.api.nvim_win_call(win, vim.fn.winsaveview)
  local current = cursor and self.owners and self.owners[cursor[1]]
  local anchor_row = current and self.by_id and self.by_id[current]
  local offset = cursor and anchor_row and (cursor[1] - anchor_row) or 0
  self.positions = self.positions or {}
  if self.rendered_mode and cursor then
    self.positions[self.rendered_mode] = { id = current, offset = offset, row = cursor[1], topline = viewport.topline }
  end
  local anchor = self.positions[self.mode]
  local panel = Render.render(self, win and vim.api.nvim_win_get_width(win) or vim.o.columns)
  self.rows, self.owners, self.by_id = panel.rows, panel.owners, panel.by_id
  self.content_start = panel.content_start
  vim.bo[self.buf].modifiable = true
  vim.api.nvim_buf_set_lines(self.buf, 0, -1, false, panel.lines)
  vim.bo[self.buf].modifiable, vim.bo[self.buf].modified = false, false
  vim.api.nvim_buf_clear_namespace(self.buf, namespace, 0, -1)
  for _, row in ipairs(panel.selected) do
    vim.api.nvim_buf_set_extmark(
      self.buf,
      namespace,
      row,
      0,
      { line_hl_group = "PluginToolsSelectedLine", priority = 50 }
    )
  end
  for _, mark in ipairs(panel.marks) do
    vim.api.nvim_buf_set_extmark(self.buf, namespace, mark.row, mark.start, {
      end_col = mark.finish,
      hl_group = mark.group,
      priority = 100,
    })
  end
  if win then
    current, offset = anchor and anchor.id, anchor and anchor.offset or 0
    local target = current and panel.by_id[current]
    if target then
      if panel.owners[target + offset] == current then
        target = target + offset
      end
    elseif self.mode == "status" or self.mode == "profile" then
      for row in pairs(panel.rows) do
        target = math.min(target or row, row)
      end
    end
    if not target then
      target = math.min(#panel.lines, math.max(panel.content_start, anchor and anchor.row or 1))
    end
    local top = anchor and anchor.topline or 1
    if top > 1 then
      top = math.max(1, top + target - anchor.row)
    end
    local first
    for row in pairs(panel.rows) do
      first = math.min(first or row, row)
    end
    if target == first then
      top = 1
    end
    vim.api.nvim_win_call(win, function()
      vim.fn.winrestview({ lnum = target, col = 0, topline = top, leftcol = 0 })
    end)
  end
  self.rendered_mode = self.mode
end

function View:move(direction)
  if self.mode ~= "status" and self.mode ~= "profile" then
    vim.cmd.normal({ args = { direction > 0 and "j" or "k" }, bang = true })
    return
  end
  local current = vim.api.nvim_win_get_cursor(0)[1]
  local target
  for row in pairs(self.rows) do
    if direction > 0 and row > current then
      target = math.min(target or row, row)
    elseif direction < 0 and row < current then
      target = math.max(target or row, row)
    end
  end
  if target then
    vim.api.nvim_win_set_cursor(0, { target, 0 })
  end
end

function View:refresh()
  if self.scheduled then
    return
  end
  self.scheduled = true
  vim.schedule(function()
    self.scheduled = false
    self:render()
  end)
end

function View:attach(task)
  if self.unsubscribe then
    self.unsubscribe()
  end
  self.task = task
  self.unsubscribe = task and task:subscribe(function()
    self:refresh()
  end) or nil
  self:render()
end

function View:current()
  return self.owners[vim.api.nvim_win_get_cursor(0)[1]]
end

function View:operate(action, opts)
  opts = opts or {}
  if action ~= "clean" and action ~= "recover" and not opts.plan then
    local ids = vim.tbl_keys(self.selected)
    if #ids == 0 and self:current() then
      ids = { self:current() }
    end
    if #ids == 0 then
      context:warn("select a plugin first")
      return
    end
    table.sort(ids)
    for _, id in ipairs(ids) do
      if not self.manager.checkout_graph.nodes[id] then
        context:warn(id .. " is inactive; enable it in the manifest first")
        return
      end
    end
    opts.ids = ids
  end
  local ok, task = pcall(self.manager[action], self.manager, opts)
  if not ok then
    context:error(tostring(task))
    return
  end
  self:attach(task)
end

function M.close(manager)
  local view = views[manager]
  if view and view:valid() then
    vim.api.nvim_buf_delete(view.buf, { force = true })
  end
end

function M.refresh(manager)
  local view = views[manager]
  if view and view:valid() then
    view:refresh()
  end
end

function M.track(manager, task)
  local view = views[manager]
  if view and view:valid() then
    view:attach(task)
  end
end

function M.open(manager, opts)
  opts = opts or {}
  Style.setup()
  local view = views[manager]
  if not view or not view:valid() then
    view = setmetatable({
      manager = manager,
      buf = Float.scratch({
        context = context,
        bufhidden = "wipe",
        filetype = "plugin-tools",
        name = function(buf)
          return "plugin-tools://" .. buf
        end,
      }),
      filter = "",
      selected = {},
      expanded = {},
      full = {},
    }, View)
    views[manager] = view
    view.group = vim.api.nvim_create_augroup("PluginToolsPanel" .. view.buf, { clear = true })
    require("plugin_tools.ui.keymaps").register(view)
    vim.api.nvim_create_autocmd("BufWipeout", {
      group = view.group,
      buffer = view.buf,
      once = true,
      callback = function()
        if view.unsubscribe then
          view.unsubscribe()
        end
        views[manager] = nil
        pcall(vim.api.nvim_del_augroup_by_id, view.group)
      end,
    })
    vim.api.nvim_create_autocmd("BufEnter", {
      group = view.group,
      buffer = view.buf,
      callback = function()
        view:attach(manager.last_operation)
      end,
    })
    vim.api.nvim_create_autocmd("WinResized", {
      group = view.group,
      callback = function()
        view:refresh()
      end,
    })
    vim.api.nvim_create_autocmd("VimResized", {
      group = view.group,
      callback = function()
        local win = view:window()
        if win then
          if vim.api.nvim_win_get_config(win).relative ~= "" then
            if view.float and view.float.win == win then
              view.float:update(geometry())
            else
              vim.api.nvim_win_set_config(win, geometry())
            end
          end
          view:refresh()
        end
      end,
    })
  end
  view.mode = opts.mode or "status"
  if opts.id then
    local info = manager:explain(opts.id)
    view.include_inactive = info.selected == false or view.include_inactive
    view.expanded[opts.id], view.filter = true, opts.id
  end
  local win = view:window()
  if win then
    vim.api.nvim_set_current_win(win)
  else
    view.float = Float.open({ context = context, buf = view.buf, enter = true, config = geometry() })
    win = assert(view.float.win)
  end
  view.win = win
  Window.set_options(win, {
    wrap = false,
    number = false,
    relativenumber = false,
    signcolumn = "no",
    cursorline = true,
    cursorlineopt = "line",
    foldcolumn = "0",
    colorcolumn = "",
    winbar = "",
    statuscolumn = "",
    spell = false,
    list = false,
    scrolloff = 0,
    sidescrolloff = 0,
    winhighlight = "Normal:PluginToolsNormal,FloatBorder:PluginToolsBorder,FloatTitle:PluginToolsTitle,FloatFooter:PluginToolsMuted,CursorLine:PluginToolsCursorLine",
  })
  view:attach(manager.last_operation)
  return view
end

return M
