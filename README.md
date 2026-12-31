# Jank

A language-agnostic, IDE-style project sidebar for Neovim 0.12+. Pure Lua, no dependencies.

The sidebar shows a project tree and your open files in stacked panels that you can split and switch. A source control window handles staging, committing and merging. Jank needs only the filesystem and git.

Full documentation: `:help jank` (key list: `:help jank-keys`, or press `g?` in any panel).

## Install

```lua
-- no plugin manager: add the folder to the runtimepath
vim.opt.rtp:prepend("~/path/to/jank.nvim")
-- lazy.nvim
{ dir = "~/path/to/jank.nvim", opts = {} }
```

The help tags are built the first time the plugin loads.

## Commands

| Command | What it does |
|---|---|
| `:OpenProject [path]` | Open the project (cwd by default). If one is already open, it just shows the sidebar. |
| `:OpenProject! [path]` | Re-root the open project. |
| `:CloseProject` | Close the project and the sidebar. |
| `:ProjectPanel [view]` | Show `tree` or `buffers` in the current panel. |
| `:ProjectPanelSplit [view]` | Split the current panel and show a view below it. |
| `:ProjectPanelClose` | Close the current panel. |
| `:ProjectFocus [view]` | Jump to the open files list (or a view) on the current file, or back. Mapped to `<leader><leader>`. |
| `:ProjectSourceControl` | Open or close the source control window. Mapped to `<leader>sc`. |

## Highlights

- **Panels:** by default the tree sits above the open files list. `S` splits a panel, `V` changes its view, `X` closes it. Headers stay fixed at the top, and panel heights stay put when you split or resize the editor.
- **Open files:** listed alphabetically by name. `<CR>` shows a file and `d` closes it.
- **Editing:** files open in the editing window, never in new tabs. `:q` closes the file and shows the previous one where you left it. `:q` on the last file leaves an empty editor, and `:q` there quits.
- **Commands in the sidebar** that would switch its buffer (`:e`, `:b`, `gf`, tag and quickfix jumps, `<C-o>`, `:terminal` and so on) run in the editor instead.
- **Your keys:** default keys never shadow your own mappings. In the tree, your own left and right movement keys collapse and expand (with `j`→`h` and `;`→`l` mapped, that's `j` and `;`). Expanding a file opens it.
- **Source control:** `<leader>sc` opens a floating list of conflicts, staged, changed and untracked files. `s` stages, `u` unstages, `c` commits, `d` shows a side-by-side diff and `<CR>` opens the file. On a conflict, `d` opens a merge view with our side, the file and their side; `<leader>co`, `<leader>ct` and `<leader>cb` take ours, theirs or both.
- **`.jankfolder`:** an optional file in any folder, like `.gitignore`:

  ```ini
  [settings]
  show_hidden = false

  [ignore]
  build/
  *.tmp
  ```

## Configuration

`setup()` is optional and can be called again at any time. See `:help jank-config`.

```lua
require("jank").setup({
  side = "left",
  width = 30,
  show_hidden = true,
  show_gitignored = false,
  panels = { "tree", { view = "buffers", height = 10 } },
  icons = "unicode",          -- "unicode" | "nerd" | "ascii" | false
  root_markers = false,       -- e.g. { ".git" }
  keymaps = { tree = { refresh = false }, global = { focus_open_files = "<leader><Tab>" } },
})
```

## Tests

```sh
nvim --headless -u NONE -l tests/run.lua
```
