---@mod jank.view Sidebar
--- A side column of stacked panels. Each panel is a window showing one view
--- ("tree", "buffers", or any view registered with `register()`). Panels can
--- be split and switched to another view independently. This is the only
--- layer that touches windows. The sidebar shows in every tabpage.
---
--- A view is a table:
---   title          string shown when picking a view
---   keymap_group   key of config.keymaps holding its keys (optional)
---   descriptions   { [action] = "description" } for its keys
---   action(name, win)  runs a key's action for the panel window `win`
---   render(buf)    fills the view's buffer
---   header()       winbar text (statusline syntax) shown above the panel
---   line_of(buf)   optional: line showing a file buffer, for focus_view()
---   attach(ctx)    called once; ctx.refresh() re-renders the view,
---                  ctx.wins() lists windows showing it, ctx.win() the one
---                  in the current tab

local config = require("jank.config")
local editor = require("jank.view.editor")
local highlights = require("jank.highlights")
local keymaps = require("jank.view.keymaps")
local project = require("jank.project")

local M = {}

local augroup = vim.api.nvim_create_augroup("JankView", { clear = true })

local views = {} -- name -> view
local order = {} -- registration order, for pickers
local bufs = {} -- name -> buffer
local layout = nil -- { { view = name, height = n? } } top to bottom
local last_panels = nil -- config.panels the layout was built from
local user_hidden = false -- the user closed the sidebar themselves
local closing = false -- we are closing panel windows ourselves
local resizing = false -- we are setting panel heights ourselves

local panel_descriptions = {
  split = "Split panel, pick a view for the new one",
  change_view = "Change what this panel shows",
  close = "Close this panel",
  help = "Show keymaps",
}

-- Panels -------------------------------------------------------------------------

local function is_panel(win)
  return vim.api.nvim_win_is_valid(win) and vim.w[win].jank_panel ~= nil
end
editor.is_panel_win = is_panel

--- View name shown in a panel window.
function M.panel_view(win)
  return is_panel(win) and vim.w[win].jank_panel or nil
end

--- Panel windows of a tabpage, top to bottom.
function M.panels(tab)
  local out = {}
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(tab or 0)) do
    if is_panel(w) then
      table.insert(out, w)
    end
  end
  table.sort(out, function(a, b)
    return vim.fn.win_screenpos(a)[1] < vim.fn.win_screenpos(b)[1]
  end)
  return out
end

--- First panel showing view `name` (any view when nil) in a tabpage.
function M.win(name, tab)
  for _, w in ipairs(M.panels(tab)) do
    if not name or vim.w[w].jank_panel == name then
      return w
    end
  end
end

local function wins_of(name)
  return vim.tbl_filter(function(w)
    return vim.w[w].jank_panel == name
  end, vim.api.nvim_list_wins())
end

local function normalize_layout(list)
  local out = {}
  for _, p in ipairs(list) do
    local entry = type(p) == "string" and { view = p } or vim.deepcopy(p)
    if views[entry.view] then
      table.insert(out, entry)
    else
      vim.notify("jank: unknown view " .. tostring(entry.view), vim.log.levels.WARN)
    end
  end
  return #out > 0 and out or { { view = "tree" } }
end

--- Remember the current tab's panels so other tabs show the same layout.
local function sync_layout()
  local panels = M.panels()
  if #panels == 0 then
    return
  end
  layout = {}
  for i, w in ipairs(panels) do
    table.insert(layout, {
      view = vim.w[w].jank_panel,
      height = i > 1 and vim.api.nvim_win_get_height(w) or nil,
    })
  end
end

--- Give the panels of the current tab their saved heights. Every panel but
--- the top one keeps its height ('winfixheight'); the top one takes the rest.
local function apply_heights()
  resizing = true
  for i, w in ipairs(M.panels()) do
    vim.wo[w].winfixheight = i > 1
    local h = layout and layout[i] and layout[i].height
    if i > 1 and h then
      pcall(vim.api.nvim_win_set_height, w, h)
    end
  end
  resizing = false
