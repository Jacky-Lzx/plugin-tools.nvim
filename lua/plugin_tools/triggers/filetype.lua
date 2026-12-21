local M = {}

function M.register(node, subscribe)
  local function match(ev)
    if vim.api.nvim_buf_is_valid(ev.buf) then
      local ft = vim.bo[ev.buf].filetype
      if node.ft_set[ft] then
        return { kind = "filetype", filetype = ft, buf = ev.buf }
      end
    end
  end
  subscribe(node.id, "FileType", "*", match)
  return match
end

return M
