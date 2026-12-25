-- The market's column at the window's right (Frame.lua): the market of one item as NyoTrades' side has
-- it at the auction house (its Window\Detail.lua), from NyoTrades' own data alone: its stored prices,
-- its own readings, its journal, TSM's figures through NyoTrades. Nothing is read at the auction house
-- and nothing asked of the server for it beyond an item's name and look, as the window asks anyway.
--   which item  the recipe's product; a material of it where the player clicked its line in the recipe's
--               column (state.market_item; Detail.lua, ns.material_click). Another recipe, a click on the
--               product's icon or on the head's "< Product" go back to the product.
--   head        its icon and its name in its quality's color, under them grey what it is: the product
--               (and that a material's line shows that material's market), or a material
--   words       the item in a few sentences, as NyoTrades' side says them (its ns.item_parts, item_text):
--               where its price stands and comes from, what that speaks for, one note. Nothing the recipe's
--               column says already (Advice.lua): of the product not how it sells (its sentence and its
--               figure there), not its weekday (the recipe's note says the making's); no sentence the
--               recipe's column has. No "More": item texts stay short.
--   curves      NyoTrades' side's (dash.new_curves, dash.fill_curves): the price over the range of days
--               chosen (dash.range, the same as in NyoTrades' window), its level line, and a second line:
--               for the product what a making costs a unit made, for a material what the player paid for
--               it (NyoTrades' journal); under it the daily inflow and outflow, or what was listed; the
--               hover reads both
--   figures     a few lines, each only where the words do not say its figure already
-- Empty: no recipe chosen, the head alone; a recipe that makes no item, an item bound when picked up, an
-- item NyoTrades has no prices of: one sentence each.
-- The market's words are worked out first, as data (ns.market_data), from the item alone: the recipe's
-- column then leaves out of its note what they say (Advice.lua, through NyoTrades' craft_notes), and the
-- market leaves out a sentence the recipe's column says. Worked out only where the item or NyoTrades' data
-- moved; drawn only where that, the range or the recipe's column's words moved, not at every drawing of
-- the window. Frames are made once; nothing runs each frame but the curves' hover while the mouse is on
-- them (NyoTrades' Chart.lua).
local _, ns = ...
-- (WoW Forever's window alone: on another game this file leaves at once, should a client load it despite
-- its .toc line; Retail\Probe.lua counts such loads)
if not (ns.nt and ns.nt.game and ns.nt.game.id == 'forever') then
    ns.forever_loaded = (ns.forever_loaded or 0) + 1
    return
end
local nt = ns.nt
local L = ns.L
local state = ns.state

local type, pcall, select, tostring, format, ipairs, floor, max, concat = type, pcall, select, tostring, format, ipairs, floor, max, table.concat

local look, dash = nt.window_look, nt.window_dash
local text, fill = dash.text, dash.fill
local GRAY, QUESTION_MARK, RANGES = dash.GRAY, dash.QUESTION_MARK, dash.RANGES
-- (NyoTrades' side's measures: the column is as wide as its side, so its curves are the same)
local WIDTH, GUTTER, BODY_CHART, CHART_HEIGHT, LINE_HEIGHT = dash.DETAIL_WIDTH, dash.GUTTER, dash.BODY_CHART, dash.CHART_HEIGHT, dash.LINE_HEIGHT
-- the head's height, the figure lines at most
local HEAD, FIGURES = 42, 5
-- a small letter's width guessed, for whether the head's second line fits (an estimate)
local LETTER_WIDTH = 5.5
-- the game's bindType of an item bound when picked up (C_Item.GetItemInfo's 14th value)
local BIND_PICKUP = 1
-- (the words leave out what rests on the player's own stock and auctions: the recipe's column counts
-- what is held, and NyoTrades counts it anew only for its own window; the product's also how it sells:
-- the recipe's column says it)
local OMIT_PRODUCT, OMIT_MATERIAL = {sold = true, held = true}, {held = true}
local DAY = 86400

-- whether the game says the item binds when picked up (false where it does not know the item yet)
local function bound(id)
    local get = C_Item and C_Item.GetItemInfo or GetItemInfo
    if type(get) ~= 'function' then
        return false
    end
    local ok, bind = pcall(function()
        return (select(14, get('item:' .. tostring(id))))
    end)
    return ok and bind == BIND_PICKUP
end

-- (the note of the words: the first of the lowest rank, as NyoTrades' item_text picks it)
local function pick(notes)
    local picked
    for _, note in ipairs(notes or {}) do
        if note.text and (not picked or note.rank < picked.rank) then
            picked = note
        end
    end
    return picked
end

-- What the column shows for the recipe chosen (nil: none chosen), worked out from the item and NyoTrades'
-- data alone, kept while neither moves: {sig, none (the recipe makes no item), id, key, product (true: the
-- recipe's product), name, quality, icon, bound, e, series, tsm, ware, parts (the words' parts: situation,
-- verdict, notes), told (what the recipe's column is to leave out of its note: {situation, notes}),
-- second ({value, label}: the curve's second line), day, minute (what the words' time went by: the UTC
-- day, for a weekday; the minute where they say an age, nil where not)}. While the game has not said what
-- the recipe needs and makes (List.lua, .unknown): nothing to say yet ({unknown}).
local kept
-- the time the words go by: the UTC day, and the minute where they say how long ago something was read
local function now_day()
    return floor(nt.now() / DAY)
end
local function now_minute()
    return floor(GetTime() / 60)
end
function ns.market_data(recipe, materials)
    if not recipe then
        return nil
    elseif materials and materials.unknown and not state.market_item then
        return {sig = 'unknown', unknown = true}
    end
    local id = state.market_item or materials and materials.item
    if not id then
        return {sig = 'none', none = true}
    end
    local product = state.market_item == nil
    local key = tostring(id)
    local craft = product and ns.craft_row(recipe.id) or nil
    local name, _, quality, icon = nt.item_info(key)
    -- (what it is worked out from: the item, NyoTrades' prices, its readings and journal, what the column
    -- takes of the recipe's row (a making's cost and units), whether the game has the item's name yet; and
    -- the time its words go by: the day, the minute where they say an age)
    local base = concat({key, tostring(product), tostring(nt.prices_made and nt.prices_made()), tostring(nt.live_version and nt.live_version()),
        tostring(nt.ledger_version and nt.ledger_version()), tostring(craft and craft.cost), tostring(craft and craft.yield), tostring(name)}, '|')
    local day = now_day()
    if kept and kept.base == base and kept.day == day and kept.minute == (kept.minute and now_minute()) then
        return kept
    end
    local data = {base = base, id = id, key = key, product = product, name = name, quality = quality, icon = icon, bound = bound(id), day = day}
    if not data.bound then
        data.e, data.series, data.tsm = nt.price(key), nt.series(key), nt.tsm(id, key)
        data.ware = dash.watched_ware(key)
        local parts = name and nt.item_parts(data.ware, name, product and OMIT_PRODUCT or OMIT_MATERIAL)
        if parts and product then
            -- (the product's own weekday gives way to the recipe's, which its column says: as NyoTrades'
            -- side does for a recipe)
            local week = nt.weekly_words and nt.weekly_words(data.ware)
            for i = #parts.notes, 1, -1 do
                if week and parts.notes[i].text == week then
                    table.remove(parts.notes, i)
                end
            end
        end
        data.parts = parts
        -- (handed to the recipe's column only where the column shows the words: not beside one sentence)
        if parts and product and (data.e or data.series) then
            local note = pick(parts.notes)
            data.told = {situation = parts.situation .. (parts.verdict and ' ' .. parts.verdict or ''), notes = note and {note} or {}}
        end
        -- (the second line: what a making costs a unit made, for the product; what the player paid, for a
        -- material)
        if product and craft and craft.cost and (craft.yield or 0) > 0 then
            data.second = {value = craft.cost / craft.yield, label = L.MARKET_COST}
        elseif not product and data.ware and data.ware.paid then
            data.second = {value = data.ware.paid, label = nt.L.CHART_PAID}
        end
        -- (words that say how long ago the price was read: worked out anew once a minute)
        data.minute = parts and data.ware and data.ware.live and data.ware.live_at and now_minute() or nil
    end
    data.sig = concat({base, day, tostring(data.minute)}, '|')
    kept = data
    return data
end

-- The time the words drawn last went by ({day, minute}; nil: no words of an item drawn, nothing ages),
-- set at every drawing of the column whatever it shows (ns.draw_market), and the minute the look below
-- last said they were past.
local drawn_time, stale_said
-- Whether the time the column's words went by is past (another UTC day, another minute where they say an
-- age): Frame.lua's look once a second, which then draws the window anew. True at most once a minute, so
-- that words which do not move with it cannot have the window drawn each second.
function ns.market_stale()
    if not drawn_time then
        return false
    end
    local minute = now_minute()
    local past = drawn_time.day ~= now_day() or drawn_time.minute ~= nil and drawn_time.minute ~= minute
    if not past or stale_said == minute then
        return false
    end
    stale_said = minute
    return true
end

-- back to the product (the head's button, the product's icon); nothing where it is shown
function ns.market_back()
    if state.market_item then
        state.market_item = nil
        ns.draw()
    end
end

-- the column's part that scrolls moved to an offset, as far as there is more of it than is seen; the
-- bar at the right says where (as NyoTrades' side)
local function scroll_to(m, offset)
    local seen, all = m.scroll:GetHeight() or 0, m.body.tall or 0
    offset = max(0, math.min(offset, all - seen))
    m.scroll:SetVerticalScroll(offset)
    m.thumb:SetShown(seen > 0 and all > seen)
    if seen > 0 and all > seen then
        m.thumb:SetHeight(max(12, seen * seen / all))
        m.thumb:ClearAllPoints()
        m.thumb:SetPoint('TOPRIGHT', m.scroll, 'TOPRIGHT', 5, -offset / all * seen)
    end
end

-- The column, built with the window (Frame.lua): at left and top in the window's body, height high.
function ns.build_market(frame, left, top, height)
    local m = CreateFrame('Frame', nil, frame.body)
    m:SetPoint('TOPLEFT', left, -top)
    m:SetSize(WIDTH, height)
    local back = fill(m, 1, 1, 1, .03)
    back:SetAllPoints()
    -- the head: icon, name, what it is; the way back to the product
    m.icon = m:CreateTexture(nil, 'ARTWORK')
    m.icon:SetSize(20, 20)
    m.icon:SetPoint('TOPLEFT', 6, -6)
    m.icon:SetTexCoord(.08, .92, .08, .92)
    m.title = text(m, 'GameFontNormal')
    m.title:SetPoint('TOPLEFT', 32, -6)
    m.title:SetPoint('RIGHT', m, 'RIGHT', -6, 0)
    -- (the item's tooltip over both: Extras.lua)
    m.icon_hover = ns.item_cover(m, m.icon, 'head')
    m.title_hover = ns.item_cover(m, m.title, 'head', true)
    m.kind = text(m, 'GameFontDisableSmall')
    m.kind:SetPoint('TOPLEFT', 32, -22)
    m.back = look.flat_button(m, 80, 16, L.MARKET_BACK)
    m.back:SetPoint('TOPRIGHT', -6, -20)
    m.back:SetScript('OnClick', ns.market_back)
    local line = fill(m, 1, 1, 1, .08)
    line:SetPoint('TOPLEFT', 0, -(HEAD - 4))
    line:SetPoint('TOPRIGHT', 0, -(HEAD - 4))
    line:SetHeight(1)
    -- one sentence in the place of all below, where there is nothing to show
    m.message = text(m, 'GameFontDisableSmall')
    m.message:SetPoint('TOPLEFT', 8, -(HEAD + 4))
    m.message:SetWidth(WIDTH - 16)
    m.message:SetWordWrap(true)
    -- under the head the part that scrolls, as NyoTrades' side's
    m.scroll = CreateFrame('ScrollFrame', nil, m)
    m.scroll:SetPoint('TOPLEFT', 0, -HEAD)
    m.scroll:SetPoint('BOTTOMRIGHT', 0, 0)
    local body = CreateFrame('Frame', nil, m.scroll)
    body:SetSize(WIDTH - 6, 10)
    m.scroll:SetScrollChild(body)
    m.body = body
    m.thumb = fill(m, 1, 1, 1, .22, 'OVERLAY')
    m.thumb:SetWidth(3)
    m.scroll:EnableMouseWheel(true)
    m.scroll:SetScript('OnMouseWheel', function(_, delta)
        scroll_to(m, (m.scroll:GetVerticalScroll() or 0) - delta * 2 * LINE_HEIGHT)
    end)
    -- the range of days (NyoTrades' dash.range, shared with its window), over the curve at the right
    m.ranges = {}
    for i = #RANGES, 1, -1 do
        local button = CreateFrame('Button', nil, body)
        button:SetSize(34, 16)
        if i == #RANGES then
            button:SetPoint('TOPRIGHT', -8, -4)
            m.range_last = button
        else
            button:SetPoint('RIGHT', m.ranges[i + 1], 'LEFT', -2, 0)
        end
        button.label = text(button, 'GameFontHighlightSmall', 'CENTER')
        button.label:SetAllPoints()
        button.days = RANGES[i]
        -- (our window drawn anew; NyoTrades' own, where it is shown, takes the range at its next drawing:
        -- drawing it from here could ask the auction house for more of a search)
        button:SetScript('OnClick', function(self)
            dash.range = self.days
            ns.draw()
        end)
        m.ranges[i] = button
    end
    m.words = text(body, 'GameFontHighlightSmall')
    m.words:SetPoint('TOPLEFT', 8, -4)
    m.words:SetWidth(WIDTH - 22)
    m.words:SetWordWrap(true)
    m.words:SetJustifyV('TOP')
    m.words:SetSpacing(2)
    dash.new_curves(m, body)
    m.lines = {}
    for i = 1, FIGURES do
        m.lines[i] = {label = text(body, 'GameFontDisable'), value = text(body, nil, 'RIGHT')}
    end
    m.fills = 0
    frame.market = m
end

-- the head's second line for the product, shortened where it would not fit beside nothing (an estimate
-- by its letters)
local function product_line()
    local said = L.MARKET_PRODUCT .. ' \194\183 ' .. L.MARKET_CLICK
    return #said * LETTER_WIDTH <= WIDTH - 40 and said or L.MARKET_PRODUCT
end

-- the hover let go and the curves' tooltip gone (the column empty, the window hidden)
function ns.market_let_go(frame)
    if frame.market then
        dash.let_go(frame.market)
    end
end

-- the column empty but for a sentence (nil: none)
local function only(m, sentence)
    m.scroll:Hide()
    m.thumb:Hide()
    dash.let_go(m)
    m.message:SetText(sentence or '')
    m.message:SetShown(sentence ~= nil)
end

-- The column drawn for what ns.market_data gave (nil: no recipe chosen); said: the words of the recipe's
-- column (Advice.lua), whose sentences the market does not say again. Nothing where neither moved.
function ns.draw_market(frame, data, said)
    local m = frame.market
    said = said or ''
    local drawn = (data and data.sig or 'pick') .. '\0' .. tostring(dash.range) .. '\0' .. said
    -- (what the words shown now went by, for the look once a second: none for the column without them)
    drawn_time = data and data.day and {day = data.day, minute = data.minute} or nil
    if m.drawn == drawn then
        return
    end
    m.drawn, m.fills = drawn, m.fills + 1
    local item = data and not data.none and not data.unknown
    m.icon:SetShown(item and true or false)
    m.back:SetShown(item and not data.product or false)
    m.kind:SetText(not item and '' or data.product and product_line() or L.MARKET_MATERIAL)
    if not item then
        m.title:SetText(L.MARKET)
        ns.hover_item(m.icon_hover, nil)
        ns.hover_item(m.title_hover, nil)
        return only(m, data and data.none and L.MARKET_NO_ITEM or nil)
    end
    m.icon:SetTexture(data.icon or QUESTION_MARK)
    m.title:SetText(dash.colored_name(data.name, data.quality, data.key))
    ns.hover_item(m.icon_hover, data.id)
    ns.hover_item(m.title_hover, data.id)
    local name = data.name or data.key
    if data.bound then
        return only(m, format(L.MARKET_BOUND, name))
    elseif not (data.e or data.series) then
        return only(m, format(L.ADVICE_S_NOPRICE_MATERIAL, name))
    end
    m.message:Hide()
    m.scroll:Show()
    -- the words, without a sentence the recipe's column says
    local function told(sentence)
        return sentence ~= nil and said:find(sentence, 1, true) ~= nil
    end
    local parts, words = data.parts, ''
    if parts then
        local notes = {}
        for _, note in ipairs(parts.notes) do
            if not told(note.text) then
                notes[#notes + 1] = note
            end
        end
        words = nt.item_text({situation = not told(parts.situation) and parts.situation or nil, verdict = not told(parts.verdict) and parts.verdict or nil,
            notes = notes})
    end
    m.words:SetText(words)
    m.words:SetShown(words ~= '')
    for _, button in ipairs(m.ranges) do
        button.label:SetText((button.days == dash.range and '|cffffd100' or GRAY) .. format(nt.L.RANGE, button.days) .. '|r')
    end
    -- the curves, then the box put under the words (nothing they draw depends on where it stands)
    local ware, e, key = data.ware, data.e, data.key
    local below, points = dash.fill_curves(m, key, ware, data.series, data.tsm, data.second)
    m.note:SetText(#points < 2 and nt.L.CHART_COLLECTING or '')
    local words_down = words ~= '' and (tonumber((m.words:GetStringHeight())) or 44) + 10 or 0
    m.range_last:ClearAllPoints()
    m.range_last:SetPoint('TOPRIGHT', -8, -4 - words_down)
    m.box:ClearAllPoints()
    m.box:SetPoint('TOPLEFT', GUTTER, -BODY_CHART - words_down)
    -- the figures, each only where the words do not say it
    local lines = {}
    local function add(label, value)
        if #lines < FIGURES then
            lines[#lines + 1] = {label, value}
        end
    end
    local function in_words(figure)
        return words:find(figure, 1, true) ~= nil
    end
    if ware and ware.price and not in_words(nt.money(ware.price)) then
        add(nt.L.D_NOW, nt.money(ware.price))
    end
    if ware and ware.usual and not in_words(nt.money(floor(ware.usual + .5))) then
        add((ware.moving or ware.on_recent) and nt.L.D_LEVEL_AT or nt.L.D_USUAL, nt.money(floor(ware.usual + .5)))
    end
    if e and e.units then
        add(nt.L.TT_LISTED, nt.count_text(e.units))
    end
    -- (how a product sells, the recipe's column says)
    if not data.product and ware and ware.sold then
        add(nt.L.COL_SOLD, nt.sold_text(ware.sold))
    end
    -- (what comes and goes a day, where no daily curve shows it)
    if ware and ware.flow and not (nt.daily and nt.daily(key)) then
        add(nt.L.D_POSTED, nt.sold_text(ware.flow.posted))
        add(nt.L.D_GONE, nt.sold_text(ware.flow.gone))
    end
    -- (how old the data is, where the words do not say where the price comes from)
    local _, made_at = nt.price_from(ware or {})
    if made_at and not in_words(made_at) then
        add(GRAY .. format(nt.L.MORE_DATA, made_at) .. '|r', '')
    end
    for i, pair in ipairs(m.lines) do
        local y = -(BODY_CHART + words_down + below + CHART_HEIGHT + 28 + (i - 1) * LINE_HEIGHT)
        pair.label:ClearAllPoints()
        pair.label:SetPoint('TOPLEFT', 8, y)
        pair.value:ClearAllPoints()
        pair.value:SetPoint('TOPRIGHT', -8, y)
        pair.label:SetText(lines[i] and lines[i][1] or '')
        pair.value:SetText(lines[i] and lines[i][2] or '')
    end
    -- (as long as what is said in it; another item is read from its top)
    m.body.tall = BODY_CHART + words_down + below + CHART_HEIGHT + 28 + #lines * LINE_HEIGHT + 8
    m.body:SetHeight(m.body.tall)
    if m.scrolled ~= data.sig then
        m.scrolled = data.sig
        m.scroll:SetVerticalScroll(0)
    end
    scroll_to(m, m.scroll:GetVerticalScroll() or 0)
end
