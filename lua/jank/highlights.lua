---@mod jank.highlights Highlight groups
--- Every group is linked to a standard group with `default = true`, so colour
--- schemes and users can override them.

local config = require("jank.config")

local M = {}

M.links = {
  JankRoot = "Title",
  JankHeader = "Title",
  JankBufferDir = "Comment",
  JankModified = "WarningMsg",
  JankDirectory = "Directory",
  JankFile = "Normal",
  JankSymlink = "Underlined",
  JankFolderIcon = "Directory",
  JankFileIcon = "Normal",
  JankCurrent = "Special",
  JankMarked = "Visual",
  JankIgnored = "Comment",
  JankGitConflict = "DiagnosticError",
  JankGitUnstaged = "DiagnosticWarn",
  JankGitStaged = "DiagnosticOk",
  JankGitUntracked = "Comment",
}

--- Highlight group for each git state.
M.git = {
  conflict = "JankGitConflict",
  unstaged = "JankGitUnstaged",
  staged = "JankGitStaged",
  untracked = "JankGitUntracked",
}

function M.setup()
  for group, link in pairs(M.links) do
    vim.api.nvim_set_hl(0, group, { link = link, default = true })
  end
  -- Colours set in config.git.colors override the links.
  local colors = config.options.git.colors or {}
  for kind, group in pairs(M.git) do
    if colors[kind] then
      vim.api.nvim_set_hl(0, group, { fg = colors[kind] })
    end
  end
  if colors.ignored then
    vim.api.nvim_set_hl(0, "JankIgnored", { fg = colors.ignored })
  end
  require("jank.icons").reset_highlights()
end

local group = vim.api.nvim_create_augroup("JankHighlights", { clear = true })
vim.api.nvim_create_autocmd("ColorScheme", { group = group, callback = M.setup })

return M