end

-- Rendering ----------------------------------------------------------------------

--- Escape text for statusline / winbar syntax.
function M.escape(s)
  return (s:gsub("%%", "%%%%"))
end

local function render(name)
  local b = bufs[name]
  if not (b and vim.api.nvim_buf_is_valid(b) and project.is_open()) then
    return
  end
  local view = views[name]
  view.render(b)
  local header = view.header and view.header() or ("%#JankHeader# " .. M.escape(view.title))
  for _, w in ipairs(wins_of(name)) do
    vim.wo[w][0].winbar = header
  end
end

local scheduled = {}
local function refresh(name)
  if scheduled[name] then
    return
  end
  scheduled[name] = true
  vim.schedule(function()
    scheduled[name] = nil
    render(name)
  end)
end

function M.render()
  for name in pairs(bufs) do
    render(name)
  end
end

-- Keymaps ------------------------------------------------------------------------

local function show_help(name)
  local resolve = keymaps.resolver()
  local out = { "Jank keymaps (" .. views[name].title .. "), see :help jank-keys" }
  local function add(group, descriptions)
    local actions = vim.tbl_keys(descriptions)
    table.sort(actions)
    for _, action in ipairs(actions) do
      local keys = resolve(group, action)
      if #keys > 0 then
        table.insert(out, ("  %-16s %s"):format(table.concat(keys, " "), descriptions[action]))
      end
    end
  end
  if views[name].keymap_group then
    add(views[name].keymap_group, views[name].descriptions or {})
  end
  add("panel", panel_descriptions)
  vim.api.nvim_echo({ { table.concat(out, "\n") } }, false, {})
end

local panel_actions = {
  split = function()
    M.split()
  end,
  change_view = function()
    M.set_view()
  end,
  close = function()
    M.close_panel()
  end,
}

local function apply_keymaps(name)
  local buf = bufs[name]
  if not (buf and vim.api.nvim_buf_is_valid(buf)) then
    return
  end
  keymaps.clear(buf)
  local resolve = keymaps.resolver()
  local view = views[name]
  if view.keymap_group then
    for action, desc in pairs(view.descriptions or {}) do
      keymaps.map(buf, resolve(view.keymap_group, action), function()
        view.action(action, vim.api.nvim_get_current_win())
      end, desc)
    end
  end
  for action, desc in pairs(panel_descriptions) do
    local fn = action == "help" and function()
      show_help(name)
    end or panel_actions[action]
    keymaps.map(buf, resolve("panel", action), fn, desc)
  end
end

local global_actions = {
  focus_open_files = {
    desc = "Jump to the open files list, or back",
    fn = function()
      M.focus_view("buffers")
    end,
  },
}

local function apply_global_keymaps()
  keymaps.clear(nil)
  local resolve = keymaps.resolver()
  for action, a in pairs(global_actions) do
    keymaps.map(nil, resolve("global", action), a.fn, a.desc)
  end
end

-- Windows ------------------------------------------------------------------------

local function ensure_buf(name)
  local b = bufs[name]
  if b and vim.api.nvim_buf_is_valid(b) then
    return b
  end
  b = vim.api.nvim_create_buf(false, true)
  vim.bo[b].buftype = "nofile"
  vim.bo[b].bufhidden = "hide"
  vim.bo[b].swapfile = false
  vim.bo[b].modifiable = false
  vim.bo[b].filetype = "jank"
  vim.b[b].jank_view = name
  pcall(vim.api.nvim_buf_set_name, b, "jank://" .. name)
  bufs[name] = b
  apply_keymaps(name)
  return b
end

local function set_win_options(win, name)
  vim.w[win].jank_panel = name
  local wo = vim.wo[win][0]
  wo.winfixwidth = true
  wo.number = false
  wo.relativenumber = false
  wo.signcolumn = "no"
  wo.foldcolumn = "0"
  wo.statuscolumn = ""
  wo.wrap = false
  wo.list = false
  wo.spell = false
  wo.cursorline = true
  wo.colorcolumn = ""
