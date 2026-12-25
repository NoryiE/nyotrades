-- The Results tab's rows of the ledger (the tab's other parts: Results.lua).
-- (Window\Core.lua says which file of the window holds what.)
local _, ns = ...
local L = ns.L
local dash = ns.window_dash

local tostring = tostring
local format = format
-- (the window's parts from its earlier files: Core.lua says which file holds what)
local QUESTION_MARK, GREEN, GRAY, RED, item_info = dash.QUESTION_MARK, dash.GREEN, dash.GRAY, dash.RED, dash.item_info
local colored_name, signed = dash.colored_name, dash.signed

-- a row of the ledger: what was bought of an item and sold, and what that made
local LEDGER_KIND = {flip = 'L_FLIP', own = 'L_OWN', mixed = 'L_MIXED'}
local function fill_ledger(row, key, line)
    local link, quality, icon
    if line.id then
        local _
        _, link, quality, icon = item_info(tostring(line.id))
    end
    local cells = row.cells
    row.key, row.link = key, link
    row.icon:SetTexture(icon or QUESTION_MARK)
    row.chosen:SetShown(key == dash.selected)
    row.plot:Hide()
    row.grade:Hide()
    if line.lot then
        -- (a purchase of the table by purchase: its cells are Results.lua's)
        ns.results_fill_row(row, line, quality)
        row:SetAlpha(1)
        row:Show()
        return
    end
    cells[1]:SetText(line.bought > 0 and tostring(line.bought) or '')
    cells[2]:SetText(line.spent > 0 and ns.money(line.spent) or '')
    cells[3]:SetText(line.sold > 0 and tostring(line.sold) or '')
    cells[4]:SetText(line.earned > 0 and ns.money(line.earned) or '')
    cells[5]:SetText((line.sold > 0 or line.lost > 0) and signed(line.profit) or '')
    -- (after the name, where the gold came from: bought and sold again, the player's own, or both)
    -- and for what was flipped, what it made in percent of what it cost
    local roi = line.roi and ' ' .. (line.roi < 0 and RED or GREEN) .. format('%+d%%', line.roi) .. '|r' or ''
    row.name:SetText(colored_name(line.name, quality, line.name) .. (line.kind and '  ' .. GRAY .. L[LEDGER_KIND[line.kind]] .. '|r' .. roi or ''))
    row:SetAlpha(1)
    row:Show()
end

-- (what the window's other files use of this one)
dash.fill_ledger = fill_ledger
