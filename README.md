# 💤 LazyVim

A starter template for [LazyVim](https://github.com/LazyVim/LazyVim).
Refer to the [documentation](https://lazyvim.github.io/installation) to get started.

### PR review navigation

In a diff, `gf` opens the file for code browsing. Press `<Space>pb` to open the
diff at your current file and line, including after following definitions or
opening another changed file. If the current location has no match, it restores
the original `gf` location and scroll position. If you closed the review diff,
`<Space>pb` reopens the same comparison first.

### Markdown tables

Normal mode keeps Markdown rendered under the cursor. Insert and visual modes
expose the source for direct editing and selection.
Plain `j` / `k` (and arrow keys) automatically enter the table reader when they
reach a wrapped table. Each rendered line is a real cursor position there;
continuing past either end returns to the document. `q` returns to where you
entered. Wrapped prose and counted motions such as `3j` keep the usual LazyVim
behavior in the document.

- `<Space>mt`: open the nearest table in a scrollable reader/editor.
- In the table: use normal navigation/search, `Tab` / `Shift-Tab` to choose a
  column. `i` edits the cell in place, `a` appends, and `cc` replaces its contents.
  `Esc` applies and returns to navigation; `Ctrl-C` cancels. The bar shows the row
  and column. `Enter` opens the larger cell editor.
- `u` / `Ctrl-R` undo and redo changes in the document.
- In the cell editor: `Ctrl-S` applies and closes; `:w` applies and stays open;
  `q` in normal mode cancels unsaved edits. Newlines become spaces and pipes are
  escaped when applied.
- In the table: `r` refreshes from the document; `q` returns to it.
- `<Space>mr`: toggle Markdown rendering for direct source access.

Cell edits modify the document buffer. Save the document with `:w` as usual.
