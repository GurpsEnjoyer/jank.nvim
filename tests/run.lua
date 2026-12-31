-- Headless test suite. Run from the repository root:
--   nvim --headless -u NONE -l tests/run.lua

vim.opt.rtp:prepend(vim.fn.getcwd())
vim.fn.delete(vim.fn.getcwd() .. "/doc/tags") -- loading the plugin must build them
vim.cmd("runtime plugin/jank.lua")

local pt = require("jank")
local view = require("jank.view")

local failures, passes = 0, 0
local function check(name, cond, extra)
  if cond then
    passes = passes + 1
  else
    failures = failures + 1
    print("FAIL: " .. name .. (extra and ("  " .. vim.inspect(extra)) or ""))
  end
end

local function wait(ms, cond)
  vim.wait(ms or 300, cond or function()
    return false
  end, 10)
end

local function sh(cmd, cwd)
  local r = vim.system(cmd, { cwd = cwd, text = true }):wait()
  assert(r.code == 0, table.concat(cmd, " ") .. ": " .. (r.stderr or ""))
  return r.stdout
end

local function write(path, text)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  vim.fn.writefile(vim.split(text or "", "\n"), path)
end

local function tree_win()
  return view.win("tree")
end

local function tree_lines()
  local w = tree_win()
  return w and vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(w), 0, -1, false) or {}
end

local function find_line(text)
  for i, l in ipairs(tree_lines()) do
    if vim.trim(l) == text or l:match("[ ]" .. vim.pesc(text) .. "$") or l == text then
      return i
    end
  end
end

local function markers()
  local w = tree_win()
  local b = vim.api.nvim_win_get_buf(w)
  local ns = vim.api.nvim_get_namespaces().jank
  local out = {}
  for _, m in ipairs(vim.api.nvim_buf_get_extmarks(b, ns, 0, -1, { details = true })) do
    if m[4].virt_text then
      local line = vim.api.nvim_buf_get_lines(b, m[2], m[2] + 1, false)[1]
      out[vim.trim(line):gsub("^[^%w%.]+ ", "")] = { m[4].virt_text[1][1], m[4].virt_text[1][2] }
    end
  end
  return out
end

local function cursor_to(text)
  local l = find_line(text)
  assert(l, "no line " .. text .. "\n" .. table.concat(tree_lines(), "\n"))
  vim.api.nvim_set_current_win(tree_win())
  vim.api.nvim_win_set_cursor(0, { l, 0 })
end

local function press(keys)
  vim.api.nvim_feedkeys(vim.keycode(keys), "mx", false)
  wait(50)
end

-- Stub prompts.
local next_input, next_confirm = nil, 1
vim.ui.input = function(_, cb)
  local v = next_input
  next_input = nil
  cb(v)
end
vim.fn.confirm = function()
  return next_confirm
end

-- Fixture ---------------------------------------------------------------------
local root = vim.fs.normalize(vim.fn.tempname())
vim.fn.mkdir(root, "p")
root = vim.uv.fs_realpath(root)
write(root .. "/a.lua", "return 1")
write(root .. "/b.txt", "b")
write(root .. "/src/main.zig", "pub fn main() void {}")
write(root .. "/src/util.zig", "")
write(root .. "/.hidden", "")
write(root .. "/.gitignore", "*.log\nbuild/")
write(root .. "/debug.log", "")
write(root .. "/build/out.o", "")
sh({ "git", "init", "-q" }, root)
sh({ "git", "-c", "user.email=t@t", "-c", "user.name=t", "add", "." }, root)
sh({ "git", "-c", "user.email=t@t", "-c", "user.name=t", "commit", "-qm", "init" }, root)
write(root .. "/a.lua", "return 2") -- unstaged change
write(root .. "/new.md", "") -- staged new file
sh({ "git", "add", "new.md" }, root)
write(root .. "/untracked.txt", "")
write(root .. "/src/deep/x.zig", "") -- untracked dir

-- Open -------------------------------------------------------------------------
vim.cmd("OpenProject " .. vim.fn.fnameescape(root))
check("tree window opened", tree_win() ~= nil)
check("tree window focused", vim.api.nvim_get_current_win() == tree_win())
check("width", vim.api.nvim_win_get_width(tree_win()) == 30)
check("hidden files shown by default", require("jank.config").defaults.show_hidden == true and find_line(".hidden") ~= nil)
pt.setup({ show_hidden = false })
wait(50)
wait(1000, function()
  return markers()["a.lua"] ~= nil
end)

local lines = tree_lines()
check("root header in winbar", vim.wo[tree_win()].winbar:find(vim.pesc(vim.fn.fnamemodify(root, ":~")), 1, false) ~= nil, vim.wo[tree_win()].winbar)
check("dirs first", vim.trim(lines[1]) == "▸ src", lines)
check("hidden files hidden", not find_line(".hidden"))
check("gitignored hidden", not find_line("debug.log") and not find_line("build"))
check("files shown", find_line("a.lua") and find_line("b.txt") and find_line("new.md"))

