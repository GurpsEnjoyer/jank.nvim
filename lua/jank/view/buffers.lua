---@mod jank.view.buffers "buffers" sidebar view: open files

local actions = require("jank.actions")
local buffers = require("jank.buffers")
local config = require("jank.config")
local highlights = require("jank.highlights")
local icons = require("jank.icons")
local project = require("jank.project")

local ns = vim.api.nvim_create_namespace("jank_buffers")

local V = {
  title = "Open files",
  keymap_group = "buffers",
  descriptions = {
    open = "Show file",
    open_split = "Open in horizontal split",
    open_vsplit = "Open in vertical split",
    open_tab = "Open in new tab",
    close = "Close file",
    close_project = "Close project",
  },
}

local line_bufs = {} -- 1-based line -> buffer number
local ctx

local function buf_at(win)
  return line_bufs[vim.api.nvim_win_get_cursor(win)[1]]
end

function V.action(name, win)
  local b = buf_at(win)
  if name == "close_project" then
    return actions.close_project()
  end
  if not b then
    return
  end
  if name == "close" then
    return actions.close_buffer(b)
  end
  local how = ({ open = "edit", open_split = "split", open_vsplit = "vsplit", open_tab = "tab" })[name]
  actions.open_buffer(b, how)
end

--- Directory shown after the file name: relative to the project root, or
--- the full path for files outside it. "" for files at the root.
local function dir_label(path, root)
  local dir = vim.fs.dirname(path)
  if root and dir == root then
    return ""
  end
  if root and dir:sub(1, #root + 1) == root .. "/" then
    return dir:sub(#root + 2) .. "/"
  end
  return vim.fn.fnamemodify(dir, ":~") .. "/"
end

--- Open files sorted alphabetically by file name, then by path.
local function sorted()
  local items = {}
  for _, b in ipairs(buffers.list()) do
    local path = vim.fs.normalize(vim.api.nvim_buf_get_name(b))
    table.insert(items, { buf = b, path = path, name = vim.fs.basename(path) })
  end
  table.sort(items, function(a, b)
    local la, lb = a.name:lower(), b.name:lower()
    if la ~= lb then
      return la < lb
    end
    return a.path < b.path
  end)
  return items
end

--- Line showing `buf`, if listed.
function V.line_of(buf)
  for l, b in pairs(line_bufs) do
    if b == buf then
      return l
    end
  end
end

function V.render(buf)
  local p = project.get()
  local root = p and p.root
  local current = buffers.current()
  local git_on = project.git_active()
  local syms = config.options.git.symbols

  local cursors = {}
  for _, w in ipairs(ctx.wins()) do
    cursors[w] = buf_at(w)
  end

  local lines, marks, virt = {}, {}, {}
  line_bufs = {}
  for _, item in ipairs(sorted()) do
    local b, path = item.buf, item.path
    local icon, icon_hl = icons.get({ type = "file", name = item.name })
    local dir = dir_label(path, root)
    local text = icon .. item.name .. (dir ~= "" and ("  " .. dir) or "")
    local row = #lines
    table.insert(lines, text)
    line_bufs[#lines] = b
    if icon_hl and #icon > 0 then
      table.insert(marks, { row, 0, #icon, icon_hl })
    end
    local name_end = #icon + #item.name
    table.insert(marks, { row, #icon, name_end, b == current and "JankCurrent" or "JankFile" })
    if dir ~= "" then
      table.insert(marks, { row, name_end, #text, "JankBufferDir" })
    end
    local chunks = {}
    if vim.bo[b].modified then
      table.insert(chunks, { "[+]", "JankModified" })
    end
    if git_on then
      local s = p.git:file_status(path)
      if s and not s.deleted then
        if #chunks > 0 then
          table.insert(chunks, { " " })
        end
        table.insert(chunks, { syms[s.letter], highlights.git[s.kind] })
      end
    end
    if #chunks > 0 then
      virt[row] = chunks
    end
  end
  if #lines == 0 then
    lines = { "  (none)" }
    table.insert(marks, { 0, 0, #lines[1], "Comment" })
  end

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for _, m in ipairs(marks) do
    vim.api.nvim_buf_set_extmark(buf, ns, m[1], m[2], { end_col = m[3], hl_group = m[4], priority = 100 })
  end
  for row, chunks in pairs(virt) do
    vim.api.nvim_buf_set_extmark(buf, ns, row, 0, { virt_text = chunks, virt_text_pos = "right_align" })
  end

  for w, b in pairs(cursors) do
    for l, lb in pairs(line_bufs) do
      if lb == b and vim.api.nvim_win_is_valid(w) then
        pcall(vim.api.nvim_win_set_cursor, w, { l, 0 })
      end
    end
  end
end

function V.attach(c)
  ctx = c
  project.on("changed", ctx.refresh)
  local group = vim.api.nvim_create_augroup("JankBuffersView", { clear = true })
  vim.api.nvim_create_autocmd(
    { "BufAdd", "BufDelete", "BufWipeout", "BufEnter", "BufFilePost", "BufWritePost", "TextChanged", "InsertLeave", "OptionSet" },
    {
      group = group,
      callback = function(ev)
        if ev.event == "OptionSet" and ev.match ~= "buflisted" and ev.match ~= "modified" then
          return
        end
        ctx.refresh()
      end,
    }
  )
end

return V
