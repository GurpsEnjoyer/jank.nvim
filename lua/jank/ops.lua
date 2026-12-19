---@mod jank.ops File operations
--- Create, rename, delete, copy and move files and directories. Open buffers
--- follow renamed and moved files; buffers of deleted files are closed.
--- Every function returns `true` or `nil, err`. Nothing is overwritten.

local uv = vim.uv
local M = {}

local function exists(path)
  return uv.fs_lstat(path) ~= nil
end

local function under(path, dir)
  return path == dir or path:sub(1, #dir + 1) == dir .. "/"
end

local function mkdir_p(dir)
  if exists(dir) then
    return true
  end
  local ok, err = vim.fn.mkdir(dir, "p") == 1, "could not create " .. dir
  if not ok then
    return nil, err
  end
  return true
end

--- Create a file, or a directory when `path` ends with "/". Missing parent
--- directories are created.
function M.create(path)
  local is_dir = path:sub(-1) == "/"
  path = path:gsub("/+$", "")
  if exists(path) then
    return nil, "already exists: " .. path
  end
  if is_dir then
    return mkdir_p(path)
  end
  local ok, err = mkdir_p(vim.fs.dirname(path))
  if not ok then
    return nil, err
  end
  local fd, ferr = uv.fs_open(path, "wx", 420) -- 0644
  if not fd then
    return nil, ferr
  end
  uv.fs_close(fd)
  return true
end

--- Buffers whose file is `path` or inside it.
local function buffers_under(path)
  local out = {}
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    local name = vim.api.nvim_buf_get_name(b)
    if name ~= "" and under(vim.fs.normalize(name), path) then
      table.insert(out, { buf = b, name = vim.fs.normalize(name) })
    end
  end
  return out
end

--- Point buffers of `src` (and files inside it) at `dst`.
local function follow(src, dst)
  for _, item in ipairs(buffers_under(src)) do
    local new = dst .. item.name:sub(#src + 1)
    local buf = item.buf
    pcall(vim.api.nvim_buf_set_name, buf, new)
    if vim.api.nvim_buf_is_loaded(buf) and not vim.bo[buf].modified then
      -- Clear the "not edited" flag so a later :w doesn't complain.
      vim.api.nvim_buf_call(buf, function()
        vim.cmd("silent! noautocmd write!")
      end)
    end
    -- nvim_buf_set_name leaves an unlisted buffer behind for the old name.
    local old = vim.fn.bufnr(item.name)
    if old > 0 and old ~= buf and not vim.bo[old].buflisted and not vim.api.nvim_buf_is_loaded(old) then
      pcall(vim.api.nvim_buf_delete, old, { force = true })
    end
  end
end

--- Close buffers of `path` (and files inside it), keeping their windows open.
local function close_buffers(path)
  local items = buffers_under(path)
  local closing = {}
  for _, item in ipairs(items) do
    closing[item.buf] = true
  end
  for _, item in ipairs(items) do
    local buf = item.buf
    for _, win in ipairs(vim.fn.win_findbuf(buf)) do
      local alt = require("jank.buffers").previous(closing) or vim.api.nvim_create_buf(true, false)
      pcall(vim.api.nvim_win_set_buf, win, alt)
    end
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end
end

function M.rename(src, dst)
  if src == dst then
    return true
  end
  if exists(dst) then
    return nil, "already exists: " .. dst
  end
  if under(dst, src) then
    return nil, "cannot move a directory into itself"
  end
  local ok, err = mkdir_p(vim.fs.dirname(dst))
  if not ok then
    return nil, err
  end
  local rok, rerr, code = uv.fs_rename(src, dst)
  if not rok then
    if code ~= "EXDEV" then
      return nil, rerr
    end
    local cok, cerr = M.copy(src, dst)
    if not cok then
      return nil, cerr
    end
    vim.fs.rm(src, { recursive = true, force = true })
  end
  follow(src, dst)
  return true
end

--- Move `src` into directory `dir`, keeping its name unless `name` is given.
function M.move(src, dir, name)
  return M.rename(src, dir .. "/" .. (name or vim.fs.basename(src)))
end

local function copy_rec(src, dst)
  local st, err = uv.fs_lstat(src)
  if not st then
    return nil, err
  end
  if st.type == "directory" then
    local ok, merr = uv.fs_mkdir(dst, st.mode)
    if not ok then
      return nil, merr
    end
    for name in vim.fs.dir(src) do
      local cok, cerr = copy_rec(src .. "/" .. name, dst .. "/" .. name)
      if not cok then
        return nil, cerr
      end
    end
    return true
  elseif st.type == "link" then
    return uv.fs_symlink(uv.fs_readlink(src), dst)
  end
  return uv.fs_copyfile(src, dst, { excl = true })
end

function M.copy(src, dst)
  if exists(dst) then
    return nil, "already exists: " .. dst
  end
  if under(dst, src) then
    return nil, "cannot copy a directory into itself"
  end
  return copy_rec(src, dst)
end

--- Delete a file, or a directory recursively, closing its buffers.
function M.delete(path)
  if not exists(path) then
    return nil, "does not exist: " .. path
  end
  close_buffers(path)
  local ok, err = pcall(vim.fs.rm, path, { recursive = true, force = true })
  if not ok then
    return nil, err
  end
  return true
end

M.exists = exists

return M
