local M = vim.tbl_extend("force", {}, require("plugin_tools.bootstrap"))

function M.set_runtime_paths(paths)
  local encoded = {}
  for i, path in ipairs(paths) do
    encoded[i] = vim.fn.escape(path, ",\\")
  end
  vim.api.nvim_set_option_value("runtimepath", table.concat(encoded, ","), {})
end

function M.mkdir(path)
  local ok, err = require("base_tools.file").ensure_directory(path, { mode = 511 }) -- 0777 before umask
  M.check(ok, "cannot create directory " .. path .. ": " .. tostring(err))
end

function M.write_json(path, value)
  M.mkdir(vim.fs.dirname(path))
  local ok, err = require("base_tools.file").write_json_atomic(path, value, {
    indent = 2,
    sort_keys = true,
    trailing_newline = true,
  })
  M.check(ok, "cannot write " .. path .. ": " .. tostring(err))
end

-- The graph owns base exclusively. Copy incoming values once; maps merge in
-- place while lists and explicit empty tables replace the previous key.
function M.merge_into(base, extra)
  for key, value in pairs(extra) do
    if
      type(value) == "table"
      and next(value)
      and not vim.islist(value)
      and type(base[key]) == "table"
      and not vim.islist(base[key])
    then
      M.merge_into(base[key], value)
    else
      base[key] = vim.deepcopy(value)
    end
  end
end

return M
