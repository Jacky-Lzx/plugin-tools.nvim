local config = require("base_tools.config").new(require("plugin_tools.config.definition"), {
  context = require("plugin_tools.context"),
})
local M = {}

-- Resolve from defaults without publishing state shared by other managers.
---@param opts? plugin_tools.Options
---@return plugin_tools.Options
function M.resolve(opts)
  return config:resolve(opts)
end

return M
