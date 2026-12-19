---@mod jank.project Project lifecycle
--- Holds the open project's root, tree model and services, and emits events
--- that views and other plugins can hook into:
---
---   opened(project)        a project was opened
---   closed(project)        a project was closed
---   changed(project)       the model or git status changed; views re-render
---   show(project)          :OpenProject ran while the project is open
---   open_file(path, how)   an action wants a file opened in the editor
---   focus(path)            an action wants the cursor on a path
---
--- Each event is also fired as a `User` autocmd named Jank<Event>,
--- e.g. `JankOpened`, with `data = { root = ... }`.

local config = require("jank.config")
local folders = require("jank.folders")
local fs = require("jank.fs")
local git = require("jank.git")
local tree = require("jank.tree")

local M = {}

---@class JankProject
---@field root string
---@field tree JankNode
---@field git table
---@field watchers table<string, uv.uv_fs_event_t>
---@field current string? path of the current buffer's file
---@field mark { path: string, mode: "copy"|"cut" }?
---@field folders JankFolders .jankfolder files
---@field overrides table<string, any> per-session toggles (hidden / gitignored)

---@type JankProject?
local state = nil
local listeners = {}
local augroup = vim.api.nvim_create_augroup("JankCore", { clear = true })

--- Subscribe to an event. Returns a function that unsubscribes.
---@param event string
---@param fn function
function M.on(event, fn)
  listeners[event] = listeners[event] or {}
  table.insert(listeners[event], fn)
  return function()
    for i, f in ipairs(listeners[event] or {}) do
      if f == fn then
        table.remove(listeners[event], i)
        return
      end
    end
  end
end

function M.emit(event, ...)
  for _, fn in ipairs(vim.list_slice(listeners[event] or {})) do
    local ok, err = pcall(fn, ...)
    if not ok then
      vim.notify(("jank: %s handler failed: %s"):format(event, err), vim.log.levels.ERROR)
    end
  end
  if event == "opened" or event == "closed" or event == "changed" then
    local name = "Jank" .. event:sub(1, 1):upper() .. event:sub(2)
    local p = ...
    vim.api.nvim_exec_autocmds("User", {
      pattern = name,
      modeline = false,
      data = { root = p and p.root },
    })
  end
end

---@return JankProject?
function M.get()
  return state
end

function M.is_open()
  return state ~= nil
end

local changed_scheduled = false
--- Tell views the project changed (coalesced to one render per tick).
function M.changed()
  if changed_scheduled then
    return
  end
  changed_scheduled = true
  vim.schedule(function()
    changed_scheduled = false
    if state then
      M.emit("changed", state)
    end
  end)
end

--- Effective value of a per-folder option for entries inside `dir`:
--- a session toggle, else the nearest .jankfolder, else setup().
function M.setting(key, dir)
  if state.overrides[key] ~= nil then
    return state.overrides[key]
  end
  local v = state.folders:setting(dir or state.root, key)
  if v ~= nil then
    return v
  end
  return config.options[key]
end

--- Flip a per-folder option for the whole project for this session.
function M.toggle_setting(key)
  if not state then
    return
  end
  state.overrides[key] = not M.setting(key, state.root)
  M.changed()
end

--- Whether a node passes the [ignore], hidden and gitignored filters.
function M.visible(node)
  if not state then
    return false
  end
  local dir = node.parent and node.parent.path or state.root
  if state.folders:ignored(dir, node.path, node.type == "directory") then
    return false
  end
  if node.name == folders.FILENAME then
    return true -- always shown unless [ignore] hides it
  end
  if node.name:sub(1, 1) == "." and not M.setting("show_hidden", dir) then
    return false
  end
  if M.git_active() and state.git:is_ignored(node.path) and not M.setting("show_gitignored", dir) then
    return false
  end
  return true
end

function M.git_active()
  return state ~= nil and config.options.git.enabled and state.git:is_repo()
end

-- Filesystem ---------------------------------------------------------------

local function unwatch_subtree(node)
  tree.walk(node, function(n)
    if state.watchers[n.path] then
      fs.unwatch(state.watchers[n.path])
      state.watchers[n.path] = nil
    end
  end)
end

local dirty = {}
local flush -- debounced rescan of directories reported by watchers

--- Rescan a loaded directory, keeping expanded state.
---@param node JankNode
function M.rescan(node)
  if not state or node.type ~= "directory" then
    return
  end
  if not fs.is_dir(node.path) then
    return
  end
  state.folders:invalidate(node.path)
  local removed = tree.set_children(node, fs.scan(node.path))
  for _, r in ipairs(removed) do
    unwatch_subtree(r)
  end
  if not state.watchers[node.path] then
    local path = node.path
    state.watchers[path] = fs.watch(path, function()
      dirty[path] = true
      flush.call()
    end)
  end
end

