---@mod jank.icons Icons
--- Built-in icon sets with no plugin dependencies:
---   "unicode" ▸ / ▾ for directories, no file icons (default)
---   "nerd"    Nerd Font glyphs for common file types (needs a Nerd Font)
---   "ascii"   + / - for directories
---   false     no icons; directories get a trailing "/"

local config = require("jank.config")

local M = {}

-- { glyph, colour }
local nerd_ext = {
  lua = { "\u{e620}", "#51a0cf" },
  py = { "\u{e606}", "#ffbc03" },
  js = { "\u{e60c}", "#cbcb41" },
  mjs = { "\u{e60c}", "#cbcb41" },
  cjs = { "\u{e60c}", "#cbcb41" },
  ts = { "\u{e628}", "#519aba" },
  jsx = { "\u{e7ba}", "#20c2e3" },
  tsx = { "\u{e7ba}", "#1354bf" },
  json = { "\u{e60b}", "#cbcb41" },
  md = { "\u{f48a}", "#dddddd" },
  rs = { "\u{e7a8}", "#dea584" },
  go = { "\u{e627}", "#00add8" },
  zig = { "\u{e6a9}", "#f69a1b" },
  zon = { "\u{e6a9}", "#f69a1b" },
  c = { "\u{e61e}", "#599eff" },
  h = { "\u{f0fd}", "#a074c4" },
  cpp = { "\u{e61d}", "#519aba" },
  cc = { "\u{e61d}", "#519aba" },
  cxx = { "\u{e61d}", "#519aba" },
  hpp = { "\u{f0fd}", "#a074c4" },
  java = { "\u{e738}", "#cc3e44" },
  kt = { "\u{e634}", "#7f52ff" },
  swift = { "\u{e755}", "#e37933" },
  cs = { "\u{f031b}", "#596706" },
  rb = { "\u{e791}", "#701516" },
  php = { "\u{e608}", "#a074c4" },
  html = { "\u{e736}", "#e44d26" },
  css = { "\u{e749}", "#42a5f5" },
  scss = { "\u{e603}", "#f55385" },
  sass = { "\u{e603}", "#f55385" },
  vue = { "\u{e6a0}", "#8dc149" },
  svelte = { "\u{e697}", "#ff3e00" },
  sh = { "\u{e795}", "#89e051" },
  bash = { "\u{e795}", "#89e051" },
  zsh = { "\u{e795}", "#89e051" },
  fish = { "\u{e795}", "#89e051" },
  vim = { "\u{e62b}", "#019833" },
  hs = { "\u{e61f}", "#a074c4" },
  ex = { "\u{e62d}", "#a074c4" },
  exs = { "\u{e62d}", "#a074c4" },
  erl = { "\u{e7b1}", "#b83998" },
  clj = { "\u{e768}", "#8dc149" },
  scala = { "\u{e737}", "#cc3e44" },
  dart = { "\u{e798}", "#03589c" },
  jl = { "\u{e624}", "#a270ba" },
  nim = { "\u{e677}", "#f3d400" },
  ml = { "\u{e67a}", "#e37933" },
  nix = { "\u{f313}", "#7ebae4" },
  sql = { "\u{e706}", "#dad8d8" },
  tex = { "\u{e69b}", "#3d6117" },
  toml = { "\u{e615}", "#6d8086" },
  yaml = { "\u{e615}", "#6d8086" },
  yml = { "\u{e615}", "#6d8086" },
  ini = { "\u{e615}", "#6d8086" },
  conf = { "\u{e615}", "#6d8086" },
  xml = { "\u{f05c0}", "#e37933" },
  svg = { "\u{f0721}", "#ffb13b" },
  png = { "\u{e60d}", "#a074c4" },
  jpg = { "\u{e60d}", "#a074c4" },
  jpeg = { "\u{e60d}", "#a074c4" },
  gif = { "\u{e60d}", "#a074c4" },
  webp = { "\u{e60d}", "#a074c4" },
  ico = { "\u{e60d}", "#cbcb41" },
  pdf = { "\u{e67d}", "#b30b00" },
  zip = { "\u{f410}", "#eca517" },
  tar = { "\u{f410}", "#eca517" },
  gz = { "\u{f410}", "#eca517" },
  ["7z"] = { "\u{f410}", "#eca517" },
  txt = { "\u{f0219}", "#89e051" },
  log = { "\u{f0219}", "#dddddd" },
  csv = { "\u{f0219}", "#89e051" },
  lock = { "\u{f023}", "#bbbbbb" },
  env = { "\u{f462}", "#faf743" },
}

