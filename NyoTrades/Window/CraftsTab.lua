-- The professions tab's rows: a recipe each; and the sub-tabs over them, a profession each, with the
-- switch "Learned" / "All recipes" (below). (Window\Core.lua says which file of the window holds what.)
local _, ns = ...
local L = ns.L
local dash = ns.window_dash

local tostring, tonumber, type, ipairs, floor, min, max = tostring, tonumber, type, ipairs, floor, min, max
local format = format
-- (the window's parts from its earlier files: Core.lua says which file holds what)
local QUESTION_MARK, GRAY, item_info, colored_name = dash.QUESTION_MARK, dash.GRAY, dash.item_info, dash.colored_name
local signed = dash.signed

-- a row of the professions: what a recipe makes, what its materials cost and what it makes of them
local DIFFICULTY_COLOR = {[0] = '|cffff8040', [1] = '|cffffff00', [2] = '|cff40c040', [3] = '|cff808080'}
local function fill_craft(row, key, craft)
    local _, link, quality, icon = item_info(craft.item_key)
    local cells = row.cells
    row.key, row.link = key, link
    row.icon:SetTexture(icon or QUESTION_MARK)
    row.chosen:SetShown(key == dash.selected)
    row.plot:Hide()
    row.grade:Hide()
    -- (what the bags allow; more with the bank grey beside it: "3 +8 bank", where the bags allow none
    -- "+8 bank". The column is ordered by the bags' figure: Rows.lua)
    local more = (craft.can_all or 0) - craft.can
    cells[1]:SetText((craft.can > 0 and tostring(craft.can) or '') .. (more > 0 and (craft.can > 0 and ' ' or '') .. GRAY .. format(L.BANK_CELL, more) .. '|r' or ''))
    -- (what the thing made sells for, as the profit is reckoned (the usual price, the level): the
    -- materials' cost is said beside the list)
    cells[2]:SetText(craft.sell and ns.money(craft.sell) or GRAY .. L.WATCH_NO_PRICE .. '|r')
    cells[3]:SetText(craft.profit and signed(craft.profit) or '')
    cells[4]:SetText(craft.percent and craft.percent .. '%' or '')
    cells[5]:SetText(craft.sold and ns.sold_text(craft.sold) or '')
    -- (before the name a dot in the color the game gives the recipe: orange for a sure skill point … gray for none)
    row.name:SetText((DIFFICULTY_COLOR[craft.difficulty] or DIFFICULTY_COLOR[3]) .. '\226\128\162|r ' .. colored_name(craft.name, quality, craft.name)
        .. (craft.learned and '' or '  ' .. GRAY .. L.CRAFT_UNLEARNED .. '|r')
        -- (a profit of the usual price, the listing only asked; and a product nothing shows to sell)
        .. (craft.on_usual and '  ' .. GRAY .. L.CRAFT_ON_USUAL .. '|r' or '')
        -- (what the price level says, one word, the first that holds: the price now over the level, the
        -- level still falling, a material dear now; Crafts.lua)
        .. ((craft.on_level or craft.falling or craft.dear) and '  ' .. GRAY .. (craft.on_level and L.CRAFT_OVER_LEVEL
            or craft.falling and L.CRAFT_FALLING or L.CRAFT_DEAR) .. '|r' or '')
        .. (craft.sells and '' or '  ' .. GRAY .. ((craft.sold or 0) > 0 and format(L.CRAFT_SELDOM, ns.sold_text(craft.sold)) or L.CRAFT_UNSOLD) .. '|r'))
    row:SetAlpha(craft.learned and 1 or .6)
    row:Show()
end

---------------------------------------------------------------------------------------------------
-- The sub-tabs over the list: "All" and one per profession among this character's recipes (the game's
-- own name, by name), each with how many recipes it shows; at the right the switch "Learned" / "All
-- recipes". Alone in the row over the headings, as the Deals tab's switch between its lists (Gear.lua),
-- in its look: Window\Frame.lua moves the headings and rows a row down for both. The filter is the
-- window's alone: ns.crafts (and Advisor.lua, the start page, Buyup.lua, Results.lua, Chains.lua) sees
-- every recipe. Kept with the settings: the switch for all characters (NyoTradesDB.craft_all: true all
-- recipes; nil, the first, the learned alone), the profession by character (NyoTradesDB.craft_prof
-- [name-realm]); one this character has no recipe of is "All". A recipe shown from elsewhere that they
-- would hide opens them while the tab is shown, never changing what is kept (dash.craft_peek, below).
-- (a part's width: its words and PART_PAD; where all of them are wider than the row, the professions
-- share what is left alike and their words are cut, the whole of them in the part's tip)
local PART_PAD, PART_GAP, PART_LEAST = 14, 2, 40
local LETTER_WIDTH = 6 -- a letter's width guessed, where the game does not say how wide words are yet

local function me()
    return (UnitName and UnitName('player') or '?') .. '-' .. (GetRealmName and GetRealmName() or '?')
end
-- (a recipe shown from elsewhere that the filter would hide opens it for a while, the saved settings
-- untouched: dash.craft_peek {all (all recipes shown), any (every profession shown)}, until the player
-- clicks a sub-tab or the switch, or another tab is shown: Window\Core.lua's show_view lets it go)
local function all_recipes()
    return type(NyoTradesDB) == 'table' and (NyoTradesDB.craft_all == true or dash.craft_peek ~= nil and dash.craft_peek.all == true)
end
local function chosen_prof()
    local kept = type(NyoTradesDB) == 'table' and type(NyoTradesDB.craft_prof) == 'table' and NyoTradesDB.craft_prof[me()]
    return type(kept) == 'string' and not (dash.craft_peek and dash.craft_peek.any) and kept or nil
end

-- The professions tab's list as the window shows it (Rows.lua): of ns.crafts' list the recipes of the
-- profession chosen, the learned alone unless all are asked for, in its order. Second value: why it is
-- empty ('norecipes' as ns.crafts says; 'nolearned' where the switch leaves none). The sub-tabs' parts
-- are kept for drawing (craft_parts: {name (nil: all), count, on}). A recipe read without its
-- profession ('?') is under "All" only.
local craft_parts = {}
local function craft_filter(list, why)
    -- (a recipe shown from elsewhere, the companion's list or the start page (dash.reveal): where the
    -- sub-tab or the switch would hide it, they open to it for a while (dash.craft_peek), the saved
    -- switch and profession as they were)
    for _, craft in ipairs(dash.reveal and dash.selected and type(NyoTradesDB) == 'table' and list or {}) do
        if craft.key == dash.selected then
            local peek = dash.craft_peek or {}
            if not craft.learned and not all_recipes() then
                peek.all = true
            end
            if chosen_prof() and chosen_prof() ~= craft.profession then
                peek.any = true
            end
            dash.craft_peek = (peek.all or peek.any) and peek or nil
            break
        end
    end
    local all, counts, names, total = all_recipes(), {}, {}, 0
    for _, craft in ipairs(list) do
        local prof = craft.profession
        if prof ~= '?' and not counts[prof] then
            counts[prof], names[#names + 1] = 0, prof
        end
        if all or craft.learned then
            total = total + 1
            if prof ~= '?' then
                counts[prof] = counts[prof] + 1
            end
        end
    end
    table.sort(names)
    -- (a profession kept that this character has no recipe of: all)
    local chosen = chosen_prof()
    chosen = chosen and counts[chosen] and chosen or nil
    craft_parts = {{count = total, on = chosen == nil}}
    for _, prof in ipairs(names) do
        craft_parts[#craft_parts + 1] = {name = prof, count = counts[prof], on = prof == chosen}
    end
    local out = {}
    for _, craft in ipairs(list) do
        if (all or craft.learned) and (not chosen or craft.profession == chosen) then
            out[#out + 1] = craft
        end
    end
    return out, why or (#out == 0 and #list > 0 and 'nolearned' or nil)
end

-- another profession (prof; nil: all), or the switch (all: true all recipes, false the learned): the
-- list at its first page, nothing chosen
local function craft_set(prof, all)
    if type(NyoTradesDB) ~= 'table' then
        return
    end
    -- (a click of the player's own: what a recipe shown from elsewhere opened is let go)
    dash.craft_peek = nil
    if all ~= nil then
        NyoTradesDB.craft_all = all or nil
    else
        NyoTradesDB.craft_prof = type(NyoTradesDB.craft_prof) == 'table' and NyoTradesDB.craft_prof or {}
        NyoTradesDB.craft_prof[me()] = prof
    end
    dash.selected, dash.first_row = nil, 0
    if ns.watch_refresh then
        ns.watch_refresh()
    end
end

-- a part of the row, in the look of the Deals tab's switch (Gear.lua): its words, its tip
local function new_part(box)
    local b = CreateFrame('Button', nil, box)
    b:SetHeight(18)
    b.back = b:CreateTexture(nil, 'BACKGROUND')
    b.back:SetAllPoints()
    local lit = b:CreateTexture(nil, 'HIGHLIGHT')
    lit:SetColorTexture(1, 1, 1, .08)
    lit:SetAllPoints()
    b.label = b:CreateFontString(nil, 'OVERLAY', 'GameFontHighlightSmall')
    b.label:SetPoint('LEFT', 4, 0)
    b.label:SetPoint('RIGHT', -4, 0)
    b.label:SetWordWrap(false)
    b:SetScript('OnEnter', function(self)
        GameTooltip:SetOwner(self, 'ANCHOR_TOPRIGHT')
        GameTooltip:SetText(self.tip or '', 1, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    b:SetScript('OnLeave', function()
        GameTooltip:Hide()
    end)
    return b
end

-- the row over the headings (Window\Frame.lua, once): the switch's two parts; the professions' parts
-- are made as they are drawn
local function craft_switch(parent, heads)
    local box = CreateFrame('Frame', nil, parent)
    box:SetHeight(18)
    box:SetPoint('BOTTOMLEFT', heads, 'TOPLEFT', 2, 4)
    box:SetPoint('BOTTOMRIGHT', heads, 'TOPRIGHT', -2, 4)
    box.parts, box.switch = {}, {}
    for i, all in ipairs({false, true}) do
        local b = new_part(box)
        b.all = all
        b:SetScript('OnClick', function(self)
            craft_set(nil, self.all)
        end)
        box.switch[i] = b
    end
    box:Hide()
    return box
end

-- how wide a part's words are
local function word_width(b)
    local wide = tonumber((b.label:GetStringWidth()))
    return wide and wide > 0 and wide or #(b.label:GetText() or '') * LETTER_WIDTH
end
local function light(b, on, word)
    b.back:SetColorTexture(1, .82, 0, on and .25 or .06)
    b.label:SetText((on and '|cffffd100' or '|cffc0c0c0') .. word .. '|r')
end

-- the row drawn, on the Professions tab only: the parts of the list last filtered, the chosen one lit
local function craft_switch_draw(box, shown)
    box:SetShown(shown)
    if not shown then
        return
    end
    local all = all_recipes()
    -- (the switch at the right end)
    local right = 0
    for i = #box.switch, 1, -1 do
        local b = box.switch[i]
        light(b, b.all == all, b.all and L.CRAFT_ALL_RECIPES or L.CRAFT_LEARNED)
        b.tip = b.all and L.CRAFT_ALL_RECIPES_TIP or L.CRAFT_LEARNED_TIP
        local wide = max(PART_LEAST, word_width(b) + PART_PAD)
        b:SetWidth(wide)
        b:ClearAllPoints()
        b:SetPoint('RIGHT', -right, 0)
        right = right + wide + PART_GAP
    end
    local widths, sum = {}, 0
    for i, part in ipairs(craft_parts) do
        local b = box.parts[i]
        if not b then
            -- (its click set once: the profession is read from the part, set at each drawing)
            b = new_part(box)
            b:SetScript('OnClick', function(self)
                craft_set(self.prof)
            end)
            box.parts[i] = b
        end
        b.prof = part.name
        local word = (part.name or L.CRAFT_ALL_PROF) .. ' ' .. part.count
        light(b, part.on, word)
        b.tip = word
        widths[i] = max(PART_LEAST, word_width(b) + PART_PAD)
        sum = sum + widths[i] + PART_GAP
        b:Show()
    end
    for i = #craft_parts + 1, #box.parts do
        box.parts[i]:Hide()
    end
    -- (too wide for the row: the professions share the room left alike, "All" as it is)
    local room = (tonumber((box:GetWidth())) or 0) - right - 8
    if room > 0 and sum > room and #craft_parts > 1 then
        local each = max(PART_LEAST, floor((room - widths[1] - PART_GAP) / (#craft_parts - 1)) - PART_GAP)
        for i = 2, #craft_parts do
            widths[i] = min(widths[i], each)
        end
    end
    local at = 0
    for i = 1, #craft_parts do
        local b = box.parts[i]
        b:SetWidth(widths[i])
        b:ClearAllPoints()
        b:SetPoint('LEFT', at, 0)
        at = at + widths[i] + PART_GAP
    end
end

-- (what the window's other files use of this one)
dash.DIFFICULTY_COLOR, dash.fill_craft = DIFFICULTY_COLOR, fill_craft
dash.craft_filter, dash.craft_switch, dash.craft_switch_draw = craft_filter, craft_switch, craft_switch_draw
