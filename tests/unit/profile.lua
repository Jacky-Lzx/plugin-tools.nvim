local test = require("base_tools.test")
test.it("profile startup before VimEnter", function()
  -- The runner uses -l, which has already passed the startup boundary.
  local result = vim
    .system({
      vim.v.progpath,
      "--headless",
      "-u",
      "NONE",
      "-i",
      "NONE",
      "--noplugin",
      "--cmd",
      [[lua for _, path in ipairs(vim.json.decode(vim.env.BASE_TEST_PATHS)) do vim.opt.rtp:prepend(path) end]],
      "--cmd",
      [[lua local ok, err = pcall(dofile, "tests/profile.lua"); if not ok then print(err); vim.cmd("cquit 1") end]],
      "+qa!",
    }, { text = true })
    :wait(30000)
  assert(result.code == 0, result.stdout .. result.stderr)
end)
test.run()
