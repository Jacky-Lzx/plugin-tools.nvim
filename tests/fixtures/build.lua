-- Run as an external build in the staged checkout.
local action, value, extra = unpack(arg)
if action == "output" then
  if extra then
    vim.uv.sleep(assert(tonumber(extra)))
  end
  io.stdout:write(value)
elseif action == "append" then
  assert(vim.fn.writefile({ "built" }, value, "ab") == 0)
elseif action == "block" then
  -- A child inherits the worker process group and output pipes. Cancellation
  -- must stop both processes before the operation can complete.
  if extra then
    local options = {
      args = { "-u", "NONE", "-i", "NONE", "-l", arg[0], "block", extra },
      stdio = { nil, 1, 2 },
    }
    assert(vim.uv.spawn(vim.v.progpath, options, function() end))
  end
  assert(vim.fn.writefile({ "ready" }, value) == 0)
  vim.uv.sleep(30000)
else
  error("Unknown test build: " .. tostring(action))
end
