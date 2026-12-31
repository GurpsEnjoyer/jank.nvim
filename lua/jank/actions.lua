---@mod jank.actions Actions API
--- Public Lua API used by the keymaps and by other plugins. Every action takes
--- a node or an absolute path (nil means the project root).
---
---   local actions = require("jank").actions
---   actions.open("/path/to/file", "vsplit")

local ops = require("jank.ops")
local project = require("jank.project")
local tree = require("jank.tree")

local M = {}

local function notify(msg, level)
  vim.notify("jank: " .. msg, level or vim.log.levels.INFO)
end

--- Resolve a node, a path or nil to a loaded node.
---@return JankNode?
local function resolve(arg)
  local p = project.get()
  if not p then
    notify("no project is open", vim.log.levels.WARN)
    return nil
  end
  if arg == nil then
    return p.tree
  end
  if type(arg) == "table" then
    return arg
  end
  local path = vim.fs.normalize(arg)
  return tree.find(p.tree, path) or project.reveal(path)
end

--- Directory an operation on `node` targets: the node itself if it is a
--- directory, otherwise its parent.
local function target_dir(node)
  if node.type == "directory" then
    return node
  end
  return node.parent or project.get().tree
end

local function after_change(dirs, focus)
  for _, d in ipairs(dirs) do
    project.refresh_path(d)
  end
  if focus and project.reveal(focus) then
    project.emit("focus", focus, { enter = true })
  end
end

--- Open a file in the editor, or toggle a directory.
---@param how? "edit"|"split"|"vsplit"|"tab"
function M.open(arg, how)
  local node = resolve(arg)
  if not node then
    return
  end
  if node.type == "directory" then
    if how == nil or how == "edit" then
      return M.toggle(node)
    end
    return
  end
  project.emit("open_file", node.path, how or "edit")
end

function M.open_split(arg)
  M.open(arg, "split")
end

function M.open_vsplit(arg)
  M.open(arg, "vsplit")
end

function M.open_tab(arg)
  M.open(arg, "tab")
end

--- Expand a directory, or open a file in the editor.
function M.expand(arg)
  local node = resolve(arg)
  if not node then
    return
  end
  if node.type ~= "directory" then
    return M.open(node)
  end
  project.load(node)
  node.expanded = true
  project.changed()
end

function M.collapse(arg)
  local node = resolve(arg)
  if not node then
    return
  end
  if node.type == "directory" and node.expanded and node.depth > 0 then
    node.expanded = false
    project.changed()
  elseif node.parent and node.parent.depth > 0 then
    node.parent.expanded = false
    project.changed()
    project.emit("focus", node.parent.path, { enter = true })
  end
end

function M.toggle(arg)
  local node = resolve(arg)
  if not node or node.type ~= "directory" or node.depth == 0 then
    return
  end
  if node.expanded then
    M.collapse(node)
  else
    M.expand(node)
  end
end

function M.collapse_all()
  local p = project.get()
  if p then
    tree.collapse_all(p.tree)
    project.changed()
  end
end

--- Prompt for a name and create a file, or a directory with a trailing "/",
--- in the directory under the cursor (or the directory of the file).
function M.create(arg)
  local node = resolve(arg)
  if not node then
    return
  end
  local dir = target_dir(node)
  vim.ui.input({ prompt = "Create (end with / for a directory): " }, function(input)
    if not input or vim.trim(input) == "" then
      return
    end
    input = vim.trim(input)
    local path = dir.path .. "/" .. input
    local ok, err = ops.create(path)
    if not ok then
      return notify(err, vim.log.levels.ERROR)
    end
    local clean = path:gsub("/+$", "")
    local dirs = {}
    local d = vim.fs.dirname(clean)
    while #d >= #dir.path do
      table.insert(dirs, 1, d)
      local up = vim.fs.dirname(d)
      if up == d then
        break
      end
      d = up
    end
    after_change(dirs, clean)
  end)
end

--- Create a file or directory in the project root.
function M.create_root()
  M.create(nil)
end

--- Prompt for a new name. A name with "/" is taken relative to the parent.
function M.rename(arg)
  local node = resolve(arg)
  if not node or node.depth == 0 then
    return
  end
  vim.ui.input({ prompt = "Rename to: ", default = node.name }, function(input)
    if not input or vim.trim(input) == "" or input == node.name then
      return
    end
    local parent = vim.fs.dirname(node.path)
    local dst = vim.fs.normalize(parent .. "/" .. vim.trim(input))
    local ok, err = ops.rename(node.path, dst)
    if not ok then
      return notify(err, vim.log.levels.ERROR)
    end
    after_change({ parent, vim.fs.dirname(dst) }, dst)
  end)
