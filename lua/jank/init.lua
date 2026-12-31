---@mod jank jank.nvim
--- A language-agnostic, IDE-style project tree for Neovim.
---
---   require("jank").setup({ ... })   -- optional
---   :OpenProject [path]  /  :OpenProject! [path]  /  :CloseProject

local M = {}

local loaded = false
local function load()
  if not loaded then
    loaded = true
    require("jank.view") -- registers the side split view
  end
end

--- Configure the plugin. Safe to call again at any time, including while a
--- project is open; changes apply immediately.
function M.setup(opts)
  require("jank.config").apply(opts)
  load()
end

--- Open a project at `path` (default: cwd). When a project is already open
--- this only shows the tree, unless `opts.force` is set to re-root it.
---@param path string?
---@param opts { force: boolean? }?
function M.open(path, opts)
  load()
  return require("jank.project").open(path, opts and opts.force)
end

--- Close the open project and its tree windows.
function M.close()
  require("jank.project").close()
end

function M.is_open()
  return require("jank.project").is_open()
end

--- The open project: { root, tree, git, current, mark }, or nil.
function M.get()
  return require("jank.project").get()
end

--- Subscribe to project events ("opened", "closed", "changed", ...).
--- Returns an unsubscribe function. See :h jank-events.
function M.on(event, fn)
  return require("jank.project").on(event, fn)
end

--- Register a view that sidebar panels can show. See :h jank-views.
function M.register_view(name, view)
  load()
  require("jank.view").register(name, view)
end

--- Split the current sidebar panel and show `view` below it (asks if nil).
function M.split_panel(view)
  load()
  require("jank.view").split(view)
end

--- Show `view` in the current sidebar panel (asks if nil).
function M.set_panel_view(view)
  load()
  require("jank.view").set_view(view)
end

--- Jump to the panel showing `view` (default "buffers"), or back to the
--- editing window when already there.
function M.focus_view(view)
  load()
  require("jank.view").focus_view(view or "buffers")
end

--- Open the source control window, or close it when it is open.
function M.source_control()
  load()
  require("jank.view.source_control").toggle()
end

--- Close the current sidebar panel.
function M.close_panel()
  load()
  require("jank.view").close_panel()
end

M.actions = setmetatable({}, {
  __index = function(_, k)
    return require("jank.actions")[k]
  end,
})

return M
