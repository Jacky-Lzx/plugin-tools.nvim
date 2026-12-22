local M = {}
local sequence = 0

-- All paths into Manager:activate retire the same subscriptions, including
-- explicit activation, prerequisites and dependencies.
local function describe(n)
  local labels = {}
  if n.idle then
    table.insert(labels, "Idle " .. n.idle .. "ms")
  end
  if n.file then
    table.insert(labels, "File")
  end
  if #n.ft > 0 then
    table.insert(labels, "FileType " .. table.concat(n.ft, ","))
  end
  for _, spec in ipairs(n.events) do
    table.insert(labels, spec.event .. (spec.pattern == "*" and "" or " " .. spec.pattern))
  end
  local names = vim.tbl_keys(n.commands)
  table.sort(names)
  for _, name in ipairs(names) do
    table.insert(labels, ":" .. name)
  end
  for _, key in ipairs(n.keys) do
    table.insert(labels, key.mode .. " " .. key.lhs)
  end
  return table.concat(labels, " / ")
end

function M.watch(manager, started)
  sequence = sequence + 1
  ---@type integer?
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
    manager.states[id].waiting = nil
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
      local function dispatch(ev)
        for _, entry in ipairs(bucket.entries) do
          if pending[entry.id] then
            local cause = entry.match(ev)
            if cause then
              manager:activate(entry.id, cause)
            end
          end
        end
      end
      function bucket.dispatch(ev)
        if bucket.count > 1 then
          manager.runtime:batch(function()
            dispatch(ev)
          end)
        else
          dispatch(ev)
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

  local catchup, idle = {}, {}
  for _, id in ipairs(manager.graph.activation_order) do
    local n, state = manager.graph.nodes[id], manager.states[id]
    if n.triggered and #n.keys > 0 and state.phase ~= "missing" then
      require("plugin_tools.triggers.key").register(manager, n)
    end
    if n.triggered and state.phase ~= "ready" and state.phase ~= "missing" then
      pending[id] = {}
      state.waiting = describe(n)
      if n.idle then
        table.insert(idle, id)
      end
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
  if #idle > 0 then
    require("plugin_tools.triggers.idle").watch(manager, group, pending, idle)
  end
  if manager.timings.enabled then
    manager.timings.trigger_ms = (vim.uv.hrtime() - started) / 1e6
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
