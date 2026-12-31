---@mod jank.view.draw Filling a view's buffer

--- Replace the contents of `buf`.
---@param lines string[]
---@param marks { [1]: integer, [2]: integer, [3]: integer, [4]: string }[] row, start col, end col, highlight group
---@param virt table<integer, table[]>? row -> right-aligned { text, highlight group } chunks
return function(buf, ns, lines, marks, virt)
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for _, m in ipairs(marks) do
    vim.api.nvim_buf_set_extmark(buf, ns, m[1], m[2], { end_col = m[3], hl_group = m[4], priority = 100 })
  end
  for row, chunks in pairs(virt or {}) do
    vim.api.nvim_buf_set_extmark(buf, ns, row, 0, {
      virt_text = chunks,
      virt_text_pos = "right_align",
      hl_mode = "combine",
    })
  end
end
