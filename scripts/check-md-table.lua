-- Run from the config directory:
-- nvim --headless -u NONE -i NONE -n -l scripts/check-md-table.lua
vim.opt.rtp:prepend(vim.fn.getcwd())
vim.opt.rtp:append(vim.fn.stdpath("data") .. "/site")
vim.opt.rtp:append(vim.fn.stdpath("data") .. "/lazy/render-markdown.nvim")
local spec = dofile("lua/plugins/render-markdown.lua")[1]
require("render-markdown").setup(vim.tbl_deep_extend("force", spec.opts, {
  debounce = 0,
  code = { border = "hide" },
}))
require("md_table_wrap").setup()
require("render-markdown.core.manager").init()

local source = vim.api.nvim_get_current_buf()
local fixture = {
  "| Pri | Src | Action | Where | Evidence | Confirm |",
  "| --- | --- | --- | --- | --- | --- |",
  "| P0 | other | Confirm first: read the logs to see which certificate failed, then renew it."
    .. " | Services on three hosts, with a partner endpoint."
    .. " | High replica open error rate and failed requests. | Both alerts stop for 24 hours. |",
  "| P1 | 920 | Check memory limits and move services to different hosts."
    .. " | All three storage hosts. | Long queues and slow operations. | Queues stay empty. |",
}
vim.api.nvim_buf_set_lines(source, 0, -1, false, fixture)
vim.bo[source].filetype = "markdown"
vim.api.nvim_win_set_cursor(0, { 3, 0 })
assert(require("md_table_edit").open())
local view = vim.api.nvim_get_current_buf()

local function key(lhs)
  local mapping = vim.fn.maparg(lhs, "n", false, true)
  assert(mapping.callback, "Missing mapping: " .. lhs)
  mapping.callback()
end

-- Compare structural border columns, independently of the layout algorithm.
local function check_borders()
  assert(vim.api.nvim_get_current_buf() == view, "Cell editor did not return to the table")
  local expected
  for l, line in ipairs(vim.api.nvim_buf_get_lines(view, 0, -1, false)) do
    local columns = {}
    for p in line:gmatch("()│") do
      columns[#columns + 1] = vim.fn.strdisplaywidth(line:sub(1, p - 1))
    end
    if #columns > 0 then
      expected = expected or columns
      assert(vim.deep_equal(columns, expected), "Misaligned borders on rendered line " .. l)
    end
  end
  assert(expected and #expected == 7, "Missing six-column table")
end

check_borders()
-- A three-column-wide Pri editor uses linebreak=true. Measuring the table
-- from that window inflates text widths, even when an edit changes nothing.
key("i")
assert(vim.api.nvim_win_get_width(0) == 3, "Regression needs a narrow cell editor")
key("<Esc>")
check_borders()
assert(vim.deep_equal(vim.api.nvim_buf_get_lines(source, 0, -1, false), fixture), "No-op edit changed the document")

-- Reflow after edits in every column, and after source undo/redo.
for c = 1, 6 do
  if c > 1 then
    key("<Tab>")
  end
  key("i")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "Updated cell " .. c .. " with words to wrap around the column." })
  key("<Esc>")
  check_borders()
  key("u")
  check_borders()
  key("<C-r>")
  check_borders()
end
key("q")

local notices = 0
local notify = vim.notify
vim.notify = function(message, ...)
  if message == "No Markdown tables found" then
    notices = notices + 1
  else
    notify(message, ...)
  end
end
for _, fence in ipairs({ "```", "~~~" }) do
  for _, lang in ipairs({ "", "sh", "markdown" }) do
    local code = {
      "Before the code block",
      "",
      fence .. lang,
      "A literal code sample:",
      "| A | B |",
      "| --- | --- |",
      "| " .. ("literal words "):rep(15) .. " | " .. ("more literal words "):rep(15) .. " |",
      fence,
      "",
      "After the code block",
      "",
    }
    for _, with_table in ipairs({ false, true }) do
      local lines = vim.deepcopy(code)
      if with_table then
        vim.list_extend(lines, { fixture[1], fixture[2], fixture[3], "" })
      end
      vim.api.nvim_buf_set_lines(source, 0, -1, false, lines)
      vim.api.nvim_win_set_cursor(0, { 2, 0 })
      require("render-markdown").render({ buf = source, event = "test" })
      vim.wait(30)
      local code_marks = 0
      for _, extmark in ipairs(require("render-markdown.core.ui").get(source):get()) do
        local mark = extmark:get()
        if extmark.id and mark.opts.conceal_lines ~= nil and mark.start_row >= 2 and mark.start_row <= 7 then
          assert(mark.conceal ~= "table_border", "Fenced code was rendered as a table")
          code_marks = code_marks + 1
        end
      end
      assert(
        code_marks >= 1,
        "Regression needs a hidden code-fence delimiter: " .. fence .. lang .. ", table=" .. tostring(with_table)
      )
      for row = 2, 9 do
        vim.api.nvim_win_set_cursor(0, { row, 0 })
        key("j")
        assert(vim.api.nvim_get_current_buf() == source, "j opened a table reader inside fenced code")
        local cursor = vim.api.nvim_win_get_cursor(0)
        assert(cursor[1] > row or cursor[2] > 0, "j got stuck on a hidden code fence")
      end
      vim.api.nvim_win_set_cursor(0, { 9, 0 })
      key("k")
      assert(vim.api.nvim_get_current_buf() == source and vim.fn.line(".") == 8, "k mistook a code fence for a table")
      -- Even a direct automatic-entry request must not select a nearby table.
      vim.api.nvim_win_set_cursor(0, { 5, 0 })
      assert(not require("md_table_edit").open({ entry = "j" }), "Code sample selected an unrelated table")
      if with_table then
        vim.api.nvim_win_set_cursor(0, { 11, 0 })
        key("j")
        assert(vim.bo.filetype == "mdtable", "Navigation stopped recognizing real tables")
        key("q")
      end
    end
  end
end
vim.notify = notify
assert(notices == 0, "Code navigation emitted table notifications")
print("Markdown tables: aligned borders, cell edits, undo/redo, and fenced-code navigation passed")
vim.cmd("qa!")
