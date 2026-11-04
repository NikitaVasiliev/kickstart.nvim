-- Remember the last diff location before gf opens a file for code browsing.
local M = {}
local api = vim.api
local origin

function M.open_file(open)
  local location = {
    tab = api.nvim_get_current_tabpage(),
    win = api.nvim_get_current_win(),
    buf = api.nvim_get_current_buf(),
    view = vim.fn.winsaveview(),
  }

  open()

  -- Failed opens (e.g. deleted files) must not replace the return location.
  if api.nvim_get_current_tabpage() ~= location.tab then
    origin = location
  end
end

function M.back()
  if not origin then
    return vim.notify("Open a file from the diff with gf first", vim.log.levels.INFO)
  end

  local location = origin
  if not api.nvim_tabpage_is_valid(location.tab) then
    origin = nil
    return vim.notify("The original diff has been closed", vim.log.levels.WARN)
  end

  -- Never put a stale diff buffer into a window now showing another file.
  local win = location.win
  if not api.nvim_win_is_valid(win) or api.nvim_win_get_buf(win) ~= location.buf then
    win = nil
    for _, candidate in ipairs(api.nvim_tabpage_list_wins(location.tab)) do
      if api.nvim_win_get_buf(candidate) == location.buf then
        win = candidate
        break
      end
    end
  end
  if not win then
    return vim.notify("The original diff location is no longer open", vim.log.levels.WARN)
  end

  api.nvim_set_current_tabpage(location.tab)
  api.nvim_set_current_win(win)
  vim.fn.winrestview(location.view)
end

return M
