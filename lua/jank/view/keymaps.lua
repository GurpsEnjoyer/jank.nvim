---@mod jank.view.keymaps Key resolution
--- Turns `config.keymaps` into the keys to map:
---   * "{left}" / "{right}" become your own left / right movement keys (the
---     keys you map to h / l), or h / l when you have no such mapping.
---   * A default key is dropped when you have a global normal-mode mapping on
---     it, so Jank never shadows your own mappings.
---   * Keys you set in config are always mapped.

local config = require("jank.config")

local M = {}

local function as_list(keys)
  if not keys then
    return {}
  end
  return type(keys) == "table" and keys or { keys }
end

--- Your global normal-mode mappings: lhs (normalised) -> rhs.
local function user_maps()
  local out = {}
  for _, m in ipairs(vim.api.nvim_get_keymap("n")) do
    if not (m.desc and m.desc:match("^jank: ")) then
      out[vim.keycode(m.lhs)] = m.rhs or ""
    end
  end
  return out
end

--- Keys that move in `direction` ("h" or "l") for you.
local function movement_keys(direction, maps)
  local out = {}
  for lhs, rhs in pairs(maps) do
    if rhs == direction then
      table.insert(out, vim.fn.keytrans(lhs))
    end
  end
  table.sort(out)
  if #out == 0 and maps[direction] == nil then
    out = { direction }
  end
  return out
end

local placeholders = { ["{left}"] = "h", ["{right}"] = "l" }

--- A resolver for one round of keymapping (reads your mappings once).
---@return fun(group: string, action: string): string[]
function M.resolver()
  local maps = user_maps()
  return function(group, action)
    local keys = as_list((config.options.keymaps[group] or {})[action])
    local defaults = as_list(((config.defaults.keymaps or {})[group] or {})[action])
    local out = {}
    for _, lhs in ipairs(keys) do
      if placeholders[lhs] then
        vim.list_extend(out, movement_keys(placeholders[lhs], maps))
      elseif not (vim.tbl_contains(defaults, lhs) and maps[vim.keycode(lhs)] ~= nil) then
        table.insert(out, lhs)
      end
    end
    return out
  end
end

--- Map `keys` in normal mode (buffer-local when `buf` is given).
function M.map(buf, keys, fn, desc)
  for _, lhs in ipairs(keys) do
    vim.keymap.set("n", lhs, fn, { buffer = buf, nowait = buf ~= nil, silent = true, desc = "jank: " .. desc })
  end
end

--- Remove Jank's mappings (buffer-local when `buf` is given, else global).
function M.clear(buf)
  local maps = buf and vim.api.nvim_buf_get_keymap(buf, "n") or vim.api.nvim_get_keymap("n")
  for _, m in ipairs(maps) do
    if m.desc and m.desc:match("^jank: ") then
      pcall(vim.keymap.del, "n", m.lhs, { buffer = buf })
    end
  end
end

return M
