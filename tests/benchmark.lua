-- Keep fixture creation and aggregation outside the measured processes.
local repo = vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(arg[0], ":p")))
vim.opt.rtp:prepend(vim.env.BASE_TOOLS_PATH or "../base-tools.nvim")
vim.opt.rtp:prepend(repo)
local samples = tonumber(vim.env.BENCH_SAMPLES or "15")
assert(samples and samples > 0 and samples % 1 == 0, "BENCH_SAMPLES must be a positive integer")
local output = vim.fn.fnamemodify(vim.env.BENCH_OUTPUT or repo .. "/benchmark-results.json", ":p")
local root = vim.fn.tempname()
local results = {
  environment = vim.split(vim.fn.execute("version"), "\n", { trimempty = true })[1],
  samples = samples,
  cache = "warm OS cache; fresh Neovim process per sample",
  results = {},
}

local function measure(count)
  local result = vim
    .system({
      vim.v.progpath,
      "--headless",
      "-u",
      "NONE",
      "-i",
      "NONE",
      "--noplugin",
      "-l",
      "tests/fixtures/benchmark.lua",
    }, {
      cwd = repo,
      text = true,
      env = {
        PLUGIN_TOOLS_BENCH_ROOT = root,
        PLUGIN_TOOLS_BENCH_COUNT = tostring(count),
        NVIM_LOG_FILE = root .. "/nvim.log",
        XDG_CACHE_HOME = root .. "/cache",
        XDG_STATE_HOME = root .. "/state",
      },
    })
    :wait(30000)
  assert(result.code == 0, result.stderr)
  local data = vim.json.decode(result.stdout)
  assert(data.count == count)
  return data
end

local function run()
  for i = 1, 500 do
    vim.fn.mkdir(root .. "/p" .. i, "p")
  end
  for _, count in ipairs({ 10, 100, 500 }) do
    measure(count)
    local measured = {}
    for i = 1, samples do
      measured[i] = measure(count)
    end
    ---@type table<string, integer|{median: number, p95: number}>
    local record = { plugins = count }
    for _, key in ipairs({ "setup_ms", "memory_kib", "ready_call_ns" }) do
      local values = vim.tbl_map(function(sample)
        return sample[key]
      end, measured)
      table.sort(values)
      local middle = (samples + 1) / 2
      record[key] = {
        median = (values[math.floor(middle)] + values[math.ceil(middle)]) / 2,
        p95 = values[math.floor(samples * 0.95) + 1],
      }
    end
    table.insert(results.results, record)
  end
  require("plugin_tools.util").write_json(output, results)
  print(output .. "\n" .. table.concat(vim.fn.readfile(output), "\n"))
end

local ok, err = xpcall(run, debug.traceback)
vim.fn.delete(root, "rf")
if not ok then
  error(err, 0)
end
