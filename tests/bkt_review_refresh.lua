-- Run from this config: nvim --headless -u NONE -i NONE -n -l tests/bkt_review_refresh.lua
local api = vim.api
local temp = vim.fn.tempname()
vim.fn.mkdir(temp, "p")
vim.env.XDG_CACHE_HOME = temp .. "/cache"
vim.env.XDG_STATE_HOME = temp .. "/state"
vim.opt.rtp:prepend(vim.fn.getcwd())
vim.opt.rtp:append(vim.fn.stdpath("data") .. "/lazy/diffview.nvim")
vim.opt.rtp:append(vim.fn.stdpath("data") .. "/lazy/plenary.nvim")
vim.o.hidden = true
vim.o.swapfile = false
require("diffview").setup({})
vim.cmd.runtime("plugin/diffview.lua")

local repo = temp .. "/repo"
vim.fn.mkdir(repo, "p")
local function git(...)
  local cmd = { "git", "-C", repo }
  vim.list_extend(cmd, { ... })
  local result = vim.system(cmd, { text = true }):wait()
  assert(result.code == 0, result.stderr)
  return vim.trim(result.stdout)
end
local function commit(message)
  git("add", ".")
  git("-c", "user.name=Test", "-c", "user.email=test@example.invalid", "commit", "-qm", message)
  return git("rev-parse", "HEAD")
end
local function write(name, text)
  vim.fn.writefile({ text }, repo .. "/" .. name)
end
git("init", "-q")
write("file.txt", "base")
write("dirty.txt", "base")
commit("base")
git("update-ref", "refs/remotes/origin/base", "HEAD")
write("file.txt", "old PR code")
local old = commit("old PR")
vim.cmd("cd " .. vim.fn.fnameescape(repo))
vim.cmd("DiffviewOpen origin/base...HEAD")
local lib = require("diffview.lib")
local view = lib.get_current_view()
local function loaded(sha, content)
  return vim.wait(5000, function()
    if not api.nvim_tabpage_is_valid(view.tabpage) or view.right.commit ~= sha then
      return false
    end
    local win = view.cur_layout and view.cur_layout.b
    return win and win.file and win.file.rev.commit == sha and win.file.bufnr
      and api.nvim_buf_get_lines(win.file.bufnr, 0, 1, false)[1] == content
  end, 10)
end
assert(loaded(old, "old PR code"), "initial diff did not load")
local review = require("bkt_review")
review.setup({ sync_cmd = "/bin/true", bkt = "test-bkt" })
review.active = { id = "1", repo = "test", wt = repo, root = repo, dst = "base", tab = view.tabpage }
review.build = function() end
local nav = require("diffview_navigation")
api.nvim_set_current_win(view.cur_layout.b.id)
nav.open_file(function()
  vim.cmd("tabnew " .. vim.fn.fnameescape(repo .. "/file.txt"))
  return { root = repo, side = "b" }
end)
local filebuf = api.nvim_get_current_buf()
local browse_tab = api.nvim_get_current_tabpage()
vim.cmd("edit " .. vim.fn.fnameescape(repo .. "/dirty.txt"))
local dirtybuf = api.nvim_get_current_buf()
api.nvim_buf_set_lines(dirtybuf, 0, -1, false, { "unsaved user edit" })
write("file.txt", "new PR code with changed size")
local new = commit("new PR")

-- Exercise the complete pR callback chain without network or build commands.
-- The worktree has already advanced, exactly as a successful sync leaves it.
local system = vim.system
vim.system = function(cmd, opts, cb)
  assert(cb and (cmd[1] == "/bin/true" or cmd[1] == "test-bkt"), vim.inspect(cmd))
  vim.schedule(function()
    cb({ code = 0, stdout = cmd[1] == "test-bkt" and "[]" or "", stderr = "" })
  end)
end
review.refresh()
assert(loaded(new, "new PR code with changed size"), "pR kept the old revision or buffer")
vim.system = system
assert(api.nvim_buf_get_lines(filebuf, 0, 1, false)[1] == "new PR code with changed size", "clean gf buffer stayed stale")
assert(vim.bo[dirtybuf].modified and api.nvim_buf_get_lines(dirtybuf, 0, 1, false)[1] == "unsaved user edit")

-- A later pb must not resurrect gf's pre-refresh commit snapshot.
vim.cmd("DiffviewClose")
api.nvim_set_current_tabpage(browse_tab)
vim.cmd("buffer " .. filebuf)
nav.back()
assert(vim.wait(5000, function()
  local current = lib.get_current_view()
  if current then
    view = current
    return view.right.commit == new and view.cur_entry and view.cur_entry.path == "file.txt"
  end
end, 10), "pb reopened the pre-refresh comparison")
assert(loaded(new, "new PR code with changed size"))
assert(review.active.tab == view.tabpage, "review session lost reopened tab")

-- A force-push and destination move must re-resolve both ends of the range.
local base = git("rev-parse", "origin/base")
git("checkout", "--detach", base)
write("base.txt", "new destination")
local new_base = commit("destination advanced")
git("update-ref", "refs/remotes/origin/base", new_base)
write("file.txt", "rebased PR code")
local rebased = commit("rebased PR")
review.refresh_diff()
assert(loaded(rebased, "rebased PR code"), "force-push did not refresh")
assert(view.left.commit == new_base, "merge base stayed stale")
assert(vim.bo[dirtybuf].modified, "refresh discarded a user edit")
print("PASS: pR updates diff + clean buffers; preserves edits; pb reopens refreshed revisions; force-push + new merge base")
vim.cmd("qa!")
