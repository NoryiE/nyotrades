-- The goods tab: the watch list, a ware's row, and what the player's own goods and the watched
-- items are advised (ware_of, my_wares). (Window\Core.lua says which file of the window holds what.)
local _, ns = ...
local L = ns.L
local dash = ns.window_dash

local floor, ceil, max, type, tonumber, tostring = floor, ceil, max, type, tonumber, tostring
local strmatch, gmatch, format, ipairs, sort, tinsert, tremove = strmatch, gmatch, format, ipairs, sort, tinsert, tremove
-- (the window's parts from its earlier files: Core.lua says which file holds what)
local DAY, CUT, QUESTION_MARK, GREEN, GRAY = dash.DAY, dash.CUT, dash.QUESTION_MARK, dash.GREEN, dash.GRAY
local ORANGE, HEADING, WARE_COLOR, show_view = dash.ORANGE, dash.HEADING, dash.WARE_COLOR, dash.show_view
local item_info, parts, colored_name, price_now = dash.item_info, dash.parts, dash.colored_name, dash.price_now
-- whether this game's gear is judged (Game.lua): where it is not, gear dropped on the window is not added
local GEAR = ns.game.gear

local my_wares, watched_ware
-- what a column of the goods is ordered by, by its cell (fill_ware): nil where the ware has no such figure
local WARE_SORT
do
local ADVICE_RANK, TREND_RANK = {sell = 4, buy = 3, hold = 2, fair = 1}, {up = 3, flat = 2, down = 1}
WARE_SORT = {
    function(ware) return ware.off end,
    function(ware) return ware.sell_at end,
    function(ware) return ware.paid end,
    function(ware) return TREND_RANK[ware.trend] end,
    function(ware) return ADVICE_RANK[ware.verdict] end,
    function(ware) return ware.held and ware.held > 0 and ware.held or nil end,
    function(ware) return ware.price end,
}
end

---------------------------------------------------------------------------------------------------
-- the list

-- Adds an item by its price key and shows it in the watch list (stay: the list shown stays as it is);
-- false when it is on the list already
function ns.watch_add(key, stay)
    for _, known in ipairs(dash.db.watch) do
        if known == key then
            return false
        end
    end
    tinsert(dash.db.watch, key)
    if not stay then
        show_view('watch')
        dash.selected = key
        dash.first_row = 9999 -- (the list's end: what is watched is its second half)
    end
    ns.watch_refresh()
    return true
end

local function remove(key)
    for i, known in ipairs(dash.db.watch) do
        if known == key then
            tremove(dash.db.watch, i)
            break
        end
    end
    if dash.selected == key then
        dash.selected = nil
    end
    ns.watch_refresh()
end

-- An item link as the key to watch: its ending's own when the data has prices under it, else the plain
-- item's (bonus IDs in a link need not be an ending the auction house lists the item under). Without
-- any data the link's own key is kept: nothing says which it is.
local function watch_key(link)
    local key, id = ns.link_key(link)
    if key and ns.prices_made() and not ns.price(key) then
        key = tostring(id)
    end
    return key
end

-- the item on the cursor, dropped on the window
dash.taken_at = nil
local function take_cursor_item()
    local kind, id, link = GetCursorInfo()
    if kind ~= 'item' then
        return false
    end
    dash.taken_at = GetTime()
    local key = type(link) == 'string' and watch_key(link) or (type(id) == 'number' and tostring(id))
    -- (gear without a price in this game: its link gives no key, and its plain ID is not taken in its
    -- place; nothing is added: Prices.lua, ns.unpriced_gear)
    if not GEAR and type(link) == 'string' and not watch_key(link) then
        key = nil
    end
    if key and dash.view == 'snipes' then
        -- (on the Snipes tab: on the snipe list, at the price suggested; Snipes.lua)
        ns.snipe_add_said(key, nil, 'hand')
    elseif key then
        ns.watch_add(key)
    end
    ClearCursor()
    return true
end

-- /nyo add <an item link, an item ID, or a price key>
function ns.watch_add_text(text)
    local key
    if strmatch(text, '^%d[%d:]*$') then
        -- (a key typed by hand: the item, then its bonus IDs in rising order, as the data has them)
        local id, bonus
        for number in gmatch(text, '%d+') do
            if not id then
                id, bonus = tostring(tonumber(number)), {}
            else
                bonus[#bonus + 1] = tonumber(number)
            end
        end
        sort(bonus)
        key = id ~= '0' and (#bonus > 0 and (id .. ':' .. table.concat(bonus, ':')) or id) or nil
    elseif strfind(text, 'item:', 1, true) then
        key = watch_key(text)
    end
    if not key then
        ns.say(L.ADD_USAGE)
        return
    end
    local name = item_info(key)
    ns.say(format(ns.watch_add(key) and L.ADDED or L.ALREADY_ADDED, name or key))
end

-- a row of the player's own goods: how many they have, its price now and against its usual one, what
-- they paid, and what that speaks for
local function fill_ware(row, key, ware)
    local cells = row.cells
    row.plot:Hide()
    row.grade:Hide()
    if ware.head then
        -- (a heading over one of the two lists)
        row.key, row.link = key, nil
        row.icon:SetTexture(nil)
        row.chosen:Hide()
        for i = 1, 7 do
            cells[i]:SetText('')
        end
        row.name:SetText(HEADING .. ware.head .. '|r  ' .. GRAY .. ware.note .. '|r')
        row:SetAlpha(1)
        row:Show()
        return
    end
    local name, link, quality, icon = item_info(key)
    row.key, row.link = key, link
    row.icon:SetTexture(icon or QUESTION_MARK)
    row.chosen:SetShown(key == dash.selected)
    cells[6]:SetText(ware.held > 0 and tostring(ware.held) or '')
    if not ware.price then
        -- (a watched item nothing is known of)
        cells[7]:SetText(GRAY .. L.WATCH_NO_PRICE .. '|r')
        for i = 1, 5 do
            cells[i]:SetText('')
        end
        row.name:SetText(colored_name(name, quality, key))
        row:SetAlpha(1)
        row:Show()
        return
    end
    cells[7]:SetText(ns.money(ware.price))
    cells[1]:SetText(ware.off and (ware.lone and not ware.jump and GRAY or ware.off >= ns.rule.sell_over and GREEN or ware.off <= ns.rule.hold_under and ORANGE or '|cffffffff') .. format('%+d%%', ware.off) .. '|r' or GRAY .. '-|r')
    -- (the price from which it is advised to sell: reached, it is green)
    cells[2]:SetText(ware.sell_at and (ware.price >= ware.sell_at and GREEN or '') .. ns.money(ware.sell_at) .. '|r' or '')
    cells[3]:SetText(ware.paid and ns.money(floor(ware.paid + .5)) or '')
    cells[4]:SetText(ware.trend and (ware.trend == 'up' and GREEN or ware.trend == 'down' and ORANGE or GRAY) .. L['W_TREND_' .. strupper(ware.trend)] .. '|r' or '')
    cells[5]:SetText(ware.verdict and WARE_COLOR[ware.verdict] .. L['W_' .. strupper(ware.verdict)] .. '|r' or '')
    row.name:SetText(colored_name(name, quality, key) .. (ware.note ~= '' and '  ' .. GRAY .. ware.note .. '|r' or ''))
    row:SetAlpha(1)
    row:Show()
end
-- The player's own goods: what they sold most often in the last WARE_DAYS days (Ledger.lua; with
-- WARE_TRADES sales or more, MOST_WARES at most), each with where its price stands and what that
-- speaks for. A rule, not a forecast: over its usual price by the rule sell_over "sell"; under it by the rule buy_under
-- while it sells the rule buy_sold a day and no more is listed than leaves "buy more"; under it by the rule hold_under
-- "hold"; else "fair". The usual price is the data's of the week before, else TradeSkillMaster's market
-- value here, else Forever AH's price over 60 days.
-- {key, price, held (in bags, the bank as remembered and auctions), off (percent against the usual price, nil without one),
-- paid, verdict, note (what else speaks: supply, the cost), lines (for the tooltip)}
do
local WARE_DAYS, WARE_TRADES, MOST_WARES = 30, 1, 12
local KEEP_WARE_LOG = 60
local TREND_SUPPLY, TREND_PRICE, TREND_SIGNS, TREND_AHEAD = 10, 10, 2, 2
-- A price far over the usual one that only a seller or two ask is theirs, not the market's (an item
-- sold seldom, or one a vendor sells for little and somebody lists dear): over the usual price by
-- the rule lone_over while the rule lone_sellers sellers at most list it (where the game does not say how many: the rule lone_units
-- units at most), or over it by the rule lone_far while nothing says how much is listed. No advice to sell
-- rests on such a price.
-- (the figures of all this are rules: Rules.lua)
-- What an item usually goes for: our own week's price, else what TradeSkillMaster or Forever AH has
-- of it; nil when nothing says. The one figure every "against usual" in the window is of.
function ns.usual_price(key)
    local id = parts(key)
    -- (Forever AH has gear with an ending as one item, whatever the ending: its figures are of all of
    -- them together, not of this one)
    local e, tsm, known = ns.price(key), ns.tsm(id, key), not strfind(key, ':', 1, true) and ns.known(id) or nil
    return e and e.usual or tsm and tsm.market or known and known.historical > 0 and known.historical or tsm and tsm.mean or nil
end

-- Whether a price is only asked, not the market's: no advice to sell rests on one, nor a recipe's
-- profit (Crafts.lua). Far over the usual price by the rule lone_over while one or two sellers ask it
-- (the rules lone_sellers, lone_units), or by the rule lone_far while nothing says how much is listed:
-- lone. Or far over it while nothing shows that the item sells at it, unsold (many may list it so: a
-- whole house relisted dear): from the rule lone_over when its sold-a-day figure is under the rule
-- sells_ok; from the rule lone_far when there is no figure at all (gear with an ending, an item no
-- source knows: only data is missing, and between the two rules the advice stays as the price says);
-- and of an item that sells, from the rule lone_far over what buyers paid on average
-- (TradeSkillMaster's region figure, slow: a real rise of a selling item stays one). Without a usual
-- price neither. Third value: that paid figure, where it is what made the price unsold (the words say
-- the item sells, only not at this price).
local function asked(price, usual, sellers, listed_now, sold, tsm)
    local ratio = usual and usual > 0 and price / usual or nil
    if not ratio then
        return false, false
    end
    local far, farthest = ratio >= 1 + ns.rule.lone_over / 100, ratio >= 1 + ns.rule.lone_far / 100
    -- (none listed at all is no seller asking it: Live.lua's reading of an item a full scan did not see)
    local thin = sellers > 0 and sellers <= ns.rule.lone_sellers or sellers == 0 and listed_now ~= nil and listed_now > 0 and listed_now <= ns.rule.lone_units
    local lone = far and thin or farthest and not listed_now
    local unsold, against = false, nil
    if far and not lone then
        if not sold then
            unsold = farthest
        elseif sold < ns.rule.sells_ok then
            unsold = true
        else
            local paid = tsm and tsm.paid
            unsold = type(paid) == 'number' and paid > 0 and price >= paid * (1 + ns.rule.lone_far / 100)
            against = unsold and paid or nil
        end
    end
    return lone, unsold, against
end
-- How much of an item sells a day: Forever AH counts what leaves the lists, cancelled and run out too,
-- which runs high; TradeSkillMaster counts sales. With both, the lower one (the side shows that one).
-- Second value whose figure it is, 'f' Forever AH, 't' TradeSkillMaster, for the journal.
local function sold_of(key, tsm, known)
    local sold = known and not strfind(key, ':', 1, true) and known.sold or nil
    local by = sold and 'f' or nil
    if tsm and tsm.sold and (not sold or tsm.sold < sold) then
        sold, by = tsm.sold, 't'
    end
    return sold, by
end
-- the same of an item by its key alone (Crafts.lua)
function ns.sold_a_day(key)
    local id = parts(key)
    return sold_of(key, ns.tsm(id, key), ns.known(id))
end
-- A few units listed far under what the item goes for are bait, not its price: of what was read live
-- the cheapest that is not, as the price to post at is found; all of it bait, the data's market.
-- Second value, with a reading: whether the price is one of it (false: the data's market).
local function unbaited(price, usual, e, reading)
    if reading and reading.tiers[1] then
        local bait, real = 0, nil
        for _, tier in ipairs(reading.tiers) do
            if tier[1] < usual * ns.rule.bait_share / 100 and bait + tier[2] <= ns.rule.bait_units then
                bait = bait + tier[2]
            else
                real = tier[1]
                break
            end
        end
        return real or e and e.market or price, real ~= nil or not (e and e.market)
    end
    return price
end
-- a price of an item asked only (asked, above), its usual price, whether it is so because nothing
-- shows the item sells at it, and the price as the goods take it (bait left out: unbaited); for the
-- recipes' products (Crafts.lua), so that a recipe and the goods judge one price alike
function ns.asking_price(key, price)
    local id = parts(key)
    -- (the price level, as ware_of takes it: Level.lua)
    local usual = ns.level_price(key)
    local e, tsm = ns.price(key), ns.tsm(id, key)
    local reading = usual and ns.live(key)
    price = unbaited(price, usual, e, reading)
    local sellers, listed_now = 0, e and e.units
    if reading then
        listed_now = reading.units
        for _, tier in ipairs(reading.tiers) do
            sellers = sellers + (tier[3] or 0)
        end
    end
    if reading and reading.absent then
        -- (nobody else lists it, by the full scan: no price is asked, the price given stands)
        return false, usual, false, price
    end
    local lone, unsold = asked(price, usual, sellers, listed_now, (sold_of(key, tsm, ns.known(id))), tsm)
    return lone or unsold, usual, unsold, price
end

local function ware_of(key)
    local id = parts(key)
    local price, live = price_now(key)
    if not price then
        return
    end
    local e, tsm, known, flow = ns.price(key), ns.tsm(id, key), ns.known(id), ns.flow(key)
    -- (judged against the price level, Level.lua: the usual price, or the recent level where the level
    -- is still falling or rising; moving says which)
    local usual, on_recent = ns.level_price(key)
    local level, moving = ns.level_of(key), ns.level_moving(key)
    -- (how much of it sells a day, and whose figure it is: sold_of)
    local sold, sold_by = sold_of(key, tsm, known)
    -- (bait is not the price: unbaited; all of a reading bait, the price is the data's again)
    local reading = usual and ns.live(key)
    local listed_price
    price, listed_price = unbaited(price, usual, e, reading)
    if reading and reading.tiers[1] then
        live = listed_price
    end
    -- (nobody else lists it, by the full scan, Live.lua: no listed price to judge; the usual price stands
    -- for it, and the advice goes no further than that price says, with a note why)
    local gone = ns.live(key)
    local read_at = gone and gone.at
    gone = gone and gone.absent and true or false
    if gone and usual then
        price = floor(usual + .5)
    end
    local ratio = usual and usual > 0 and price / usual or nil
    local sellers, listed_now = 0, e and e.units
    if reading then
        listed_now = reading.units
        for _, tier in ipairs(reading.tiers) do
            sellers = sellers + (tier[3] or 0)
        end
    end
    -- (a price only asked is no chance to sell: asked, above; one that nothing shows to sell is said so)
    local lone, unsold, unsold_paid = false, false, nil
    -- (a jump now (Jumps.lua): the price at several times its level, asked by more than a stray listing,
    -- of an item that sells fast, is one to sell into: the verdict "sell", the price to post at just under
    -- the cheapest listing, and its sentences, the "only asked" ones held back. lone and unsold stay as
    -- asked gives them: what else rests on them (the companion's recipes, the snipe tips, the weekly buy
    -- rows) is not opened by a jump. What buyers paid over the region, where that alone made it unsold,
    -- is named with it: jump.paid)
    local jump = not gone and ns.jump_now and ns.jump_now(key) or nil
    if not gone then
        lone, unsold, unsold_paid = asked(price, usual, sellers, listed_now, sold, tsm)
    end
    if jump then
        jump.paid = unsold and unsold_paid or nil
    end
    lone = lone or unsold
    local grows = flow and flow.posted > max(flow.gone, 1) * (1 + ns.rule.grows / 100) or false
    local shrinks = flow and flow.gone > max(flow.posted, 1) * (1 + ns.rule.shrinks / 100) or false
    -- (without a usual price there is nothing to advise)
    local verdict, notes = ratio and 'fair' or nil, {}
    if jump then
        verdict = 'sell'
        notes[#notes + 1] = format(L.W_JUMP, jump.factor)
    elseif not ratio then
        verdict = nil
    elseif lone then
        notes[#notes + 1] = unsold and L.W_UNSOLD or L.W_LONE
    elseif ratio >= (1 + ns.rule.sell_over / 100) then
        verdict = 'sell'
    elseif ratio <= (1 + ns.rule.buy_under / 100) and (sold or 0) >= ns.rule.buy_sold and not grows and moving ~= 'falling' then
        -- (no "buy more" while the level is still falling: noted below; nor where a vendor sells it for as
        -- little: Vendors.lua)
        verdict = ns.vendor_beats(key, price) and 'fair' or 'buy'
    elseif ratio <= (1 + ns.rule.hold_under / 100) then
        verdict = 'hold'
    end
    if gone then
        notes[#notes + 1] = usual and L.W_ABSENT or L.W_ABSENT_DATA
    end
    if grows or shrinks then
        notes[#notes + 1] = grows and L.W_GROWS or L.W_SHRINKS
    end
    if moving == 'falling' and ratio then
        notes[#notes + 1] = L.W_LEVEL_FALLING
    end
    local paid, net = ns.ledger_paid(id), floor(price * (100 - CUT) / 100)
    if paid and net < paid then
        notes[#notes + 1] = L.W_UNDER_COST
    end
    -- Supply and demand over time, where the fetcher writes more of the item (ns.more): what is listed
    -- against yesterday and a week ago, what leaves against the week before, which of the two is ahead.
    local more = ns.more(key)
    local units = more and more.units
    local function against(back)
        local now, was = units and units[units.n], units and units[units.n - back]
        return now and was and was > 0 and floor((now / was - 1) * 100 + .5) or nil
    end
    local supply_day, supply_week = against(1), against(7)
    local gone_week = flow and more and more.before and more.before.gone > 0 and floor((flow.gone / more.before.gone - 1) * 100 + .5) or nil
    local balance = flow and (flow.gone > max(flow.posted, 1) * (1 + ns.rule.shrinks / 100) and 'demand' or flow.posted > max(flow.gone, 1) * (1 + ns.rule.grows / 100) and 'supply' or 'even') or nil
    -- Where the price tends, by three signs, each for a rise, a fall or neither: what is listed
    -- shrinks or grows by TREND_SUPPLY percent in a week; more leaves than comes or the other way;
    -- the price is TREND_PRICE percent under or over its usual one (it tends back; counted only where a
    -- return is plausible by the level, Level.lua: steady, a dip or a jump, a level shifted and steady
    -- since; while it is still falling (rising) it counts for a fall (a rise); with swings, too little
    -- history or none it is not counted). With TREND_SIGNS
    -- signs known: up or down when they are ahead by TREND_AHEAD, else sideways. An estimate from
    -- the last days, written down with the advice to be held against what came.
    local signs, known_signs, reasons = 0, 0, {}
    local function sign(known_it, up, down, why_up, why_down)
        if known_it then
            known_signs = known_signs + 1
            signs = signs + (up and 1 or down and -1 or 0)
            if up or down then
                reasons[#reasons + 1] = {up and 1 or -1, up and why_up or why_down}
            end
        end
    end
    sign(supply_week, supply_week and supply_week <= -TREND_SUPPLY, supply_week and supply_week >= TREND_SUPPLY, L.T_R_SUPPLY_DOWN, L.T_R_SUPPLY_UP)
    sign(balance, balance == 'demand', balance == 'supply', L.T_R_DEMAND, L.T_R_GLUT)
    local kind = level and level.kind
    if moving then
        sign(ratio, moving == 'rising', moving == 'falling', L.T_R_LEVEL_RISING, L.T_R_LEVEL_FALLING)
    elseif kind == 'steady' or kind == 'dip' or kind == 'jump' or kind == 'lower' or kind == 'higher' then
        sign(ratio, ratio and ratio <= 1 - TREND_PRICE / 100, ratio and ratio >= 1 + TREND_PRICE / 100, L.T_R_CHEAP, L.T_R_DEAR)
    end
    local trend = known_signs >= TREND_SIGNS and (signs >= TREND_AHEAD and 'up' or signs <= -TREND_AHEAD and 'down' or 'flat') or nil
    local trend_why = {}
    for _, reason in ipairs(reasons) do
        if trend and (trend == 'flat' or (reason[1] > 0) == (trend == 'up')) then
            trend_why[#trend_why + 1] = reason[2]
        end
    end
    local lines = {format(L.W_T_NOW, ns.money(price), ns.money(net))}
    lines[#lines + 1] = usual and format(L.W_T_USUAL, ns.money(floor(usual + .5))) or L.W_NO_USUAL
    if paid then
        lines[#lines + 1] = format(L.W_T_PAID, ns.money(floor(paid + .5)))
    end
    if sold then
        lines[#lines + 1] = format(L.W_T_SOLD, floor(sold + .5))
    end
    if flow then
        lines[#lines + 1] = format(L.W_T_FLOW, floor(flow.posted + .5), floor(flow.gone + .5))
    end
    return {key = key, price = price, verdict = verdict, note = table.concat(notes, ', '), lines = lines, held = 0, paid = paid,
        usual = usual, net = net, sold = sold, sold_by = sold_by, flow = flow, grows = grows, shrinks = shrinks, listed = e and e.units,
        sell_at = jump and jump.post or usual and ceil(usual * (1 + ns.rule.sell_over / 100)) or nil, jump = jump, more = more, supply_day = supply_day, supply_week = supply_week,
        gone_week = gone_week, balance = balance, trend = trend, trend_why = table.concat(trend_why, ', '),
        off = ratio and floor((ratio - 1) * 100 + .5) or nil, lone = lone or nil, unsold = unsold or nil, sellers = sellers > 0 and sellers or nil,
        -- (where the price comes from, for the words: read at the auction house (live, with the GetTime of
        -- its reading), else the data's market; none of either for an item nobody else lists (absent);
        -- the data's market beside it; what buyers paid where that made the price unsold)
        live = not gone and live or nil, live_at = not gone and live and read_at or nil, absent = gone or nil,
        market = e and e.market or nil, unsold_paid = unsold_paid, level = level, moving = moving,
        on_recent = on_recent}
end
-- (the companion's page says what the advice is, Advisor.lua)
ns.ware_of = ware_of
-- (what was advised is written down once a day per item, with its price then and where it was said
-- to tend: db.ware_log, lines "day;key;advice;price;trend", for KEEP_WARE_LOG days. So that it can be held against what came later.
-- For development, only with ns.dev (Dev.lua): without it no line is added or let go, and a log already
-- saved stays as it is. The day mark, db.ware_day, is written either way: the companion learns from its
-- keys which items the player trades.)
-- the advice on an item in a word ("sell", "fair", "hold", "buy"; "lone" for a price that is only
-- asked: one seller's own, or one nothing shows the item sells at; "jump" for a jump now), for the journal; nil when there is none. Then the units it sells a day as the advice
-- went by them (ware.sold: what "buy more" and "sells fast / sells / hardly sells" turn on) and whose
-- figure that is ('f' Forever AH, 't' TradeSkillMaster); nil without.
function ns.advice_of(key)
    local ware = ware_of(key)
    if not ware then
        return nil
    end
    -- ("jump" for a jump now, Jumps.lua, before "lone": it may be only asked by asked's rules all the same)
    return ware.jump and 'jump' or ware.lone and 'lone' or ware.verdict, ware.sold, ware.sold and ware.sold_by or nil
end

local function note_ware(ware)
    local today = floor(ns.now() / DAY)
    if type(dash.db.ware_day) ~= 'table' then
        dash.db.ware_day = {}
    end
    if ns.dev and type(dash.db.ware_log) ~= 'table' then
        dash.db.ware_log = {}
    end
    if ware.verdict and dash.db.ware_day[ware.key] ~= today then
        dash.db.ware_day[ware.key] = today
        if not ns.dev then
            return
        end
        tinsert(dash.db.ware_log, format('%d;%s;%s;%d;%s', today, ware.key, ware.jump and 'jump' or ware.verdict, ware.price, ware.trend or ''))
        while dash.db.ware_log[1] and (tonumber(strmatch(tostring(dash.db.ware_log[1]), '^(%d+);')) or 0) < today - KEEP_WARE_LOG do
            tremove(dash.db.ware_log, 1)
        end
    end
end
-- An item in a few sentences, from what a ware says of it (ware_of): where its price stands and how it
-- sells, what its supply does, what a sale would bring the player, and what all that speaks for. Fixed
-- rules over the figures, as the advice itself: nothing here knows what will happen.
local REACH_LONG = 7
-- Where a ware's price comes from, in words ("read at the auction house 4 min ago", "from the data of
-- 14:05"; nil for an item nobody else lists: no price of its own), and when the data was made in words
-- (nil without). For the sentences and the curve's point of the price now.
function ns.price_from(ware)
    local made = ns.prices_made()
    local made_at = made and (date('%Y%m%d', made) == date('%Y%m%d', ns.now()) and date('%H:%M', made) or date(L.DATE_TIME, made))
    if ware.live then
        -- (a reading without its time: not how long ago)
        local age = ware.live_at and max(0, floor(GetTime() - ware.live_at))
        return age and format(L.I_FROM_LIVE, age < 60 and format(L.AGE_SECONDS, age) or ns.age_text(age)) or L.I_FROM_LIVE_ANY, made_at
    elseif not ware.absent then
        return made_at and format(L.I_FROM_DATA, made_at) or L.I_FROM_DATA_ANY, made_at
    end
    return nil, made_at
end
-- The item's sentences in their parts, for the side's few sentences (ItemText.lua): the situation
-- (the price, where it comes from, against usual, how it sells; the data's price as a half clause where
-- it lies clearly apart from one read now), the verdict (else what the price tends to), and the notes
-- by rank (1 a warning: a price only asked; 3 the rest: the trend beside a verdict, how long what is
-- listed lasts, what the player's units bring); the data's time for "More" where the words do not say it.
-- nil without a price. omit (nil: nothing left out): {sold = true} leaves out how it sells, where another
-- place says that already (the recipe's column of NyoTrades Professions, for a recipe's product);
-- {held = true} the notes that rest on what the player holds or has posted (ware.held, which the goods'
-- own reading counts: what a price only asked means for the units held, I_ASKED_*, and what they bring,
-- I_HAVE*), for a place that is about the market alone (NyoTrades Professions' market column).
function ns.item_parts(ware, name, omit)
    if not (ware and ware.price) then
        return nil
    end
    local parts = {notes = {}, more = {}}
    local function note(rank, text, first)
        if text then
            tinsert(parts.notes, first and 1 or #parts.notes + 1, {rank = rank, text = text})
        end
    end
    -- (the price judged, in money with where it comes from, and the usual one: so that it can be held
    -- against the curve; an item nobody else lists has no price of its own, only the usual one)
    local from, made_at = ns.price_from(ware)
    local first, after = nil, ''
    -- (where the level is not simply steady (Level.lua) what it says replaces "so much under the usual
    -- price": one sentence after the price; a short history says nothing of its own)
    local level_said = ware.off and from and ns.level_sentence(ware.level)
    if level_said then
        first = format(L.I_AT, name, ns.money(ware.price), from)
    elseif not ware.off and from then
        -- (no usual price: the price all the same, and that none is known after how it sells)
        first, after = format(L.I_AT, name, ns.money(ware.price), from), L.I_NO_USUAL
    elseif not ware.off then
        first = format(L.I_UNKNOWN, name)
    elseif not from then
        first = ware.off >= 5 and format(L.I_OVER, name, ware.off) or ware.off <= -5 and format(L.I_UNDER, name, -ware.off) or format(L.I_NEAR, name)
    else
        local price, usual = ns.money(ware.price), ns.money(floor(ware.usual + .5))
        first = ware.off >= 5 and format(L.I_OVER_AT, name, price, from, ware.off, usual)
            or ware.off <= -5 and format(L.I_UNDER_AT, name, price, from, -ware.off, usual)
            -- (the same figure twice is said once)
            or price == usual and format(L.I_SAME_AT, name, price, from) or format(L.I_NEAR_AT, name, price, from, usual)
    end
    if ware.sold and not (omit and omit.sold) then
        first = first .. (ware.sold >= ns.rule.sells_fast and L.I_SELLS_FAST or ware.sold >= ns.rule.sells_ok and L.I_SELLS_OK or L.I_SELLS_SLOW)
    end
    -- (a price read now further than NOW_APART percent from the data's last market: the data's price and
    -- its time as a half clause; else the data's time under "More" where the words do not say it. A local
    -- of this function: the window's main chunk has no room for more.)
    local NOW_APART = 25
    local apart = ware.live and ware.market and ware.market > 0 and abs(ware.price - ware.market) * 100 > NOW_APART * ware.market
    parts.situation = first .. (apart and format(L.I_APART, made_at or '?', ns.money(ware.market)) or '') .. after .. '.'
        .. (level_said and ' ' .. level_said or '')
    -- (its newest price jump that is over, and how often it jumped: a chance, first among the chances;
    -- Jumps.lua)
    note(2, ns.jump_words and ns.jump_words(ware.key))
    -- (what the item's earlier dips did: a chance, the one note or under "More")
    note(2, ns.level_dips(ware.level))
    -- (its cheap or dear weekday, where that bears on today: a chance, Weekly.lua)
    note(2, ns.weekly_words(ware))
    if ware.live and made_at and not apart then
        parts.more[#parts.more + 1] = format(L.MORE_DATA, made_at)
    end
    -- (not in a jump now: its verdict says what to do, Jumps.lua)
    if ware.lone and not ware.jump then
        -- (an item that sells, only not at this price, is said to sell: the first sentence says so too)
        local sells = ware.sold and ware.sold >= ns.rule.sells_ok
        note(1, ware.unsold and (sells and (ware.unsold_paid and format(L.I_UNSOLD_PAID, ns.money(floor(ware.unsold_paid + .5))) or L.I_UNSOLD_SELLS) or L.I_UNSOLD)
            or ware.sellers == 1 and L.I_LONE_ONE or L.I_LONE)
    end
    -- (where the price tends to: the second sentence where there is no verdict, else a note)
    local tends = ware.trend and L['I_TREND_' .. strupper(ware.trend)] .. (ware.trend_why ~= '' and ' (' .. ware.trend_why .. ').' or '.')
        or ware.grows and L.I_GROWS or ware.shrinks and L.I_SHRINKS or nil
    local reach = ware.flow and ware.listed and ware.flow.gone > 0 and ware.listed / ware.flow.gone
    if reach and reach >= REACH_LONG then
        note(3, format(L.I_REACH_LONG, floor(reach + .5)))
    end
    -- (a price only asked: the Sell tab starts at it all the same (post_price: just under it, lifted to
    -- what the units cost); that it likely sells slowly there, and what the units in the bags bring
    -- posted near the usual price instead (ns.usual_post, the button "usual"): the figures the box and
    -- the button give. Not recommended where that would be a loss against what the units cost: said so.)
    local held = not (omit and omit.held) and ware.held or 0
    if held > 0 and ware.lone and not ware.jump and ware.sell_at and ware.usual then
        local id = tonumber(strmatch(ware.key, '^%d+'))
        -- (the bags' units and the bank's, as ware.held counts them: Bank.lua)
        local carried = dash.bag_of[ware.key]
        local count = carried and carried.count + (carried.bank or 0)
        if not count then
            count = 0
            for _, item in ipairs((ns.held_items())) do
                count = count + (item.key == ware.key and item.count + item.bank or 0)
            end
        end
        local reading = ns.live(ware.key)
        local tiers = reading and reading.tiers
        local post = count > 0 and ns.post_price and ns.post_price({key = ware.key, id = id, count = count, ware = ware}, tiers)
        local at = ns.usual_post(ware, tiers and ns.sell_lowest(ware.key, tiers, id) or nil)
        if post and at and at < post then
            local paid = ns.held_cost(id, count, 'bags')
            paid = paid and ceil(paid)
            local net = floor(at * (100 - CUT) / 100)
            local usual = ns.money(floor(ware.usual + .5))
            if paid and net < paid then
                local lost = ns.money(count * (paid - net))
                -- (said before that the price is only asked: it says so too, and what to do about it)
                note(1, count == 1 and format(L.I_ASKED_LOSS_ONE, ns.money(post), usual, ns.money(at), lost)
                    or format(L.I_ASKED_LOSS, ns.money(post), usual, ns.money(at), count, lost), true)
            else
                note(1, count == 1 and format(L.I_ASKED_USUAL_ONE, ns.money(post), usual, ns.money(at), ns.money(net))
                    or format(L.I_ASKED_USUAL, ns.money(post), usual, ns.money(at), count, ns.money(count * net)), true)
            end
        end
    end
    if held > 0 and (not ware.lone or ware.jump) then
        local paid = ware.paid and floor(ware.paid + .5)
        -- (in a jump now at the price to post at, one price with the verdict; ware.net, the sums', stays)
        local net = ware.jump and floor(ware.jump.post * (100 - CUT) / 100) or ware.net
        note(3, not paid and format(L.I_HAVE, ware.held, ns.money(net))
            or net >= paid and format(L.I_HAVE_GAIN, ware.held, ns.money(net - paid))
            or format(L.I_HAVE_LOSS, ware.held, ns.money(paid - net)))
    end
    -- (a vendor asks less than the cheapest listed here: the first of the warnings; Vendors.lua)
    local id = not ware.absent and tonumber(ware.key)
    if id then
        local asks, limited = ns.vendor_buy(id)
        local lowest = asks and (price_now(ware.key))
        if lowest and lowest > asks then
            note(1, format(limited and L.I_VENDOR_LIMITED or L.I_VENDOR, ns.money(max(1, asks))), true)
        end
    end
    if ware.outlook then
        -- (a deal looked at to buy: what the advice means for buying it; ns.deal_outlook)
        parts.verdict = L['I_SAY_DEAL_' .. strupper(ware.outlook)]
    elseif ware.jump then
        -- (a jump now: sell into it, just under the cheapest listing, for a short time; Jumps.lua)
        -- (and where only what buyers paid over the region spoke against it: that figure, once)
        local paid = ware.jump.paid
        parts.verdict = format(L.I_SAY_JUMP, ns.money(ware.jump.post)) .. (paid and ' ' .. format(L.I_JUMP_PAID, ns.money(floor(paid + .5))) or '')
    elseif ware.verdict == 'hold' and ware.moving == 'falling' then
        -- (no "hold until it recovers" while the level still falls: only what the figures say)
        parts.verdict = L.I_SAY_HOLD_FALLING
    elseif ware.verdict and ware.verdict ~= 'fair' then
        parts.verdict = L['I_SAY_' .. strupper(ware.verdict)]
    end
    if parts.verdict then
        -- (beside a verdict the trend is its reason: the first of the rest)
        note(3, tends, true)
    else
        parts.verdict = tends
    end
    return parts
end
-- the item's few sentences alone (the side adds what its tab has to say: fill_detail)
function ns.item_words(ware, name)
    local parts = ns.item_parts(ware, name)
    return parts and (ns.item_text(parts)) or ''
end
-- (how many the player has of each item, in bags, bank and auctions, as my_wares last counted them)
local count_of = {}
-- One of the player's own goods whose advice is another than when it was last looked at (db.ware_last)
-- and is now to sell or to buy more is said in the chat; not with that setting off (db.ware_say), and
-- not before the game knows the item's name. The same advice for an item is said once a day at most
-- (db.ware_told): a price read live comes and goes, and the advice may go back and forth with it.
local function say_ware(ware)
    local name, link = item_info(ware.key)
    if not (name and ware.verdict) then
        return
    end
    if type(dash.db.ware_last) ~= 'table' then
        dash.db.ware_last = {}
    end
    if dash.db.ware_last[ware.key] ~= ware.verdict then
        dash.db.ware_last[ware.key] = ware.verdict
        local told = floor(ns.now() / DAY) .. ware.verdict
        if type(dash.db.ware_told) ~= 'table' then
            dash.db.ware_told = {}
        end
        if dash.db.ware_say ~= false and (ware.verdict == 'sell' or ware.verdict == 'buy') and dash.db.ware_told[ware.key] ~= told then
            dash.db.ware_told[ware.key] = told
            ns.say(format(L['W_SAY_' .. strupper(ware.verdict)], link or name, ware.off < 0 and -ware.off or ware.off))
        end
    end
end
-- a watched item as one of the goods: with a price what ware_of says of it, without one its key alone
function watched_ware(key)
    local ware = ware_of(key) or {key = key}
    ware.held = count_of[key] or 0
    return ware
end
function my_wares()
    -- (which item a name is: a sale's mail has only the name, the bags and auctions say the item)
    if type(dash.db.names) ~= 'table' then
        dash.db.names = {}
    end
    count_of = {}
    local names, wares, seen = dash.db.names, {}, {}
    local hidden = type(dash.db.ware_hidden) == 'table' and dash.db.ware_hidden or {}
    local function have(key, count)
        count_of[key] = (count_of[key] or 0) + (count or 0)
        local name = item_info(key)
        if name then
            names[name] = key
        end
    end
    for _, auction in ipairs((ns.own_auctions())) do
        if not auction.sold and auction.key then
            have(auction.key, auction.count)
        end
    end
    -- (and the bank's as remembered: Bank.lua)
    for _, item in ipairs((ns.held_items())) do
        have(item.key, item.count + item.bank)
    end
    for _, row in ipairs(ns.ledger_frequent(WARE_DAYS)) do
        if #wares >= MOST_WARES or row.trades < WARE_TRADES then
            break
        end
        local key = row.id and tostring(row.id) or names[row.name]
        local ware = key and not seen[key] and not hidden[key] and ware_of(key)
        if ware then
            seen[key], ware.held, ware.own = true, count_of[key] or 0, true
            note_ware(ware)
            say_ware(ware)
            wares[#wares + 1] = ware
        end
    end
    return wares
end
end

-- (what the window's other files use of this one)
dash.my_wares, dash.watched_ware, dash.WARE_SORT, dash.remove = my_wares, watched_ware, WARE_SORT, remove
dash.watch_key, dash.take_cursor_item, dash.fill_ware = watch_key, take_cursor_item, fill_ware
