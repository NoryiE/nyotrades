-- The Search tab: a result's row, and the categories and filters beside the results.
-- (Window\Core.lua says which file of the window holds what.)
local _, ns = ...
local L = ns.L
local dash = ns.window_dash

local floor, min, max, type, tonumber, tostring = floor, min, max, type, tonumber, tostring
local format, ipairs = format, ipairs
-- (the window's parts from its earlier files: Core.lua says which file holds what)
local PAD, HEADER, FOOTER, HEIGHT, QUESTION_MARK = dash.PAD, dash.HEADER, dash.FOOTER, dash.HEIGHT, dash.QUESTION_MARK
local GREEN, GRAY, ORANGE, HEADING, LIVE_MARK = dash.GREEN, dash.GRAY, dash.ORANGE, dash.HEADING, dash.LIVE_MARK
local colored_name, text, fill, sold_cell = dash.colored_name, dash.text, dash.fill, dash.sold_cell

-- a row of the search: what the auction house says of the item right now
-- how far a result's lowest price is from what the item usually goes for, in percent; nil when
-- nothing says what that is (gear with an ending whose key neither a listing's link nor its name has
-- told: Search.lua, ns.search_key). Held against the price level (Level.lua, ns.level_price): a falling
-- item is not cheap against the mean of a week ago.
function ns.result_off(result)
    local key = ns.search_key(result)
    local usual = key and result.price > 0 and ns.level_price(key)
    return usual and usual > 0 and floor((result.price / usual - 1) * 100 + .5) or nil
end

local function fill_result(row, key, result)
    local info = ns.search_info(result)
    local price_key = ns.search_key(result)
    local tsm = price_key and ns.tsm(result.id, price_key)
    local off = ns.result_off(result)
    local cells = row.cells
    row.key, row.link = key, 'item:' .. result.id
    -- (gear with an ending: the tooltip is of that piece, not of the plain item; Rows.lua)
    row.piece = type(result.itemKey) == 'table' and (result.itemKey.itemSuffix or 0) ~= 0 and result or nil
    row.icon:SetTexture(info and info.icon or QUESTION_MARK)
    row.chosen:SetShown(key == dash.selected)
    row.plot:Hide()
    cells[1]:SetText('')
    cells[2]:SetText(result.price > 0 and ns.money(result.price) or GRAY .. L.WATCH_NO_PRICE .. '|r')
    -- (to a buyer: 10 percent under it and more green, 20 over it and more orange)
    cells[3]:SetText(off and (off <= ns.rule.seek_cheap and GREEN or off >= ns.rule.seek_dear and ORANGE or '|cffffffff') .. format('%+d%%', off) .. '|r' or '')
    cells[4]:SetText(ns.count_text(result.units))
    cells[5]:SetText(sold_cell(tsm))
    row.name:SetText((ns.favorite(result) and '|TInterface\\Common\\FavoritesIcon:14:14:0:-2|t' or LIVE_MARK) .. colored_name(info and info.name, info and info.quality, tostring(result.id)))
    row.grade:Hide()
    row:SetAlpha(1)
    row:Show()
end

-- The search's side, as the game's own auction house has it: its categories at the left of the results
-- (one chosen opens what is under it; chosen again it is let go), and beside the name's box a small
-- panel of filters (level, usable, not collected, quality) and a button that searches. A category
-- searches at once, a filter at the next search.
do
    local CAT_WIDTH, CAT_ROW = 150, 20
    local seek = {path = {}, first = 0, words = '', by = {qualities = {}}}
    dash.seek = seek

    -- the room the categories take at the table's left (none while the game has not said them)
    function seek.width()
        return ns.search_categories() and CAT_WIDTH + 8 or 0
    end

    local function chosen()
        local list, category = ns.search_categories(), nil
        for _, i in ipairs(seek.path) do
            category = list and list[i]
            list = category and category.subCategories
        end
        return category
    end

    -- searches by the name (nil: the last), the category chosen and the filters
    -- favorites (true): the player's favorites instead, whatever the name and the filters
    function seek.go(words, favorites)
        if ns.buying() then
            return
        end
        -- (an item to choose among the results is of the search that asked for it: dash.pick, set after this)
        dash.pick = nil
        seek.words = words or seek.words
        local by = seek.by
        by.category = chosen()
        by.favorites = favorites or nil
        -- (ordered by the price or the name, the auction house orders: the first of all are here then)
        local cell, up = dash.sorted_by()
        by.order = cell == 0 and 'name' or nil
        by.reverse = (cell == 0 and up or cell == 2 and not up) and true or nil
        if seek.levels then
            by.min = tonumber(seek.levels[1]:GetText() or '') or nil
            by.max = tonumber(seek.levels[2]:GetText() or '') or nil
        end
        dash.selected, dash.first_row = nil, 0
        -- (kept, so that the search is there again the next time the game is played)
        local qualities = {}
        for quality = 0, 5 do
            qualities[quality + 1] = by.qualities[quality] ~= false
        end
        dash.db.seek = {words = seek.words, path = {seek.path[1], seek.path[2], seek.path[3]}, min = by.min, max = by.max,
            usable = by.usable, uncollected = by.uncollected, favorites = by.favorites, qualities = qualities}
        ns.search(seek.words, by)
    end

    -- The category and the filters let go (any level, every quality, nor usable nor uncollected only): a
    -- search for one item by its name from elsewhere in the window finds it whatever was chosen before.
    function seek.clear()
        seek.path = {}
        local by = seek.by
        by.min, by.max, by.usable, by.uncollected = nil, nil, nil, nil
        for quality = 0, 5 do
            by.qualities[quality] = true
        end
        for _, level in ipairs(seek.levels or {}) do
            level:SetText('')
        end
        for _, tick in ipairs(seek.ticks or {}) do
            tick.on:SetShown(tick.is_on())
        end
    end

    -- the search as it was kept: its name, category and filters (anything else than they can be is left out)
    local function restore()
        local kept = type(dash.db.seek) == 'table' and dash.db.seek or nil
        if not kept then
            return
        end
        seek.words = type(kept.words) == 'string' and kept.words or ''
        seek.path = {}
        for i = 1, 3 do
            local at = type(kept.path) == 'table' and kept.path[i]
            if type(at) ~= 'number' then
                break
            end
            seek.path[i] = at
        end
        local by = seek.by
        by.min, by.max = tonumber(kept.min), tonumber(kept.max)
        by.usable, by.uncollected = kept.usable == true or nil, kept.uncollected == true or nil
        for quality = 0, 5 do
            by.qualities[quality] = not (type(kept.qualities) == 'table' and kept.qualities[quality + 1] == false)
        end
        seek.again = kept.favorites == true and 'favorites' or 'search'
    end

    -- the categories shown, top down: {name, depth, path, open}
    local function entries()
        local list = {}
        local function add(categories, depth, path)
            for i, category in ipairs(categories or {}) do
                local here = {}
                for at = 1, depth - 1 do
                    here[at] = path[at]
                end
                here[depth] = i
                local open = seek.path[depth] == i
                list[#list + 1] = {name = tostring(category.name or '?'), depth = depth, path = here, open = open}
                if open then
                    add(category.subCategories, depth + 1, here)
                end
            end
        end
        add(ns.search_categories(), 1, {})
        return list
    end

    local function pick(entry)
        if ns.buying() then
            return
        end
        if entry.open and #seek.path == entry.depth then
            seek.path[entry.depth] = nil
        else
            seek.path = entry.path
        end
        seek.go()
        ns.watch_refresh()
    end

    local function small_button(parent, width, label)
        local button = CreateFrame('Button', nil, parent)
        button:SetSize(width, 20)
        button.back = fill(button, 1, 1, 1, .1)
        button.back:SetAllPoints()
        local lit = fill(button, 1, 1, 1, .08, 'HIGHLIGHT')
        lit:SetAllPoints()
        button.label = text(button, 'GameFontHighlightSmall', 'CENTER')
        button.label:SetAllPoints()
        button.label:SetText(label)
        return button
    end

    local function build()
        restore()
        local side = CreateFrame('Frame', nil, dash.frame)
        side:SetPoint('TOPLEFT', PAD, -(HEADER + 4))
        side:SetPoint('BOTTOMLEFT', PAD, FOOTER + 4)
        side:SetWidth(CAT_WIDTH)
        side:EnableMouseWheel(true)
        side:SetScript('OnMouseWheel', function(_, delta)
            seek.first = seek.first - delta * 3
            ns.watch_refresh()
        end)
        side.buttons = {}
        seek.side = side
        dash.frame.seek = seek
        local box = dash.frame.search
        box:SetWidth(130)
        box:ClearAllPoints()
        box:SetPoint('LEFT', dash.frame.heads, 'LEFT', 26, 1)
        -- (the star: the player's favorites, as the game's own window has them)
        local star = small_button(box, 20, '')
        star:SetPoint('RIGHT', box, 'LEFT', -4, 0)
        star.icon = star:CreateTexture(nil, 'ARTWORK')
        star.icon:SetTexture([[Interface\Common\FavoritesIcon]])
        star.icon:SetSize(26, 26)
        star.icon:SetPoint('CENTER', 3, -4)
        star:SetScript('OnClick', function()
            box:ClearFocus()
            seek.go(nil, true)
            ns.watch_refresh()
        end)
        star:SetScript('OnEnter', function(self)
            GameTooltip:SetOwner(self, 'ANCHOR_TOPRIGHT')
            GameTooltip:SetText(L.SEARCH_FAVORITES, 1, .82, 0)
            GameTooltip:AddLine(L.SEARCH_FAVORITES_TIP, 1, 1, 1, true)
            GameTooltip:Show()
        end)
        star:SetScript('OnLeave', function()
            GameTooltip:Hide()
        end)
        seek.star = star
        local filter = small_button(box, 50, L.SEARCH_FILTER)
        filter:SetPoint('LEFT', box, 'RIGHT', 6, 0)
        local go = small_button(box, 50, L.SEARCH_GO)
        go:SetPoint('LEFT', filter, 'RIGHT', 6, 0)
        go:SetScript('OnClick', function()
            box:ClearFocus()
            seek.go(box:GetText() or '')
            ns.watch_refresh()
        end)
        seek.filter, seek.button = filter, go

        local panel = CreateFrame('Frame', nil, dash.frame, 'BackdropTemplate')
        panel:SetSize(190, 232)
        panel:SetPoint('TOPLEFT', filter, 'BOTTOMLEFT', 0, -4)
        panel:SetFrameLevel((dash.frame:GetFrameLevel() or 1) + 30)
        panel:SetBackdrop({bgFile = [[Interface\Buttons\WHITE8x8]], edgeFile = [[Interface\Buttons\WHITE8x8]], edgeSize = 1})
        panel:SetBackdropColor(.1, .1, .11, 1)
        panel:SetBackdropBorderColor(0, 0, 0, 1)
        panel:EnableMouse(true)
        panel:Hide()
        seek.panel = panel
        local levels = text(panel, 'GameFontNormal')
        levels:SetPoint('TOPLEFT', 10, -10)
        levels:SetText(L.SEARCH_LEVELS)
        seek.levels = {}
        for i = 1, 2 do
            local level = CreateFrame('EditBox', nil, panel)
            level:SetSize(40, 20)
            level:SetPoint('TOPLEFT', 10 + (i - 1) * 52, -30)
            level:SetFontObject('GameFontHighlight')
            level:SetAutoFocus(false)
            level:SetNumeric(true)
            level:SetMaxLetters(3)
            level:SetJustifyH('CENTER')
            local dark = fill(level, 0, 0, 0, .5)
            dark:SetAllPoints()
            level:SetScript('OnEscapePressed', level.ClearFocus)
            level:SetScript('OnEnterPressed', function(self)
                self:ClearFocus()
                seek.go(box:GetText() or '')
                ns.watch_refresh()
            end)
            seek.levels[i] = level
        end
        seek.levels[1]:SetText(seek.by.min and tostring(seek.by.min) or '')
        seek.levels[2]:SetText(seek.by.max and tostring(seek.by.max) or '')
        box:SetText(seek.words)
        local dash_text = text(panel, nil, 'CENTER')
        dash_text:SetPoint('LEFT', seek.levels[1], 'RIGHT', 0, 0)
        dash_text:SetWidth(12)
        dash_text:SetText('-')
        -- the ticks: {what it says, whether it is on, what a click makes of it}
        local ticks = {
            {L.SEARCH_UNCOLLECTED, function() return seek.by.uncollected == true end, function(on) seek.by.uncollected = on or nil end},
            {L.SEARCH_USABLE, function() return seek.by.usable == true end, function(on) seek.by.usable = on or nil end},
        }
        for quality = 0, 5 do
            ticks[#ticks + 1] = {colored_name(_G['ITEM_QUALITY' .. quality .. '_DESC'] or L['QUALITY_' .. quality], quality, ''),
                function() return seek.by.qualities[quality] ~= false end, function(on) seek.by.qualities[quality] = on end}
        end
        seek.ticks = {}
        local y = 60
        for i, tick in ipairs(ticks) do
            if i == 3 then
                local rarity = text(panel, 'GameFontNormal')
                rarity:SetPoint('TOPLEFT', 10, -(y + 6))
                rarity:SetText(L.SEARCH_QUALITY)
                y = y + 26
            end
            local button = CreateFrame('Button', nil, panel)
            button:SetHeight(18)
            button:SetPoint('TOPLEFT', 10, -y)
            button:SetPoint('TOPRIGHT', -10, -y)
            local edge = fill(button, 1, 1, 1, .15)
            edge:SetSize(12, 12)
            edge:SetPoint('LEFT', 0, 0)
            button.on = fill(button, 1, .82, 0, 1, 'ARTWORK')
            button.on:SetSize(8, 8)
            button.on:SetPoint('CENTER', edge, 'CENTER', 0, 0)
            button.label = text(button)
            button.label:SetPoint('LEFT', 18, 0)
            button.label:SetText(tick[1])
            button:SetScript('OnClick', function(self)
                tick[3](not tick[2]())
                self.on:SetShown(tick[2]())
            end)
            button.on:SetShown(tick[2]())
            button.is_on = tick[2]
            seek.ticks[i] = button
            y = y + 20
        end
        filter:SetScript('OnClick', function()
            panel:SetShown(not panel:IsShown())
        end)
    end

    -- the side drawn for the tab shown: there with the search, gone with any other
    function seek.show(on)
        if not on then
            if seek.side then
                seek.side:Hide()
                seek.panel:Hide()
            end
            return
        end
        if not seek.side then
            build()
        end
        -- (the search kept from the last time is asked once, the first time its tab is seen at the auction house)
        if seek.again and ns.at_house() then
            local favorites = seek.again == 'favorites'
            seek.again = nil
            if not ns.search_results() then
                C_Timer.After(0, function()
                    if dash.view == 'search' and not ns.search_results() then
                        seek.go(nil, favorites)
                        ns.watch_refresh()
                    end
                end)
            end
        end
        local side = seek.side
        seek.star.back:SetColorTexture(1, seek.by.favorites and .82 or 1, seek.by.favorites and 0 or 1, seek.by.favorites and .35 or .1)
        local list = entries()
        local room = max(1, floor(((dash.frame:GetHeight() or HEIGHT) - HEADER - FOOTER - 8) / CAT_ROW))
        seek.first = max(0, min(seek.first, #list - room))
        for i = 1, max(room, #side.buttons) do
            local entry = i <= room and list[seek.first + i]
            local button = side.buttons[i]
            if entry and not button then
                button = CreateFrame('Button', nil, side)
                button:SetHeight(CAT_ROW - 2)
                button:SetPoint('TOPLEFT', 0, -(i - 1) * CAT_ROW)
                button:SetPoint('TOPRIGHT', 0, -(i - 1) * CAT_ROW)
                button.back = fill(button, 1, 1, 1, .06)
                button.back:SetAllPoints()
                local lit = fill(button, 1, 1, 1, .08, 'HIGHLIGHT')
                lit:SetAllPoints()
                button.label = text(button, 'GameFontHighlightSmall')
                button:SetScript('OnClick', function(self)
                    pick(self.entry)
                end)
                side.buttons[i] = button
            end
            if entry then
                button.entry = entry
                button.label:ClearAllPoints()
                button.label:SetPoint('LEFT', 6 + (entry.depth - 1) * 10, 0)
                button.label:SetPoint('RIGHT', -4, 0)
                button.label:SetText((entry.open and HEADING or '') .. entry.name)
                button.back:SetColorTexture(1, 1, 1, entry.open and .14 or .06)
                button:Show()
            elseif button then
                button:Hide()
            end
        end
        side:SetShown(#list > 0)
    end
end

-- (what the window's other files use of this one)
dash.fill_result = fill_result
