-- The Deals tab's third list, the weekly plan (Weekly.lua): a row an item with a plan, its cheap and its
-- dear weekday, how its cycles went, its middle gain, its price now and what today is for it; and the
-- start page's rows of today's buy and sell days. A row chosen shows the item at the side as a watched
-- one (no buy of its own: the Snipe button and the item's words). (Window\Core.lua says which file of
-- the window holds what.)
local _, ns = ...
local L = ns.L
local dash = ns.window_dash

local floor, min, abs, type, ipairs, sort, format, strlower = floor, min, abs, type, ipairs, sort, format, strlower
-- (the window's parts from its earlier files: Core.lua says which file holds what)
local DAY, QUESTION_MARK, GREEN, GRAY, RED = dash.DAY, dash.QUESTION_MARK, dash.GREEN, dash.GRAY, dash.RED
local item_info, colored_name, price_now, day_text = dash.item_info, dash.colored_name, dash.price_now, dash.day_text

-- the rows of the last drawing, by their item's key: {key, w (ns.weekly), price, buy_in, sell_in, ready}
dash.week_of = {}
-- (the start page: so many rows of each kind at most)
local MOST_TODAY = 2

-- Whether today's buy day of an item is one to act on, as the start page asks it: both sides stand, at
-- least half of its cycles made the margin, their middle gain is over 0, the level is not falling and
-- the price now is at or under the price it is judged against (Level.lua) and under what a vendor asks
-- (Vendors.lua). A cheap day alone is none.
local function buy_ready(key, w, price)
    if not (w.buy and w.sell and (w.cycles or 0) > 0 and w.made * 2 >= w.cycles and (w.gain or 0) > 0) then
        return false
    end
    local level = ns.level_price(key)
    return price ~= nil and level ~= nil and price <= level and ns.level_moving(key) ~= 'falling' and not ns.vendor_beats(key, price)
end

-- what today is for a row: 'buy', 'sell', or the days until its buy day; nil where it has none
local function state_of(r)
    return r.buy_in == 0 and 'buy' or r.sell_in == 0 and 'sell' or r.buy_in
end

-- The list is drawn anew when a day changes while it is shown (the UTC day: what is today; the local
-- one: whether "today" may be said): one timer at a time, to the sooner of the two midnights.
local armed_at
local function arm()
    if not (C_Timer and C_Timer.After) then
        return
    end
    local now, offset = ns.now(), ns.clock_offset()
    local next_utc = (floor(now / DAY) + 1) * DAY
    local next_here = (floor((now + offset) / DAY) + 1) * DAY - offset
    local at = min(next_utc, next_here)
    if armed_at == at then
        return
    end
    armed_at = at
    C_Timer.After(at - now + 1, function()
        if armed_at == at then
            armed_at = nil
            if ns.window_view() == 'deals' and ns.week_list_on() then
                ns.watch_refresh()
            end
        end
    end)
end

-- The plan's rows: today's buy days to act on first (buy_ready), then today's sell days, then by the
-- days until the buy day (those without one last), then the most gain first. Second value why there
-- are none: 'none' (no plans in the data), 'few' (too few weeks yet), 'clear' (enough weeks, no item
-- with a clear pattern), 'unread' (entries none of which this addon reads: a newer companion).
local function week_listed()
    dash.deal_of, dash.week_of = {}, {}
    local keys, rows = {}, {}
    local s = ns.weekly_state()
    if not s then
        return keys, 'none'
    elseif not s.enough then
        return keys, 'few'
    end
    arm()
    for _, key in ipairs(ns.weekly_keys()) do
        local w = ns.weekly(key)
        if w then
            local r = {key = key, w = w, price = (price_now(key)), buy_in = w.buy and ns.weekly_until(w.buy), sell_in = w.sell and ns.weekly_until(w.sell)}
            r.ready = r.buy_in == 0 and buy_ready(key, w, r.price)
            rows[#rows + 1] = r
        end
    end
    local function rank(r)
        return r.ready and 1 or r.sell_in == 0 and 2 or 3
    end
    sort(rows, function(a, b)
        local x, y = rank(a), rank(b)
        if x ~= y then
            return x < y
        end
        x, y = a.buy_in or 99, b.buy_in or 99
        if x ~= y then
            return x < y
        end
        x, y = a.w.gain, b.w.gain
        if x ~= y and x and y then
            return x > y
        elseif (x == nil) ~= (y == nil) then
            return y == nil
        end
        return a.key < b.key
    end)
    for i, r in ipairs(rows) do
        keys[i], dash.week_of[r.key] = r.key, r
    end
    return keys, #keys == 0 and (s.count > 0 and 'unread' or 'clear') or nil
end

-- a row of the plan (its cells, left to right: buy day, sell day, cycles, gain, price now, today)
local function fill_week(row, key)
    local r = dash.week_of[key]
    local w, cells = r.w, row.cells
    local name, link, quality, icon = item_info(key)
    row.key, row.link = key, link
    row.icon:SetTexture(icon or QUESTION_MARK)
    row.chosen:SetShown(key == dash.selected)
    row.plot:Hide()
    row.grade:Hide()
    row.tag:SetText('')
    cells[6]:SetText('')
    cells[7]:SetText(w.buy and ns.weekly_day_text(w.buy, w.cheap) or '')
    cells[1]:SetText(w.sell and ns.weekly_day_text(w.sell, w.dear) or '')
    cells[2]:SetText(w.cycles and w.cycles > 0 and w.made .. '/' .. w.cycles or '')
    cells[3]:SetText(w.gain and (w.gain > 0 and GREEN or w.gain < 0 and RED or '') .. ns.weekly_percent(w.gain) .. '|r' or '')
    cells[4]:SetText(r.price and ns.money(r.price) or GRAY .. '-|r')
    -- (green only for a buy day to act on; another buy day today grey)
    local state = state_of(r)
    local said = ns.weekly_state_word(state)
    cells[5]:SetText(state == 'buy' and (r.ready and GREEN or GRAY) .. said .. '|r' or state == 'sell' and '|cffffd100' .. said .. '|r' or said)
    row.name:SetText(colored_name(name, quality, key))
    row:SetAlpha(1)
    row:Show()
end

-- What a row is ordered by, by its cell (Rows.lua's dash.order: the most first at the first click); nil
-- for a row without that figure. Its buy and sell day: the soonest first, the deeper change first
-- among equals.
local function week_value(cell, key)
    local r = dash.week_of[key]
    local w = r and r.w
    if not w then return nil end
    if cell == 0 then
        local name = item_info(key)
        return name and strlower(name) or nil
    end
    if cell == 7 then return r.buy_in and -r.buy_in * 1000 + abs(w.cheap) or nil end
    if cell == 1 then return r.sell_in and -r.sell_in * 1000 + abs(w.dear) or nil end
    if cell == 2 then return w.cycles and w.cycles > 0 and w.made / w.cycles or nil end
    if cell == 3 then return w.gain end
    if cell == 4 then return r.price end
    if cell == 5 then
        local state = state_of(r)
        return state == 'buy' and (r.ready and 30 or 20) or state == 'sell' and 10 or state and 7 - state or nil
    end
end

-- the line under the list when it is empty
local function week_empty(why)
    local s = ns.weekly_state()
    if why == 'few' and s then
        return format(L.WK_EMPTY_FEW, s.weeks, s.least)
    elseif why == 'clear' and s then
        return format(L.WK_EMPTY_CLEAR, s.weeks)
    elseif why == 'unread' then
        return L.WK_EMPTY_UNREAD
    end
    return L.WK_EMPTY_NONE
end

-- the line at the list's foot: the weeks it rests on and since when, that it promises nothing, and the
-- local time the UTC day changes at
local function week_hint()
    local s = ns.weekly_state()
    if not s then
        return ''
    end
    local clock = format(L.WK_HINT_DAY, ns.weekly_day_change())
    return s.since and s.weeks > 0 and format(L.WK_HINT, s.weeks, day_text(s.since)) .. ' ' .. clock or clock
end

-- The start page's rows (Window\TodayTab.lua, today_list: put): MOST_TODAY at most of each.
-- A buy day: today its cheap weekday and buy_ready, its price not one only asked (lone or unsold,
-- Window\GoodsTab.lua), and the gold buys one. A sell day: the player holds some (bags and auctions, as
-- the goods count them), today its dear weekday, and its level not rising. Where the local weekday is
-- another than the UTC one now, the row says until when the UTC day runs instead of "today".
local function week_today(put)
    local s = ns.weekly_state()
    if not (s and s.enough) then
        return
    end
    local held = {}
    -- (the bank's goods as remembered too: Bank.lua)
    for _, item in ipairs((ns.held_items())) do
        held[item.key] = (held[item.key] or 0) + (item.count or 0) + (item.bank or 0)
    end
    for _, auction in ipairs((ns.own_auctions())) do
        if not auction.sold and auction.key then
            held[auction.key] = (held[auction.key] or 0) + (auction.count or 0)
        end
    end
    local money = GetMoney()
    local buys, sells = {}, {}
    for _, key in ipairs(ns.weekly_keys()) do
        local w = ns.weekly(key)
        if w and w.buy and ns.weekly_until(w.buy) == 0 then
            local price = price_now(key)
            local ware = price and money >= price and buy_ready(key, w, price) and ns.ware_of(key)
            if ware and not (ware.lone or ware.unsold) then
                buys[#buys + 1] = {key = key, w = w, price = price, by = w.gain}
            end
        elseif w and w.sell and ns.weekly_until(w.sell) == 0 and (held[key] or 0) > 0 then
            local lv = ns.level_of(key)
            if not (lv and lv.kind == 'rising') then
                sells[#sells + 1] = {key = key, w = w, price = (price_now(key)), by = w.dear, units = held[key]}
            end
        end
    end
    local function best(a, b)
        if a.by ~= b.by then
            return a.by > b.by
        end
        return a.key < b.key
    end
    sort(buys, best)
    sort(sells, best)
    local clock = ns.weekly_clock()
    local buy_say = not clock.same and format(L.T_WEEK_BUY_UNTIL, clock.ends) or nil
    local sell_say = not clock.same and format(L.T_WEEK_SELL_UNTIL, clock.ends) or nil
    for i = 1, min(#buys, MOST_TODAY) do
        local b = buys[i]
        put({verb = 'T_WEEK_BUY', say = buy_say, item = b.key, note = format(L.T_WEEK_NOTE, ns.weekly_percent(b.w.cheap), b.w.cheap_weeks, b.w.cheap_of),
            value = ns.money(b.price), view = 'deals', select = b.key, list = 'week'})
    end
    for i = 1, min(#sells, MOST_TODAY) do
        local b = sells[i]
        put({verb = 'T_WEEK_SELL', say = sell_say, item = b.key, units = b.units, note = format(L.T_WEEK_NOTE, ns.weekly_percent(b.w.dear), b.w.dear_weeks, b.w.dear_of),
            value = b.price and ns.money(b.price) or nil, view = 'deals', select = b.key, list = 'week'})
    end
end

-- (what the window's other files use of this one)
dash.week_listed, dash.fill_week, dash.week_value = week_listed, fill_week, week_value
dash.week_empty, dash.week_hint, dash.week_today = week_empty, week_hint, week_today
