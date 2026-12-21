local M = {}

function M.register(node, subscribe)
  subscribe(node.id, "FileType", "*", function(ev)
    if vim.api.nvim_buf_is_valid(ev.buf) then
      local ft = vim.bo[ev.buf].filetype
      if node.ft_set[ft] then
        return { kind = "filetype", filetype = ft, buf = ev.buf }
      end
    end
  end)
end

return M
