local V = require("base_tools.config.validators")
local U = require("plugin_tools.util")
local P = require("plugin_tools.graph.provenance")

local M = {}

local nonempty = V.nonempty_string()
local boolean = V.type("boolean")
local optional_boolean = V.optional(boolean)

local function valid_build(value)
  return type(value) == "function" or (type(value) == "table" and vim.islist(value) and #value > 0)
end

-- Scalar values must agree across declarations. Validate only after selection and merging.
local scalars = {
  { key = "source", validate = nonempty },
  { key = "dir", validate = nonempty },
  { key = "version", validate = nonempty },
  { key = "main", validate = nonempty },
  { key = "path", validate = nonempty },
  { key = "dev", validate = boolean, message = "dev must be boolean" },
  { key = "start", validate = boolean, message = "start must be boolean" },
  { key = "file", validate = boolean, message = "file must be boolean" },
  { key = "config", validate = V.any_of(V.type("function"), V.one_of({ false })) },
  { key = "build", validate = valid_build, message = "build must be argv or a function" },
  {
    key = "mount",
    validate = V.one_of({ "startup", "on-demand" }),
    message = "mount must be 'startup' or 'on-demand'",
  },
  { key = "idle", validate = V.integer(1, 2147483647), message = "idle must be a positive integer in milliseconds" },
}

local fields = {
  id = true,
  origin = true,
  children = true,
  dependencies = true,
  after = true,
  enabled = true,
  optional = true,
  ft = true,
  keys = true,
  cmd = true,
  event = true,
  opts = true,
}
for _, field in ipairs(scalars) do
  fields[field.key] = true
end

local function valid_id(id)
  return type(id) == "string" and id:match("^%w[%w_.-]*$") ~= nil
end

local function list(value, label)
  U.check(type(value) == "table" and vim.islist(value), label .. " must be a list")
  return value
end

local function validate_declaration(spec)
  U.check(type(spec) == "table" and valid_id(spec.id), "each spec needs a safe, unique id")
  local id = spec.id
  U.check(spec.origin == nil or nonempty(spec.origin), id .. ": invalid origin")
  for key in pairs(spec) do
    U.check(fields[key], id .. ": unknown field " .. tostring(key))
  end
  U.check(optional_boolean(spec.optional), id .. ": optional must be boolean")
  local enabled = spec.enabled
  if type(enabled) == "function" then
    enabled = enabled()
  end
  U.check(optional_boolean(enabled), id .. ": enabled must be boolean or a predicate")
  return enabled ~= false
end

local function expand(specs)
  local selected, waiting, pending, inputs = {}, {}, {}, {}
  local function enqueue(item)
    item.selected = true
    pending[#pending + 1] = item
  end

  local function prepare(spec)
    local item = { spec = spec, enabled = validate_declaration(spec) }
    if not item.enabled then
      return item
    end

    local id = spec.id
    if spec.optional and not selected[id] then
      waiting[id] = waiting[id] or {}
      table.insert(waiting[id], item)
      return item
    end

    if not selected[id] then
      selected[id] = true
      for _, candidate in ipairs(waiting[id] or {}) do
        enqueue(candidate)
      end
      waiting[id] = nil
    end
    enqueue(item)
    return item
  end

  for _, spec in ipairs(list(specs, "specs")) do
    inputs[#inputs + 1] = prepare(spec)
  end
  -- Expand only selected subtrees. Waiting declarations are released by an
  -- explicit non-optional declaration, never by dependency references.
  local cursor = 1
  while pending[cursor] do
    local item = pending[cursor]
    item.children = {}
    for _, child in ipairs(list(item.spec.children or {}, item.spec.id .. ".children")) do
      item.children[#item.children + 1] = prepare(child)
    end
    cursor = cursor + 1
  end
  return inputs
end

local function inactive_nodes(nodes, declarations, unselected)
  local inactive = {}
  for id, contributions in pairs(declarations) do
    if not nodes[id] then
      local phase = unselected[id] and "unselected" or "disabled"
      local parents, root = {}, false
      for _, declaration in ipairs(contributions) do
        if declaration.parent then
          parents[declaration.parent] = true
        else
          root = true
        end
      end
      inactive[id] = {
        id = id,
        package = id,
        dir = "",
        managed = false,
        selected = false,
        parents = vim.tbl_keys(parents),
        root = root,
        declarations = contributions,
        dependencies = {},
        after = {},
        ft = {},
        opts = {},
        option_history = {},
        referenced_by = {},
        mount = "none",
        start = false,
        state = {
          phase = phase,
          reason = phase == "disabled" and "all declarations disabled"
            or "optional declaration has no enabled selector",
        },
      }
      table.sort(inactive[id].parents)
    end
  end
  return inactive
end

local function record_declaration(contributions, item, parent, position, inherited_origin)
  local spec, enabled = item.spec, item.enabled
  local declaration = {
    origin = spec.origin or inherited_origin or "manifest",
    position = position,
    index = #contributions + 1,
    parent = parent and parent.id,
    enabled = enabled,
    optional = spec.optional == true,
    selection = not enabled and "disabled" or item.selected and "selected" or "unselected",
    fields = {},
  }
  for key in pairs(spec) do
    if key ~= "id" and key ~= "origin" and key ~= "children" then
      declaration.fields[#declaration.fields + 1] = key
    end
  end
  table.sort(declaration.fields)
  contributions[#contributions + 1] = declaration
  return declaration
end

local function new_node(id, contributions)
  return {
    id = id,
    opts = {},
    dependencies = {},
    after = {},
    after_set = {},
    keys = {},
    commands = {},
    events = {},
    ft = {},
    ft_set = {},
    parents = {},
    roots = false,
    declarations = contributions,
    option_history = {},
    field_origins = {},
  }
end

local function merge_ownership(n, spec, parent, label)
  local id = n.id
  if parent then
    n.parents[parent.id] = true
  else
    n.roots = true
  end
  local owner = (spec.source or spec.dir) and id or (parent and parent.owner or id)
  if n.owner and n.owner ~= owner then
    U.fail(id .. ": conflicting package ownership between " .. n.owner_origin .. " and " .. label)
  end
  n.owner = owner
  n.owner_origin = n.owner_origin or label
end

local function merge_scalars(n, spec, label)
  for _, field in ipairs(scalars) do
    local key = field.key
    local value = spec[key]
    if value ~= nil then
      if n[key] ~= nil and not vim.deep_equal(n[key], value) then
        U.fail(n.id .. ": conflicting " .. key .. " between " .. n.field_origins[key] .. " and " .. label)
      end
      n[key] = value
      n.field_origins[key] = n.field_origins[key] or label
    end
  end
end

local function merge_options(n, opts, declaration)
  if opts == nil then
    return
  end
  U.check(type(opts) == "table", n.id .. ": opts must be a table")
  P.options(n.option_history, n.opts, opts, declaration)
  U.merge_into(n.opts, opts)
end

local function merge_dependencies(n, dependencies)
  local id = n.id
  for _, dep in ipairs(list(dependencies or {}, id .. ".dependencies")) do
    local target, optional
    if type(dep) == "string" then
      target, optional = dep, false
    else
      U.check(type(dep) == "table", id .. ": invalid dependency")
      for key in pairs(dep) do
        U.check(key == "id" or key == "optional", id .. ": invalid dependency field " .. tostring(key))
      end
      U.check(optional_boolean(dep.optional), id .. ": optional must be boolean")
      target, optional = dep.id, dep.optional == true
    end
    U.check(valid_id(target), id .. ": invalid dependency id")
    -- A required reference wins regardless of declaration order.
    n.dependencies[target] = n.dependencies[target] ~= false and optional
  end
end

local function append_unique(values, seen, value)
  if not seen[value] then
    values[#values + 1] = value
    seen[value] = true
  end
end

local function merge_triggers(n, spec)
  local id = n.id
  if spec.keys ~= nil then
    require("plugin_tools.triggers.key").merge(n, spec.keys)
  end
  if spec.cmd ~= nil then
    require("plugin_tools.triggers.command").merge(n, spec.cmd)
  end
  if spec.event ~= nil then
    require("plugin_tools.triggers.event").merge(n, spec.event)
  end
  for _, ft in ipairs(list(spec.ft or {}, id .. ".ft")) do
    U.check(
      type(ft) == "string" and ft ~= "" and not ft:find("[*,%[%]{}?]"),
      id .. ": ft must contain literal filetypes"
    )
    append_unique(n.ft, n.ft_set, ft)
  end
end

local function merge_after(n, after)
  for _, target in ipairs(list(after or {}, n.id .. ".after")) do
    U.check(valid_id(target), n.id .. ": invalid after id")
    append_unique(n.after, n.after_set, target)
  end
end

function M.resolve(specs)
  local nodes, order, disabled, declarations, unselected = {}, {}, {}, {}, {}
  local function add(item, parent, position, inherited_origin)
    local spec, enabled = item.spec, item.enabled
    local id = spec.id
    local contributions = declarations[id] or {}
    declarations[id] = contributions
    local declaration = record_declaration(contributions, item, parent, position, inherited_origin)
    if not enabled then
      disabled[id] = true
      return
    end
    if not item.selected then
      unselected[id] = true
      return
    end
    local n = nodes[id]
    if not n then
      n = new_node(id, contributions)
      nodes[id], order[#order + 1] = n, id
    end

    local label = P.label(declaration)
    merge_ownership(n, spec, parent, label)
    merge_scalars(n, spec, label)
    merge_options(n, spec.opts, declaration)
    merge_dependencies(n, spec.dependencies)
    merge_triggers(n, spec)
    merge_after(n, spec.after)

    for index, child in ipairs(item.children) do
      add(child, n, position .. ".children[" .. index .. "]", declaration.origin)
    end
  end
  for index, item in ipairs(expand(specs)) do
    add(item, nil, "specs[" .. index .. "]")
  end

  return {
    nodes = nodes,
    order = order,
    disabled = disabled,
    inactive = inactive_nodes(nodes, declarations, unselected),
  }
end

local function resolve_startup(n)
  local id = n.id
  local lazy = n.idle ~= nil or #n.keys > 0 or next(n.commands) ~= nil or n.file or #n.events > 0
  n.triggered = lazy or #n.ft > 0
  if lazy and n.owner == id and not n.mount then
    n.mount = "on-demand"
  end
  if n.start == nil then
    n.start = n.roots and n.mount ~= "on-demand" and not n.triggered
  end
  U.check(not n.start or not lazy, id .. ": triggers require start = false")
  U.check(not n.start or #n.ft == 0, id .. ": ft requires start = false")
end

function M.validate(n)
  local id = n.id
  U.check(not (n.source and n.dir), id .. ": source and dir are mutually exclusive")
  for _, field in ipairs(scalars) do
    local value = n[field.key]
    if value ~= nil and not field.validate(value) then
      U.fail(id .. ": " .. (field.message or "invalid " .. field.key))
    end
  end
  resolve_startup(n)
end

return M
