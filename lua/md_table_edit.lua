-- Edit prose-heavy table cells without navigating a single huge Markdown line.
local M = {}
local ns = vim.api.nvim_create_namespace("md_table_edit")

-- Byte ranges include padding, but exclude the pipes. Keep all other bytes
-- unchanged when saving a cell (including indentation and optional edge pipes).
function M.cell_ranges(line)
  local pipes = {}
  for i = 1, #line do
    if line:sub(i, i) == "|" and line:sub(i - 1, i - 1) ~= "\\" then
      pipes[#pipes + 1] = i
    end
  end
  local ranges, start = {}, 0
  for _, pipe in ipairs(pipes) do
    ranges[#ranges + 1] = { start, pipe - 1 }
    start = pipe
  end
  ranges[#ranges + 1] = { start, #line }
  if #pipes > 0 and line:sub(1, pipes[1] - 1):match("^%s*$") then
    table.remove(ranges, 1)
  end
  if #pipes > 0 and line:sub(pipes[#pipes] + 1):match("^%s*$") then
    table.remove(ranges)
  end
  return ranges
end

function M.replace_cell(line, range, text)
  -- GFM table cells cannot contain literal newlines or unescaped pipes.
  text = vim.trim(text:gsub("\r?\n", " "))
  text = text:gsub("()|", function(pos)
    return text:sub(pos - 1, pos - 1) == "\\" and "|" or "\\|"
  end)
  return line:sub(1, range[1]) .. " " .. text .. " " .. line:sub(range[2] + 1)
end

local function cell_editor(buf, row, column, label, raw, range, on_save, inline)
  if not vim.api.nvim_buf_is_loaded(buf) or vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] ~= raw then
    vim.notify("Table row changed; open the cell again", vim.log.levels.WARN)
    return
  end
  local mark = vim.api.nvim_buf_set_extmark(buf, ns, row, 0, {})
  local edit = vim.api.nvim_create_buf(false, true)
  vim.bo[edit].buftype = "acwrite"
  vim.bo[edit].bufhidden = "wipe"
  vim.bo[edit].swapfile = false
  vim.bo[edit].filetype = "text"
  vim.api.nvim_buf_set_name(edit, ("markdown-cell://%d/%d/%d/%d"):format(buf, row + 1, column, edit))
  local value = vim.trim(raw:sub(range[1] + 1, range[2])):gsub("\\|", "|")
  if inline and inline.replace then
    value = ""
  end
  vim.api.nvim_buf_set_lines(edit, 0, -1, false, { value })
  vim.bo[edit].modified = false

  local w = math.max(1, math.min(100, vim.o.columns - 6))
  local h = math.max(1, math.min(16, vim.o.lines - 8))
  h = math.min(h, math.max(5, math.ceil(vim.fn.strdisplaywidth(value) / w) + 2))
  local window = {
    relative = "editor",
    width = w,
    height = h,
    row = math.max(0, math.floor((vim.o.lines - h) / 2) - 1),
    col = math.max(0, math.floor((vim.o.columns - w) / 2)),
    border = "rounded",
    title = " " .. vim.fn.strcharpart(label, 0, 45) .. " ",
    title_pos = "center",
    footer = " Ctrl-S apply · :w apply · q cancel ",
    footer_pos = "center",
  }
  if inline then
    window = {
      relative = "win",
      win = inline.win,
      bufpos = inline.bufpos,
      row = 0,
      col = 0,
      width = inline.width,
      height = inline.height,
      style = "minimal",
      zindex = 60,
    }
  end
  local win = vim.api.nvim_open_win(edit, true, window)
  vim.wo[win].wrap = true
  vim.wo[win].linebreak = true
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].spell = vim.wo.spell
  if inline then
    vim.wo[win].scrolloff = 0
    vim.wo[win].breakindent = false
    vim.wo[win].showbreak = ""
  end

  local function save()
    if not vim.api.nvim_buf_is_loaded(buf) or not vim.bo[buf].modifiable then
      vim.notify("Source buffer is unavailable or not modifiable", vim.log.levels.ERROR)
      return false
    end
    local pos = vim.api.nvim_buf_get_extmark_by_id(buf, ns, mark, {})
    if #pos == 0 or vim.api.nvim_buf_get_lines(buf, pos[1], pos[1] + 1, false)[1] ~= raw then
      vim.notify("Table row changed; cell was not applied. Copy your edit before closing.", vim.log.levels.WARN)
      return false
    end
    local text = table.concat(vim.api.nvim_buf_get_lines(edit, 0, -1, false), "\n")
    local replacement = M.replace_cell(raw, range, text)
    if replacement ~= raw then
      -- The source is hidden while cells are edited. Explicitly close its
      -- undo block so separate cell edits remain separately undoable.
      vim.bo[buf].undolevels = vim.bo[buf].undolevels
      vim.api.nvim_buf_set_text(buf, pos[1], 0, pos[1], #raw, { replacement })
    end
    range = { range[1], range[2] + #replacement - #raw }
    raw = replacement
    vim.bo[edit].modified = false
    require("render-markdown").render({ buf = buf, event = "md_table_edit" })
    on_save()
    return true
  end
  vim.api.nvim_create_autocmd("BufWriteCmd", {
    buffer = edit,
    callback = function()
      save()
    end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    buffer = edit,
    once = true,
    callback = function()
      if vim.api.nvim_buf_is_valid(buf) then
        pcall(vim.api.nvim_buf_del_extmark, buf, ns, mark)
      end
      if inline and inline.on_close then
        inline.on_close()
      end
    end,
  })
  local function close()
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_close(win, true)
    end
  end
  vim.keymap.set({ "n", "i" }, "<C-s>", function()
    if save() then
      vim.cmd.stopinsert()
      close()
    end
  end, { buffer = edit, desc = "Apply cell to Markdown table" })
  vim.keymap.set("n", "q", close, { buffer = edit, desc = "Cancel cell edit" })
  if inline then
    vim.keymap.set({ "n", "i" }, "<Esc>", function()
      if save() then
        vim.cmd.stopinsert()
        close()
      end
    end, { buffer = edit, desc = "Apply cell and return to table" })
    vim.keymap.set({ "n", "i" }, "<C-c>", function()
      vim.cmd.stopinsert()
      close()
    end, { buffer = edit, desc = "Cancel cell edit" })
    if inline.append then
      vim.api.nvim_win_set_cursor(win, { 1, #value })
      vim.cmd.startinsert({ bang = true })
    else
      vim.cmd.startinsert()
    end
  end
end

-- Find the nearest actual GFM table, including when conceal_lines has moved the
-- cursor onto the blank line next to it. Treesitter excludes fenced examples.
local function find_table(buf, row)
  local ok, parser = pcall(vim.treesitter.get_parser, buf, "markdown")
  if not ok then
    vim.notify("Markdown parser is unavailable", vim.log.levels.WARN)
    return nil
  end
  local root = parser:parse()[1]:root()
  local nearest, distance
  local function visit(node)
    if node:type() == "fenced_code_block" or node:type() == "indented_code_block" then
      return
    end
    if node:type() == "pipe_table" then
      local first, _, last, last_col = node:range()
      if last_col == 0 then
        last = last - 1
      end
      local d = math.max(first - row, row - last, 0)
      if not distance or d < distance then
        nearest, distance = node, d
      end
      return
    end
    for child in node:iter_children() do
      if child:named() then
        visit(child)
      end
    end
  end
  visit(root)
  return nearest, distance
end

function M.open(opts)
  opts = opts or {}
  local buf = vim.api.nvim_get_current_buf()
  local source_win = vim.api.nvim_get_current_win()
  local source_row = vim.api.nvim_win_get_cursor(0)[1] - 1
  local node, distance = find_table(buf, source_row)
  if not node or (opts.entry and distance ~= 0) then
    if not opts.entry then
      vim.notify("No Markdown tables found", vim.log.levels.INFO)
    end
    return
  end
  local anchor = vim.api.nvim_buf_set_extmark(buf, ns, node:start(), 0, {})
  local view = vim.api.nvim_create_buf(false, true)
  vim.bo[view].bufhidden = "wipe"
  vim.bo[view].filetype = "mdtable"
  local w = math.max(1, vim.o.columns - 6)
  local h = math.max(1, vim.o.lines - 8)
  local footer = opts.entry and " j/k navigate · continue past either end to return · q back "
    or " Edits apply to the document; save it with :w "
  local win = vim.api.nvim_open_win(view, true, {
    relative = "editor",
    width = w,
    height = h,
    row = 2,
    col = 2,
    border = "rounded",
    title = " Table · i/a edit · Enter expand · Tab column · q close ",
    title_pos = "center",
    footer = footer,
    footer_pos = "center",
  })
  vim.wo[win].wrap = false
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].cursorline = true
  vim.wo[win].scrolloff = 2
  local group = vim.api.nvim_create_augroup("md_table_view_" .. view, { clear = true })
  local rows, headers, line_rows, positions, first_lines
  local selected = 1
  local selection_ns = vim.api.nvim_create_namespace("md_table_selection")
  local function current()
    local cursor = vim.api.nvim_win_get_cursor(win)
    local index = line_rows[cursor[1]] or 1
    for c, range in ipairs(positions[cursor[1]] or {}) do
      if cursor[2] >= range[1] and cursor[2] < range[2] then
        selected = c
        break
      end
    end
    return index
  end
  local function render_table()
    if not vim.api.nvim_buf_is_loaded(buf) then
      return false
    end
    local pos = vim.api.nvim_buf_get_extmark_by_id(buf, ns, anchor, {})
    local table_node = #pos > 0 and find_table(buf, pos[1])
    if not table_node or table_node:start() ~= pos[1] then
      vim.notify("Source table changed; reopen the table view", vim.log.levels.WARN)
      return false
    end
    local old_index = line_rows and current()
    rows, headers, line_rows, positions, first_lines = {}, {}, {}, {}, {}
    local wrap = require("md_table_wrap")
    for child in table_node:iter_children() do
      if child:type() == "pipe_table_header" or child:type() == "pipe_table_row" then
        local r, col = child:start()
        local raw = vim.api.nvim_buf_get_lines(buf, r, r + 1, false)[1]
        local text = raw:sub(col + 1)
        local ranges = M.cell_ranges(text)
        for _, range in ipairs(ranges) do
          range[1], range[2] = range[1] + col, range[2] + col
        end
        rows[#rows + 1] = { source = r, raw = raw, cells = wrap.split_row(text), ranges = ranges }
      end
    end
    local ncols = #rows[1].cells
    local budget = math.max(ncols, vim.api.nvim_win_get_width(win) - ncols * 3 - 1)
    local naturals = {}
    for c = 1, ncols do
      naturals[c] = 1
      headers[c] = vim.trim(rows[1].cells[c])
      if headers[c] == "" then
        headers[c] = "Column " .. c
      end
    end
    for _, row in ipairs(rows) do
      row.words = {}
      for c = 1, ncols do
        row.words[c] = wrap.words(row.cells[c] or "")
        local plain = ""
        for _, chunk in ipairs(wrap.wrap(row.words[c], math.huge)[1]) do
          plain = plain .. chunk[1]
        end
        naturals[c] = math.max(naturals[c], vim.fn.strdisplaywidth(plain))
      end
    end
    local widths = wrap.col_widths(naturals, budget)
    local lines, highlights = {}, {}
    local function rule(left, middle, right, index)
      local parts = {}
      for c, width in ipairs(widths) do
        parts[c] = ("─"):rep(width + 2)
      end
      lines[#lines + 1] = left .. table.concat(parts, middle) .. right
      line_rows[#lines] = index
    end
    rule("┌", "┬", "┐", 1)
    for index, row in ipairs(rows) do
      local cells, height = {}, 1
      for c = 1, ncols do
        cells[c] = wrap.wrap(row.words[c], widths[c])
        height = math.max(height, #cells[c])
      end
      first_lines[index] = #lines + 1
      for l = 1, height do
        local text, ranges = "│", {}
        for c = 1, ncols do
          local start = #text
          text = text .. " "
          local used = 0
          for _, chunk in ipairs(cells[c][l] or {}) do
            local s = #text
            text = text .. chunk[1]
            used = used + vim.fn.strdisplaywidth(chunk[1])
            if chunk[2] then
              highlights[#highlights + 1] = { #lines, s, #text, chunk[2] }
            end
          end
          text = text .. (" "):rep(math.max(0, widths[c] - used) + 1)
          ranges[c] = { start, #text }
          text = text .. "│"
        end
        lines[#lines + 1] = text
        line_rows[#lines], positions[#lines] = index, ranges
      end
      rule(
        index == #rows and "└" or "├",
        index == #rows and "┴" or "┼",
        index == #rows and "┘" or "┤",
        index
      )
    end
    vim.bo[view].modifiable = true
    vim.api.nvim_buf_set_lines(view, 0, -1, false, lines)
    vim.bo[view].modifiable = false
    vim.bo[view].modified = false
    vim.api.nvim_buf_clear_namespace(view, ns, 0, -1)
    for l, index in ipairs(line_rows) do
      vim.api.nvim_buf_set_extmark(view, ns, l - 1, 0, {
        end_col = #lines[l],
        hl_group = positions[l] and (index == 1 and "Title" or "Normal") or "Comment",
      })
    end
    for _, mark in ipairs(highlights) do
      vim.api.nvim_buf_set_extmark(view, ns, mark[1], mark[2], { end_col = mark[3], hl_group = mark[4] })
    end
    local index = math.min(old_index or 1, #rows)
    if not old_index then
      for i, row in ipairs(rows) do
        if row.source == source_row then
          index = i
        end
      end
    end
    local l = first_lines[index]
    selected = math.min(selected, ncols)
    vim.api.nvim_win_set_cursor(win, { l, positions[l][selected][1] + 1 })
    return true
  end
  local function refresh()
    -- strdisplaywidth() uses the current window's linebreak/wrap settings.
    -- Saves can arrive from a tiny inline editor; measure in the table window
    -- so its narrow wrapping does not inflate cell widths and shrink padding.
    return vim.api.nvim_win_call(win, render_table)
  end
  local function highlight()
    if not line_rows then
      return
    end
    local index = current()
    vim.api.nvim_buf_clear_namespace(view, selection_ns, 0, -1)
    for l, i in ipairs(line_rows) do
      if i == index and positions[l] then
        local range = positions[l][selected]
        vim.api.nvim_buf_set_extmark(view, selection_ns, l - 1, range[1], {
          end_col = range[2],
          hl_group = "Visual",
          priority = 200,
        })
      end
    end
    vim.wo[win].winbar = (" Row %d/%d · %s"):format(index, #rows, headers[selected]):gsub("%%", "%%%%")
  end
  if not refresh() then
    vim.api.nvim_win_close(win, true)
    vim.api.nvim_buf_del_extmark(buf, ns, anchor)
    vim.api.nvim_del_augroup_by_id(group)
    return
  end
  if opts.entry then
    vim.api.nvim_win_set_cursor(win, { opts.entry == "j" and 1 or vim.api.nvim_buf_line_count(view), 0 })
  end
  highlight()
  vim.api.nvim_create_autocmd("CursorMoved", { group = group, buffer = view, callback = highlight })
  vim.api.nvim_create_autocmd("VimResized", {
    group = group,
    callback = function()
      vim.api.nvim_win_set_config(win, {
        width = math.max(1, vim.o.columns - 6),
        height = math.max(1, vim.o.lines - 8),
      })
      if refresh() then
        highlight()
      end
    end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    buffer = view,
    once = true,
    callback = function()
      if vim.api.nvim_buf_is_valid(buf) then
        pcall(vim.api.nvim_buf_del_extmark, buf, ns, anchor)
      end
      vim.api.nvim_del_augroup_by_id(group)
    end,
  })
  vim.keymap.set("n", "<CR>", function()
    local row = rows[current()]
    local range = row.ranges[selected]
    if range then
      cell_editor(buf, row.source, selected, headers[selected], row.raw, range, function()
        refresh()
        highlight()
      end)
    end
  end, { buffer = view, desc = "Edit selected table cell" })
  local function edit_inline(append, replace)
    local index = current()
    local row = rows[index]
    local range = row.ranges[selected]
    if not range then
      vim.notify("This row has no cell in that column", vim.log.levels.INFO)
      return
    end
    -- Bring the cell's start into view before placing its input window. This
    -- also handles starting an edit on the separator below a tall/scrolled row.
    local line = first_lines[index]
    local cell = positions[line][selected]
    vim.api.nvim_win_set_cursor(win, { line, cell[1] + 1 })
    vim.cmd.redraw()
    local text = vim.api.nvim_buf_get_lines(view, line - 1, line, false)[1]
    local height = 0
    for l = line, vim.api.nvim_buf_line_count(view) do
      if line_rows[l] ~= index or not positions[l] then
        break
      end
      height = height + 1
    end
    local screen = vim.fn.screenpos(win, line, cell[1] + 2)
    local bottom = vim.fn.getwininfo(win)[1].winrow + vim.api.nvim_win_get_height(win)
    cell_editor(buf, row.source, selected, headers[selected], row.raw, range, function()
      refresh()
      highlight()
    end, {
      win = win,
      bufpos = { line - 1, cell[1] + 1 },
      width = math.max(1, vim.fn.strdisplaywidth(text:sub(cell[1] + 2, cell[2] - 1))),
      height = math.max(1, math.min(height, bottom - screen.row)),
      append = append,
      replace = replace,
      on_close = function()
        if vim.api.nvim_win_is_valid(win) then
          vim.api.nvim_win_set_config(win, { footer = footer })
        end
      end,
    })
    vim.api.nvim_win_set_config(win, { footer = " Esc apply · Ctrl-C cancel " })
  end
  for _, key in ipairs({ "i", "I" }) do
    vim.keymap.set("n", key, function()
      edit_inline(false, false)
    end, { buffer = view, desc = "Edit table cell in place" })
  end
  for _, key in ipairs({ "a", "A" }) do
    vim.keymap.set("n", key, function()
      edit_inline(true, false)
    end, { buffer = view, desc = "Append to table cell" })
  end
  for _, key in ipairs({ "cc", "S" }) do
    vim.keymap.set("n", key, function()
      edit_inline(false, true)
    end, { buffer = view, desc = "Replace table cell" })
  end
  for key, command in pairs({ u = "undo", ["<C-r>"] = "redo" }) do
    vim.keymap.set("n", key, function()
      if not vim.api.nvim_buf_is_loaded(buf) or not vim.bo[buf].modifiable then
        return
      end
      vim.api.nvim_buf_call(buf, function()
        vim.cmd(command)
      end)
      if refresh() then
        highlight()
      end
      require("render-markdown").render({ buf = buf, event = "md_table_edit" })
    end, { buffer = view, desc = command .. " table edit in document" })
  end
  for key, delta in pairs({ ["<Tab>"] = 1, ["<S-Tab>"] = -1 }) do
    vim.keymap.set("n", key, function()
      local index = current()
      selected = (selected - 1 + delta) % #headers + 1
      local l = first_lines[index]
      vim.api.nvim_win_set_cursor(win, { l, positions[l][selected][1] + 1 })
      highlight()
    end, { buffer = view, desc = "Select table column" })
  end
  vim.keymap.set("n", "r", function()
    refresh()
    highlight()
  end, { buffer = view, desc = "Refresh table from document" })
  local function close(direction)
    -- Resolve the table's current position before wiping its tracking mark.
    local pos = vim.api.nvim_buf_is_loaded(buf) and vim.api.nvim_buf_get_extmark_by_id(buf, ns, anchor, {})
    local table_node = pos and #pos > 0 and find_table(buf, pos[1])
    local target
    if direction and table_node and table_node:start() == pos[1] then
      local first, last = table_node:start(), table_node:start()
      for child in table_node:iter_children() do
        if vim.tbl_contains({ "pipe_table_row", "pipe_table_header", "pipe_table_delimiter_row" }, child:type()) then
          local row = child:start()
          last = math.max(last, row)
        end
      end
      target = direction == "j" and last + 1 or first - 1
      if target < 0 or target >= vim.api.nvim_buf_line_count(buf) then
        target = direction == "j" and first - 1 or last + 1
      end
      if target < 0 or target >= vim.api.nvim_buf_line_count(buf) then
        target = nil
      end
    end
    vim.api.nvim_win_close(win, true)
    if vim.api.nvim_win_is_valid(source_win) and vim.api.nvim_win_get_buf(source_win) == buf then
      vim.api.nvim_set_current_win(source_win)
      if target then
        vim.api.nvim_win_set_cursor(source_win, { target + 1, 0 })
      elseif opts.source_view then
        vim.fn.winrestview(opts.source_view)
      end
    end
  end
  if opts.entry then
    for _, mapping in ipairs({ { "j", "j" }, { "k", "k" }, { "<Down>", "j" }, { "<Up>", "k" } }) do
      local key = mapping[2]
      vim.keymap.set("n", mapping[1], function()
        local row = vim.api.nvim_win_get_cursor(win)[1]
        local edge = key == "j" and vim.api.nvim_buf_line_count(view) or 1
        if row == edge then
          close(key)
        else
          vim.cmd.normal({ tostring(vim.v.count1) .. key, bang = true })
          highlight()
        end
      end, { buffer = view, silent = true, desc = key == "j" and "Down" or "Up" })
    end
  end
  vim.keymap.set("n", "q", function()
    close()
  end, { buffer = view, desc = "Close table view" })
  return true
end

return M
