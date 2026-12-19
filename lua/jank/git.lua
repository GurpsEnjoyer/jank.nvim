---@mod jank.git Git status service
--- Runs `git status --porcelain=v2 -z` asynchronously and answers status
--- queries by absolute path.

local fs = require("jank.fs")

local M = {}

--- Higher wins when a file or directory has several states.
M.priority = { untracked = 1, staged = 2, unstaged = 3, conflict = 4 }

---@class JankGitStatus
---@field kind "conflict"|"unstaged"|"staged"|"untracked"
---@field letter "conflict"|"modified"|"added"|"renamed"|"untracked" symbol key
---@field deleted boolean?

local Git = {}
Git.__index = Git

--- Create a git service for `root`. `on_update()` runs after each status change.
function M.new(root, on_update)
  local self = setmetatable({
    root = root,
    on_update = on_update,
    toplevel = nil, -- nil until detected; false if not a git work tree
    gitdir = nil,
    files = {},
    dirs = {},
    ignored = {},
    untracked_dirs = {},
    running = false,
    pending = false,
    stopped = false,
  }, Git)
  self.debounced = fs.debounce(150, function()
    self:_run()
  end)
  return self
end

--- Detect the work tree, then load status.
function Git:start()
  vim.system(
    { "git", "-C", self.root, "rev-parse", "--show-toplevel", "--absolute-git-dir" },
    { text = true },
    vim.schedule_wrap(function(res)
      if self.stopped then
        return
      end
      if res.code ~= 0 then
        self.toplevel = false
        return
      end
      local lines = vim.split(vim.trim(res.stdout), "\n")
      self.toplevel = vim.fs.normalize(lines[1])
      self.gitdir = lines[2] and vim.fs.normalize(lines[2])
      if self.gitdir then
        -- Pick up staging, commits and checkouts made outside Neovim.
        self.watcher = fs.watch(self.gitdir, function(fname)
          if fname == "index" or fname == "HEAD" then
            self:refresh()
          end
        end)
      end
      self:_run()
    end)
  )
end

function Git:stop()
  self.stopped = true
  self.debounced.close()
  fs.unwatch(self.watcher)
end

function Git:is_repo()
  return self.toplevel ~= nil and self.toplevel ~= false
end

--- Request a (debounced) status refresh.
function Git:refresh()
  if self.stopped or not self:is_repo() then
    return
  end
  self.debounced.call()
end

function Git:_run()
  if self.stopped or not self:is_repo() then
    return
  end
  if self.running then
    self.pending = true
    return
  end
  self.running = true
  vim.system({
    "git",
    "--no-optional-locks",
    "-C",
    self.toplevel,
    "status",
    "--porcelain=v2",
    "-z",
    "--ignored=traditional",
    "--untracked-files=normal",
  }, { text = true }, vim.schedule_wrap(function(res)
    self.running = false
    if self.stopped then
      return
    end
    if res.code == 0 then
      self:_parse(res.stdout)
      self.on_update()
    end
    if self.pending then
      self.pending = false
      self:_run()
    end
  end))
end

--- Skip `n` space-separated fields and return the rest of the record.
local function after_fields(rec, n)
  local pos = 1
  for _ = 1, n do
    pos = rec:find(" ", pos, true)
    if not pos then
      return nil
    end
    pos = pos + 1
  end
  return rec:sub(pos)
end

--- Classify an XY pair from a "1" or "2" record.
---@return JankGitStatus
local function classify(xy)
  local x, y = xy:sub(1, 1), xy:sub(2, 2)
  if y == "M" or y == "T" then
    return { kind = "unstaged", letter = "modified" }
  elseif y == "D" then
    return { kind = "unstaged", letter = "modified", deleted = true }
  elseif x == "A" or x == "C" or y == "A" then
    return { kind = "staged", letter = "added" }
  elseif x == "R" then
    return { kind = "staged", letter = "renamed" }
  elseif x == "D" then
    return { kind = "staged", letter = "modified", deleted = true }
  end
  return { kind = "staged", letter = "modified" }
end

function Git:_parse(out)
  local files, dirs, ignored, untracked_dirs = {}, {}, {}, {}
  local top = self.toplevel
  local records = vim.split(out, "\0", { plain = true })

  local function abs(rel)
    return top .. "/" .. rel
  end

  local function mark_parents(path, kind)
    local dir = vim.fs.dirname(path)
    while dir and #dir >= #top do
      local cur = dirs[dir]
      if not cur or M.priority[kind] > M.priority[cur] then
        dirs[dir] = kind
      end
      if dir == top then
        break
      end
      dir = vim.fs.dirname(dir)
    end
  end

  local i = 1
  while i <= #records do
    local rec = records[i]
    local t = rec:sub(1, 1)
    local status, path
    if t == "1" then
      path = after_fields(rec, 8)
      status = classify(rec:sub(3, 4))
    elseif t == "2" then
      path = after_fields(rec, 9)
      status = classify(rec:sub(3, 4))
      i = i + 1 -- skip the original path
    elseif t == "u" then
      path = after_fields(rec, 10)
      status = { kind = "conflict", letter = "conflict" }
    elseif t == "?" then
      path = rec:sub(3)
      status = { kind = "untracked", letter = "untracked" }
    elseif t == "!" then
      local p = rec:sub(3):gsub("/$", "")
      ignored[abs(p)] = true
    end
    if path and status then
      local is_dir = path:sub(-1) == "/"
      local p = abs((path:gsub("/$", "")))
      if is_dir and status.kind == "untracked" then
        untracked_dirs[p] = true
        dirs[p] = "untracked"
      else
        local cur = files[p]
        if not cur or M.priority[status.kind] > M.priority[cur.kind] then
          files[p] = status
        end
      end
      mark_parents(p, status.kind)
    end
    i = i + 1
  end
  self.files, self.dirs, self.ignored, self.untracked_dirs = files, dirs, ignored, untracked_dirs
end

--- Walk from `path`'s parent up to the work tree root.
local function any_ancestor(top, path, set)
  local dir = vim.fs.dirname(path)
  while dir and #dir > #top do
    if set[dir] then
      return true
    end
    dir = vim.fs.dirname(dir)
  end
  return false
end

function Git:is_ignored(path)
  if not self:is_repo() then
    return false
  end
  return self.ignored[path] == true or any_ancestor(self.toplevel, path, self.ignored)
end

--- Status of a file, or nil when clean.
---@return JankGitStatus?
function Git:file_status(path)
  if not self:is_repo() then
    return nil
  end
  local s = self.files[path]
  if s then
    return s
  end
  if any_ancestor(self.toplevel, path, self.untracked_dirs) then
    return { kind = "untracked", letter = "untracked" }
  end
  return nil
end

--- Most important change inside a directory, or nil.
---@return "conflict"|"unstaged"|"staged"|"untracked"|nil
function Git:dir_status(path)
  if not self:is_repo() then
    return nil
  end
  local k = self.dirs[path]
  if k then
    return k
  end
  if any_ancestor(self.toplevel, path, self.untracked_dirs) then
    return "untracked"
  end
  return nil
end

return M