end

--- Show view `name` in panel window `win`.
local function put_view(win, name)
  vim.api.nvim_win_set_buf(win, ensure_buf(name))
  set_win_options(win, name)
  render(name)
end

local function open_panel(name, opts)
  local win = vim.api.nvim_open_win(ensure_buf(name), false, opts)
  set_win_options(win, name)
  render(name)
  return win
end

--- Show the sidebar in the current tabpage (if missing). Returns its first panel.
function M.show(enter)
  local panels = M.panels()
  if #panels == 0 then
    layout = normalize_layout(layout or config.options.panels)
    local prev
    for i, entry in ipairs(layout) do
      if i == 1 then
        prev = open_panel(entry.view, { split = config.options.side, win = -1, width = config.options.width })
      else
        prev = open_panel(entry.view, { split = "below", win = prev, height = entry.height })
      end
    end
    apply_heights()
    panels = M.panels()
  end
  if enter then
    vim.api.nvim_set_current_win(M.win("tree") or panels[1])
  end
  return panels[1]
end

local function current_panel()
  local w = vim.api.nvim_get_current_win()
  if is_panel(w) then
    return w
  end
  local panels = M.panels()
  return panels[#panels]
end

local function pick_view(prompt, cb)
  vim.ui.select(vim.list_slice(order), {
    prompt = prompt,
    format_item = function(name)
      return views[name].title .. " (" .. name .. ")"
    end,
  }, function(choice)
    if choice then
      cb(choice)
    end
  end)
end

--- Split a panel (default: the current one) and show view `name` in the new
--- panel below it. Without `name`, asks which view.
function M.split(name, win)
  if not project.is_open() then
    return
  end
  win = win or current_panel() or M.show(false)
  if not name then
    return pick_view("View for the new panel:", function(choice)
      M.split(choice, win)
    end)
  end
  if not views[name] then
    return vim.notify("jank: unknown view " .. name, vim.log.levels.ERROR)
  end
  local new = open_panel(name, { split = "below", win = win })
  vim.api.nvim_set_current_win(new)
  sync_layout()
  apply_heights()
  return new
end

--- Show view `name` in a panel (default: the current one). Without `name`,
--- asks which view.
function M.set_view(name, win)
  win = win or current_panel()
  if not project.is_open() or not win then
    return
  end
  if not name then
    return pick_view("Show in this panel:", function(choice)
      M.set_view(choice, win)
    end)
  end
  if not views[name] then
    return vim.notify("jank: unknown view " .. name, vim.log.levels.ERROR)
  end
  put_view(win, name)
  sync_layout()
end

--- Close a panel (default: the current one). Closing the last panel hides
--- the sidebar.
function M.close_panel(win)
  win = win or current_panel()
  if not win then
    return
  end
  local last = #M.panels() == 1
  local edit = editor.target_win()
  closing = true
  if #vim.api.nvim_list_wins() == 1 then
    editor.new_edit_win(win, nil, false)
  end
  pcall(vim.api.nvim_win_close, win, true)
  closing = false
  if last then
    user_hidden = true
    if edit and vim.api.nvim_win_is_valid(edit) then
      vim.api.nvim_set_current_win(edit)
    end
  else
    sync_layout()
    apply_heights()
  end
end

--- Jump to the first panel showing view `name` in this tab, with the cursor
--- on the current file where the view supports it. From that panel, jump
--- back to the editing window. Adds a panel for the view if none shows it.
function M.focus_view(name)
  if not project.is_open() or not views[name] then
    return
  end
  local edit = editor.target_win()
  if M.panel_view(vim.api.nvim_get_current_win()) == name then
    if edit then
      vim.api.nvim_set_current_win(edit)
    end
    return
  end
  user_hidden = false
  M.show(false)
  local win = M.win(name) or M.split(name, M.panels()[#M.panels()])
  vim.api.nvim_set_current_win(win)
  render(name)
  local buffers = require("jank.buffers")
  local buf = edit and vim.api.nvim_win_get_buf(edit)
  if not (buf and buffers.is_file_buf(buf)) then
    buf = buffers.current()
  end
  local line = views[name].line_of and buf and views[name].line_of(buf)
  if line then
    pcall(vim.api.nvim_win_set_cursor, win, { line, 0 })
  end
end

local function close_all()
  closing = true
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    if is_panel(w) then
      if #vim.api.nvim_list_wins() == 1 then
        editor.new_edit_win(w, nil, true)
      end
      pcall(vim.api.nvim_win_close, w, true)
    end
  end
  closing = false
end

--- Apply width / side / keymap / panel changes from setup().
local function reconfigure()
  if not project.is_open() then
    return
  end
  for name in pairs(bufs) do
    apply_keymaps(name)
  end
  apply_global_keymaps()
  highlights.setup()
  local new_panels = not vim.deep_equal(last_panels, config.options.panels)
  local rebuild = new_panels
  local tabs = {}
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    if is_panel(w) then
      tabs[vim.api.nvim_win_get_tabpage(w)] = true
      local is_left = vim.fn.win_screenpos(w)[2] == 1
      rebuild = rebuild or (config.options.side == "left") ~= is_left
      pcall(vim.api.nvim_win_set_width, w, config.options.width)
    end
  end
  if rebuild then
    if new_panels then
      last_panels = vim.deepcopy(config.options.panels)
      layout = nil
    else
      sync_layout()
    end
    local cur = vim.api.nvim_get_current_tabpage()
    close_all()
    for t in pairs(tabs) do
      vim.api.nvim_set_current_tabpage(t)
      M.show(false)
    end
    vim.api.nvim_set_current_tabpage(cur)
  end
  M.render()
end

-- Window events ------------------------------------------------------------------

local function on_win_closed(win)
  if vim.v.exiting ~= vim.NIL or not project.is_open() then
    return
  end
  local ok, tab = pcall(vim.api.nvim_win_get_tabpage, win)
  if not ok then
    return
  end
  if is_panel(win) then
    if not closing then
      vim.schedule(function()
        if not vim.api.nvim_tabpage_is_valid(tab) then
          return
        end
        if #M.panels(tab) == 0 then
          user_hidden = true -- the user closed the sidebar
        elseif tab == vim.api.nvim_get_current_tabpage() then
          sync_layout()
          apply_heights()
        end
      end)
    end
    return
  end
  local buf = vim.api.nvim_win_get_buf(win)
  vim.schedule(function()
    if not vim.api.nvim_tabpage_is_valid(tab) or not project.is_open() then
      return
    end
    local panel = M.panels(tab)[1]
    if not panel or #editor.edit_wins(tab) > 0 then
      return
    end
    editor.on_last_closed(win, buf, panel, function()
      closing = true
      for _, w in ipairs(M.panels(tab)) do
        pcall(vim.api.nvim_win_close, w, true)
      end
      closing = false
    end)
  end)
end

--- A command in a panel showed another buffer there (:e, :b, gf, a tag or
--- quickfix jump, :terminal, ...). Put the panel's view back and show that
--- buffer, at the same cursor position, in the editing window instead.
local function redirect(win)
  if not is_panel(win) then
    return
  end
  local buf = vim.api.nvim_win_get_buf(win)
  local name = vim.w[win].jank_panel
  if buf == bufs[name] then
    return
  end
  local other_view = vim.b[buf].jank_view
  if other_view and bufs[other_view] == buf then
    -- Another panel's buffer (e.g. :b jank://buffers): switch this panel's view.
    set_win_options(win, other_view)
    render(other_view)
    return sync_layout()
  end
  local cursor = vim.api.nvim_win_get_cursor(win)
  put_view(win, name)
  editor.show_elsewhere(buf, cursor, win)
end

local function setup_autocmds()
  vim.api.nvim_clear_autocmds({ group = augroup })
  local function au(event, opts)
    opts.group = augroup
    vim.api.nvim_create_autocmd(event, opts)
  end
  au("WinEnter", {
    callback = function()
      editor.track(vim.api.nvim_get_current_win())
    end,
  })
  au({ "BufLeave", "WinLeave" }, {
    callback = function()
      editor.save_pos(vim.api.nvim_get_current_win())
    end,
  })
  au("QuitPre", { callback = editor.on_quit_pre })
  au("WinClosed", {
    callback = function(ev)
      on_win_closed(tonumber(ev.match))
    end,
  })
  au({ "BufWinEnter", "TermOpen" }, {
    callback = function()
      local win = vim.api.nvim_get_current_win()
      if is_panel(win) then
        -- Let the command finish first: it may still move the cursor.
        vim.schedule(function()
          if vim.api.nvim_win_is_valid(win) then
            redirect(win)
          end
        end)
      end
    end,
  })
  au("BufReadCmd", {
    pattern = "jank://*",
    callback = function(ev)
      -- :e / :e! in a panel: refresh the view and reload the editor's file.
      local name = vim.b[ev.buf].jank_view
      if name then
        render(name)
      end
      local bang = vim.v.cmdbang == 1
      local edit = editor.target_win()
      if edit then
        vim.schedule(function()
          vim.api.nvim_set_current_win(edit)
          if vim.bo[vim.api.nvim_win_get_buf(edit)].buftype == "" then
            local ok, err = pcall(vim.cmd, bang and "edit!" or "edit")
            if not ok then
              vim.notify(tostring(err):gsub("^.-:E", "E"), vim.log.levels.ERROR)
            end
          end
        end)
      end
    end,
  })
  au("TabEnter", {
    callback = function()
      vim.schedule(function()
        if project.is_open() and not user_hidden then
          M.show(false)
        end
      end)
    end,
  })
  au("VimResized", {
    callback = function()
      vim.schedule(apply_heights)
    end,
  })
  au("WinResized", {
    callback = function()
      if resizing then
        return
      end
      for _, w in ipairs(vim.v.event.windows or {}) do
        if is_panel(w) and vim.api.nvim_win_get_tabpage(w) == vim.api.nvim_get_current_tabpage() then
          return sync_layout()
        end
      end
    end,
  })
end

-- Registry -----------------------------------------------------------------------

--- Register a view that panels can show.
---@param name string
---@param view table see the module description
function M.register(name, view)
  if not views[name] then
    table.insert(order, name)
  end
  views[name] = view
  view.attach({
    refresh = function()
      refresh(name)
    end,
    refresh_now = function()
      render(name)
    end,
    wins = function()
      return wins_of(name)
    end,
    win = function()
      return M.win(name)
    end,
  })
  if bufs[name] then
    apply_keymaps(name)
    refresh(name)
  end
end

--- Names of the registered views.
function M.views()
  return vim.list_slice(order)
end

-- Project events -----------------------------------------------------------------

project.on("opened", function()
  user_hidden = false
  layout = nil
  last_panels = vim.deepcopy(config.options.panels)
  highlights.setup()
  editor.track(vim.api.nvim_get_current_win())
  setup_autocmds()
  apply_global_keymaps()
  M.show(true)
end)

project.on("show", function()
  user_hidden = false
  M.show(true)
end)

project.on("closed", function()
  vim.api.nvim_clear_autocmds({ group = augroup })
  keymaps.clear(nil)
  close_all()
  for _, b in pairs(bufs) do
    if vim.api.nvim_buf_is_valid(b) then
      pcall(vim.api.nvim_buf_delete, b, { force = true })
    end
  end
  bufs = {}
end)

project.on("open_file", function(path, how)
  local win = vim.api.nvim_get_current_win()
  editor.open(path, how, is_panel(win) and win or M.panels()[1])
end)

project.on("close_buffer", function(buf, force)
  editor.close_buffer(buf, force)
end)

config.on_change(function()
  vim.schedule(reconfigure)
end)

M.register("tree", require("jank.view.tree"))
M.register("buffers", require("jank.view.buffers"))

return M
