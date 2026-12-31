---@mod jank.config Configuration

local M = {}

---@class JankConfig
M.defaults = {
  --- Side of the editor the tree window opens on: "left" or "right".
  side = "left",
  --- Width of the tree window in columns.
  width = 30,
  --- Show dot files and directories. A .jankfolder file can override this per folder.
  show_hidden = true,
  --- Show files ignored by git (dimmed). A .jankfolder file can override this per folder.
  show_gitignored = false,
  --- Highlight the current buffer's file in the tree.
  highlight_current = true,
  --- Expand parent directories to reveal the current buffer's file.
  reveal_current = true,
  --- Sidebar panels from top to bottom. Each is a view name or
  --- { view = "name", height = rows }. Built-in views: "tree", "buffers".
  panels = { "tree", { view = "buffers", height = 10 } },
  --- Detect the project root from the given path with `vim.fs.root()`.
  --- false (off), or a list of markers such as { ".git" }.
  root_markers = false,
  --- Icon style: "unicode", "nerd", "ascii" or false.
  icons = "unicode",
  icon_overrides = {
    --- { open = "...", closed = "..." } replaces the directory icons of the active style.
    directory = {},
    --- Default file icon for the "nerd" style: { icon = "...", color = "#rrggbb" }.
    file = nil,
    --- Per extension (without dot, lower case): { icon = "...", color = "#rrggbb" }.
    extensions = {},
    --- Per exact file name: { icon = "...", color = "#rrggbb" }.
    filenames = {},
  },
  git = {
    --- Show git status markers (only takes effect inside a git work tree).
    enabled = true,
    symbols = {
      conflict = "!",
      modified = "M",
      added = "A",
      deleted = "D",
      renamed = "R",
      untracked = "?",
      directory = "●",
    },
    --- Optional colours per state, e.g. { unstaged = "#e5c07b" }. Keys:
    --- conflict, unstaged, staged, untracked, ignored. Overrides the
    --- linked highlight groups.
    colors = {},
  },
  --- Keys per view. Each action maps to a key, a list of keys, or false.
  keymaps = {
    --- Global normal-mode keys, set while a project is open.
    global = {
      focus_open_files = "<leader><leader>", -- jump to the open files list (again: back)
      source_control = "<leader>sc", -- open the source control window (again: close)
    },
    --- Keys in every panel.
    panel = {
      split = "S", -- split the panel and pick a view for the new one
      change_view = "V", -- pick what this panel shows
      close = "X", -- close this panel
      help = "g?",
    },
    tree = {
      open = { "<CR>", "o", "<2-LeftMouse>" },
      open_split = "<C-x>",
      open_vsplit = "<C-v>",
      open_tab = "<C-t>",
      --- "{left}" / "{right}" stand for your own left / right movement keys:
      --- the keys you map to h / l, or h / l themselves when you have none.
      expand = { "{right}", "<Right>" },
      collapse = { "{left}", "<Left>" },
      collapse_all = "W",
      create = "a",
      create_root = "A",
      rename = "r",
      delete = "d",
      copy = "c",
      cut = "x",
      paste = "p",
      clear_mark = "<Esc>",
      toggle_hidden = "H",
      toggle_gitignored = "I",
      refresh = "R",
      close_project = "q",
    },
    buffers = {
      open = { "<CR>", "o", "<2-LeftMouse>" },
      open_split = "<C-x>",
      open_vsplit = "<C-v>",
      open_tab = "<C-t>",
      close = "d",
      close_project = "q",
    },
    --- Source control window.
    source_control = {
      open = { "<CR>", "o" },
      diff = "d", -- side-by-side diff, or the merge view for a conflict
      stage = "s", -- on a heading: the whole section
      unstage = "u",
      stage_all = "S",
      unstage_all = "U",
      commit = "c",
      refresh = "R",
      close = { "q", "<Esc>" },
    },
    --- Commit message window. Writing it (:w) commits too.
    commit = {
      submit = "<CR>",
      cancel = "q",
    },
    --- The read-only sides of a diff.
    diff = {
      close = "q",
    },
    --- The file being merged, while the merge view is open.
    merge = {
      take_ours = "<leader>co",
      take_theirs = "<leader>ct",
      take_both = "<leader>cb",
      next_conflict = "]x",
      previous_conflict = "[x",
    },
  },
}

M.options = vim.deepcopy(M.defaults)

local listeners = {}

--- Register a callback run after every `apply()`.
function M.on_change(fn)
  table.insert(listeners, fn)
end

local function validate(o)
  vim.validate("side", o.side, function(v)
    return v == "left" or v == "right"
  end, '"left" or "right"')
  vim.validate("width", o.width, "number")
  vim.validate("icons", o.icons, function(v)
    return v == false or v == "unicode" or v == "nerd" or v == "ascii"
  end, '"unicode", "nerd", "ascii" or false')
  vim.validate("panels", o.panels, "table")
  vim.validate("root_markers", o.root_markers, function(v)
    return v == false or type(v) == "table"
  end, "false or a list of markers")
end

--- Merge user options into the current options. Can be called at any time,
--- including while a project is open; the change is applied immediately.
---@param opts table|nil
function M.apply(opts)
  opts = opts or {}
  local merged = vim.tbl_deep_extend("force", M.options, opts)
  -- Lists replace rather than merge index-by-index.
  if opts.keymaps then
    for group, maps in pairs(opts.keymaps) do
      if type(maps) == "table" then
        merged.keymaps[group] = merged.keymaps[group] or {}
        for k, v in pairs(maps) do
          merged.keymaps[group][k] = v
        end
      end
    end
  end
  if opts.panels ~= nil then
    merged.panels = opts.panels
  end
  if opts.root_markers ~= nil then
    merged.root_markers = opts.root_markers
  end
  local ok, err = pcall(validate, merged)
  if not ok then
    vim.notify("jank: invalid config: " .. tostring(err), vim.log.levels.ERROR)
    return
  end
  M.options = merged
  for _, fn in ipairs(listeners) do
    pcall(fn, M.options)
  end
end

--- Reset to defaults (used by tests).
function M.reset()
  M.options = vim.deepcopy(M.defaults)
end

return setmetatable(M, {
  __index = function(_, k)
    return M.options[k]
  end,
})
