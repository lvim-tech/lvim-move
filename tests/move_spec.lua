-- What a move keeps hold of.
--
-- Two properties carry this plugin, and both are easy to state and easy to get wrong:
--
-- 1. the cursor stays on the SAME CHARACTER. Everything here is counted in characters, not in
--    bytes and not in display cells, which is why a Cyrillic line and an ASCII line behave
--    alike -- and why an indent measured in cells was wrong (one tab is one character and
--    `tabstop` cells, so a tab-indented file drifted by `tabstop - 1` per tab);
-- 2. a count is one gesture. `3<A-j>` moves the line three lines and leaves a single undo step.
--    Note what the last clause can and cannot measure here: in a `-l` script every buffer write
--    lands in the same undo block anyway, so this case does NOT fail when the `undojoin` is taken
--    out of actions.lua. It is a guard against a future change that breaks the block apart, not a
--    proof that the undojoin is what holds it together.

local actions = require("lvim-move.actions")
local lines = require("lvim-move.move.lines")
local chars = require("lvim-move.move.characters")
local config = require("lvim-move.config")
local state = require("lvim-move.state")

--- Load a buffer, put the cursor somewhere and hand back the window.
---@param content string[]
---@param row integer
---@param col integer 0-based byte column, as nvim_win_set_cursor takes
local function given(content, row, col)
    vim.cmd("enew!")
    vim.bo.modifiable = true
    vim.api.nvim_buf_set_lines(0, 0, -1, false, content)
    vim.api.nvim_win_set_cursor(0, { row, col or 0 })
end

---@return string[]
local function buffer()
    return vim.api.nvim_buf_get_lines(0, 0, -1, false)
end

--- The character the cursor is on, which is what "the cursor did not move" has to mean.
---@return string
local function char_under_cursor()
    local pos = vim.fn.getcursorcharpos()
    return vim.fn.strcharpart(vim.api.nvim_buf_get_lines(0, pos[2] - 1, pos[2], false)[1] or "", pos[3] - 1, 1)
end

--- Indent with tabs: one tab is 1 character and `tabstop` display cells. This is the shape in
--- which measuring an indent in cells gives the wrong column.
local function tab_indented()
    vim.bo.expandtab = false
    vim.bo.shiftwidth = 4
    vim.bo.tabstop = 4
end

describe("lvim-move: the cursor stays on the same character")

it("indenting a tab-indented line keeps the cursor on its character", function()
    given({ "x = 1" }, 1, 0)
    tab_indented()
    eq("x", char_under_cursor(), "precondition")
    actions.LvimMoveRightN()
    eq({ "\tx = 1" }, buffer())
    eq("x", char_under_cursor())
    eq(2, vim.fn.getcursorcharpos()[3], "one tab is one character, not tabstop of them")
end)

it("dedenting a tab-indented line keeps the cursor on its character", function()
    given({ "\t\tx = 1" }, 1, 2)
    tab_indented()
    eq("x", char_under_cursor(), "precondition")
    actions.LvimMoveLeftN()
    eq({ "\tx = 1" }, buffer())
    eq("x", char_under_cursor())
end)

it("indenting a space-indented line keeps the cursor on its character", function()
    given({ "x = 1" }, 1, 0)
    vim.bo.expandtab = true
    vim.bo.shiftwidth = 4
    actions.LvimMoveRightN()
    eq({ "    x = 1" }, buffer())
    eq("x", char_under_cursor())
    eq(5, vim.fn.getcursorcharpos()[3], "four spaces are four characters")
end)

it("a reindent after a vertical move keeps the cursor on its character", function()
    given({ "if a then", "end", "x = 1" }, 3, 0)
    tab_indented()
    vim.bo.indentexpr = "4" -- every line indents to 4 cells, i.e. exactly one tab
    local was = config.indent
    config.indent = true
    actions.LvimMoveUpN()
    config.indent = was
    eq({ "if a then", "\tx = 1", "end" }, buffer())
    eq("x", char_under_cursor(), "the reindent added a tab; the cursor follows it by ONE character")
end)

it("a vertical move keeps the cursor's character column on a multibyte line", function()
    given({ "абвгд", "second" }, 1, 0)
    vim.fn.setcursorcharpos(1, 4) -- on "г"
    eq("г", char_under_cursor(), "precondition")
    actions.LvimMoveDownN()
    eq({ "second", "абвгд" }, buffer())
    eq(2, vim.fn.getcursorcharpos()[2])
    eq("г", char_under_cursor())
end)

describe("lvim-move: a line move at the edge of the buffer")

it("the last line cannot move down", function()
    given({ "a", "b" }, 2, 0)
    eq(nil, lines.down("n"))
    eq({ "a", "b" }, buffer())
end)

it("the first line cannot move up", function()
    given({ "a", "b" }, 1, 0)
    eq(nil, lines.up("n"))
    eq({ "a", "b" }, buffer())
end)