local mk = markers()
check("unstaged M yellow", mk["a.lua"] and mk["a.lua"][1] == "M" and mk["a.lua"][2] == "JankGitUnstaged", mk)
check("staged A green", mk["new.md"] and mk["new.md"][1] == "A" and mk["new.md"][2] == "JankGitStaged", mk)
check("untracked ?", mk["untracked.txt"] and mk["untracked.txt"][1] == "?", mk)
check("dir dot untracked", mk["src"] and mk["src"][1] == "●" and mk["src"][2] == "JankGitUntracked", mk)
check("clean file no marker", mk["b.txt"] == nil)

-- Toggles -------------------------------------------------------------------------
press("H")
check("toggle hidden shows .hidden", find_line(".hidden") ~= nil)
press("H")
press("I")
check("toggle ignored shows debug.log", find_line("debug.log") ~= nil)
press("I")

-- Expand ----------------------------------------------------------------------------
cursor_to("▸ src")
press("<CR>")
check("expand src", find_line("main.zig") ~= nil and find_line("▾ src") ~= nil, tree_lines())
wait(300)
check("untracked deep dir dot", markers()["deep"] ~= nil, markers())

-- Panels ------------------------------------------------------------------------------
local panels = view.panels()
check("default layout: tree above open files", #panels == 2
  and view.panel_view(panels[1]) == "tree" and view.panel_view(panels[2]) == "buffers",
  vim.tbl_map(view.panel_view, panels))
check("panels share a column", vim.fn.win_screenpos(panels[1])[2] == vim.fn.win_screenpos(panels[2])[2])
check("open files panel height", vim.api.nvim_win_get_height(panels[2]) == 10)

local function buffer_lines()
  local w = view.win("buffers")
  return w and vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(w), 0, -1, false) or {}
end

