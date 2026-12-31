---@mod jank.view.diff Side-by-side diffs and merging
--- Shows one git change in its own tabpage, without the sidebar:
---
---   staged              HEAD | index
---   unstaged, untracked index | file
---   conflict            ours | file | theirs
---
--- The file is the real, editable buffer. Closing any of the windows closes
--- the whole diff.

local fs = require("jank.fs")
local keymaps = require("jank.view.keymaps")
local editor = require("jank.view.editor")

local M = {}

local augroup = vim.api.nvim_create_augroup("JankDiff", { clear = true })

---@type { tab: integer, origin: integer, wins: integer[], file: integer?, on_close: fun() }?
local state = nil

-- Resolving conflicts ----------------------------------------------------------

local CONFLICT = "^<<<<<<< "

--- Whether any line starts a conflict.
---@param lines string[]
function M.has_conflicts(lines)
  return vim.iter(lines):any(function(l)
    return l:find(CONFLICT) ~= nil
  end)
end

--- The conflict around line `row`: its first and last line, and both sides.
local function conflict_at(lines, row)
  local first, base, mid
  for i, l in ipairs(lines) do
    if l:find(CONFLICT) then
      first, base, mid = i, nil, nil
    elseif first and not mid and l:find("^||||||| ") then
      base = i -- diff3 style: the common ancestor follows
    elseif first and not mid and l == "=======" then
      mid = i
    elseif mid and l:find("^>>>>>>> ") then
      if first <= row and row <= i then
        return {
          first = first,
          last = i,
          ours = vim.list_slice(lines, first + 1, (base or mid) - 1),
          theirs = vim.list_slice(lines, mid + 1, i - 1),
        }
      end
      first, mid = nil, nil
    end
  end
end

--- Replace the conflict under the cursor and go to the next one.
---@param side "ours"|"theirs"|"both"
local function take(side)
  local c = conflict_at(vim.api.nvim_buf_get_lines(0, 0, -1, false), vim.api.nvim_win_get_cursor(0)[1])
  if not c then
    return vim.notify("jank: no conflict under the cursor", vim.log.levels.WARN)
  end
  local text = side == "both" and vim.list_extend(c.ours, c.theirs) or c[side]
  vim.api.nvim_buf_set_lines(0, c.first - 1, c.last, false, text)
  if vim.fn.search(CONFLICT, "cw") == 0 then
    vim.notify("jank: no conflicts left; save the file, then stage it")
  end
end

local merge_descriptions = {
  take_ours = "Resolve conflict with our side",
  take_theirs = "Resolve conflict with their side",
  take_both = "Resolve conflict with both sides",
  next_conflict = "Next conflict",
  previous_conflict = "Previous conflict",
}

local function merge_action(action)
  local side = action:match("^take_(.*)")
  if side then
    return take(side)
  end
  vim.fn.search(CONFLICT, action == "next_conflict" and "w" or "bw")
end

-- Windows ------------------------------------------------------------------------

--- A read-only buffer holding a blob, highlighted like the file at `path`.
local function blob_buf(lines, path, resolve)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].filetype = vim.filetype.match({ filename = path, buf = buf }) or ""
  keymaps.bind(buf, resolve, "diff", { close = "Close the diff" }, M.close)
  return buf
end

--- Close the diff and go back to where it was opened.
function M.close()
  local s = state
  if not s then
    return
  end
  state = nil
  vim.api.nvim_clear_autocmds({ group = augroup })
  for _, win in ipairs(s.wins) do
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_call(win, function()
        vim.cmd("diffoff")
      end)
    end
  end
  if vim.api.nvim_tabpage_is_valid(s.origin) then
    vim.api.nvim_set_current_tabpage(s.origin)
  end
  if vim.api.nvim_tabpage_is_valid(s.tab) then
    pcall(vim.cmd, "tabclose! " .. vim.api.nvim_tabpage_get_number(s.tab))
  end
  if s.file and vim.api.nvim_buf_is_valid(s.file) then
    keymaps.clear(s.file)
    -- A file that was only open for the diff closes with it, unless it has
    -- unsaved changes.
    if vim.bo[s.file].modified then
      vim.bo[s.file].buflisted = true
    elseif not vim.bo[s.file].buflisted and #vim.fn.win_findbuf(s.file) == 0 then
      pcall(vim.api.nvim_buf_delete, s.file, {})
    end
  end
  s.on_close()
end

--- Whether the current tabpage is the diff.
function M.is_current()
  return state ~= nil and state.tab == vim.api.nvim_get_current_tabpage()
end

--- Show a change.
---@param git table the project's git service
---@param change JankGitChange
---@param on_close fun()
function M.open(git, change, on_close)
  if state then
    state.on_close = function() end
    M.close()
  end

  local resolve = keymaps.resolver()
  local file
  local function blob(label, spec)
    local lines = spec and git:show(spec)
    return {
      label = lines and label or label .. " (no file)",
      buf = blob_buf(lines or {}, change.path, resolve),
    }
  end
  local function working(label)
    if not fs.exists(change.path) then
      return blob(label)
    end
    file = vim.fn.bufadd(change.path)
    return { label = label, buf = file }
  end

  local before = change.orig or change.rel
  local sides
  if change.kind == "conflict" then
    sides = { blob("Ours", ":2:" .. change.rel), working("Result"), blob("Theirs", ":3:" .. change.rel) }
  elseif change.kind == "staged" then
    sides = { blob("HEAD", "HEAD:" .. before), blob("Staged", ":0:" .. change.rel) }
  else
    sides = { blob("Staged", ":0:" .. before), working("Working tree") }
  end

  -- Split off an editing window: a sidebar panel would pass on its options.
  local origin = vim.api.nvim_get_current_tabpage()
  local edit = editor.target_win()
  if edit then
    vim.api.nvim_set_current_win(edit)
  end
  vim.cmd("tab split")
  vim.t.jank_no_sidebar = true

  local wins = {}
  for i, side in ipairs(sides) do
    local win
    if i == 1 then
      win = vim.api.nvim_get_current_win()
      vim.api.nvim_win_set_buf(win, side.buf)
    else
      win = vim.api.nvim_open_win(side.buf, false, { split = "right", win = wins[i - 1] })
    end
    wins[i] = win
    vim.wo[win][0].winbar = "%#JankHeader# " .. side.label .. "%* " .. change.rel:gsub("%%", "%%%%")
    vim.api.nvim_win_call(win, function()
      vim.cmd("diffthis")
    end)
  end
  vim.cmd("wincmd =")
  state = {
    tab = vim.api.nvim_get_current_tabpage(),
    origin = origin,
    wins = wins,
    file = file,
    on_close = on_close,
  }
  for _, win in ipairs(wins) do
    vim.api.nvim_create_autocmd("WinClosed", {
      group = augroup,
      pattern = tostring(win),
      callback = vim.schedule_wrap(M.close),
    })
  end

  vim.api.nvim_set_current_win(wins[2])
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  if change.kind == "conflict" and file then
    keymaps.bind(file, resolve, "merge", merge_descriptions, merge_action)
    vim.fn.search(CONFLICT, "cw")
  elseif vim.fn.diff_hlID(1, 1) == 0 then
    vim.cmd("silent! normal! ]c")
  end
end

return M
