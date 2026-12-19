---@mod jank.tree Tree model
--- Directory and file nodes with expanded state, filtering and sorting.
--- Knows nothing about windows, buffers, git or the filesystem.

local M = {}

---@class JankNode
---@field path string absolute path
---@field name string
---@field type "directory"|"file"
---@field link boolean? true for symlinks
---@field parent JankNode?
---@field children JankNode[]? nil until loaded
---@field expanded boolean
---@field depth integer 0 for the root

local function join(dir, name)
  if dir:sub(-1) == "/" then
    return dir .. name
  end
  return dir .. "/" .. name
end
M.join = join

---@param root string absolute path
---@return JankNode
function M.new(root)
  return {
    path = root,
    name = vim.fs.basename(root) ~= "" and vim.fs.basename(root) or root,
    type = "directory",
    expanded = true,
    depth = 0,
  }
end

local function compare(a, b)
  if a.type ~= b.type then
    return a.type == "directory"
  end
  local la, lb = a.name:lower(), b.name:lower()
  if la ~= lb then
    return la < lb
  end
  return a.name < b.name
end

--- Replace a directory's children with `entries`, keeping the state of
--- children that still exist.
---@param node JankNode
---@param entries { name: string, type: string, link: boolean? }[]
---@return JankNode[] removed children that no longer exist
function M.set_children(node, entries)
  local old = {}
  for _, c in ipairs(node.children or {}) do
    old[c.name] = c
  end
  local children = {}
  for _, e in ipairs(entries) do
    local c = old[e.name]
    if c and c.type == e.type then
      old[e.name] = nil
      c.link = e.link
    else
      c = {
        path = join(node.path, e.name),
        name = e.name,
        type = e.type,
        link = e.link,
        parent = node,
        expanded = false,
        depth = node.depth + 1,
      }
    end
    table.insert(children, c)
  end
  table.sort(children, compare)
  node.children = children
  local removed = {}
  for _, c in pairs(old) do
    table.insert(removed, c)
  end
  return removed
end

--- Visit `node` and every loaded descendant.
---@param node JankNode
---@param fn fun(n: JankNode)
function M.walk(node, fn)
  fn(node)
  for _, c in ipairs(node.children or {}) do
    M.walk(c, fn)
  end
end

--- Visible nodes in display order, excluding the root.
---@param root JankNode
---@param filter fun(n: JankNode): boolean returns true to show the node
---@return JankNode[]
function M.flatten(root, filter)
  local out = {}
  local function visit(node)
    for _, c in ipairs(node.children or {}) do
      if filter(c) then
        table.insert(out, c)
        if c.type == "directory" and c.expanded then
          visit(c)
        end
      end
    end
  end
  visit(root)
  return out
end

--- Find a loaded node by absolute path.
---@param root JankNode
---@param path string
---@return JankNode?
function M.find(root, path)
  if path == root.path then
    return root
  end
  local prefix = root.path:sub(-1) == "/" and root.path or root.path .. "/"
  if path:sub(1, #prefix) ~= prefix then
    return nil
  end
  local node = root
  for part in path:sub(#prefix + 1):gmatch("[^/]+") do
    local next_node
    for _, c in ipairs(node.children or {}) do
      if c.name == part then
        next_node = c
        break
      end
    end
    if not next_node then
      return nil
    end
    node = next_node
  end
  return node
end

--- Collapse every directory below `node`.
function M.collapse_all(node)
  M.walk(node, function(n)
    if n.depth > 0 then
      n.expanded = false
    end
  end)
end

return M