--- Load a directory's children if they are not loaded yet.
function M.load(node)
  if node.type == "directory" and node.children == nil then
    M.rescan(node)
  end
end

--- Rescan the directory at `path` (if loaded) and refresh git status.
function M.refresh_path(path)
  if not state then
    return
  end
  local node = tree.find(state.tree, path)
  if node and node.children then
    M.rescan(node)
  end
  state.git:refresh()
  M.changed()
end

--- Rescan every loaded directory.
function M.refresh_all()
  if not state then
    return
  end
  local dirs = {}
  tree.walk(state.tree, function(n)
    if n.type == "directory" and n.children then
      table.insert(dirs, n)
    end
  end)
  for _, d in ipairs(dirs) do
    M.rescan(d)
  end
  state.git:refresh()
  M.changed()
end

--- Expand and load every ancestor of `path`. Returns its node, if found.
function M.reveal(path)
  if not state then
    return nil
  end
  local prefix = state.root .. "/"
  if path:sub(1, #prefix) ~= prefix then
    return nil
  end
  local node = state.tree
  for part in path:sub(#prefix + 1):gmatch("[^/]+") do
    M.load(node)
    node.expanded = true
    local nxt
    for _, c in ipairs(node.children or {}) do
      if c.name == part then
        nxt = c
        break
      end
    end
    if not nxt then
      return nil
    end
    node = nxt
  end
  M.changed()
  return node
end

-- Lifecycle ------------------------------------------------------------------

local function resolve_root(path)
  path = vim.fs.normalize(vim.fn.fnamemodify(path ~= nil and path ~= "" and path or vim.fn.getcwd(), ":p"))
  if #path > 1 then
    path = path:gsub("/$", "")
  end
  local markers = config.options.root_markers
  if markers and #markers > 0 then
    path = vim.fs.root(path, markers) or path
  end
  return path
end

local function on_buf_enter(buf)
  if not state or not vim.api.nvim_buf_is_valid(buf) or vim.bo[buf].buftype ~= "" then
    return
  end
  local name = vim.api.nvim_buf_get_name(buf)
  if name == "" then
    return
  end
  name = vim.fs.normalize(name)
  if state.current == name then
    return
  end
  state.current = name
  if config.options.reveal_current and M.reveal(name) then
    M.emit("focus", name, { enter = false })
  end
  M.changed()
end

--- Open a project rooted at `path` (default: cwd).
--- If a project is already open, nothing changes unless `force` is set, in
--- which case the tree is re-rooted.
---@param path string?
---@param force boolean?
---@return boolean opened
function M.open(path, force)
  if state and not force then
    M.emit("show", state)
    return false
  end
  local root = resolve_root(path)
  if not fs.is_dir(root) then
    vim.notify("jank: not a directory: " .. root, vim.log.levels.ERROR)
    return false
  end
  if state then
    M.close()
  end

  state = {
    root = root,
    tree = tree.new(root),
    watchers = {},
    folders = folders.new(root),
    overrides = {},
  }
  state.git = git.new(root, function()
    M.changed()
  end)
  dirty = {}
  flush = fs.debounce(100, function()
    if not state then
      return
    end
    local paths = vim.tbl_keys(dirty)
    dirty = {}
    for _, p in ipairs(paths) do
      local node = tree.find(state.tree, p)
      if node and node.children then
        M.rescan(node)
      end
    end
    state.git:refresh()
    M.changed()
  end)

  M.rescan(state.tree)
  if config.options.git.enabled then
    state.git:start()
  end

  vim.api.nvim_clear_autocmds({ group = augroup })
  vim.api.nvim_create_autocmd("BufEnter", {
    group = augroup,
    callback = function(ev)
      on_buf_enter(ev.buf)
    end,
  })
  vim.api.nvim_create_autocmd({ "BufWritePost", "FocusGained", "ShellCmdPost" }, {
    group = augroup,
    callback = function()
      if state then
        state.git:refresh()
      end
    end,
  })

  M.emit("opened", state)
  on_buf_enter(vim.api.nvim_get_current_buf())
  M.changed()
  return true
end

--- Close the open project, if any.
function M.close()
  if not state then
    return
  end
  local p = state
  vim.api.nvim_clear_autocmds({ group = augroup })
  for _, h in pairs(p.watchers) do
    fs.unwatch(h)
  end
  p.git:stop()
  if flush then
    flush.close()
    flush = nil
  end
  state = nil
  M.emit("closed", p)
end

-- React to setup() while a project is open.
config.on_change(function(o)
  if not state then
    return
  end
  if o.git.enabled and state.git.toplevel == nil and not state.git.stopped then
    state.git:start()
  elseif o.git.enabled and state.git.stopped then
    state.git = git.new(state.root, function()
      M.changed()
    end)
    state.git:start()
  end
  M.changed()
end)

return M
