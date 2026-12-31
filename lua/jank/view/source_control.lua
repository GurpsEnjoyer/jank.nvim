---@mod jank.view.source_control Source control window
--- A floating list of the project's git changes, to stage, unstage, commit,
--- diff and merge from. Only one of the list, the commit message and the diff
--- is up at a time; closing the latter two brings the list back.

local config = require("jank.config")
local diff = require("jank.view.diff")
local draw = require("jank.view.draw")
local editor = require("jank.view.editor")
local highlights = require("jank.highlights")
local keymaps = require("jank.view.keymaps")
local project = require("jank.project")

local M = {}

local ns = vim.api.nvim_create_namespace("jank_source_control")
local augroup = vim.api.nvim_create_augroup("JankSourceControl", { clear = true })

local sections = {
  { kind = "conflict", title = "Conflicts" },
  { kind = "staged", title = "Staged" },
  { kind = "unstaged", title = "Changes" },
  { kind = "untracked", title = "Untracked" },
}

local descriptions = {
  open = "Open file",
  diff = "Diff side by side / merge conflict",
  stage = "Stage file or section",
  unstage = "Unstage file or section",
  stage_all = "Stage everything",
  unstage_all = "Unstage everything",
  commit = "Commit staged changes",
  refresh = "Refresh",
  close = "Close",
}

local list = nil -- { win, buf } while the list is open
local rows = {} -- 1-based line -> { kind, index, change? }; headings have index 0
local draft = nil -- commit message that was not committed
local reopen -- brings the list back, defined below

local function notify(msg, level)
  vim.notify("jank: " .. msg, level or vim.log.levels.INFO)
end

local function report(err)
  if err then
    notify(err, vim.log.levels.ERROR)
  end
end

--- Changes of the given kinds.
---@return JankGitChange[]
local function changes_of(git, ...)
  local kinds = { ... }
  return vim.tbl_filter(function(c)
    return vim.tbl_contains(kinds, c.kind)
  end, git.changes)
end

-- Floating windows ---------------------------------------------------------------

--- Footer such as " s stage  c commit " from { group, action, label } entries.
local function hints(entries)
  local resolve = keymaps.resolver()
  local out = {}
  for _, e in ipairs(entries) do
    local key = resolve(e[1], e[2])[1]
    if key then
      table.insert(out, key .. " " .. e[3])
    end
  end
  return " " .. table.concat(out, "  ") .. " "
end

--- Centred float of at most `width` x `height`.
local function float_config(width, height)
  width = math.max(1, math.min(width, vim.o.columns - 4))
  height = math.max(1, math.min(height, vim.o.lines - 6))
  return {
    relative = "editor",
    width = width,
    height = height,
    col = math.floor((vim.o.columns - width) / 2) - 1,
    row = math.floor((vim.o.lines - height) / 2) - 1,
  }
end

local function open_float(buf, width, height, title, footer)
  local win = vim.api.nvim_open_win(buf, true, vim.tbl_extend("error", float_config(width, height), {
    style = "minimal",
    border = vim.o.winborder == "" and "rounded" or nil,
    title = title,
    footer = footer,
  }))
  vim.api.nvim_create_autocmd("VimResized", {
    group = augroup,
    buffer = buf,
    callback = function()
      vim.api.nvim_win_set_config(win, float_config(width, height))
    end,
  })
  return win
end

local function close_win(win)
  if vim.api.nvim_win_is_valid(win) then
    vim.api.nvim_win_close(win, true)
  end
end

-- The list -------------------------------------------------------------------------

local function title(git)
  local b = git.branch
  if not (b and b.name) then
    return " Source control "
  end
  local sync = ""
  if (b.ahead or 0) > 0 then
    sync = sync .. " ↑" .. b.ahead
  end
  if (b.behind or 0) > 0 then
    sync = sync .. " ↓" .. b.behind
  end
  return (" Source control: %s%s%s "):format(b.name, sync, git:is_merging() and " (merging)" or "")
end

