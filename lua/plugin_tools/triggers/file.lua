local M = {}

---@param win integer
local function is_normal_window(win)
  return vim.api.nvim_win_get_config(win).relative == ""
end

local function match(ev)
  local buf = ev.buf
  if not vim.api.nvim_buf_is_valid(buf) or vim.bo[buf].buftype ~= "" or not vim.bo[buf].buflisted then
    return
  end
  local path = vim.api.nvim_buf_get_name(buf)
  if path == "" or path:match("^%a[%w+.-]*://") or vim.bo[buf].filetype == "netrw" then
    return
  end
  local wins = vim.fn.win_findbuf(buf)
  if #wins > 0 and not vim.iter(wins):any(is_normal_window) then
    return
  end
  local stat = vim.uv.fs_stat(path)
  if stat and stat.type ~= "file" then
    return
  end
  return { kind = "file", path = path, buf = buf, event = ev.event }
end
function M.register(node, subscribe)
  for _, event in ipairs({ "BufReadPre", "BufNewFile", "BufFilePost", "BufEnter", "FileType" }) do
    subscribe(node.id, event, "*", match)
  end
  return match
end
return M
