-- Combine only manager-owned, contiguous runtime roots; user roots stay barriers.
local M = {}
local uv = vim.uv
local bundles, dependents = {}, {}
local function stamp(path)
  local s = uv.fs_stat(path)
  return s and { s.size, s.mtime.sec, s.mtime.nsec, s.ctime.sec, s.ctime.nsec } or false
end
local function read(path)
  return vim.fn.readfile(path)
end
local function valid(index, entries, directory)
  if type(index) ~= "table" or index.schema ~= 1 or not vim.deep_equal(index.entries, entries) then
    return false
  end
  if type(index.inputs) ~= "table" or type(index.tags) ~= "table" then
    return false
  end
  for _, input in ipairs(index.inputs) do
    if not vim.deep_equal(input.stamp, stamp(input.path)) then
      return false
    end
  end
  for _, name in ipairs(index.tags) do
    if not uv.fs_stat(directory .. "/doc/" .. name) then
      return false
    end
  end
  return true
end
local function track(directory, entries)
  bundles[directory] = vim.deepcopy(entries)
  for _, entry in ipairs(entries) do
    dependents[entry.root] = dependents[entry.root] or {}
    dependents[entry.root][directory] = true
  end
end
local function combine(entries)
  local parent = vim.fn.stdpath("cache") .. "/plugin-tools/help-bundles"
  local key = {}
  for _, entry in ipairs(entries) do
    key[#key + 1] = entry.cache .. "\n" .. entry.root
  end
  local directory = parent .. "/" .. vim.fn.sha256(table.concat(key, "\n"))
  local ok, index = pcall(function()
    return vim.json.decode(table.concat(read(directory .. "/index.json"), "\n"))
  end)
  if ok and valid(index, entries, directory) then
    track(directory, entries)
    return directory
  end
  local inputs, languages, sequence = {}, {}, 0
  for _, entry in ipairs(entries) do
    -- Include the checkout's own tags at their original position. Stale or
    -- duplicate tags must retain priority relative to the following package.
    for _, root in ipairs({ entry.cache, entry.root }) do
      local doc = root .. "/doc"
      inputs[#inputs + 1] = { path = doc, stamp = stamp(doc) }
      if uv.fs_stat(doc) then
        local names = {}
        for name, kind in vim.fs.dir(doc) do
          if kind == "file" and (name == "tags" or name:match("^tags%-[a-z][a-z]$")) then
            names[#names + 1] = name
          end
        end
        table.sort(names)
        for _, name in ipairs(names) do
          local file = doc .. "/" .. name
          local before = stamp(file)
          local language = languages[name] or { rows = {}, seen = {} }
          languages[name] = language
          for _, line in ipairs(read(file)) do
            if line:match("^!_TAG_FILE_ENCODING\t") then
              assert(not language.encoding or language.encoding == line, "Mixed help tag encodings")
              language.encoding = line
            elseif line ~= "" and not line:match("^!_TAG_") then
              local tag, target, address = line:match("^(.-)\t([^\t]+)\t(.*)$")
              assert(tag and target and address, "Malformed help tag: " .. file)
              if not target:match("^/") and not target:match("^%a:[/\\]") then
                target = vim.fs.normalize(doc .. "/" .. target)
              end
              local normalized = tag .. "\t" .. target .. "\t" .. address
              if not language.seen[normalized] then
                sequence = sequence + 1
                language.rows[#language.rows + 1] = { tag = tag, text = normalized, order = sequence }
                language.seen[normalized] = true
              end
            end
          end
          assert(vim.deep_equal(before, stamp(file)), "Help index changed during aggregation: " .. file)
          inputs[#inputs + 1] = { path = file, stamp = before }
        end
      end
    end
  end
  vim.fn.mkdir(parent, "p")
  local stage = assert(uv.fs_mkdtemp(parent .. "/.build-XXXXXX"))
  local built, failure = xpcall(function()
    vim.fn.mkdir(stage .. "/doc", "p")
    local tags = {}
    for name, language in pairs(languages) do
      table.sort(language.rows, function(a, b)
        return a.tag == b.tag and a.order < b.order or a.tag < b.tag
      end)
      local lines = { "!_TAG_FILE_SORTED\t1\t/0=unsorted, 1=sorted/" }
      if language.encoding then
        lines[#lines + 1] = language.encoding
      end
      for _, row in ipairs(language.rows) do
        lines[#lines + 1] = row.text
      end
      assert(vim.fn.writefile(lines, stage .. "/doc/" .. name) == 0)
      tags[#tags + 1] = name
    end
    table.sort(tags)
    vim.fn.mkdir(directory .. "/doc", "p")
    for _, name in ipairs(tags) do
      assert(uv.fs_rename(stage .. "/doc/" .. name, directory .. "/doc/" .. name))
    end
    for name in vim.fs.dir(directory .. "/doc") do
      if (name == "tags" or name:match("^tags%-[a-z][a-z]$")) and not languages[name] then
        assert(uv.fs_unlink(directory .. "/doc/" .. name))
      end
    end
    assert(
      vim.fn.writefile(
        { vim.json.encode({ schema = 1, entries = entries, inputs = inputs, tags = tags }) },
        stage .. "/index.json"
      ) == 0
    )
    assert(uv.fs_rename(stage .. "/index.json", directory .. "/index.json"))
  end, debug.traceback)
  vim.fn.delete(stage, "rf")
  assert(built, failure)
  track(directory, entries)
  return directory
end
local function safely(entries)
  local ok, result = pcall(combine, entries)
  if ok then
    return result
  end
  vim.schedule(function()
    vim.notify("plugin-tools: cannot combine help indexes: " .. tostring(result), vim.log.levels.WARN)
  end)
end
function M.refresh(root)
  for directory in pairs(dependents[root] or {}) do
    safely(bundles[directory])
  end
end
function M.paths(paths, sources, owned)
  local result, views, group, entries = {}, {}, {}, {}
  local function flush()
    local view = #entries > 1 and safely(entries)
    local inserted = false
    for _, path in ipairs(group) do
      if view and sources[path] then
        if not inserted then
          result[#result + 1], views[view], inserted = view, true, true
        end
      else
        result[#result + 1] = path
      end
    end
    group, entries = {}, {}
  end
  for _, path in ipairs(paths) do
    if owned[path] then
      group[#group + 1] = path
      if sources[path] then
        entries[#entries + 1] = { cache = path, root = sources[path] }
      end
    else
      flush()
      result[#result + 1] = path
    end
  end
  flush()
  return result, views
end
return M
