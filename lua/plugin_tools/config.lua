-- Configuration is per manager and must also work in the standalone installer.
local U = require("plugin_tools.util")
local M = {}

---@param opts? plugin_tools.Options
---@return plugin_tools.Options
function M.resolve(opts)
  U.check(opts == nil or type(opts) == "table", "expected an options table")
  opts = vim.deepcopy(opts or {})
  for _, key in ipairs({ "auto_install", "strict", "commands", "profile" }) do
    U.check(opts[key] == nil or type(opts[key]) == "boolean", key .. " must be boolean")
    opts[key] = opts[key] ~= false
  end
  for _, key in ipairs({ "root", "lockfile", "url_format" }) do
    U.check(opts[key] == nil or type(opts[key]) == "string" and opts[key] ~= "", key .. " must be a nonempty string")
  end
  for key, default in pairs({ concurrency = 4, git_timeout = 120000 }) do
    local value = opts[key]
    U.check(
      value == nil or type(value) == "number" and value >= 1 and value % 1 == 0,
      key .. " must be a positive integer"
    )
    opts[key] = value or default
  end
  U.check(opts.specs == nil or type(opts.specs) == "table" and vim.islist(opts.specs), "specs must be a list")
  if opts.dev ~= nil then
    U.check(
      type(opts.dev) == "table" and type(opts.dev.path) == "string" and opts.dev.path ~= "",
      "dev.path is required"
    )
    U.check(opts.dev.fallback == nil or type(opts.dev.fallback) == "boolean", "dev.fallback must be boolean")
  end
  opts.specs = opts.specs or {}
  return opts
end

return M
