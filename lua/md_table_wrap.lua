-- Wrap render-markdown.nvim tables that don't fit the window: each cell is
-- word-wrapped inside its column, so one table row takes several screen lines.
-- Each raw row keeps its screen rows (so the cursor can walk the table) and is
-- drawn over with overlays, one per wrapped screen row; the rest of the row's
-- lines go in virt_lines below it. The delimiter row is hidden with conceal_lines.
local M = {}

local CODE = "RenderMarkdownCodeInline"
local DELETE = "DiffviewDiffDelete"
local width = vim.fn.strdisplaywidth

local MARKUP = {
  strong_emphasis = "@markup.strong",
  emphasis = "@markup.italic",
  strikethrough = "@markup.strikethrough",
  code_span = CODE,
}
local HIDE = { emphasis_delimiter = true, code_span_delimiter = true }
-- link node -> key of its icon in render-markdown's `link` config
local LINKS = {
  inline_link = "hyperlink",
  full_reference_link = "hyperlink",
  uri_autolink = "hyperlink",
  image = "image",
  email_autolink = "email",
}

-- Cell text -> words; a word is a list of {text, hl} chunks, word.sp is the
-- highlight of the space before it. Inline markup comes from the
-- markdown_inline tree: delimiters and link targets are hidden, link icons
-- (from render-markdown's `link` config) are prepended.
function M.words(text, hl, link)
  -- GFM unescapes \| in table cells before inline parsing, code spans included
  text = vim.trim(text):gsub("\\|", "|")
  local hls, hide, prefix = {}, {}, {}
  local function each(s, e, f)
    for i = s + 1, e do
      f(i)
    end
  end
  local function walk(node)
    local t = node:type()
    local _, s, _, e = node:range()
    local group = MARKUP[t] or (LINKS[t] and "@markup.link.label")
    if group then
      each(s, e, function(i)
        hls[i] = hls[i] or {}
        table.insert(hls[i], group)
      end)
    end
    if HIDE[t] then
      each(s, e, function(i)
        hide[i] = true
      end)
    elseif t == "backslash_escape" then
      hide[s + 1] = true
    elseif LINKS[t] then
      local ks, ke = s + 1, e - 1 -- autolinks: keep all but < >
      for child in node:iter_children() do
        if child:type() == "link_text" or child:type() == "image_description" then
          _, ks, _, ke = child:range()
        end
      end
      each(s, e, function(i)
        hide[i] = i <= ks or i > ke
      end)
      if link and link.enabled then
        prefix[ks + 1] = link[LINKS[t]]
      end
    end
    for child in node:iter_children() do
      walk(child)
    end
  end
  walk(vim.treesitter.get_string_parser(text, "markdown_inline"):parse()[1]:root())

  -- equal highlight lists share one table so chunks with them can merge
  local cache = {}
  local function hl_of(list)
    local all = vim.list_extend({ hl }, list or {})
    if #all <= 1 then
      return all[1]
    end
    local key = table.concat(all, ",")
    cache[key] = cache[key] or all
    return cache[key]
  end
  local words, word, sp = {}, nil, nil
  local function put(s, h)
    if not word then
      word = { sp = sp }
      words[#words + 1] = word
    end
    local last = word[#word]
    if last and last[2] == h then
      last[1] = last[1] .. s
    else
      word[#word + 1] = { s, h }
    end
  end
  local starts = vim.str_utf_pos(text)
  for n, p in ipairs(starts) do
    if prefix[p] then
      put(prefix[p], link.highlight)
    end
    if not hide[p] then
      local ch = text:sub(p, (starts[n + 1] or #text + 1) - 1)
      if ch:match("^%s$") then
        word, sp = nil, hl_of(hls[p])
      else
        put(ch, hl_of(hls[p]))
      end
    end
  end
  return words
end

-- Greedy word wrap; words wider than `w` are split by character.
function M.wrap(words, w)
  local lines, cur, cur_w = {}, {}, 0
  local function put(text, hl, tw)
    local last = cur[#cur]
    if last and last[2] == hl then
      last[1] = last[1] .. text
    else
      cur[#cur + 1] = { text, hl }
    end
    cur_w = cur_w + tw
  end
  local function flush()
    lines[#lines + 1] = cur
    cur, cur_w = {}, 0
  end
  for _, word in ipairs(words) do
    local ww = 0
    for _, c in ipairs(word) do
      ww = ww + width(c[1])
    end
    if cur_w > 0 and cur_w + 1 + ww > w then
      flush()
    end
    if cur_w > 0 then
      put(" ", word.sp, 1)
    end
    if ww <= w - cur_w then
      for _, c in ipairs(word) do
        put(c[1], c[2], width(c[1]))
      end
    else
      for _, c in ipairs(word) do
        for _, ch in ipairs(vim.fn.split(c[1], "\\zs")) do
          local cw = width(ch)
          if cur_w + cw > w and cur_w > 0 then
            flush()
          end
          put(ch, c[2], cw)
        end
      end
    end
  end
  if cur_w > 0 or #lines == 0 then
    flush()
  end
  return lines
end

-- Share `budget` between columns, narrowest first: a column that fits keeps
-- its natural width, the wide ones split what is left.
function M.col_widths(naturals, budget)
  local order = {}
  for i in ipairs(naturals) do
    order[i] = i
  end
  table.sort(order, function(a, b)
    return naturals[a] < naturals[b]
  end)
  local widths, left = {}, budget
  for k, i in ipairs(order) do
    widths[i] = math.max(1, math.min(naturals[i], math.floor(left / (#order - k + 1))))
    left = left - widths[i]
  end
  return widths
end

-- Extmarks are per buffer, so fit the narrowest window showing it in this
-- tab (e.g. a zen float over the original window), not just ctx.win.
local function text_width(buf, fallback)
  local tab, w = vim.api.nvim_get_current_tabpage(), nil
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    if vim.api.nvim_win_get_tabpage(win) == tab then
      local ww = vim.api.nvim_win_get_width(win) - vim.fn.getwininfo(win)[1].textoff
      w = math.min(w or ww, ww)
    end
  end
  return w or vim.api.nvim_win_get_width(fallback) - vim.fn.getwininfo(fallback)[1].textoff
end

-- Byte cols where each screen row of `row` starts in `win`. Concealed text
-- still takes its wrapped rows, hence overlays on the raw text rather than
-- conceal. nvim_win_text_height on a cut line gives the char that overflows;
-- with 'linebreak' the row then starts after the last break before it.
-- ponytail: ignores breakindent/showbreak shifts, only matter for indented tables
local function row_starts(win, row)
  local api = vim.api
  local line = api.nvim_buf_get_lines(api.nvim_win_get_buf(win), row, row + 1, false)[1]
  local pos = vim.str_utf_pos(line)
  local function height(i)
    local opts = { start_row = row, end_row = row }
    if i then
      opts.end_vcol = width(line:sub(1, (pos[i + 1] or #line + 1) - 1))
    end
    local h = api.nvim_win_text_height(win, opts)
    return h.all - h.fill
  end
  local breakat = vim.o.breakat
  local function isbreak(i)
    return breakat:find(line:sub(pos[i], pos[i]), 1, true) ~= nil
  end
  local starts, ci = { 0 }, 1
  for k = 2, height() do
    local lo, hi = ci + 1, #pos
    while lo < hi do
      local mid = math.floor((lo + hi) / 2)
      if height(mid) >= k then
        hi = mid
      else
        lo = mid + 1
      end
    end
    if vim.wo[win].linebreak then
      for j = lo, ci + 1, -1 do
        if isbreak(j - 1) and not isbreak(j) then
          lo = j
          break
        end
      end
    end
    ci = lo
    starts[k] = pos[lo] - 1
  end
  return starts
end

local function line_width(chunks)
  local n = 0
  for _, c in ipairs(chunks) do
    n = n + width(c[1])
  end
  return n
end

-- Raw table row -> cell texts, split on unescaped pipes
function M.split_row(line)
  local s = vim.trim(line)
  local cells, cur, prev = {}, {}, nil
  for ch in s:gmatch(".") do
    if ch == "|" and prev ~= "\\" then
      cells[#cells + 1] = table.concat(cur)
      cur = {}
    else
      cur[#cur + 1] = ch
    end
    prev = ch
  end
  cells[#cells + 1] = table.concat(cur)
  if s:sub(1, 1) == "|" then
    table.remove(cells, 1)
  end
  if s:sub(-1) == "|" and s:sub(-2, -2) ~= "\\" and #s > 1 then
    table.remove(cells)
  end
  return cells
end

-- The diffview inline diff (see diffview_inline_wrap), if it touches rows first..last
local function table_diff(buf, first, last)
  local dv = package.loaded.diffview_inline_wrap
  local d = dv and dv.table_diff(buf)
  for r = first, last do
    if d and (d.hl[r] or d.before[r] or d.after[r]) then
      return d
    end
  end
end

-- Returns false when the table should get the plugin's normal rendering.
local function render(self)
  local cfg, data, ctx = self.config, self.data, self.context
  if not (cfg.cell == "padded" or cfg.cell == "trimmed") or not data.layout.valid then
    return false
  end
  local first, last = data.rows[1].node.start_row, data.rows[#data.rows].node.start_row
  -- In a diff the raw rows carry the +/- colours, so always draw the table
  -- ourselves with the diff folded in: deleted rows in place, rows tinted.
  local diff = table_diff(ctx.buf, first, last)
  local ncols = #data.cols
  local avail = text_width(ctx.buf, ctx.win)
  local natural = data.layout.col + ncols + 1
  for _, col in ipairs(data.cols) do
    natural = natural + col.width
  end
  if natural <= avail and not diff then
    return false
  end
  local budget = avail - data.layout.col - (ncols + 1) - 2 * cfg.padding * ncols
  if budget < 3 * ncols then
    return false
  end

  local link = ctx.config.link
  -- entries: table rows ({[col] = words}), the header rule ({rule = true})
  -- and deleted non-table lines ({raw = words}); `hl` is the diff highlight
  local entries = {}
  local function deleted(lines)
    for _, l in ipairs(lines or {}) do
      if l:match("^%s*|[%s|:%-]*$") and l:find("-", 1, true) then
        -- old delimiter row: its change shows on the rule
      elseif l:match("^%s*|") then
        local cells, e = M.split_row(l), { hl = DELETE }
        for c = 1, ncols do
          e[c] = M.words(cells[c] or "", nil, link)
        end
        entries[#entries + 1] = e
      else
        entries[#entries + 1] = { hl = DELETE, raw = M.words(l, nil, link) }
      end
    end
  end
  for _, row in ipairs(data.rows) do
    local r0 = row.node.start_row
    local header = row.node.type == "pipe_table_header"
    deleted(diff and diff.before[r0])
    local e = { header = header, hl = diff and diff.hl[r0], row = r0 }
    for c, cell in ipairs(row.cells) do
      e[c] = M.words(cell.node.text, header and "@markup.strong" or nil, link)
    end
    entries[#entries + 1] = e
    deleted(diff and diff.after[r0])
    if header then
      local d = data.delim.start_row
      deleted(diff and diff.before[d])
      entries[#entries + 1] = { rule = true, hl = diff and diff.hl[d] }
      deleted(diff and diff.after[d])
    end
  end

  local naturals = {}
  for c = 1, ncols do
    naturals[c] = 1
  end
  for _, e in ipairs(entries) do
    for c = 1, ncols do
      if e[c] then
        naturals[c] = math.max(naturals[c], line_width(M.wrap(e[c], math.huge)[1]))
      end
    end
  end
  local widths = M.col_widths(naturals, budget)

  local b, pad = cfg.border, cfg.padding
  -- A source row's first lines overlay its own screen rows; the rest goes in
  -- virt_lines below it. `top` precedes the header.
  local top, groups, owner = {}, {}, nil
  local ww = vim.api.nvim_win_get_width(ctx.win) - vim.fn.getwininfo(ctx.win)[1].textoff
  local function new_line()
    return self:indent():line(true):pad(data.layout.col)
  end
  -- Stack the diff highlight under each chunk: syntax keeps its fg, the
  -- row gets the diff bg (the padding highlight would paint over it).
  local padding_hl = ctx.config.padding.highlight
  local function chunks_of(line, hl)
    local chunks = line:get()
    for _, c in ipairs(hl and chunks or {}) do
      local h = c[2]
      c[2] = (h == nil or h == padding_hl) and hl or vim.list_extend({ hl }, type(h) == "table" and h or { h })
    end
    return chunks
  end
  local function push(line, hl)
    table.insert(owner and owner.below or top, chunks_of(line, hl))
  end
  local function rule(l, m, r, hl, indicators, diff_hl)
    local parts = {}
    for c, w in ipairs(widths) do
      local seg = b[11]:rep(w + 2 * pad)
      local align = data.cols[c].alignment
      if indicators and w + 2 * pad >= 3 and align ~= "default" then
        local ind = cfg.alignment_indicator
        local inner = b[11]:rep(w + 2 * pad - 2)
        seg = (align == "right" and b[11] or ind) .. inner .. (align == "left" and b[11] or ind)
      end
      parts[c] = seg
    end
    push(new_line():text(l .. table.concat(parts, m) .. r, hl), diff_hl)
  end

  local inner = ncols - 1
  for _, w in ipairs(widths) do
    inner = inner + w + 2 * pad
  end
  rule(b[1], b[2], b[3], cfg.head)
  for _, e in ipairs(entries) do
    if e.rule then
      rule(b[4], b[5], b[6], cfg.head, true, e.hl)
    elseif e.raw then
      for _, chunks in ipairs(M.wrap(e.raw, inner)) do
        local line = new_line():text(b[10], cfg.row)
        for _, chunk in ipairs(chunks) do
          line:text(chunk[1], chunk[2])
        end
        push(line:pad(inner - line_width(chunks)):text(b[10], cfg.row), e.hl)
      end
    else
      local hl = e.header and cfg.head or cfg.row
      local cells, height = {}, 1
      local starts = e.row and row_starts(ctx.win, e.row) or {}
      if e.row then
        owner = { row = e.row, overlays = {}, below = {} }
        groups[#groups + 1] = owner
        height = #starts
      end
      for c = 1, ncols do
        cells[c] = M.wrap(e[c] or {}, widths[c])
        height = math.max(height, #cells[c])
      end
      for l = 1, height do
        local line = new_line():text(b[10], hl)
        for c = 1, ncols do
          local chunks = cells[c][l] or {}
          local fill = widths[c] - line_width(chunks)
          local align = data.cols[c].alignment
          local left = align == "right" and fill or align == "center" and math.floor(fill / 2) or 0
          line:pad(pad + left)
          for _, chunk in ipairs(chunks) do
            line:text(chunk[1], chunk[2])
          end
          line:pad(pad + fill - left):text(b[10], hl)
        end
        if starts[l] then
          -- cover the raw text to the window edge
          local chunks = chunks_of(line, e.hl)
          local fill = ww - line_width(chunks)
          if fill > 0 then
            chunks[#chunks + 1] = { (" "):rep(fill), padding_hl }
          end
          owner.overlays[#owner.overlays + 1] = { starts[l], chunks }
        else
          push(line, e.hl)
        end
      end
      -- Long prose rows need a visual boundary between separate actions.
      if not diff and not e.header and e ~= entries[#entries] then
        rule(b[4], b[5], b[6], cfg.row)
      end
    end
  end
  rule(b[7], b[8], b[9], cfg.row)

  self.marks:add(cfg, "table_border", data.delim.start_row, 0, { conceal_lines = "" })
  for i, g in ipairs(groups) do
    for _, o in ipairs(g.overlays) do
      self.marks:add(cfg, "table_border", g.row, o[1], { virt_text = o[2], virt_text_pos = "overlay" })
    end
    if i == 1 and #top > 0 then
      self.marks:add(cfg, false, g.row, 0, { virt_lines = top, virt_lines_above = true })
    end
    if #g.below > 0 then
      self.marks:add(cfg, false, g.row, 0, { virt_lines = g.below })
    end
  end
  return true
end

-- A wrapped table's raw rows are drawn over screen row by screen row; move by
-- real lines there so j/k step a table row at a time. The delimiter row is
-- concealed outright, step over it. <leader>mt opens the reader.
function M.move(key)
  if vim.v.count > 0 then
    vim.cmd.normal({ tostring(vim.v.count) .. key, bang = true })
    return
  end

  local hidden, rows = {}, {}
  if vim.wo.conceallevel > 0 and vim.wo.concealcursor:find("n", 1, true) then
    local ui = require("render-markdown.core.ui")
    for _, extmark in ipairs(ui.get(vim.api.nvim_get_current_buf()):get()) do
      local mark = extmark:get()
      if extmark.id and mark.conceal == "table_border" and mark.opts.virt_text_pos == "overlay" then
        rows[mark.start_row + 1] = true
      elseif extmark.id and mark.conceal == "table_border" and mark.opts.conceal_lines ~= nil then
        local last = mark.opts.end_row or mark.start_row
        for row = mark.start_row, last do
          hidden[row + 1] = true
        end
      end
    end
  end

  local before = vim.fn.winsaveview()
  if not hidden[before.lnum] then
    vim.cmd.normal({ (rows[before.lnum] and "" or "g") .. key, bang = true })
  end
  local row = vim.api.nvim_win_get_cursor(0)[1]
  if not hidden[row] then
    return
  end
  local step = key == "j" and 1 or -1
  while hidden[row] do
    row = row + step
  end
  if row < 1 or row > vim.api.nvim_buf_line_count(0) then
    vim.fn.winrestview(before)
    return
  end
  vim.api.nvim_win_set_cursor(0, { row, 0 })
end

function M.setup()
  local group = vim.api.nvim_create_augroup("md_table_wrap", {})
  local function navigation(buf)
    -- snacks' scope guide treats a table under the cursor as a scope and
    -- draws its bar on the blank line after it, past the overlays
    vim.b[buf].snacks_scope = false
    for _, mapping in ipairs({ { "j", "j" }, { "k", "k" }, { "<Down>", "j" }, { "<Up>", "k" } }) do
      vim.keymap.set("n", mapping[1], function()
        M.move(mapping[2])
      end, { buffer = buf, silent = true, desc = mapping[2] == "j" and "Down" or "Up" })
    end
  end
  vim.api.nvim_create_autocmd("FileType", {
    group = group,
    pattern = "markdown",
    callback = function(event)
      navigation(event.buf)
    end,
  })
  if vim.bo.filetype == "markdown" then
    navigation(vim.api.nvim_get_current_buf())
  end

  local Render = require("render-markdown.render.markdown.table")
  local run = Render.run
  function Render:run()
    -- render() adds marks only after all its work succeeded, so a failure
    -- (e.g. plugin internals changed) falls back cleanly.
    local ok, done = pcall(render, self)
    if not (ok and done) then
      run(self)
    end
  end

  -- render-markdown skips re-rendering a buffer that didn't change, so a
  -- window opened or closed on it (zen float) would keep the old table width.
  vim.api.nvim_create_autocmd({ "WinNew", "WinClosed" }, {
    group = group,
    callback = function()
      vim.schedule(function()
        local seen = {}
        for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
          local buf = vim.api.nvim_win_get_buf(win)
          if not seen[buf] and vim.bo[buf].filetype == "markdown" then
            seen[buf] = true
            require("render-markdown").render({ buf = buf, event = "md_table_wrap" })
          end
        end
      end)
    end,
  })
end

function M._check()
  local w = M.col_widths({ 5, 40, 30 }, 50)
  assert(w[1] == 5 and w[2] + w[3] <= 45 and w[2] >= 20 and w[3] >= 20, vim.inspect(w))
  w = M.col_widths({ 5, 10 }, 50)
  assert(w[1] == 5 and w[2] == 10, vim.inspect(w))

  local words = M.words(" see `a b`, `c` and x\\|y ", nil)
  assert(#words == 6, vim.inspect(words))
  assert(words[3][1][1] == "b" and words[3][1][2] == CODE and words[3].sp == CODE, vim.inspect(words[3]))
  assert(words[3][2][1] == "," and words[3][2][2] == nil, "comma glued to code span")
  assert(words[2].sp == nil and words[6][1][1] == "x|y")

  local lines = M.wrap(M.words("aaa bbb ccc", nil), 7)
  assert(#lines == 2 and lines[1][1][1] == "aaa bbb" and lines[2][1][1] == "ccc", vim.inspect(lines))
  lines = M.wrap(M.words("abcdefghij", nil), 4)
  assert(#lines == 3 and lines[3][1][1] == "ij", vim.inspect(lines))
  lines = M.wrap(M.words("x `p q`", nil), 10)
  assert(vim.deep_equal(lines[1], { { "x ", nil }, { "p q", CODE } }), vim.inspect(lines))
  local link = { enabled = true, hyperlink = "@", highlight = "L" }
  words = M.words("**b** [l](u) <http://u>", nil, link)
  assert(vim.deep_equal(words[1][1], { "b", "@markup.strong" }), vim.inspect(words))
  assert(vim.deep_equal(words[2], { { "@", "L" }, { "l", "@markup.link.label" } }), vim.inspect(words[2]))
  assert(words[3][2][1] == "http://u", vim.inspect(words[3]))
  assert(M.words("`a \\| b`")[2][1][1] == "|", "\\| unescaped inside code")
  words = M.words("**x** y", "H")
  assert(vim.deep_equal(words[1][1], { "x", { "H", "@markup.strong" } }) and words[2][1][2] == "H", vim.inspect(words))
  assert(vim.deep_equal(M.split_row("| a | b\\|c |"), { " a ", " b\\|c " }), vim.inspect(M.split_row("| a | b\\|c |")))
  assert(vim.deep_equal(M.split_row("a | b"), { "a ", " b" }))
  print("md_table_wrap: ok")
end

return M
