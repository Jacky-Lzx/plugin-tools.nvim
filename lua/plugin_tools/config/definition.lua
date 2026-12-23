local V = require("base_tools.config.validators")

local boolean = V.type("boolean")
local optional_string = V.optional(V.nonempty_string())
local integer = V.integer(1)

local function positive_integer(value)
  return integer(value), "must be a positive integer"
end

local function specs(value)
  return type(value) == "table" and vim.islist(value), "must be a list"
end

local function dev(value)
  if value == nil then
    return true
  end
  if type(value) ~= "table" or type(value.path) ~= "string" or value.path == "" then
    return false, "requires a nonempty path"
  end
  return value.fallback == nil or type(value.fallback) == "boolean", "fallback must be boolean"
end

return {
  auto_install = { default = true, validate = boolean },
  strict = { default = true, validate = boolean },
  commands = { default = true, validate = boolean },
  profile = { default = true, validate = boolean },
  root = { validate = optional_string },
  lockfile = { validate = optional_string },
  url_format = { validate = optional_string },
  concurrency = { default = 4, validate = positive_integer },
  git_timeout = { default = 120000, validate = positive_integer },
  specs = { default = {}, replace = true, validate = specs },
  dev = { replace = true, validate = dev },
}
