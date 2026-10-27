-- lvim-move.utils: the shared helpers — cursor-column capture (into lvim-move.state), the "moving" highlight
-- (Visual remapped to move_hl while a visual move is active), and the self-theming of the default move_hl group
-- from the lvim-utils palette. winhl is the only reliable way to override Visual-mode rendering (extmarks are
-- drawn UNDER the Visual selection, so a plain highlight always loses); vim.schedule defers the remap until
-- after the mode transition settles.
--
---@module "lvim-move.utils"

local config = require("lvim-move.config")
local state = require("lvim-move.state")

local api = vim.api

local M = {}

--- The augroup owning the one-shot ModeChanged autocmd that restores winhl when visual mode ends.
---@type integer
local HL_AUG = api.nvim_create_augroup("LvimMoveHL", { clear = true })
local prev_winhl_by_win = {}

--- Self-theme the DEFAULT move highlight group ("LvimMoveHL") from the lvim-utils palette — a blue tinted
--- toward the background, re-applied automatically on every theme change (via highlight.bind). Applied with
--- `default = true`, so a colorscheme or the user can still override it. When lvim-utils is absent the plugin
--- falls back to a plain distinct link so the moved selection still shows a colour. A custom `move_hl` group is
--- the user's to define. Call once from setup().
---@return nil
function M.apply_hl()
    local ok, hl = pcall(require, "lvim-utils.highlight")
    if ok and type(hl.bind) == "function" then
        hl.bind(function(colors)
            local c = colors or require("lvim-utils.colors")
            return { LvimMoveHL = { bg = hl.blend(c.blue, c.bg, 0.3) } }
        end)
    else
        api.nvim_set_hl(0, "LvimMoveHL", { link = "IncSearch", default = true })
    end
end

--- Capture the current cursor column into state, so a vertical move can restore it on the moved line
--- afterwards. Uses getcursorcharpos()[3] — the 1-based CHARACTER column — so the restore (setcursorcharpos)
--- lands on the same character on multibyte (e.g. Cyrillic) lines; a line move carries its content with it, so
--- the character column is exact (unlike a byte column, which drifts on non-ASCII text).
---@return nil
function M.cursor_position()
    state.column = vim.fn.getcursorcharpos()[3]
end

--- The leading whitespace of a line, counted in CHARACTERS.
---
--- `indent()` and `shiftwidth()` both answer in display CELLS, and the cursor column this plugin
--- preserves is a CHARACTER column. The two are the same number only when the indent is spaces:
--- one tab is one character and `tabstop` cells, so measuring an indent change in cells moved the
--- cursor by `tabstop` per tab instead of by one, and a tab-indented file lost the column the
--- plugin exists to keep. Measuring the whitespace itself is right for tabs, spaces and a mix.
---@param row integer  1-based line number
---@return integer chars
function M.indent_chars(row)
    local line = api.nvim_buf_get_lines(0, row - 1, row, false)[1] or ""
    return vim.fn.strchars(line:match("^%s*") or "")
end

--- Remap Visual → `config.move_hl` for the current window so the block/chars being moved get a distinct
--- colour, and restore the previous winhl once visual mode ends. No-op when `enable_move_hl` is off or the
--- selection was already dropped by the time the deferred callback runs.
---@return nil
function M.apply_move_hl()
    if not config.enable_move_hl then
        return
    end

    local win = api.nvim_get_current_win()
    local buf = api.nvim_get_current_buf()
    local hl_entry = "Visual:" .. config.move_hl

    vim.schedule(function()
        local mode = vim.fn.mode()
        if mode ~= "v" and mode ~= "V" then
            return
        end

        local current_winhl = vim.wo.winhl
        local prev_winhl = current_winhl
        if current_winhl:find(hl_entry, 1, true) then
            prev_winhl = prev_winhl_by_win[win] or (current_winhl:gsub("^" .. vim.pesc(hl_entry) .. ",?", ""))
        else
            prev_winhl_by_win[win] = current_winhl
        end

        -- prepend our entry (the first match in winhl wins) — but only once
        if not current_winhl:find(hl_entry, 1, true) then
            vim.wo.winhl = hl_entry .. (current_winhl ~= "" and "," .. current_winhl or "")
        end

        -- restore winhl the moment we leave visual mode (any of v / V / <C-v>)
        api.nvim_clear_autocmds({ group = HL_AUG, buffer = buf })
        api.nvim_create_autocmd("ModeChanged", {
            group = HL_AUG,
            buffer = buf,
            callback = function()
                local new_mode = vim.fn.mode()
                if new_mode ~= "v" and new_mode ~= "V" and new_mode ~= "\x16" then
                    if api.nvim_win_is_valid(win) then
                        vim.wo[win].winhl = prev_winhl
                    end
                    prev_winhl_by_win[win] = nil
                    return true -- delete the autocmd
                end
            end,
        })
    end)
end

return M
