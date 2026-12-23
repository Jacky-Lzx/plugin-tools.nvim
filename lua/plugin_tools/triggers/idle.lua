local M = {}

function M.watch(manager, group, pending, ids)
  local remaining = #ids
  local timer, key_ns, last_input
  local function touch()
    last_input = vim.uv.hrtime()
  end
  local function release()
    remaining = remaining - 1
    if remaining == 0 then
      if timer and not timer:is_closing() then
        timer:close()
      end
      if key_ns then
        vim.on_key(nil, key_ns)
      end
    end
  end
  for _, id in ipairs(ids) do
    table.insert(pending[id], release)
  end

  local function tick()
    timer = nil
    if remaining == 0 then
      return
    end
    local elapsed = (vim.uv.hrtime() - last_input) / 1e6
    local delay = math.huge
    for _, id in ipairs(ids) do
      if pending[id] then
        local wait = manager.graph.nodes[id].idle - elapsed
        if wait <= 0 then
          local ok, err = pcall(manager.activate, manager, id, { kind = "idle" })
          if not ok then
            require("plugin_tools.context"):error(tostring(err))
          end
          delay = 1
          break
        end
        delay = math.min(delay, math.ceil(wait))
      end
    end
    if remaining > 0 then
      timer = vim.defer_fn(tick, delay)
    end
  end

  local function start()
    if remaining > 0 then
      touch()
      key_ns = vim.on_key(touch)
      tick()
    end
  end
  if vim.v.vim_did_enter == 1 then
    start()
  else
    vim.api.nvim_create_autocmd("VimEnter", { group = group, once = true, callback = start })
  end
end
return M