it("a line swaps with the one below, and comes back", function()
    given({ "a", "b", "c" }, 2, 0)
    state.column = 1
    eq(true, lines.down("n"))
    eq({ "a", "c", "b" }, buffer())
    eq(3, vim.api.nvim_win_get_cursor(0)[1], "the cursor travels with the line")
    eq(true, lines.up("n"))
    eq({ "a", "b", "c" }, buffer())
end)

it("a line in a non-modifiable buffer does not move", function()
    given({ "a", "b" }, 1, 0)
    vim.bo.modifiable = false
    actions.LvimMoveDownN()
    vim.bo.modifiable = true
    eq({ "a", "b" }, buffer())
end)

describe("lvim-move: one gesture is one undo")

it("a counted move moves the line that many lines, in one undo step", function()
    given({ "1", "2", "3", "4", "5" }, 1, 0)
    -- Everything a `-l` script does lands in ONE undo block unless the block is broken, so the
    -- setup would otherwise be joined to the move and `u` would empty the buffer. `&ul = &ul` is
    -- the way to force the boundary; without it this spec measures the harness, not the plugin.
    vim.cmd("let &undolevels = &undolevels")
    local seq_before = vim.fn.undotree().seq_cur

    vim.keymap.set("n", "<Plug>LvimMoveSpecDown", actions.LvimMoveDownN)
    vim.api.nvim_feedkeys("3" .. vim.api.nvim_replace_termcodes("<Plug>LvimMoveSpecDown", true, true, true), "x", false)
    vim.keymap.del("n", "<Plug>LvimMoveSpecDown")

    eq({ "2", "3", "4", "1", "5" }, buffer(), "a count moves the line that many lines")
    eq(seq_before + 1, vim.fn.undotree().seq_cur, "three buffer writes, exactly one undo step")
    vim.cmd("silent! undo")
    eq({ "1", "2", "3", "4", "5" }, buffer(), "one `u` has to undo the whole gesture")
end)

describe("lvim-move: a charwise selection moves by characters")

--- Put a charwise selection on the marks the primitives read, in CHARACTER columns.
---@param row integer
---@param from integer
---@param to integer
local function select_chars(row, from, to)
    vim.fn.setcharpos("'<", { 0, row, from, 0 })
    vim.fn.setcharpos("'>", { 0, row, to, 0 })
    vim.api.nvim_win_set_cursor(0, { row, 0 })
end

it("a character swaps with the one to its right", function()
    given({ "abcd" }, 1, 0)
    select_chars(1, 2, 2)
    chars.right()
    vim.cmd("normal! \27")
    eq({ "acbd" }, buffer())
    eq(3, vim.fn.getcharpos("'<")[3], "the selection travels with the character")
end)

it("a character swaps with the one to its left", function()
    given({ "abcd" }, 1, 0)
    select_chars(1, 3, 3)
    chars.left()
    vim.cmd("normal! \27")
    eq({ "acbd" }, buffer())
    eq(2, vim.fn.getcharpos("'<")[3])
end)

it("a Cyrillic character swaps exactly like an ASCII one", function()
    given({ "абвг" }, 1, 0)
    select_chars(1, 2, 2)
    chars.right()
    vim.cmd("normal! \27")
    eq({ "авбг" }, buffer(), "a two-byte character is still ONE character")
    eq(3, vim.fn.getcharpos("'<")[3])
end)

it("a two-character span swaps with the character after it", function()
    given({ "abcd" }, 1, 0)
    select_chars(1, 2, 3)
    chars.right()
    vim.cmd("normal! \27")
    eq({ "adbc" }, buffer())
end)

it("the last character has nothing to its right", function()
    given({ "abcd" }, 1, 0)
    select_chars(1, 4, 4)
    chars.right()
    eq({ "abcd" }, buffer())
end)

it("the first character has nothing to its left", function()
    given({ "abcd" }, 1, 0)
    select_chars(1, 1, 1)
    chars.left()
    eq({ "abcd" }, buffer())
end)

it("moving down lands on the same character column of the next line", function()
    given({ "abcd", "wxyz" }, 1, 0)
    select_chars(1, 2, 3)
    chars.down()
    vim.cmd("normal! \27")
    eq({ "ad", "wbcxyz" }, buffer())
end)

it("moving down clamps to the end of a shorter line", function()
    given({ "abcd", "w" }, 1, 0)
    select_chars(1, 3, 4)
    chars.down()
    vim.cmd("normal! \27")
    eq({ "ab", "wcd" }, buffer(), "there is no column 3 on a one-character line")
end)

it("moving up clamps to the end of a shorter line", function()
    given({ "w", "abcd" }, 2, 0)
    select_chars(2, 3, 4)
    chars.up()
    vim.cmd("normal! \27")
    eq({ "wcd", "ab" }, buffer())
end)

it("a selection spanning two lines is left alone", function()
    given({ "abcd", "wxyz" }, 1, 0)
    vim.fn.setcharpos("'<", { 0, 1, 2, 0 })
    vim.fn.setcharpos("'>", { 0, 2, 2, 0 })
    chars.right()
    eq({ "abcd", "wxyz" }, buffer(), "a charwise move is within one line or not at all")
end)
