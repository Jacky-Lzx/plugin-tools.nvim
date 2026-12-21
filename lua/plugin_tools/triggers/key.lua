local check = require("plugin_tools.util").check
local M = {}
function M.merge(node, entries)
  check(type(entries) == "table" and vim.islist(entries) and #entries > 0, node.id .. ": expected keys list")
  for _, entry in ipairs(entries) do
    check(
      type(entry) == "table" and type(entry[1]) == "string" and entry[1] ~= "" and type(entry[2]) == "function",
      node.id .. ": keys require lhs and callback"
    )
    for k, v in pairs(entry) do
      check(
        k == 1
          or k == 2
          or k == "mode"
          or k == "desc" and type(v) == "string"
          or (k == "silent" or k == "nowait") and type(v) == "boolean",
        node.id .. ": invalid key field " .. k
      )
    end
    local modes = type(entry.mode) == "table" and entry.mode or { entry.mode or "n" }
    check(vim.islist(modes) and #modes > 0, node.id .. ": missing modes")
    for _, mode in ipairs(modes) do
      check(type(mode) == "string" and mode:match("^[nxsoict]$"), node.id .. ": invalid key mode")
      table.insert(
        node.keys,
        {
          lhs = entry[1],
          callback = entry[2],
          mode = mode,
          desc = entry.desc,
          silent = entry.silent ~= false,
          nowait = entry.nowait,
        }
      )
    end
  end
end

function M.register(manager, node)
  local cleanup = manager.key_cleanup or {}
  manager.key_cleanup = cleanup
  manager.clear_keys = function()
    for _, remove in ipairs(cleanup) do
      remove()
    end
    manager.key_cleanup, manager.clear_keys = nil, nil
  end
  for _, key in ipairs(node.keys) do
    local callback = manager:lazy(node.id, key.callback, key.lhs)
    vim.keymap.set(
      key.mode,
      key.lhs,
      callback,
      { unique = true, desc = key.desc, silent = key.silent, nowait = key.nowait }
    )
    table.insert(cleanup, function()
      for _, map in ipairs(vim.api.nvim_get_keymap(key.mode)) do
        if map.callback == callback then
          vim.keymap.del(key.mode, map.lhs)
          break
        end
      end
    end)
  end
end
return M
