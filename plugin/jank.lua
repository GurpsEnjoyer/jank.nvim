if vim.g.loaded_jank then
  return
end
vim.g.loaded_jank = true

-- Build the help tags on first load (and after the docs change), so `:help
-- jank` works however the plugin was installed. Fails silently if the plugin
-- folder is read-only; a package manager has built the tags in that case.
local doc = vim.fs.dirname(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))) .. "/doc"
local tags, txt = vim.uv.fs_stat(doc .. "/tags"), vim.uv.fs_stat(doc .. "/jank.txt")
if txt and (not tags or tags.mtime.sec < txt.mtime.sec) then
  pcall(vim.cmd.helptags, vim.fn.fnameescape(doc))
end

vim.api.nvim_create_user_command("OpenProject", function(cmd)
  require("jank").open(cmd.args ~= "" and cmd.args or nil, { force = cmd.bang })
end, {
  bang = true,
  nargs = "?",
  complete = "dir",
  desc = "Open the project tree (! re-roots an open project)",
})

vim.api.nvim_create_user_command("CloseProject", function()
  require("jank").close()
end, { desc = "Close the project tree" })

local function complete_views()
  return require("jank.view").views()
end

vim.api.nvim_create_user_command("ProjectPanel", function(cmd)
  require("jank").set_panel_view(cmd.args ~= "" and cmd.args or nil)
end, { nargs = "?", complete = complete_views, desc = "Change what the current sidebar panel shows" })

vim.api.nvim_create_user_command("ProjectPanelSplit", function(cmd)
  require("jank").split_panel(cmd.args ~= "" and cmd.args or nil)
end, { nargs = "?", complete = complete_views, desc = "Split the sidebar panel and show a view below" })

vim.api.nvim_create_user_command("ProjectPanelClose", function()
  require("jank").close_panel()
end, { desc = "Close the current sidebar panel" })

vim.api.nvim_create_user_command("ProjectFocus", function(cmd)
  require("jank").focus_view(cmd.args ~= "" and cmd.args or "buffers")
end, { nargs = "?", complete = complete_views, desc = "Jump to a sidebar view (default: open files), or back" })

vim.api.nvim_create_user_command("ProjectSourceControl", function()
  require("jank").source_control()
end, { desc = "Open or close the source control window" })
