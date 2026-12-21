local check = require("plugin_tools.util").check
local M = {}
function M.merge(node, value)
  local events = type(value) == "string" and { value } or value
  check(type(events) == "table" and vim.islist(events) and #events > 0, node.id .. ": expected event name or list")
  for _, item in ipairs(events) do
    local spec = type(item) == "string" and { event = item } or item
    check(
      type(spec) == "table"
        and type(spec.event) == "string"
        and spec.event:match("^%w+$")
        and vim.fn.exists("##" .. spec.event) == 1,
      node.id .. ": invalid event"
    )
    check(
      spec.pattern == nil or type(spec.pattern) == "string" and spec.pattern ~= "",
      node.id .. ": invalid event pattern"
    )
    for k in pairs(spec) do
      check(k == "event" or k == "pattern", node.id .. ": unknown event field " .. k)
    end
    table.insert(node.events, { event = spec.event, pattern = spec.pattern or "*" })
  end
end
function M.register(node, subscribe)
  for _, spec in ipairs(node.events) do
    subscribe(node.id, spec.event, spec.pattern, function(ev)
      return { kind = "event", event = ev.event, buf = ev.buf, match = ev.match }
    end)
  end
end
return M
