---@mod jank.buffers Open files service
--- Tracks which files are open (listed file buffers) and the order they were
--- last viewed in. Knows nothing about windows.

local M = {}

local mru = {} -- most recently viewed first

--- A listed buffer for a file (or an unnamed scratch buffer when
--- `allow_unnamed` is set).
function M.is_file_buf(buf, allow_unnamed)
  return vim.api.nvim_buf_is_valid(buf)
    and vim.bo[buf].buflisted
    and vim.bo[buf].buftype == ""
    and (allow_unnamed or vim.api.nvim_buf_get_name(buf) ~= "")
end

--- Open files in the order they were opened.
---@return integer[]
function M.list()
  local out = {}
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if M.is_file_buf(b) then
      table.insert(out, b)
    end
  end
  return out
end

--- Record that `buf` is being viewed.
function M.touch(buf)
  if not M.is_file_buf(buf) then
    return
  end
  for i, b in ipairs(mru) do
    if b == buf then
      table.remove(mru, i)
      break
    end
  end
  table.insert(mru, 1, buf)
end

--- The most recently viewed open file other than the excluded ones.
---@param exclude integer|table<integer, true>|nil
---@return integer?
function M.previous(exclude)
  local skip = type(exclude) == "number" and { [exclude] = true } or exclude or {}
  for _, b in ipairs(mru) do
    if not skip[b] and M.is_file_buf(b) then
      return b
    end
  end
  -- Files that were never viewed (e.g. opened with :badd).
  for _, b in ipairs(M.list()) do
    if not skip[b] then
      return b
    end
  end
end

--- The most recently viewed open file.
function M.current()
  return M.previous(nil)
end

local group = vim.api.nvim_create_augroup("JankBuffers", { clear = true })
vim.api.nvim_create_autocmd("BufEnter", {
  group = group,
  callback = function(ev)
    M.touch(ev.buf)
  end,
})
vim.api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
  group = group,
  callback = function(ev)
    for i, b in ipairs(mru) do
      if b == ev.buf then
        table.remove(mru, i)
        break
      end
    end
  end,
})

return M
