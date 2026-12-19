---@mod jank.folders Folder settings (.jankfolder)
--- Reads optional `.jankfolder` files. Like `.gitignore`, a file applies to
--- its folder and everything below it; deeper files override shallower ones.
---
---   [settings]          per-folder options, `key = value`
---   show_hidden = false
---
---   [ignore]            gitignore-style patterns, relative to this folder
---   build/
---   *.tmp

local M = {}

M.FILENAME = ".jankfolder"

--- Options a .jankfolder may set, with their expected type.
M.options = {
  show_hidden = "boolean",
  show_gitignored = "boolean",
}

local function parse_value(v)
  v = vim.trim(v)
  if v == "true" then
    return true
  elseif v == "false" then
    return false
  elseif tonumber(v) then
    return tonumber(v)
  end
  return (v:gsub('^"(.*)"$', "%1"):gsub("^'(.*)'$", "%1"))
end

--- Compile one gitignore-style pattern line.
local function compile(line)
  local negate = line:sub(1, 1) == "!"
  if negate then
    line = line:sub(2)
  end
  local dir_only = line:sub(-1) == "/"
  line = line:gsub("/+$", "")
  local anchored = line:find("/") ~= nil
  line = line:gsub("^/", "")
  if line == "" then
    return nil
  end
  local ok, pat = pcall(vim.glob.to_lpeg, anchored and line or ("**/" .. line))
  if not ok then
    return nil
  end
  return { pat = pat, negate = negate, dir_only = dir_only }
end

--- Parse the text of a .jankfolder file.
---@return { settings: table, ignore: table[], errors: string[] }
function M.parse(lines)
  local out = { settings = {}, ignore = {}, errors = {} }
  local section
  for i, raw in ipairs(lines) do
    local line = vim.trim(raw)
    if line == "" or line:match("^[#;]") then
      -- comment
    elseif line:match("^%[.*%]$") then
      section = line:sub(2, -2):lower()
      if section ~= "settings" and section ~= "ignore" then
        table.insert(out.errors, ("line %d: unknown section [%s]"):format(i, section))
      end
    elseif section == "settings" then
      local key, value = line:match("^([%w_]+)%s*=%s*(.-)$")
      if not key then
        table.insert(out.errors, ("line %d: expected key = value"):format(i))
      elseif not M.options[key] then
        table.insert(out.errors, ("line %d: %s can't be set per folder"):format(i, key))
      else
        local v = parse_value(value)
        if type(v) ~= M.options[key] then
          table.insert(out.errors, ("line %d: %s must be a %s"):format(i, key, M.options[key]))
        else
          out.settings[key] = v
        end
      end
    elseif section == "ignore" then
      local rule = compile(line)
      if rule then
        table.insert(out.ignore, rule)
      end
    end
  end
  return out
end

---@class JankFolders
local Folders = {}
Folders.__index = Folders

--- Folder settings for a project rooted at `root`.
function M.new(root)
  return setmetatable({ root = root, cache = {} }, Folders)
end

--- The parsed .jankfolder of `dir`, or false when there is none.
function Folders:get(dir)
  local cached = self.cache[dir]
  if cached ~= nil then
    return cached
  end
  local path = dir .. "/" .. M.FILENAME
  local ok, lines = pcall(vim.fn.readfile, path)
  local result = false
  if ok and vim.uv.fs_stat(path) then
    result = M.parse(lines)
    if #result.errors > 0 then
      vim.notify(("jank: %s:\n  %s"):format(path, table.concat(result.errors, "\n  ")), vim.log.levels.WARN)
    end
  end
  self.cache[dir] = result
  return result
end

--- Forget the cached file of `dir` (it changed on disk).
function Folders:invalidate(dir)
  self.cache[dir] = nil
end

--- Folders from the project root down to `dir`, inclusive.
function Folders:chain(dir)
  local out = { self.root }
  if dir == self.root then
    return out
  end
  local rel = dir:sub(#self.root + 2)
  local cur = self.root
  for part in rel:gmatch("[^/]+") do
    cur = cur .. "/" .. part
    table.insert(out, cur)
  end
  return out
end

--- Value of a per-folder option for entries inside `dir`, or nil when no
--- .jankfolder from the root down to `dir` sets it.
function Folders:setting(dir, key)
  local value
  for _, d in ipairs(self:chain(dir)) do
    local f = self:get(d)
    if f and f.settings[key] ~= nil then
      value = f.settings[key]
    end
  end
  return value
end

--- Whether an [ignore] pattern hides `path` (inside directory `dir`).
function Folders:ignored(dir, path, is_dir)
  local result = false
  for _, d in ipairs(self:chain(dir)) do
    local f = self:get(d)
    if f and #f.ignore > 0 then
      local rel = path:sub(#d + 2)
      for _, rule in ipairs(f.ignore) do
        if (is_dir or not rule.dir_only) and rule.pat:match(rel) then
          result = not rule.negate
        end
      end
    end
  end
  return result
end

return M
