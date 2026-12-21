local check = require("plugin_tools.util").check
local M = {}
local api = vim.api
function M.merge(node, value)
  local commands = type(value) == "string" and { value } or value
  check(
    type(commands) == "table" and vim.islist(commands) and #commands > 0,
    node.id .. ": expected command name or list"
  )
  for _, item in ipairs(commands) do
    local spec = type(item) == "string" and { name = item } or item
    check(
      type(spec) == "table" and type(spec.name) == "string" and spec.name:match("^[A-Z]%w*$"),
      node.id .. ": invalid command"
    )
    for k, v in pairs(spec) do
      check(
        k == "name" or (k == "count" or k == "bar") and type(v) == "boolean",
        node.id .. ": invalid command option " .. k
      )
    end
    local old = node.commands[spec.name]
    check(not old or vim.deep_equal(old, spec), node.id .. ": conflicting command " .. spec.name)
    node.commands[spec.name] = vim.deepcopy(spec)
  end
end

function M.register(manager, node, cleanup)
  local proxies = {}
  table.insert(cleanup, function()
    local current = api.nvim_get_commands({})
    for name, run in pairs(proxies) do
      if current[name] and current[name].callback == run then
        api.nvim_del_user_command(name)
      end
    end
  end)
  for name, spec in pairs(node.commands) do
    local function activate()
      manager:activate(node.id, { kind = "command", command = name })
      return assert(api.nvim_get_commands({})[name], node.id .. " did not register :" .. name)
    end
    local function run(opts)
      local real = activate()
      local args = opts.fargs
      if real.nargs == "1" or real.nargs == "?" then
        args = opts.args == "" and {} or { opts.args }
      end
      local cmd = { cmd = name, bang = opts.bang, mods = opts.smods, args = args }
      if opts.range > 0 then
        if spec.count then
          cmd.count = opts.count
        else
          cmd.range = opts.range == 1 and { opts.line2 } or { opts.line1, opts.line2 }
        end
      end
      api.nvim_cmd(cmd, {})
    end
    local opts = {
      nargs = "*",
      bang = true,
      bar = spec.bar,
      force = false,
      desc = "Load " .. node.id,
      complete = function(_, line, pos)
        activate()
        return vim.fn.getcompletion(line:sub(1, pos), "cmdline")
      end,
    }
    if spec.count then
      opts.count = 0
    else
      opts.range = true
    end
    api.nvim_create_user_command(name, run, opts)
    proxies[name] = run
  end
end
return M
