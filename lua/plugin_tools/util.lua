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

local function format_json(value, depth)
  if type(value) ~= "table" or next(value) == nil then
    return vim.json.encode(value)
  end
  local list, keys, lines = vim.islist(value), vim.tbl_keys(value), {}
  table.sort(keys)
  local indent = string.rep("  ", depth)
  for _, key in ipairs(keys) do
    local prefix = list and "" or (vim.json.encode(key) .. ": ")
    lines[#lines + 1] = indent .. "  " .. prefix .. format_json(value[key], depth + 1)
  end
  local open, close = list and "[" or "{", list and "]" or "}"
  return open .. "\n" .. table.concat(lines, ",\n") .. "\n" .. indent .. close
end

function M.write_json(path, value)
  -- Normalize with the native codec to retain its array/object/null semantics
  -- and reject invalid values before creating a temporary file.
  local data = format_json(vim.json.decode(vim.json.encode(value)), 0) .. "\n"
  M.mkdir(vim.fs.dirname(path))
  local ok, err = require("base_tools.file").write_atomic(path, data)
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