--- Why there is nothing to list.
local function empty_message(git)
  if not config.options.git.enabled then
    return "Git is turned off (git.enabled)"
  elseif git.toplevel == false then
    return "Not a git repository"
  elseif not git.branch then
    return "Loading…"
  end
  return "No changes"
end

--- Line to put the cursor on: the same change as before, else the one that
--- took its place in the section, else the first change.
local function line_for(row)
  local neighbour
  for line, r in ipairs(rows) do
    if row and r.kind == row.kind then
      if r.change and row.change and r.change.path == row.change.path then
        return line
      elseif r.index <= row.index then
        neighbour = line
      end
    end
  end
  return neighbour or math.min(2, #rows)
end

local function render()
  if not list then
    return
  end
  local git = project.get().git
  local current = rows[vim.api.nvim_win_get_cursor(list.win)[1]]
  local lines, marks = {}, {}
  rows = {}
  for _, section in ipairs(sections) do
    local changes = changes_of(git, section.kind)
    if #changes > 0 then
      table.insert(lines, (" %s (%d)"):format(section.title, #changes))
      table.insert(rows, { kind = section.kind, index = 0 })
      table.insert(marks, { #lines - 1, 0, #lines[#lines], "JankHeader" })
    end
    for i, change in ipairs(changes) do
      local symbol = config.options.git.symbols[change.letter]
      local name = change.orig and (change.orig .. " → " .. change.rel) or change.rel
      table.insert(lines, ("   %s %s"):format(symbol, name))
      table.insert(rows, { kind = section.kind, index = i, change = change })
      table.insert(marks, { #lines - 1, 3, 3 + #symbol, highlights.git[change.kind] })
    end
  end
  if #lines == 0 then
    lines = { " " .. empty_message(git) }
    marks = { { 0, 0, #lines[1], "Comment" } }
  end
  draw(list.buf, ns, lines, marks)
  vim.api.nvim_win_set_cursor(list.win, { math.max(1, line_for(current)), 0 })
  vim.api.nvim_win_set_config(list.win, { title = title(git) })
end

local function stage(git, changes)
  local unresolved = vim.tbl_filter(function(c)
    return c.kind == "conflict"
      and vim.fn.filereadable(c.path) == 1
      and diff.has_conflicts(vim.fn.readfile(c.path))
  end, changes)
  if #unresolved > 0 then
    local names = vim.tbl_map(function(c)
      return c.rel
    end, unresolved)
    local question = "Conflict markers left in " .. table.concat(names, ", ") .. ". Stage anyway?"
    if vim.fn.confirm(question, "&Yes\n&No", 2) ~= 1 then
      return
    end
  end
  git:stage(changes, report)
end

--- Run a list action.
local function run(action)
  local git = project.get().git
  if action == "close" then
    return M.close()
  elseif action == "refresh" then
    return project.refresh_all()
  elseif not git:is_repo() then
    return
  elseif action == "commit" then
    return M.commit()
  elseif action == "stage_all" then
    return stage(git, changes_of(git, "conflict", "unstaged", "untracked"))
  elseif action == "unstage_all" then
    return git:unstage(changes_of(git, "staged"), report)
  end

  local row = rows[vim.api.nvim_win_get_cursor(0)[1]]
  if not row then
    return
  end
  local selected = row.change and { row.change } or changes_of(git, row.kind)
  if action == "stage" then
    if row.kind ~= "staged" then
      stage(git, selected)
    end
  elseif action == "unstage" then
    if row.kind == "staged" then
      git:unstage(selected, report)
    end
  elseif row.change then
    if vim.fn.isdirectory(row.change.path) == 1 then
      return notify("this is a directory; stage it to list its files")
    end
    M.close()
    if action == "diff" then
      diff.open(git, row.change, reopen)
    else
      project.emit("open_file", row.change.path, "edit")
    end
  end
end

function M.close()
  if list then
    close_win(list.win)
  end
end

--- A command (:e, :b, gf, ...) showed another buffer in the list's window.
--- Show it in the editing window instead.
local function redirect(win, buf)
  if not vim.api.nvim_win_is_valid(win) then
    return
  end
  local cursor = vim.api.nvim_win_get_cursor(win)
  close_win(win)
  editor.show_elsewhere(buf, cursor)
end

function M.open()
  if not project.is_open() then
    return notify("no project is open", vim.log.levels.WARN)
  end
  M.close()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].filetype = "jank"
  local footer = hints({
    { "source_control", "stage", "stage" },
    { "source_control", "unstage", "unstage" },
    { "source_control", "commit", "commit" },
    { "source_control", "diff", "diff" },
    { "source_control", "open", "open" },
    { "panel", "help", "help" },
  })
  local win = open_float(buf, 90, math.floor(vim.o.lines * 0.7), " Source control ", footer)
  vim.wo[win].cursorline = true
  vim.wo[win].wrap = false
  list, rows = { win = win, buf = buf }, {}

  local resolve = keymaps.resolver()
  keymaps.bind(buf, resolve, "source_control", descriptions, run)
  keymaps.map(buf, resolve("panel", "help"), function()
    keymaps.show_help("Source control", { { "source_control", descriptions } })
  end, "Show keymaps")

  vim.api.nvim_create_autocmd("WinLeave", {
    group = augroup,
    buffer = buf,
    callback = vim.schedule_wrap(function()
      close_win(win)
    end),
  })
  vim.api.nvim_create_autocmd("BufWinLeave", {
    group = augroup,
    buffer = buf,
    callback = function()
      list = nil
      vim.schedule(function()
        if vim.api.nvim_win_is_valid(win) then
          redirect(win, vim.api.nvim_win_get_buf(win))
        end
        pcall(vim.api.nvim_buf_delete, buf, { force = true })
      end)
    end,
  })
  render()
  project.get().git:refresh()
end

--- Back to the list, unless the project was closed meanwhile.
function reopen()
  if project.is_open() then
    M.open()
  end
end

--- Open the list, or go back from it. In a diff, go back to the list.
function M.toggle()
  if diff.is_current() then
    diff.close()
  elseif list then
    M.close()
  else
    M.open()
  end
end

-- Committing -------------------------------------------------------------------------

--- Write a commit message. Saving the buffer commits; closing it any other
--- way keeps the text for the next time.
function M.commit()
  local git = project.get().git
  if #changes_of(git, "conflict") > 0 then
    return notify("resolve and stage the conflicts first", vim.log.levels.WARN)
  elseif #changes_of(git, "staged") == 0 and not git:is_merging() then
    return notify("nothing is staged", vim.log.levels.WARN)
  end
  M.close()

  local buf = vim.api.nvim_create_buf(false, false)
  vim.api.nvim_buf_set_name(buf, "jank-commit://" .. buf)
  vim.bo[buf].buftype = "acwrite"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, draft or git:prepared_message())
  vim.bo[buf].modified = false
  vim.bo[buf].filetype = "gitcommit"
  local footer = hints({ { "commit", "submit", "or :w commit" }, { "commit", "cancel", "cancel" } })
  local win = open_float(buf, 76, 12, " Commit message ", footer)

  local function message()
    return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  end
  vim.api.nvim_create_autocmd("BufWriteCmd", {
    group = augroup,
    buffer = buf,
    callback = function()
      vim.bo[buf].modified = false
      git:commit(table.concat(message(), "\n"), function(err, out)
        report(err)
        if not err then
          draft = nil
          notify(vim.split(out, "\n")[1])
        end
      end)
      -- Not right away: with :wq, Neovim closes the window itself.
      vim.schedule(function()
        close_win(win)
      end)
    end,
  })
  vim.api.nvim_create_autocmd("BufWinLeave", {
    group = augroup,
    buffer = buf,
    callback = function()
      draft = message()
      vim.schedule(reopen)
    end,
  })
  keymaps.bind(buf, keymaps.resolver(), "commit", { submit = "Commit", cancel = "Cancel" }, function(action)
    if action == "submit" then
      vim.cmd("write")
    else
      close_win(win)
    end
  end)
  if vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == "" then
    vim.cmd("startinsert")
  end
end

project.on("changed", render)
project.on("closed", function()
  draft = nil
  M.close()
  diff.close()
end)

return M
