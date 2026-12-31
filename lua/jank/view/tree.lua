---@mod jank.view.tree "tree" sidebar view: the project tree

local actions = require("jank.actions")
local config = require("jank.config")
local highlights = require("jank.highlights")
local icons = require("jank.icons")
local project = require("jank.project")
local tree = require("jank.tree")

local ns = vim.api.nvim_create_namespace("jank")

local V = {
  title = "Project tree",
  keymap_group = "tree",
  descriptions = {
    open = "Open file / toggle directory",
    open_split = "Open in horizontal split",
    open_vsplit = "Open in vertical split",
    open_tab = "Open in new tab",
    expand = "Expand directory / open file",
    collapse = "Collapse directory / go to parent",
    collapse_all = "Collapse all directories",
    create = "Create file or directory/ here",
    create_root = "Create file or directory/ in the project root",
    rename = "Rename",
    delete = "Delete",
    copy = "Mark to copy",
    cut = "Mark to move",
    paste = "Paste marked entry here",
    clear_mark = "Clear mark",
    toggle_hidden = "Toggle hidden files",
    toggle_gitignored = "Toggle gitignored files",
    refresh = "Refresh",
    close_project = "Close project",
  },
}

local line_nodes = {} -- 1-based line -> node
local ctx -- set by attach()

local function line_of(path)
  for i, n in pairs(line_nodes) do
    if n.path == path then
      return i
    end
  end
end

--- Node under the cursor of `win` (a window showing this view).
---@return JankNode?
function V.node_at(win)
  return line_nodes[vim.api.nvim_win_get_cursor(win)[1]]
end

function V.action(name, win)
  actions[name](V.node_at(win))
end

--- Winbar: the project root, with its git marker on the right.
function V.header()
  local p = project.get()
  local esc = require("jank.view").escape
  local text = "%#JankRoot# " .. esc(vim.fn.fnamemodify(p.root, ":~"))
  if project.git_active() then
    local k = p.git:dir_status(p.tree.path)
    if k then
      text = text .. "%=%#" .. highlights.git[k] .. "#" .. esc(config.options.git.symbols.directory) .. " "
    end
  end
  return text
end

function V.render(buf)
  local p = project.get()
  if not p then
    return
  end
  local o = config.options
  local git_on = project.git_active()
  local syms = o.git.symbols

  -- Keep each window's cursor on the same node.
  local cursors = {}
  for _, w in ipairs(ctx.wins()) do
    local n = line_nodes[vim.api.nvim_win_get_cursor(w)[1]]
    cursors[w] = n and n.path
  end

  local lines, marks, virt = {}, {}, {}
  line_nodes = {}

  for _, node in ipairs(tree.flatten(p.tree, project.visible)) do
    local indent = string.rep("  ", node.depth - 1)
    local icon, icon_hl = icons.get(node)
    local name = node.name .. (node.type == "directory" and icons.dir_suffix() or "")
    local text = indent .. icon .. name
    table.insert(lines, text)
    local row = #lines - 1
    line_nodes[#lines] = node
    local name_col = #indent + #icon
    if icon_hl and #icon > 0 then
      table.insert(marks, { row, #indent, name_col, icon_hl })
    end

    local name_hl = node.type == "directory" and "JankDirectory" or "JankFile"
    local ignored = git_on and p.git:is_ignored(node.path)
    if ignored then
      name_hl = "JankIgnored"
    elseif node.link then
      name_hl = "JankSymlink"
    end
    table.insert(marks, { row, name_col, #text, name_hl })
    if o.highlight_current and p.current == node.path then
      table.insert(marks, { row, name_col, #text, "JankCurrent" })
    end
    if p.mark and p.mark.path == node.path then
      table.insert(marks, { row, name_col, #text, "JankMarked" })
    end

    if git_on and not ignored then
      if node.type == "directory" then
        local k = p.git:dir_status(node.path)
        if k then
          virt[#lines] = { syms.directory, highlights.git[k] }
        end
      else
        local s = p.git:file_status(node.path)
        if s and not s.deleted then
          virt[#lines] = { syms[s.letter], highlights.git[s.kind] }
        end
      end
    end
  end

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for _, m in ipairs(marks) do
    vim.api.nvim_buf_set_extmark(buf, ns, m[1], m[2], { end_col = m[3], hl_group = m[4], priority = 100 })
  end
  for line, v in pairs(virt) do
    vim.api.nvim_buf_set_extmark(buf, ns, line - 1, 0, {
      virt_text = { { v[1], v[2] } },
      virt_text_pos = "right_align",
      hl_mode = "combine",
    })
  end

  for w, path in pairs(cursors) do
    local l = path and line_of(path)
    if l and vim.api.nvim_win_is_valid(w) then
      pcall(vim.api.nvim_win_set_cursor, w, { l, 0 })
    end
  end
end

--- Move the cursor of every tree window to `path`; with `opts.enter`, also
--- enter the current tab's tree window.
local function focus(path, opts)
  local l = line_of(path)
  if not l then
    ctx.refresh_now()
    l = line_of(path)
    if not l then
      return
    end
  end
  for _, w in ipairs(ctx.wins()) do
    pcall(vim.api.nvim_win_set_cursor, w, { l, 0 })
  end
  local w = ctx.win()
  if opts and opts.enter and w then
    vim.api.nvim_set_current_win(w)
  end
end

function V.attach(c)
  ctx = c
  project.on("changed", ctx.refresh)
  project.on("focus", focus)
  project.on("closed", function()
    line_nodes = {}
  end)
end

return V
