---@mod jank.git Git status service
--- Runs `git status --porcelain=v2 -z` asynchronously and answers status
--- queries by absolute path. Also stages, unstages and commits.

local fs = require("jank.fs")

local M = {}

--- Higher wins when a file or directory has several states.
M.priority = { untracked = 1, staged = 2, unstaged = 3, conflict = 4 }

---@class JankGitStatus
---@field kind "conflict"|"unstaged"|"staged"|"untracked"
---@field letter "conflict"|"modified"|"added"|"deleted"|"renamed"|"untracked" symbol key

--- One line of `git status`. A file with staged and unstaged changes has one of each.
---@class JankGitChange: JankGitStatus
---@field path string absolute path
---@field rel string path from the work tree root; ends with "/" for untracked directories
---@field orig string? previous path (from the work tree root) of a renamed file

local Git = {}
Git.__index = Git

--- Create a git service for `root`. `on_update()` runs after each status change.
function M.new(root, on_update)
  local self = setmetatable({
    root = root,
    on_update = on_update,
    toplevel = nil, -- nil until detected; false if not a git work tree
    gitdir = nil,
    branch = nil, -- { name, ahead, behind }
    changes = {}, ---@type JankGitChange[]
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
        return self.on_update()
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
    "--branch",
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

local letters = { A = "added", C = "added", D = "deleted", R = "renamed" }

--- Statuses for an XY pair from a "1" or "2" record: X is staged, Y is not.
---@return JankGitStatus[]
local function classify(xy)
  local out = {}
  for i, kind in ipairs({ "staged", "unstaged" }) do
    local c = xy:sub(i, i)
    if c ~= "." then
      table.insert(out, { kind = kind, letter = letters[c] or "modified" })
    end
  end
  return out
end

function Git:_parse(out)
  local branch, changes = {}, {}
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

  local function add(rel, status, orig)
    local p = abs((rel:gsub("/$", "")))
    table.insert(changes, vim.tbl_extend("error", { path = p, rel = rel, orig = orig }, status))
    if rel:sub(-1) == "/" then
      untracked_dirs[p] = true
      dirs[p] = "untracked"
    elseif not files[p] or M.priority[status.kind] > M.priority[files[p].kind] then
      files[p] = status
    end
    mark_parents(p, status.kind)
  end

  local i = 1
  while i <= #records do
    local rec = records[i]
    local t = rec:sub(1, 1)
    if t == "1" then
      for _, status in ipairs(classify(rec:sub(3, 4))) do
        add(after_fields(rec, 8), status)
      end
    elseif t == "2" then
      i = i + 1 -- the next record is the original path
      for _, status in ipairs(classify(rec:sub(3, 4))) do
        add(after_fields(rec, 9), status, status.letter == "renamed" and records[i] or nil)
      end
    elseif t == "u" then
      add(after_fields(rec, 10), { kind = "conflict", letter = "conflict" })
    elseif t == "?" then
      add(rec:sub(3), { kind = "untracked", letter = "untracked" })
    elseif t == "!" then
      ignored[abs((rec:sub(3):gsub("/$", "")))] = true
    elseif t == "#" then
      branch.name = rec:match("^# branch%.head (.*)") or branch.name
      local ahead, behind = rec:match("^# branch%.ab %+(%d+) %-(%d+)")
      if ahead then
        branch.ahead, branch.behind = tonumber(ahead), tonumber(behind)
      end
    end
    i = i + 1
  end
  self.branch, self.changes = branch, changes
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

-- Changing the index -----------------------------------------------------------

--- Run a git command in the work tree, then reload status.
---@param cb fun(err: string?, out: string)
function Git:_exec(args, stdin, cb)
  local cmd = vim.list_extend({ "git", "--literal-pathspecs", "-C", self.toplevel }, args)
  vim.system(cmd, { text = true, stdin = stdin }, vim.schedule_wrap(function(res)
    local err = res.code ~= 0 and vim.trim(res.stderr .. "\n" .. res.stdout) or nil
    cb(err, res.stdout)
    self:_run()
  end))
end

local from_stdin = { "--pathspec-from-file=-", "--pathspec-file-nul" }

---@param changes JankGitChange[]
function Git:stage(changes, cb)
  local paths = vim.tbl_map(function(c)
    return c.rel
  end, changes)
  self:_exec(vim.list_extend({ "add", "-A" }, from_stdin), table.concat(paths, "\0"), cb)
end

---@param changes JankGitChange[]
function Git:unstage(changes, cb)
  local paths = {}
  for _, c in ipairs(changes) do
    table.insert(paths, c.rel)
    table.insert(paths, c.orig) -- nil unless renamed
  end
  self:_exec(vim.list_extend({ "reset", "-q" }, from_stdin), table.concat(paths, "\0"), cb)
end

function Git:commit(message, cb)
  self:_exec({ "commit", "--cleanup=whitespace", "-F", "-" }, message, cb)
end

function Git:is_merging()
  return fs.exists(self.gitdir .. "/MERGE_HEAD")
end

--- The message git prepared for the merge or cherry-pick in progress, if any.
---@return string[]
function Git:prepared_message()
  local path = self.gitdir .. "/MERGE_MSG"
  if not fs.exists(path) then
    return {}
  end
  return vim.tbl_filter(function(l)
    return l:sub(1, 1) ~= "#"
  end, vim.fn.readfile(path))
end

--- Lines of a blob such as "HEAD:src/a.lua" or ":2:src/a.lua", or nil when
--- it does not exist.
---@return string[]?
function Git:show(blob)
  local res = vim.system({ "git", "-C", self.toplevel, "show", blob }, { text = true }):wait()
  if res.code ~= 0 then
    return nil
  end
  return vim.split((res.stdout:gsub("\n$", "")), "\n", { plain = true })
end

return M
