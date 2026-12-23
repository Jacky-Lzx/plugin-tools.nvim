local M = {}

function M.check()
  vim.health.start("plugin-tools.nvim " .. require("plugin_tools.version"))
  local version, err = require("plugin_tools.requirements").check()
  if not version then
    vim.health.error(assert(err), { "See :help plugin-tools-quickstart" })
    return
  end
  vim.health.ok("base-tools.nvim " .. version)

  if vim.fn.executable("git") == 0 then
    vim.health.warn("Install Git to manage packages")
  end

  local plugin = package.loaded.plugin_tools
  local ok, issues = false, nil
  if plugin then
    ok = pcall(plugin.status)
  end
  if not ok then
    vim.health.info("No default manager configured; manager checks skipped.")
    return
  end

  ok, issues = pcall(plugin.diagnostics)
  if not ok then
    vim.health.error(
      "Package diagnostics failed: " .. tostring(issues),
      { "Inspect :PluginTools and the reported path" }
    )
    return
  end
  for _, issue in ipairs(issues) do
    vim.health[issue.level](issue.message, issue.advice)
  end
  if #issues == 0 then
    vim.health.ok("Configured plugin packages and loading state are valid.")
  end

  vim.health.info("Details: :PluginTools status")
end

return M
