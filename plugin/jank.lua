if vim.g.loaded_jank then
  return
end
vim.g.loaded_jank = true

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
