local M = {}
local sequence = 0

-- All paths into Manager:activate retire the same subscriptions, including
-- explicit activation, prerequisites and dependencies.
function M.watch(manager)
  sequence = sequence + 1
  local group = vim.api.nvim_create_augroup("PluginToolsTriggers" .. sequence, { clear = true })
  local pending, buckets = {}, {}
  local function stop()
    if group then
      vim.api.nvim_del_augroup_by_id(group)
      group = nil
    end
    manager.release_trigger, manager.stop_watching = nil, nil
  end
  local function release(id)
    local cleanup = pending[id]
    if not cleanup then
      return
    end
    pending[id] = nil
    for _, fn in ipairs(cleanup) do
      fn()
    end
    if not next(pending) then
      stop()
    end
  end
  manager.release_trigger = release
  manager.stop_watching = function()
    for id in pairs(pending) do
      release(id)
    end
    stop()
  end

  local function subscribe(id, event, pattern, match)
    local key = event .. "\0" .. pattern
    local bucket = buckets[key]
    if not bucket then
      bucket = { entries = {}, count = 0 }
      buckets[key] = bucket
      function bucket.dispatch(ev)
        for _, entry in ipairs(bucket.entries) do
          if pending[entry.id] then
            local cause = entry.match(ev)
            if cause then
              manager:activate(entry.id, cause)
            end
          end
        end
      end
      bucket.autocmd =
        vim.api.nvim_create_autocmd(event, { group = group, pattern = pattern, callback = bucket.dispatch })
    end
    table.insert(bucket.entries, { id = id, match = match })
    bucket.count = bucket.count + 1
    table.insert(pending[id], function()
      bucket.count = bucket.count - 1
      if bucket.count == 0 then
        vim.api.nvim_del_autocmd(bucket.autocmd)
        buckets[key] = nil
      end
    end)
  end

  local catchup = {}
  for _, id in ipairs(manager.graph.activation_order) do
    local n, state = manager.graph.nodes[id], manager.states[id]
    if n.triggered and #n.keys > 0 and state.phase ~= "missing" then
      require("plugin_tools.triggers.key").register(manager, n)
    end
    if n.triggered and state.phase ~= "ready" and state.phase ~= "missing" then
      pending[id] = {}
      if #n.ft > 0 then
        local match = require("plugin_tools.triggers.filetype").register(n, subscribe)
        table.insert(catchup, { id = id, match = match })
      end
      if n.file then
        local match = require("plugin_tools.triggers.file").register(n, subscribe)
        table.insert(catchup, { id = id, match = match })
      end
      if next(n.commands) ~= nil then
        require("plugin_tools.triggers.command").register(manager, n, pending[id])
      end
      if #n.events > 0 then
        require("plugin_tools.triggers.event").register(n, subscribe)
      end
    end
  end
  if not next(pending) then
    stop()
    return
  end
  -- setup may run after FileType or in an existing session.
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if #catchup == 0 or not group then
      break
    end
    if vim.api.nvim_buf_is_loaded(buf) then
      for _, entry in ipairs(catchup) do
        local cause = pending[entry.id] and entry.match({ buf = buf })
        if cause then
          manager:activate(entry.id, cause)
        end
      end
    end
  end
end

return M
