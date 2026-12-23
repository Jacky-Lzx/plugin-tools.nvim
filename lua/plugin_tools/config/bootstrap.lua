local definition = require("plugin_tools.config.definition")
local U = require("plugin_tools.util")
local M = {}

-- Package operations can run before the manager installs its own dependencies.
---@param opts? plugin_tools.Options
---@return plugin_tools.Options
function M.resolve(opts)
  U.check(opts == nil or type(opts) == "table", "expected an options table")
  local options = vim.deepcopy(opts or {})
  for key in pairs(options) do
    U.check(definition[key] ~= nil, "Unknown config option: " .. tostring(key))
  end
  for key, field in pairs(definition) do
    if options[key] == nil then
      options[key] = vim.deepcopy(field.default)
    end
    local valid, message = field.validate(options[key])
    if not valid then
      U.fail(key .. " " .. message)
    end
  end
  return options
end

return M
