-- Follow code browsing back into the review, retaining gf's origin as a fallback.
local M = {}
local api = vim.api
local origin

local function canonical(path)
  return vim.uv.fs_realpath(path) or vim.fs.normalize(path)
end

local function entries(view)
  if view.files then
    local files = {}
    for _, entry in view.files:iter() do
      files[#files + 1] = entry
    end
    return files
  end
  return view.panel:list_files()
end

function M.open_file(open)
  local diff = require("diffview.lib").get_current_view()
  if not diff then
    return open()
  end
  local location = {
    tab = api.nvim_get_current_tabpage(),
    win = api.nvim_get_current_win(),
    view = vim.fn.winsaveview(),
    cwd = vim.fn.getcwd(),
    diff = diff,
    path = diff.cur_entry and diff.cur_entry.path,
    kind = diff.cur_entry and diff.cur_entry.kind,
    side = "b",
  }
  for _, side in ipairs(diff.cur_layout.symbols) do
    if diff.cur_layout[side].id == location.win then
      location.side = side
      break
    end
  end

  local DiffView = require("diffview.scene.views.diff.diff_view").DiffView
  if diff:instanceof(DiffView) then
    location.reopen = {
      adapter = diff.adapter,
      rev_arg = diff.rev_arg,
      left = diff.left,
      right = diff.right,
      path_args = vim.deepcopy(diff.path_args),
      options = vim.deepcopy(diff.options),
    }
  end

  local target = open()

  -- Failed opens (e.g. deleted files) must not replace the return location.
  if api.nvim_get_current_tabpage() ~= location.tab then
    location.root = canonical(target.root)
    location.target_side = target.side
    origin = location
  end
end

-- Called inside Diffview's async context so file switches finish before placing
-- the cursor. Never steal focus if the user navigates away while git loads.
local function navigate(location, path, cursor)
  local async = require("diffview.async")
  local view = location.diff
  local function active()
    return api.nvim_tabpage_is_valid(location.tab) and api.nvim_get_current_tabpage() == location.tab
  end
  local function show(entry, side, pos, saved_view)
    async.await(view:set_file(entry, false, true))
    if not active() or view.cur_entry ~= entry then
      return false
    end
    local win = view.cur_layout[side]
    if not win or not win.id or not api.nvim_win_is_valid(win.id) then
      return false
    end
    local buf = api.nvim_win_get_buf(win.id)
    if not win.file or win.file.nulled or pos[1] > api.nvim_buf_line_count(buf) then
      return false
    end
    api.nvim_set_current_win(win.id)
    if saved_view then
      vim.fn.winrestview(saved_view)
    else
      api.nvim_win_set_cursor(win.id, pos)
      vim.cmd("normal! zvzz")
    end
    return true
  end

  if not active() then
    return
  end
  local fallback
  for _, entry in ipairs(entries(view)) do
    if entry.path == location.path and entry.kind == location.kind then
      fallback = entry
    end
  end
  if path then
    for _, entry in ipairs(entries(view)) do
      local file = entry.layout:get_file_for(location.target_side)
      if file and not file.nulled and file.path == path then
        if show(entry, location.target_side, cursor) or not active() then
          return
        end
        break
      end
    end
  end
  if fallback and show(fallback, location.side, { location.view.lnum, location.view.col }, location.view) then
    return
  end
  if active() then
    vim.notify("The original diff location is no longer available", vim.log.levels.WARN)
  end
end

function M.back()
  if not origin then
    return vim.notify("Open a file from the diff with gf first", vim.log.levels.INFO)
  end

  local location = origin
  local name = api.nvim_buf_get_name(0)
  local path = vim.bo.buftype == "" and name ~= "" and vim.fs.relpath(location.root, canonical(name)) or nil
  local cursor = api.nvim_win_get_cursor(0)
  local go = require("diffview.async").void(function()
    navigate(location, path, cursor)
  end)

  if api.nvim_tabpage_is_valid(location.tab) then
    api.nvim_set_current_tabpage(location.tab)
    return go()
  end
  if not location.reopen then
    return vim.notify("The original diff has been closed", vim.log.levels.WARN)
  end

  local view = require("diffview.scene.views.diff.diff_view").DiffView(vim.tbl_extend("force", location.reopen, {
    -- The review may have refreshed its revisions after gf saved this origin.
    rev_arg = location.diff.rev_arg,
    left = location.diff.left,
    right = location.diff.right,
    options = vim.deepcopy(location.reopen.options),
  }))
  -- A reopened view populates its file list asynchronously.
  view.emitter:once("files_updated", function()
    vim.schedule(go)
  end)
  require("diffview.lib").add_view(view)
  view:open()
  local old_tab = location.tab
  location.diff, location.tab = view, view.tabpage
  vim.cmd("tcd " .. vim.fn.fnameescape(location.cwd))
  local review = package.loaded.bkt_review
  if review and review.active and review.active.tab == old_tab then
    review.active.tab = location.tab
  end
end

return M
