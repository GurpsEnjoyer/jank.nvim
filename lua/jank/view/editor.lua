---@mod jank.view.editor Main editing area
--- Opens files in the last used editing window, remembers each file's cursor
--- position, and implements closing files with :q.

local buffers = require("jank.buffers")
local config = require("jank.config")

local M = {}

local last_win = {} -- tabpage -> window

---@type fun(win: integer): boolean set by the sidebar
M.is_panel_win = function()
  return false
end

local function is_float(win)
  return vim.api.nvim_win_get_config(win).relative ~= ""
end

local function is_edit_win(win)
  return vim.api.nvim_win_is_valid(win) and not is_float(win) and not M.is_panel_win(win)
end
M.is_edit_win = is_edit_win

--- Editing windows of a tabpage (not floating, not a sidebar panel).
function M.edit_wins(tab)
  local out = {}
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(tab or 0)) do
    if is_edit_win(w) then
      table.insert(out, w)
    end
  end
  return out
end

--- An empty, unnamed, unmodified buffer.
function M.is_blank(buf)
  return vim.api.nvim_buf_is_valid(buf)
    and vim.api.nvim_buf_get_name(buf) == ""
    and vim.bo[buf].buftype == ""
    and not vim.bo[buf].modified
    and vim.api.nvim_buf_line_count(buf) == 1
    and vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == ""
end

-- Cursor positions -------------------------------------------------------------

--- Remember where the cursor is in the buffer shown in `win`.
function M.save_pos(win)
  if not is_edit_win(win) then
    return
  end
  local buf = vim.api.nvim_win_get_buf(win)
  if buffers.is_file_buf(buf, true) then
    vim.b[buf].jank_pos = vim.api.nvim_win_get_cursor(win)
  end
end

--- Put the cursor in `win` where it was when its buffer was last shown.
function M.restore_pos(win)
  local buf = vim.api.nvim_win_get_buf(win)
  local pos = vim.b[buf].jank_pos
  if pos then
    local line = math.min(pos[1], vim.api.nvim_buf_line_count(buf))
    pcall(vim.api.nvim_win_set_cursor, win, { line, pos[2] })
  end
end

--- Show `buf` in `win`, restoring its cursor position.
function M.show_buf(win, buf)
  M.save_pos(win)
  local ok = pcall(vim.api.nvim_win_set_buf, win, buf)
  if ok then
    M.restore_pos(win)
  end
  return ok
end

-- Windows ------------------------------------------------------------------------

function M.track(win)
  if is_edit_win(win) then
    last_win[vim.api.nvim_win_get_tabpage(win)] = win
  end
end

--- The window files open in: the last used editing window of the tab.
function M.target_win()
  local tab = vim.api.nvim_get_current_tabpage()
  local w = last_win[tab]
  if
    w
    and is_edit_win(w)
    and vim.api.nvim_win_get_tabpage(w) == tab
    and vim.bo[vim.api.nvim_win_get_buf(w)].buftype == ""
  then
    return w
  end
  local wins = M.edit_wins(tab)
  for _, win in ipairs(wins) do
    if vim.bo[vim.api.nvim_win_get_buf(win)].buftype == "" then
      return win
    end
  end
  return wins[1]
end

--- Create an editing window beside the sidebar showing `buf` (default: a new
--- empty buffer) and return it.
function M.new_edit_win(panel_win, buf, enter)
  local side = config.options.side == "left" and "right" or "left"
  buf = buf or vim.api.nvim_create_buf(true, false)
  local win = vim.api.nvim_open_win(buf, enter, { split = side, win = -1 })
  vim.api.nvim_win_set_width(panel_win, config.options.width)
  M.restore_pos(win)
  M.track(win)
  return win
end

--- Show `buf` in the editing window with the cursor at `cursor`, and focus
--- it. Used when a command in a sidebar panel opened a buffer there.
function M.show_elsewhere(buf, cursor, panel_win)
  local win = M.target_win() or M.new_edit_win(panel_win, nil, false)
  M.save_pos(win)
  if not pcall(vim.api.nvim_win_set_buf, win, buf) then
    return
  end
  pcall(vim.api.nvim_win_set_cursor, win, cursor)
  vim.api.nvim_set_current_win(win)
end

local function cmd(c, path)
  local ok, err = pcall(vim.cmd, c .. " " .. vim.fn.fnameescape(path))
  if not ok then
    vim.notify("jank: " .. tostring(err), vim.log.levels.ERROR)
  end
  return ok