end

--- Delete after confirmation. Directories are deleted recursively.
function M.delete(arg)
  local node = resolve(arg)
  if not node or node.depth == 0 then
    return
  end
  local what = node.type == "directory" and "directory (recursively)" or "file"
  local choice = vim.fn.confirm(("Delete %s %s?"):format(what, node.path), "&Yes\n&No", 2)
  if choice ~= 1 then
    return
  end
  local ok, err = ops.delete(node.path)
  if not ok then
    return notify(err, vim.log.levels.ERROR)
  end
  local p = project.get()
  if p.mark and (p.mark.path == node.path or vim.startswith(p.mark.path, node.path .. "/")) then
    p.mark = nil
  end
  after_change({ vim.fs.dirname(node.path) })
end

local function set_mark(arg, mode)
  local node = resolve(arg)
  if not node or node.depth == 0 then
    return
  end
  local p = project.get()
  if p.mark and p.mark.path == node.path and p.mark.mode == mode then
    p.mark = nil
  else
    p.mark = { path = node.path, mode = mode }
    notify(("marked %s to %s; paste it into a directory"):format(node.name, mode == "copy" and "copy" or "move"))
  end
  project.changed()
end

--- Mark an entry to copy on the next paste.
function M.copy(arg)
  set_mark(arg, "copy")
end

--- Mark an entry to move on the next paste.
function M.cut(arg)
  set_mark(arg, "cut")
end

function M.clear_mark()
  local p = project.get()
  if p and p.mark then
    p.mark = nil
    project.changed()
  end
end

--- Paste the marked entry into the target directory. On a name clash, ask
--- for another name.
function M.paste(arg)
  local node = resolve(arg)
  if not node then
    return
  end
  local p = project.get()
  if not p.mark then
    return notify("nothing marked; use copy or cut first", vim.log.levels.WARN)
  end
  local mark = p.mark
  local dir = target_dir(node).path
  local src = mark.path
  if not ops.exists(src) then
    p.mark = nil
    project.changed()
    return notify("marked entry no longer exists: " .. src, vim.log.levels.ERROR)
  end

  local function attempt(name)
    local dst = dir .. "/" .. name
    if ops.exists(dst) then
      if dst == src and mark.mode == "cut" then
        p.mark = nil
        project.changed()
        return
      end
      vim.ui.input({ prompt = name .. " exists, paste as: ", default = name }, function(input)
        if input and vim.trim(input) ~= "" and vim.trim(input) ~= name then
          attempt(vim.trim(input))
        end
      end)
      return
    end
    local ok, err
    if mark.mode == "copy" then
      ok, err = ops.copy(src, dst)
    else
      ok, err = ops.rename(src, dst)
    end
    if not ok then
      return notify(err, vim.log.levels.ERROR)
    end
    if mark.mode == "cut" then
      p.mark = nil
    end
    after_change({ dir, vim.fs.dirname(src) }, dst)
  end
  attempt(vim.fs.basename(src))
end

--- Show or hide dot files across the project for this session (overrides
--- setup() and .jankfolder files).
function M.toggle_hidden()
  project.toggle_setting("show_hidden")
end

--- Show or hide gitignored files across the project for this session.
function M.toggle_gitignored()
  project.toggle_setting("show_gitignored")
end

function M.refresh()
  project.refresh_all()
end

function M.close_project()
  require("jank").close()
end

-- Open files -------------------------------------------------------------------

--- Show an open file (buffer number) in the editor.
---@param how? "edit"|"split"|"vsplit"|"tab"
function M.open_buffer(buf, how)
  if buf and vim.api.nvim_buf_is_valid(buf) then
    project.emit("open_file", vim.api.nvim_buf_get_name(buf), how or "edit")
  end
end

--- Close an open file. Windows showing it switch to the previously viewed
--- file. A modified file asks whether to save it first unless `force` is set.
function M.close_buffer(buf, force)
  if buf and vim.api.nvim_buf_is_valid(buf) then
    project.emit("close_buffer", buf, force)
  end
end

return M