local nerd_name = {
  ["Makefile"] = { "\u{e779}", "#6d8086" },
  ["makefile"] = { "\u{e779}", "#6d8086" },
  ["CMakeLists.txt"] = { "\u{e794}", "#6d8086" },
  ["Dockerfile"] = { "\u{f0868}", "#458ee6" },
  ["docker-compose.yml"] = { "\u{f0868}", "#458ee6" },
  [".gitignore"] = { "\u{e702}", "#f54d27" },
  [".gitattributes"] = { "\u{e702}", "#f54d27" },
  [".gitmodules"] = { "\u{e702}", "#f54d27" },
  [".editorconfig"] = { "\u{e652}", "#ffffff" },
  [".env"] = { "\u{f462}", "#faf743" },
  ["LICENSE"] = { "\u{e60a}", "#d0bf41" },
  ["LICENSE.md"] = { "\u{e60a}", "#d0bf41" },
  ["package.json"] = { "\u{e71e}", "#e8274b" },
  ["Cargo.toml"] = { "\u{e7a8}", "#dea584" },
  ["go.mod"] = { "\u{e627}", "#00add8" },
  ["go.sum"] = { "\u{e627}", "#00add8" },
  ["build.zig"] = { "\u{e6a9}", "#f69a1b" },
  ["Gemfile"] = { "\u{e791}", "#701516" },
}

local nerd_default = { "\u{f15b}", "#6d8086" }

local dir_icons = {
  unicode = { closed = "▸", open = "▾" },
  ascii = { closed = "+", open = "-" },
  nerd = { closed = "\u{e5ff}", open = "\u{e5fe}" },
}

local hl_cache = {}

--- Highlight group for an icon colour, created on demand.
local function color_hl(color)
  if not color then
    return "JankFileIcon"
  end
  local name = hl_cache[color]
  if not name then
    name = "JankIcon_" .. color:gsub("^#", "")
    vim.api.nvim_set_hl(0, name, { fg = color, default = true })
    hl_cache[color] = name
  end
  return name
end

function M.reset_highlights()
  hl_cache = {}
end

local function lookup_nerd(name)
  local ov = config.options.icon_overrides or {}
  local o = (ov.filenames or {})[name]
  if o then
    return o.icon, o.color
  end
  local e = nerd_name[name]
  if e then
    return e[1], e[2]
  end
  local ext = name:match("%.([^.]+)$")
  if ext then
    ext = ext:lower()
    o = (ov.extensions or {})[ext]
    if o then
      return o.icon, o.color
    end
    e = nerd_ext[ext]
    if e then
      return e[1], e[2]
    end
  end
  if ov.file then
    return ov.file.icon, ov.file.color
  end
  return nerd_default[1], nerd_default[2]
end

--- Icon text (including a trailing space, or "") and highlight group for a node.
---@param node JankNode
---@return string text, string? hl
function M.get(node)
  local style = config.options.icons
  if not style then
    return "", nil
  end
  if node.type == "directory" then
    local ov = (config.options.icon_overrides or {}).directory or {}
    local set = dir_icons[style]
    local icon = node.expanded and (ov.open or set.open) or (ov.closed or set.closed)
    return icon .. " ", "JankFolderIcon"
  end
  if style == "nerd" then
    local icon, color = lookup_nerd(node.name)
    return icon .. " ", color_hl(color)
  end
  -- unicode / ascii: no file icons, keep names aligned with directory names.
  return "  ", nil
end

--- Whether directory names should carry a trailing "/".
function M.dir_suffix()
  return config.options.icons == false and "/" or ""
end

return M