end

--- Open `path` in the main editing area.
---@param how "edit"|"split"|"vsplit"|"tab"
---@param panel_win integer? the sidebar window the request came from
function M.open(path, how, panel_win)
  if how == "tab" then
    return cmd("tabedit", path)
  end
  local win = M.target_win()
  if not win then
    if not panel_win then
      return cmd("tabedit", path)
    end
    win = M.new_edit_win(panel_win, nil, true)
  end
  vim.api.nvim_set_current_win(win)
  if how == "split" or how == "vsplit" then
    return cmd(how, path)
  end
  local buf = vim.fn.bufnr(path)
  if buf > 0 and vim.api.nvim_buf_is_loaded(buf) then
    vim.bo[buf].buflisted = true -- the diff view loads files unlisted
    if buf ~= vim.api.nvim_win_get_buf(win) then
      M.show_buf(win, buf)
    end
    return
  end
  if cmd("edit", path) then
    M.restore_pos(win)
  end
end

--- Close an open file. Editing windows showing it switch to the previously
--- viewed file, or an empty buffer when none is left.
function M.close_buffer(buf, force)
  if not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  if vim.bo[buf].modified and not force then
    local name = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(buf), ":t")
    local choice = vim.fn.confirm(("Save changes to %s?"):format(name ~= "" and name or "[No Name]"), "&Save\n&Discard\n&Cancel", 3)
    if choice == 1 then
      local ok, err = pcall(vim.api.nvim_buf_call, buf, function()
        vim.cmd("write")
      end)
      if not ok then
        return vim.notify(tostring(err), vim.log.levels.ERROR)
      end
    elseif choice ~= 2 then
      return
    end
  end
  local replacement = buffers.previous(buf)
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    if is_edit_win(win) then
      replacement = replacement or vim.api.nvim_create_buf(true, false)
      M.show_buf(win, replacement)
    end
  end
  pcall(vim.api.nvim_buf_delete, buf, { force = true })
end

-- :q in the last editing window -------------------------------------------------------

local pending_quit = nil -- { win, buf, force } from QuitPre

--- Called on QuitPre.
function M.on_quit_pre()
  local win = vim.api.nvim_get_current_win()
  if not is_edit_win(win) then
    pending_quit = nil
    return
  end
  M.save_pos(win)
  local last = vim.fn.histget(":", -1)
  pending_quit = {
    win = win,
    buf = vim.api.nvim_win_get_buf(win),
    force = last:match("^%s*q%a*!") ~= nil or last:match("^%s*x%a*!") ~= nil,
  }
end

--- Called (scheduled) after an editing window closed and only sidebar panels
--- are left in its tabpage.
---@param closed_win integer
---@param closed_buf integer
---@param panel_win integer a sidebar window in that tabpage
---@param close_tab fun() closes the sidebar windows of the tab
function M.on_last_closed(closed_win, closed_buf, panel_win, close_tab)
  local quit = pending_quit and pending_quit.win == closed_win and pending_quit or nil
  pending_quit = nil
  local valid = vim.api.nvim_buf_is_valid(closed_buf)

  if not quit then
    -- Closed some other way (:close, CTRL-W c): keep an editing window.
    local buf = valid and vim.bo[closed_buf].buflisted and closed_buf or buffers.previous(nil)
    return M.new_edit_win(panel_win, buf, true)
  end

  if not valid or M.is_blank(closed_buf) then
    -- :q on an empty editor.
    if #vim.api.nvim_list_tabpages() > 1 then
      return close_tab()
    end
    local ok, err = pcall(vim.cmd, "qall")
    if not ok then
      vim.notify(tostring(err), vim.log.levels.ERROR)
      M.new_edit_win(panel_win, nil, true)
    end
    return
  end

  if vim.bo[closed_buf].modified and not quit.force then
    M.new_edit_win(panel_win, closed_buf, true)
    vim.notify("E37: No write since last change (add ! to override)", vim.log.levels.ERROR)
    return
  end

  local is_file = vim.bo[closed_buf].buflisted and vim.bo[closed_buf].buftype == ""
  local nxt = buffers.previous(closed_buf)
  M.new_edit_win(panel_win, nxt, true)
  if is_file then
    pcall(vim.api.nvim_buf_delete, closed_buf, { force = true })
  end
end

return M
