---@mod jank.fs Filesystem scanning and watching

local uv = vim.uv
local M = {}

--- List a directory. Symlinks to directories are reported as directories.
---@param dir string
---@return { name: string, type: "directory"|"file", link: boolean }[]
function M.scan(dir)
  local out = {}
  local handle = uv.fs_scandir(dir)
  if not handle then
    return out
  end
  while true do
    local name, t = uv.fs_scandir_next(handle)
    if not name then
      break
    end
    local link = false
    if t == "link" then
      link = true
      local st = uv.fs_stat(dir .. "/" .. name)
      t = st and st.type or "file"
    elseif t == nil then
      local st = uv.fs_lstat(dir .. "/" .. name)
      t = st and st.type or "file"
    end
    table.insert(out, { name = name, type = t == "directory" and "directory" or "file", link = link })
  end
  return out
end

function M.exists(path)
  return uv.fs_lstat(path) ~= nil
end

function M.is_dir(path)
  local st = uv.fs_stat(path)
  return st ~= nil and st.type == "directory"
end

--- Watch a directory (non-recursively). `cb(filename)` runs on the main loop.
---@return uv.uv_fs_event_t?
function M.watch(path, cb)
  local h = uv.new_fs_event()
  if not h then
    return nil
  end
  local ok = h:start(path, {}, function(err, fname)
    if not err then
      vim.schedule(function()
        cb(fname)
      end)
    end
  end)
  if not ok then
    h:close()
    return nil
  end
  return h
end

function M.unwatch(h)
  if h and not h:is_closing() then
    h:stop()
    h:close()
  end
end

--- Returns a function that calls `fn` once, `ms` after the last call.
function M.debounce(ms, fn)
  local timer = uv.new_timer()
  local wrapped = vim.schedule_wrap(fn)
  local d = {}
  function d.call()
    timer:stop()
    timer:start(ms, 0, wrapped)
  end
  function d.close()
    if not timer:is_closing() then
      timer:stop()
      timer:close()
    end
  end
  return d
end

return M
