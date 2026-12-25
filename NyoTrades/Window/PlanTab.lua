-- The Deals tab's fourth list, the shopping plan (Plan.lua): a row a lot, in the plan's order, each a
-- deal of the units planned (in dash.deal_of: the side shows it, buys it and journals it as a deal:
-- Window\Trade.lua, Window\DealsTab.lua); the guess till a lot is sold in its own cell; why the list
-- is empty and what the plan comes to under it; and the start page's buy rows. (Window\Core.lua says
-- which file of the window holds what.)
local _, ns = ...
local L = ns.L
local dash = ns.window_dash

local min, format, ipairs = min, format, ipairs
-- (the window's parts from its earlier files: Core.lua says which file holds what)
local GREEN, GRAY, span_text, item_info = dash.GREEN, dash.GRAY, dash.span_text, dash.item_info
local bought_deals, bought_units = dash.bought_deals, dash.bought_units

-- (the start page: so many of the plan's lots at most)
local MOST_TODAY = 3

-- The plan's rows: its lots in its order, by their keys. Second value why there are none (Plan.lua).
local function plan_listed()
    local plan = ns.shopping_plan()
    local keys, before = {}, dash.deal_of
    dash.deal_of = {}
    for i, lot in ipairs(plan.lots) do
        keys[i], dash.deal_of[lot.key] = lot.key, lot
    end
    -- (a lot of single auctions the player is buying, one a click: it stays as it was until it is
    -- bought, as the mass goods' deal does: Window\Rows.lua)
    local buying_now = dash.selected and before[dash.selected]
    if buying_now and not dash.deal_of[dash.selected] and bought_units[dash.selected] and not bought_deals[dash.selected] then
        keys[#keys + 1], dash.deal_of[dash.selected] = dash.selected, buying_now
    end
    return keys, plan.why
end

-- a lot's guess till it is sold: "~3 h", a vendor's "at once", a grey "?" where nothing says
local function plan_time_cell(lot)
    if lot.secs == nil then
        return GRAY .. '?|r'
    elseif lot.secs <= 0 then
        return GREEN .. L.PLAN_AT_ONCE .. '|r'
    end
    return '~' .. span_text(lot.secs)
end

-- the line under the list when it is empty: the deals' own where the data is missing, else the plan's
local function plan_empty(why)
    if why == 'unchecked' then
        return L.DEALS_UNCHECKED
    elseif why == 'nodata' then
        return ns.prices_made() and L.DEALS_NO_DATA or L.DEALS_COLLECT
    elseif why == 'alone' then
        return ns.at_house() and L.DEALS_ALONE_HERE or L.DEALS_ALONE
    end
    return L.PLAN_EMPTY
end

-- The line at the list's foot, as short as it can be said (it is cut at the list's width): the gold the
-- plan is for, its lots and what they cost, their profit after the cut and what is expected of it by
-- the trust, the guess till the gold is back; and where the half an item may take held a lot back,
-- that item (the first, and how many more).
local function plan_hint()
    local plan = ns.shopping_plan()
    local n = #plan.lots
    if n == 0 then
        return ''
    end
    local back = plan.secs and format(L.PLAN_BACK, plan.secs <= 0 and L.PLAN_AT_ONCE or '~' .. span_text(plan.secs)) or L.PLAN_BACK_UNKNOWN
    local said = format(L.PLAN_HINT, ns.money(plan.gold), n == 1 and L.PLAN_LOTS_ONE or format(L.PLAN_LOTS, n), ns.money(plan.cost),
        ns.money(plan.profit), ns.money(plan.expected), back)
    local capped = plan.capped[1]
    if capped then
        local name = item_info(capped.key) or capped.key
        said = said .. '  \194\183  ' .. format(L.PLAN_HALF, #plan.capped > 1 and format(L.PLAN_HALF_MORE, name, #plan.capped - 1) or name)
    end
    return said
end

-- The start page's buy rows (Window\TodayTab.lua, today_list: put): the plan's first MOST_TODAY lots
-- (plan: as the page has it), each with its planned units, cost and profit; a click opens the plan
-- with the item chosen.
local function plan_today(put, plan)
    for i = 1, min(#plan.lots, MOST_TODAY) do
        local lot = plan.lots[i]
        put({verb = 'T_BUY', item = lot.key, units = lot.units, note = format(L.T_BUY_NOTE, ns.money(lot.cost), lot.trust),
            value = GREEN .. '+' .. ns.money(lot.profit) .. '|r', view = 'deals', select = lot.key, list = 'plan'})
    end
end

-- (what the window's other files use of this one)
dash.plan_listed, dash.plan_time_cell, dash.plan_empty, dash.plan_hint = plan_listed, plan_time_cell, plan_empty, plan_hint
dash.plan_today = plan_today