-- Open files --------------------------------------------------------------------------
write(root .. "/long.txt", "1\n2\n3\n4\n5\n6\n7\n8")
pt.actions.refresh()
wait(100)
cursor_to("long.txt")
press("<CR>")
check("opened in editing window", vim.fs.basename(vim.api.nvim_buf_get_name(0)) == "long.txt")
vim.api.nvim_win_set_cursor(0, { 6, 0 })
local editor_win = vim.api.nvim_get_current_win()
cursor_to("b.txt")
press("<CR>")
wait(50)
check("no tabs for files", #vim.api.nvim_list_tabpages() == 1)
check("same editing window", vim.api.nvim_get_current_win() == editor_win)
check("b.txt shown", vim.fs.basename(vim.api.nvim_buf_get_name(0)) == "b.txt")
check("current file highlighted", pt.get().current == root .. "/b.txt")
vim.cmd("buffer long.txt")
cursor_to("b.txt")
press("<Right>")
wait(50)
check("expand key opens a file in the editor", vim.api.nvim_get_current_win() == editor_win
  and vim.fs.basename(vim.api.nvim_buf_get_name(0)) == "b.txt")
cursor_to("▾ src")
press("<Right>")
check("expand key on an open directory leaves it open", vim.api.nvim_get_current_win() == tree_win()
  and find_line("▾ src") ~= nil, tree_lines())
vim.api.nvim_set_current_win(editor_win)
local bl = buffer_lines()
check("open files listed", vim.tbl_contains(bl, "  long.txt") and vim.tbl_contains(bl, "  b.txt"), bl)
vim.cmd("edit " .. root .. "/src/main.zig")
vim.cmd("edit " .. root .. "/a.lua")
wait(50)
bl = buffer_lines()
check("open files sorted alphabetically", vim.deep_equal(bl, { "  a.lua", "  b.txt", "  long.txt", "  main.zig  src/" }), bl)

-- <leader><leader> jumps to the open files list on the current file, and back
vim.g.mapleader = " "
pt.setup({})
wait(50)
local from = vim.api.nvim_get_current_win()
vim.api.nvim_feedkeys(vim.keycode("<Space><Space>"), "mx", false)
wait(50)
check("<leader><leader> focuses open files", vim.api.nvim_get_current_win() == view.win("buffers"))
check("cursor on current file", vim.api.nvim_get_current_line() == "  a.lua", vim.api.nvim_get_current_line())
vim.api.nvim_feedkeys(vim.keycode("<Space><Space>"), "mx", false)
wait(50)
check("<leader><leader> again goes back", vim.api.nvim_get_current_win() == from)
vim.cmd("bdelete " .. root .. "/src/main.zig")
vim.cmd("buffer " .. root .. "/b.txt")
vim.cmd("bdelete " .. root .. "/a.lua")
wait(50)

-- :q closes the file and shows the previous one where the cursor was ------------------
vim.cmd("quit")
wait(100)
check(":q shows previous file", vim.fs.basename(vim.api.nvim_buf_get_name(0)) == "long.txt",
  vim.api.nvim_buf_get_name(0))
check(":q closed b.txt", vim.fn.buflisted(vim.fn.bufnr(root .. "/b.txt")) == 0)
check("cursor restored", vim.api.nvim_win_get_cursor(0)[1] == 6, vim.api.nvim_win_get_cursor(0))
check("sidebar intact", #view.panels() == 2)
check("open files updated", not vim.tbl_contains(buffer_lines(), "  b.txt"), buffer_lines())

-- Default keys never shadow the user's own global mappings (e.g. jkl; movement)
vim.keymap.set("n", "l", "k")
pt.setup({})
wait(50)
local tb = vim.api.nvim_win_get_buf(tree_win())
check("default l not mapped over user's l", vim.api.nvim_buf_call(tb, function() return vim.fn.maparg("l", "n", false, true).buffer end) ~= 1)
pt.setup({ keymaps = { tree = { expand = ";" } } })
wait(50)
check("configured key mapped", vim.api.nvim_buf_call(tb, function() return vim.fn.maparg(";", "n", false, true).buffer end) == 1)
pt.setup({ keymaps = { tree = { expand = require("jank.config").defaults.keymaps.tree.expand } } })
vim.keymap.del("n", "l")
pt.setup({})
wait(50)

-- modified file: :q refuses, :q! discards
vim.api.nvim_buf_set_lines(0, 0, 1, false, { "changed" })
vim.fn.histadd(":", "quit")
vim.cmd("quit")
wait(100)
check(":q keeps modified file", vim.fs.basename(vim.api.nvim_buf_get_name(0)) == "long.txt" and vim.bo.modified)
vim.cmd("edit!")

-- :q on the last file leaves an empty editor
vim.fn.histadd(":", "quit")
vim.cmd("quit")
wait(100)
check(":q on last file leaves empty editor", require("jank.view.editor").is_blank(vim.api.nvim_get_current_buf())
  and #view.panels() == 2)

-- close from the open files panel
cursor_to("a.lua")
press("<CR>")
cursor_to("b.txt")
press("<CR>")
vim.api.nvim_set_current_win(view.win("buffers"))
for i, l in ipairs(buffer_lines()) do
  if l == "  b.txt" then
    vim.api.nvim_win_set_cursor(0, { i, 0 })
  end
end
press("d")
wait(50)
check("panel close shows previous file", vim.fs.basename(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(editor_win == nil and 0 or require("jank.view.editor").target_win()))) == "a.lua")
check("panel close unlists file", vim.fn.buflisted(vim.fn.bufnr(root .. "/b.txt")) == 0)
for i, l in ipairs(buffer_lines()) do
  if l == "  a.lua" then
    vim.api.nvim_win_set_cursor(0, { i, 0 })
  end
end
press("<CR>")
check("open from panel", vim.fs.basename(vim.api.nvim_buf_get_name(0)) == "a.lua")

-- Panel split / change view / close ---------------------------------------------------------
vim.api.nvim_set_current_win(tree_win())
view.split("buffers")
check("split adds panel", #view.panels() == 3 and view.panel_view(view.panels()[2]) == "buffers")
view.set_view("tree")
check("change view", view.panel_view(view.panels()[2]) == "tree")
vim.cmd("ProjectPanel buffers")
check(":ProjectPanel changes view", view.panel_view(view.panels()[2]) == "buffers")
press("X")
check("close panel", #view.panels() == 2)
vim.cmd("tabnew")
wait(100)
check("new tab gets the same panels", #view.panels() == 2 and view.panel_view(view.panels()[2]) == "buffers")
vim.cmd("tabclose")
wait(50)

-- Reveal current file -----------------------------------------------------------------
vim.cmd("wincmd l")
pt.actions.collapse_all()
wait(50)
vim.cmd("edit " .. root .. "/src/util.zig")
wait(100)
check("reveal expands parents", find_line("util.zig") ~= nil, tree_lines())

-- File operations --------------------------------------------------------------------
cursor_to("▾ src")
next_input = "newdir/inner/file.txt"
press("a")
check("create with parents", vim.uv.fs_stat(root .. "/src/newdir/inner/file.txt") ~= nil)
check("created file revealed", find_line("file.txt") ~= nil, tree_lines())

next_input = "emptydir/"
cursor_to("▾ src")
press("a")
local st = vim.uv.fs_stat(root .. "/src/emptydir")
check("create directory", st and st.type == "directory")

next_input = "a.lua"
cursor_to("b.txt")
press("a")
check("create clash fails", vim.fn.readfile(root .. "/a.lua")[1] == "return 2")

-- rename with open buffer
vim.cmd("wincmd l")
local abuf = vim.fn.bufnr(root .. "/a.lua")
check("a.lua buffer exists", abuf > 0)
cursor_to("a.lua")
next_input = "renamed.lua"
press("r")
check("rename on disk", vim.uv.fs_stat(root .. "/renamed.lua") ~= nil and vim.uv.fs_stat(root .. "/a.lua") == nil)
check("buffer follows rename", vim.api.nvim_buf_get_name(abuf) == root .. "/renamed.lua", vim.api.nvim_buf_get_name(abuf))
check("old-name buffer cleaned", vim.fn.bufnr(root .. "/a.lua") == -1)
check("tree shows renamed", find_line("renamed.lua") ~= nil)

-- copy & paste into src, with clash prompt
cursor_to("b.txt")
press("c")
cursor_to("▾ src")
press("p")
check("copy into dir", vim.uv.fs_stat(root .. "/src/b.txt") ~= nil and vim.uv.fs_stat(root .. "/b.txt") ~= nil)
cursor_to("renamed.lua")
next_input = "b2.txt"
press("p")
check("copy clash prompts for new name", vim.uv.fs_stat(root .. "/b2.txt") ~= nil)

-- move with buffer
vim.cmd("wincmd l")
vim.cmd("edit " .. root .. "/untracked.txt")
local ubuf = vim.api.nvim_get_current_buf()
cursor_to("untracked.txt")
press("x")
cursor_to("emptydir")
press("p")
check("move on disk", vim.uv.fs_stat(root .. "/src/emptydir/untracked.txt") ~= nil)
check("buffer follows move", vim.api.nvim_buf_get_name(ubuf) == root .. "/src/emptydir/untracked.txt")
check("mark cleared after move", pt.get().mark == nil)

-- move dir into itself refused
cursor_to("▾ src")
press("x")
cursor_to("main.zig")
press("p")
check("move into itself refused", vim.uv.fs_stat(root .. "/src/main.zig") ~= nil)
press("<Esc>")

-- delete open file: buffer closed, window kept
vim.cmd("wincmd l")
vim.cmd("edit " .. root .. "/b2.txt")
local b2 = vim.api.nvim_get_current_buf()
local edit_win = vim.api.nvim_get_current_win()
cursor_to("b2.txt")
next_confirm = 2
press("d")
check("delete cancelled", vim.uv.fs_stat(root .. "/b2.txt") ~= nil)
next_confirm = 1
press("d")
check("delete file", vim.uv.fs_stat(root .. "/b2.txt") == nil)
check("buffer closed", not vim.api.nvim_buf_is_valid(b2))
check("editing window kept", vim.api.nvim_win_is_valid(edit_win))
cursor_to("newdir")
press("d")
check("delete dir recursively", vim.uv.fs_stat(root .. "/src/newdir") == nil)

-- Watcher ---------------------------------------------------------------------------
write(root .. "/external.txt", "")
wait(1500, function()
  return find_line("external.txt") ~= nil
end)
check("watcher picks up external file", find_line("external.txt") ~= nil)
vim.uv.fs_unlink(root .. "/external.txt")
wait(1500, function()
  return find_line("external.txt") == nil
end)
check("watcher picks up deletion", find_line("external.txt") == nil)

-- Sidebar hidden and shown ------------------------------------------------------------
vim.cmd("wincmd l")
vim.cmd("only")
check("only closes sidebar", #view.panels() == 0)
vim.cmd("OpenProject")
check(":OpenProject re-shows sidebar", #view.panels() == 2)

-- Re-root ------------------------------------------------------------------------------
vim.cmd("OpenProject " .. root .. "/src")
check(":OpenProject while open keeps root", pt.get().root == root)
vim.cmd("OpenProject! " .. root .. "/src")
check(":OpenProject! re-roots", pt.get().root == root .. "/src")
check("one sidebar after re-root", #view.panels() == 2)
pt.setup({ panels = { "buffers", "tree" } })
wait(100)
check("panels config applies live", view.panel_view(view.panels()[1]) == "buffers" and #view.panels() == 2)
pt.setup({ panels = { "tree", { view = "buffers", height = 10 } } })
wait(100)

-- Config while open ---------------------------------------------------------------------
pt.setup({ width = 40, icons = "nerd" })
wait(50)
check("width updated live", vim.api.nvim_win_get_width(tree_win()) == 40)
check("nerd zig icon", find_line("\u{e6a9} main.zig") ~= nil, tree_lines())
pt.setup({ icons = "ascii" })
wait(50)
check("ascii dir icon", find_line("+ deep") ~= nil, tree_lines())
pt.setup({ icons = false })
wait(50)
check("no icons dir suffix", find_line("emptydir/") ~= nil, tree_lines())
pt.setup({ side = "right" })
wait(100)
check("side moves live", vim.fn.win_screenpos(tree_win())[2] > 1)
pt.setup({ keymaps = { tree = { refresh = false } } })
wait(50)
local tb = vim.api.nvim_win_get_buf(tree_win())
check("keymap disabled", vim.api.nvim_buf_call(tb, function() return vim.fn.maparg("R", "n") end) == "")
check("other keymaps kept", vim.api.nvim_buf_call(tb, function() return vim.fn.maparg("a", "n") end) ~= "")

-- Root markers ---------------------------------------------------------------------------
vim.cmd("CloseProject")
check("close removes tree", tree_win() == nil and not pt.is_open())
pt.setup({ root_markers = { ".git" }, side = "left" })
vim.cmd("OpenProject " .. root .. "/src")
check("root markers find repo root", pt.get().root == root)

-- Not a git repo --------------------------------------------------------------------------
local plain = vim.fn.tempname()
vim.fn.mkdir(plain, "p")
plain = vim.uv.fs_realpath(plain)
write(plain .. "/x.txt", "")
pt.setup({ root_markers = false })
vim.cmd("OpenProject! " .. plain)
wait(300)
check("no markers outside git", next(markers()) == nil and find_line("x.txt") ~= nil)


-- v2 features ------------------------------------------------------------------------
local r2 = vim.uv.fs_realpath(vim.fn.tempname()) or ""
r2 = vim.fn.tempname()
vim.fn.mkdir(r2, "p")
r2 = vim.uv.fs_realpath(r2)
write(r2 .. "/keep.txt", "1\n2\n3")
write(r2 .. "/.dot", "")
write(r2 .. "/skip.tmp", "")
write(r2 .. "/sub/inner.txt", "")
write(r2 .. "/sub/.subdot", "")
write(r2 .. "/sub/gen/out.txt", "")
write(r2 .. "/.jankfolder", "[settings]\nshow_hidden = false\n\n[ignore]\n*.tmp\n")
write(r2 .. "/sub/.jankfolder", "[settings]\nshow_hidden = true\n[ignore]\ngen/\n")
pt.setup({ show_hidden = true, root_markers = false, icons = "unicode" })
vim.cmd("OpenProject! " .. r2)
wait(100)
pt.actions.expand(r2 .. "/sub")
wait(50)
check(".jankfolder settings hide dot files", find_line(".dot") == nil, tree_lines())
check(".jankfolder always shown", find_line(".jankfolder") ~= nil, tree_lines())
check(".jankfolder [ignore] hides matches", find_line("skip.tmp") == nil)
check("nested .jankfolder overrides settings", find_line(".subdot") ~= nil, tree_lines())
check("nested [ignore] relative to its folder", find_line("gen") == nil and find_line("inner.txt") ~= nil, tree_lines())
write(r2 .. "/sub/.jankfolder", "[ignore]\n.jankfolder\n")
wait(1500, function()
  return find_line(".subdot") == nil
end)
check(".jankfolder re-read on change", find_line(".subdot") == nil and find_line("gen") ~= nil, tree_lines())
check("[ignore] can hide .jankfolder", #vim.tbl_filter(function(l) return l:match("%.jankfolder$") end, tree_lines()) == 1, tree_lines())
cursor_to("keep.txt")
press("H")
check("H overrides .jankfolder for the session", find_line(".dot") ~= nil)
press("H")

-- g? works
vim.v.errmsg = ""
cursor_to("keep.txt")
press("g?")
check("g? shows help without error", vim.v.errmsg == "", vim.v.errmsg)

-- create at root
cursor_to("inner.txt")
next_input = "rootfile.txt"
press("A")
check("A creates in project root", vim.uv.fs_stat(r2 .. "/rootfile.txt") ~= nil)

-- buffer-switching commands in a panel go to the editor
local function editor_buf_name()
  return vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(require("jank.view.editor").target_win()))
end
local function in_tree(cmd)
  vim.api.nvim_set_current_win(tree_win())
  vim.cmd(cmd)
  wait(50)
end
in_tree("edit " .. r2 .. "/keep.txt")
check(":e in panel opens in editor", editor_buf_name() == r2 .. "/keep.txt")
check(":e in panel keeps the panel", vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(tree_win())) == "jank://tree")
check(":e in panel focuses editor", vim.api.nvim_get_current_win() == require("jank.view.editor").target_win())
in_tree("edit " .. r2 .. "/sub/inner.txt")
in_tree("buffer " .. vim.fn.bufnr(r2 .. "/keep.txt"))
check(":b in panel switches editor", editor_buf_name() == r2 .. "/keep.txt")
vim.fn.setqflist({ { filename = r2 .. "/keep.txt", lnum = 3 } })
in_tree("cc 1")
check(":cc in panel jumps in editor", editor_buf_name() == r2 .. "/keep.txt" and vim.api.nvim_win_get_cursor(0)[1] == 3,
  { editor_buf_name(), vim.api.nvim_win_get_cursor(0) })
in_tree("enew")
check(":enew in panel opens in editor", editor_buf_name() == "" and vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(tree_win())) == "jank://tree")
vim.cmd("buffer " .. vim.fn.bufnr(r2 .. "/keep.txt"))
vim.v.errmsg = ""
in_tree("edit")
check(":e with no file in panel: no error", vim.v.errmsg == "" and vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(tree_win())) == "jank://tree", vim.v.errmsg)
in_tree("terminal")
wait(100)
check(":terminal in panel opens in editor", vim.bo[vim.api.nvim_win_get_buf(require("jank.view.editor").target_win())].buftype == "terminal"
  and vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(tree_win())) == "jank://tree")
vim.cmd("buffer " .. vim.fn.bufnr(r2 .. "/keep.txt"))

-- panel heights survive editor splits and resizes
local bw = view.win("buffers")
local h0 = vim.api.nvim_win_get_height(bw)
vim.api.nvim_set_current_win(require("jank.view.editor").target_win())
vim.cmd("split")
vim.cmd("close")
vim.cmd("wincmd =")
check("open files height kept after split/close", vim.api.nvim_win_get_height(bw) == h0, { h0, vim.api.nvim_win_get_height(bw) })
vim.o.lines = vim.o.lines - 6
wait(100)
check("open files height kept after resize", vim.api.nvim_win_get_height(bw) == h0, { h0, vim.api.nvim_win_get_height(bw) })
vim.api.nvim_win_set_height(bw, h0 + 3)
wait(50)
vim.cmd("split")
vim.cmd("close")
check("manual panel resize is kept", vim.api.nvim_win_get_height(bw) == h0 + 3, vim.api.nvim_win_get_height(bw))

-- tree left/right follow the user's movement keys
vim.keymap.set("n", "j", "h")
vim.keymap.set("n", ";", "l")
vim.keymap.set("n", "l", "k")
pt.setup({})
wait(50)
local tb2 = vim.api.nvim_win_get_buf(tree_win())
local function tmap(lhs)
  local m = vim.api.nvim_buf_call(tb2, function() return vim.fn.maparg(lhs, "n", false, true) end)
  return m.buffer == 1 and m.desc or nil
end
check("user's left key collapses", (tmap("j") or ""):match("Collapse") ~= nil, tmap("j"))
check("user's right key expands", (tmap(";") or ""):match("Expand") ~= nil, tmap(";"))
check("l (user's up) untouched", tmap("l") == nil, tmap("l"))
check("h not mapped when user has a left key", tmap("h") == nil, tmap("h"))
check("arrow keys still expand", (tmap("<Right>") or ""):match("Expand") ~= nil)
vim.keymap.del("n", "j")
vim.keymap.del("n", ";")
vim.keymap.del("n", "l")
pt.setup({})
wait(50)
check("default h/l without remaps", (tmap("h") or ""):match("Collapse") ~= nil and (tmap("l") or ""):match("Expand") ~= nil)

-- Source control ------------------------------------------------------------------------
local g = vim.fn.tempname()
vim.fn.mkdir(g, "p")
g = vim.uv.fs_realpath(g)
sh({ "git", "init", "-qb", "main" }, g)
sh({ "git", "config", "user.email", "t@t" }, g)
sh({ "git", "config", "user.name", "t" }, g)
write(g .. "/file.txt", "one\ntwo\nthree")
write(g .. "/old name.txt", "rename me\nplease")
write(g .. "/gone.txt", "x")
sh({ "git", "add", "." }, g)
sh({ "git", "commit", "-qm", "init" }, g)
sh({ "git", "mv", "old name.txt", "new name.txt" }, g)
vim.uv.fs_unlink(g .. "/gone.txt")
write(g .. "/file.txt", "one\nTWO\nthree")
write(g .. "/[x].txt", "brackets") -- a glob, if paths were not taken literally
write(g .. "/dir/a.txt", "a")

local messages = {}
local notify = vim.notify
vim.notify = function(msg)
  table.insert(messages, msg)
end
local function float()
  local w = vim.api.nvim_get_current_win()
  return vim.api.nvim_win_get_config(w).relative ~= "" and w or nil
end
local function float_lines()
  return vim.tbl_map(vim.trim, vim.api.nvim_buf_get_lines(0, 0, -1, false))
end
local function wait_lines(expected)
  wait(2000, function()
    return vim.deep_equal(float_lines(), expected)
  end)
  return vim.deep_equal(float_lines(), expected)
end
local function on(text)
  for i, l in ipairs(float_lines()) do
    if l == text then
      return vim.api.nvim_win_set_cursor(0, { i, 0 })
    end
  end
  error("no line " .. text .. "\n" .. table.concat(float_lines(), "\n"))
end
local function window_texts()
  return vim.tbl_map(function(w)
    return table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(w), 0, -1, false), "\n")
  end, vim.api.nvim_tabpage_list_wins(0))
end

vim.cmd("OpenProject! " .. g)
press("<Space>sc")
check("<leader>sc opens a float", float() ~= nil)
check("changes listed by section", wait_lines({
  "Staged (1)", "R old name.txt → new name.txt",
  "Changes (2)", "M file.txt", "D gone.txt",
  "Untracked (2)", "? [x].txt", "? dir/",
}), float_lines())
check("branch in the title", vim.inspect(vim.api.nvim_win_get_config(0).title):find("main") ~= nil)
on("? [x].txt")
press("s")
wait_lines({ "Staged (2)", "A [x].txt", "R old name.txt → new name.txt", "Changes (2)", "M file.txt", "D gone.txt", "Untracked (1)", "? dir/" })
check("s stages a file", sh({ "git", "diff", "--cached", "--name-only" }, g) == "[x].txt\nnew name.txt\nold name.txt\n"
  or sh({ "git", "diff", "--cached", "--name-only" }, g) == "[x].txt\nnew name.txt\n", float_lines())
check("cursor stays in the section", vim.trim(vim.api.nvim_get_current_line()) == "? dir/", vim.api.nvim_get_current_line())
on("Changes (2)")
press("s")
check("s on a heading stages the section", wait_lines({
  "Staged (4)", "A [x].txt", "M file.txt", "D gone.txt", "R old name.txt → new name.txt", "Untracked (1)", "? dir/",
}), float_lines())
on("R old name.txt → new name.txt")
press("u")
check("u unstages both halves of a rename", wait_lines({
  "Staged (3)", "A [x].txt", "M file.txt", "D gone.txt",
  "Changes (1)", "D old name.txt", "Untracked (2)", "? dir/", "? new name.txt",
}), float_lines())
press("U")
wait(1000, function() return not float_lines()[1]:find("Staged") end)
press("c")
check("commit refused with nothing staged", messages[#messages]:find("nothing is staged") ~= nil, messages)
press("S")
check("S stages everything", wait_lines({
  "Staged (5)", "A [x].txt", "A dir/a.txt", "M file.txt", "D gone.txt", "R old name.txt → new name.txt",
}), float_lines())
write(g .. "/file.txt", "one\nTWO\nTHREE")
press("R")
wait(1000, function() return vim.tbl_contains(float_lines(), "Changes (1)") end)

-- diffs
local tabs = #vim.api.nvim_list_tabpages()
on("M file.txt") -- the staged one comes first
press("d")
wait(100)
check("staged diff: HEAD and index", vim.deep_equal(window_texts(), { "one\ntwo\nthree", "one\nTWO\nthree" }), window_texts())
check("diff has its own tab, without the sidebar", #vim.api.nvim_list_tabpages() == tabs + 1 and #view.panels() == 0)
check("cursor on the first change", vim.api.nvim_win_get_cursor(0)[1] == 2)
press("q")
wait(100)
check("closing the diff brings the list back", float() ~= nil and #vim.api.nvim_list_tabpages() == tabs)
vim.api.nvim_win_set_cursor(0, { 8, 0 })
press("d")
wait(100)
check("unstaged diff: index and file", vim.deep_equal(window_texts(), { "one\nTWO\nthree", "one\nTWO\nTHREE" }), window_texts())
check("diffed file is the real one", vim.api.nvim_buf_get_name(0) == g .. "/file.txt" and vim.wo.diff)
check("diffed file is not an open file", not vim.bo.buflisted)
vim.cmd("quit")
wait(100)
check(":q in one side closes the diff", float() ~= nil and #vim.api.nvim_list_tabpages() == tabs)
check("diffed file closed again", vim.fn.bufexists(g .. "/file.txt") == 0)
vim.api.nvim_win_set_cursor(0, { 8, 0 })
press("<CR>")
check("<CR> opens the file", float() == nil and vim.api.nvim_buf_get_name(0) == g .. "/file.txt" and not vim.wo.diff)
check("opened file is listed", vim.bo.buflisted)

-- commit
press("<Space>sc")
wait(100)
press("c")
check("commit window", vim.bo.filetype == "gitcommit" and float() ~= nil)
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "#12 a draft" })
press("q")
wait(100)
check("cancel goes back without committing", vim.bo.filetype == "jank" and sh({ "git", "log", "--format=%s" }, g) == "init\n")
press("c")
check("draft kept", vim.api.nvim_get_current_line() == "#12 a draft")
vim.cmd("wq")
check("commit clears the staged section", wait_lines({ "Changes (1)", "M file.txt" }), float_lines())
check("committed with the message", sh({ "git", "log", "-1", "--format=%s" }, g) == "#12 a draft\n")
check(":wq only closed the commit window", #view.panels() == 2 and require("jank.view.editor").target_win() ~= nil)
write(g .. "/.git/hooks/pre-commit", "#!/bin/sh\necho hook says no\nexit 1")
vim.uv.fs_chmod(g .. "/.git/hooks/pre-commit", 493)
press("S")
wait_lines({ "Staged (1)", "M file.txt" })
press("c")
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "kept" })
press("<CR>")
wait(1000, function() return messages[#messages]:find("hook says no") ~= nil end)
check("failed commit reported", messages[#messages]:find("hook says no") ~= nil, messages)
press("c")
check("message survives a failed commit", vim.api.nvim_get_current_line() == "kept")
vim.uv.fs_unlink(g .. "/.git/hooks/pre-commit")
press("<CR>")
check("clean list", wait_lines({ "No changes" }), float_lines())

-- commands that switch buffers go to the editor
vim.cmd("edit " .. vim.fn.fnameescape(g .. "/new name.txt"))
wait(100)
check(":e in the list opens in the editor", float() == nil and vim.api.nvim_buf_get_name(0) == g .. "/new name.txt", vim.api.nvim_buf_get_name(0))

-- merge
sh({ "git", "checkout", "-qb", "other" }, g)
write(g .. "/file.txt", "theirs\nTWO\n1\n2\n3\n4\nTHREE\ntheirs end")
sh({ "git", "commit", "-qam", "theirs" }, g)
sh({ "git", "checkout", "-q", "main" }, g)
write(g .. "/file.txt", "ours\nTWO\n1\n2\n3\n4\nTHREE\nours end")
sh({ "git", "commit", "-qam", "ours" }, g)
vim.system({ "git", "merge", "other" }, { cwd = g }):wait()
press("<Space>sc")
check("conflict listed", wait_lines({ "Conflicts (1)", "! file.txt" }), float_lines())
press("c")
check("commit refused with conflicts", messages[#messages]:find("conflicts first") ~= nil)
next_confirm = 2
press("s")
wait(300)
check("staging conflict markers asks first", float_lines()[1] == "Conflicts (1)")
press("d")
wait(100)
local texts = window_texts()
check("merge view: ours, file, theirs", #texts == 3 and texts[1] == "ours\nTWO\n1\n2\n3\n4\nTHREE\nours end"
  and texts[2]:find("<<<<<<<") ~= nil and texts[3] == "theirs\nTWO\n1\n2\n3\n4\nTHREE\ntheirs end", texts)
press("<Space>co")
press("<Space>cb")
check("conflicts resolved", window_texts()[2] == "ours\nTWO\n1\n2\n3\n4\nTHREE\nours end\ntheirs end", window_texts()[2])
vim.cmd("write")
press("<Space>sc")
wait(100)
check("<leader>sc in the diff goes back to the list", float() ~= nil and #vim.api.nvim_list_tabpages() == tabs)
on("! file.txt")
press("s")
wait_lines({ "Staged (1)", "M file.txt" })
press("c")
check("merge message prepared", vim.api.nvim_get_current_line():find("Merge branch") ~= nil)
press("<CR>")
wait_lines({ "No changes" })
check("merge committed", #vim.split(vim.trim(sh({ "git", "log", "-1", "--format=%P" }, g)), " ") == 2)
press("<Space>sc")
wait(50)
check("<leader>sc closes the list", float() == nil)
vim.cmd("OpenProject! " .. plain)
press("<Space>sc")
check("outside git", wait_lines({ "Not a git repository" }), float_lines())
vim.cmd("CloseProject")
wait(50)
check("closing the project closes the list", float() == nil)
check("no unexpected messages", #vim.tbl_filter(function(m) return m:find("handler failed") end, messages) == 0, messages)
vim.notify = notify

-- help docs (tags built by plugin/jank.lua)
for _, tag in ipairs({ "jank", "jank-keys", ":OpenProject", ":ProjectFocus", ":ProjectSourceControl", "jank-source-control", "jank.setup()", "jank-jankfolder", "jank-config-show_hidden", "jank.actions.rename()" }) do
  local ok = pcall(vim.cmd, "help " .. tag)
  check(":help " .. tag, ok)
  pcall(vim.cmd, "helpclose")
end
vim.fn.delete(vim.fn.getcwd() .. "/doc/tags")

print(("%d passed, %d failed"):format(passes, failures))
vim.cmd(failures == 0 and "qa!" or "cq")
