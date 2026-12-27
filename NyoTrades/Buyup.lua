-- Buying up: the reading of an item's price tiers an experienced trader does. Of what is listed right
-- now (a live reading or a full scan's, Live.lua), from the cheapest up: how far buying still pays, how
-- much of the player's gold that binds, what waits above it, and whether a market reset makes sense.
--
-- The price to sell at starts as the one the deals promise their profit by (Deals.lua, ns.check_price):
-- the lower of the item's usual price and what TradeSkillMaster says buyers paid. The lot is then fitted
-- as a deal's is (Deals.lua, ns.fit_lot, the same code): the units not bought that are listed under the
-- price to sell at, the player's own listings among them, sell first. When they and the units bought
-- are more than sell in BUY_DAYS, the price to sell at goes to just under the cheapest of them, and the
-- lot is fitted again at that price; a lot that no longer makes MARGIN there is none. What the player
-- already holds of the item, listed, in the bags or bought of late and unsold (ns.held_of), counts to
-- what sells in BUY_DAYS first. How much sells a day is ns.sold_a_day's (Window\GoodsTab.lua); without that
-- figure there is no advice here at all, and none without a reading at the auction house (the data
-- alone is too old for it). Nor where the price to sell at is not trusted as the deals trust it: the
-- item's deal is trusted "maybe" at least (the rule trust_maybe), or, for an item that is no deal, two
-- prices to check against agree (ns.check_price) and the price is not only asked (ns.asking_price).
--
--   buy-up  the cheapest tiers so fitted; a few units far under the usual price are bait by the rules
--           bait_share and bait_units, against the usual price as the goods take it (Window\GoodsTab.lua,
--           unbaited): left out, likely gone before the player clicks. Cut to FLIP_GOLD_SHARE of the
--           gold (the deepest tier, or a part of one, that fits: the rest of it is stock ahead, as
--           above); none when what is left makes under LEAST_PROFIT. How long selling takes: the units
--           bought and those ahead of them, at the known rate.
--   wall    from the first tier over the margin line on, while that tier is under the price to sell at
--           (stock at or over it is not ahead of the player's): the units within WALL_NEAR percent over
--           it, when more than sell in WALL_DAYS and the tier that holds most of them is with
--           WALL_SELLERS sellers or fewer (where the reading counts sellers; a full scan counts up to 5
--           a price). Perhaps stock banked by others, waiting for someone to buy out below them.
--   reset   all tiers up to a point bought, and listed again just under the cheapest left (at most
--           RESET_CAP percent over the usual price, and never as far over it as the rule lone_over
--           calls a price only asked). Only when it is sensible: see ns.buyup_reset.
--
-- Every figure here is an estimate, not measured; they may become rules (Rules.lua) once the journal
-- has outcomes to fit them to. What the companion's page says of a buy-up or a reset is noted in the
-- journal as a tip (Advisor.lua, Journal.lua: sorts buyup and reset); nothing here writes to it.
local _, ns = ...
local L = ns.L

local floor, min, max, ipairs, pairs, type, tonumber, strmatch, format, sort, concat = floor, min, max, ipairs, pairs, type, tonumber, strmatch, format, sort, table.concat
local huge = math.huge

local CUT = ns.game.cut -- percent the auction house keeps of a sale (Game.lua)
local BUY_DAYS = 3 -- days of sales a buy-up holds at most: more waits too long, and others list meanwhile
local LEAST_PROFIT = 10000 -- copper: a buy-up that makes less (1g) is not worth the clicks
local FLIP_GOLD_SHARE = .3 -- share of the player's gold a buy-up or a deal binds before it is said
local RESET_GOLD_SHARE = .5 -- share of the gold a reset may bind at most: one that goes wrong must not ruin
local WALL_NEAR = 20 -- percent over the new cheapest price within which units count to a wall
local WALL_DAYS = 2 -- days of sales the units there must be more than to be a wall
local WALL_SELLERS = 3 -- sellers at most of a wall's largest tier: a few who can wait together
local SCAN_SELLERS = 5 -- the most sellers a full scan counts at a price (Scan.lua, MOST_SELLERS)
local RESET_DAYS = 3 -- days of sales a reset may buy at most
local RESET_GAIN = 30 -- percent the new price after the cut must be over the average cost
local RESET_CAP = 50 -- percent over the usual price a reset lists at, at most (the rule lone_over, if lower)
local RESET_LOSS = 10 -- percent of the cost a reset may lose at most, should the price fall back to usual
-- A reset of an item the player can craft for much less is not proposed: crafters undercut such a
-- price at once, and the wall that would hold it does not exist. Percent over the craft cost of one unit.
local CRAFT_OVER = 50
-- The full scan's items are judged SLICE a step, a step a frame: thousands at once would be felt. A
-- walk through them that is over starts again when something was read, WALK_AGAIN seconds after the
-- last began at the soonest (at once for another full scan or other gold).
local SLICE = 150
local WALK_AGAIN = 30
local KEEP = 30 -- seconds what was judged of an item is kept, while its reading is the same

local function net_of(price)
    return floor(price * (100 - CUT) / 100)
end

local function percent(share)
    return max(1, floor(share * 100 + .5))
end

-- the tiers that can be bought: a price and units each; from the first that is no bait (bait_share of
-- the usual price, bait_units together at most). Second value: the bait's units.
local function clean(tiers, usual)
    local list, bait, baiting = {}, 0, true
    for _, tier in ipairs(tiers or {}) do
        local price, units = tier[1], tier[2]
        if type(price) == 'number' and price > 0 and type(units) == 'number' and units > 0 then
            if baiting and price < usual * ns.rule.bait_share / 100 and bait + units <= ns.rule.bait_units then
                bait = bait + units
            else
                baiting = false
                list[#list + 1] = tier
            end
        end
    end
    return list, bait
end

-- A wall in tiers from `start` on (of whose units `left` are there), within WALL_NEAR percent over
-- `base`: {units, price (its cheapest), bulk (the units of its largest tier), sellers (of that tier; nil
-- where the reading does not say), least (true: a full scan's count at its most, so at least that)};
-- nil when there is none. scan: the reading is a full scan's.
function ns.buyup_wall(tiers, start, left, base, sold, scan)
    local first = tiers[start]
    if not first or not sold then
        return
    end
    local limit = base * (100 + WALL_NEAR) / 100
    local units, bulk, bulk_units = 0, nil, 0
    for i = start, #tiers do
        local tier = tiers[i]
        if tier[1] > limit then
            break
        end
        local n = i == start and left or tier[2]
        units = units + n
        if n > bulk_units then
            bulk, bulk_units = tier, n
        end
    end
    if units == 0 or units <= sold * WALL_DAYS then
        return
    end
    local sellers = bulk and (bulk[3] or 0) > 0 and bulk[3] or nil
    if sellers and sellers > WALL_SELLERS then
        return
    end
    return {units = units, price = first[1], bulk = bulk_units, sellers = sellers, least = scan and sellers and sellers >= SCAN_SELLERS or nil}
end

-- The buy-up of tiers ({unit price, units, sellers}, cheapest first) at the price sell, for an item
-- that sells sold a day, fitted to gold (copper); o = {usual (the bait's reference; sell when not
-- given), held (units the player holds of it), own (their own listings, {unit price, units}), scan
-- (the reading is a full scan's)}. {price (to sell at), limit (the dearest unit price bought), units,
-- cost, average, net (one unit after the cut), sell (the price it started from), proceeds, profit, sold, ahead (units others and the
-- player list under the price to sell at), days (to sell the units bought and those ahead at that
-- rate), share (of the gold; nil without gold), shrunk (true: cut to the gold), whole_units,
-- whole_cost (uncut), wall}; nil when there is none.
function ns.buyup_plan(tiers, sell, sold, gold, o)
    o = o or {}
    if not (sell and sell > 0 and sold and sold > 0 and tiers) then
        return
    end
    local most = floor(sold * BUY_DAYS) - (o.held or 0)
    if most < 1 then
        return
    end
    local list = clean(tiers, o.usual or sell)
    local function fit(budget)
        local units, cost, limit, net, ahead, price = ns.fit_lot(list, sell, most, budget, o.own, 1, true)
        if units == 0 or units + ahead > most or units * net - cost < LEAST_PROFIT then
            return
        end
        return {units = units, cost = cost, limit = limit, net = net, ahead = ahead, price = price}
    end
    local plan = fit(huge)
    if not plan then
        return
    end
    gold = gold or 0
    local whole_units, whole_cost = plan.units, plan.cost
    local shrunk = plan.cost > gold * FLIP_GOLD_SHARE
    if shrunk then
        plan = fit(gold * FLIP_GOLD_SHARE)
        if not plan then
            return
        end
    end
    local units, cost, net = plan.units, plan.cost, plan.net
    -- (a wall: from the first tier over the margin line, while it is under the price to sell at)
    local wall
    for i, tier in ipairs(list) do
        if not ns.deal_pays(tier[1], net) then
            if tier[1] < plan.price then
                wall = ns.buyup_wall(list, i, tier[2], tier[1], sold, o.scan)
            end
            break
        end
    end
    return {price = plan.price, sell = sell, limit = plan.limit, units = units, cost = cost, average = floor(cost / units + .5), net = net,
        proceeds = units * net, profit = units * net - cost, sold = sold, ahead = plan.ahead, days = (units + plan.ahead) / sold,
        share = gold > 0 and cost / gold or nil, shrunk = shrunk or nil, whole_units = whole_units, whole_cost = whole_cost, wall = wall}
end

-- A market reset of tiers at the usual price sell, for an item that sells sold a day, with this much
-- gold; o = {trusted (the price is to be trusted), listed (units listed in all), craft (what the player's
-- own recipe makes one unit for; nil when unknown), usual (the bait's reference; sell when not given),
-- scan}. The bait is left out of the units and the cost: it may be gone before the player is there.
-- Proposed only when all of these hold:
--   the price is trusted; the item sells (the rule sells_ok) and the units bought sell in RESET_DAYS;
--   the cost is within RESET_GOLD_SHARE of the gold; the price to list at (just under the cheapest left,
--   RESET_CAP or the rule lone_over over the usual price at most) after the cut is RESET_GAIN over the
--   average cost; no wall within WALL_NEAR over that price; should the price fall back to usual, the
--   loss is RESET_LOSS of the cost at most; and the price is not CRAFT_OVER over the craft cost.
-- Of the points it could be bought up to, the one least bad should the price fall back to usual, then
-- the one that makes most if it holds: {limit (the unit price of the last tier bought), units, cost,
-- average, price (to list at), capped (true: held at the cap), holds (the profit if the price holds),
-- falls (if it falls back to usual; under 0 a loss), share (of the gold), bought (of the units listed),
-- days, bait (units of bait left out)}; nil when none.
function ns.buyup_reset(tiers, sell, sold, gold, o)
    if not (o and o.trusted and tiers and sell and sell > 0 and sold and sold >= ns.rule.sells_ok and gold and gold > 0) then
        return
    end
    local list, bait = clean(tiers, o.usual or sell)
    local cap = floor(sell * (100 + min(RESET_CAP, ns.rule.lone_over)) / 100)
    local back = net_of(sell)
    local units, cost, best = 0, 0, nil
    for k = 1, #list - 1 do
        units, cost = units + list[k][2], cost + list[k][1] * list[k][2]
        -- (deeper only costs more and takes longer)
        if units > sold * RESET_DAYS or cost > gold * RESET_GOLD_SHARE then
            break
        end
        local price = min(list[k + 1][1] - 1, cap)
        local net = net_of(price)
        local holds, falls = units * net - cost, units * back - cost
        if net * 100 * units >= cost * (100 + RESET_GAIN)
            and falls * 100 >= -cost * RESET_LOSS
            and not (o.craft and price * 100 > o.craft * (100 + CRAFT_OVER))
            and not ns.buyup_wall(list, k + 1, list[k + 1][2], price, sold, o.scan)
            and (not best or falls > best.falls or falls == best.falls and holds > best.holds) then
            best = {limit = list[k][1], units = units, cost = cost, average = floor(cost / units + .5), price = price,
                capped = price < list[k + 1][1] - 1 or nil, holds = holds, falls = falls, share = cost / gold,
                bought = units / max(o.listed or units, units), days = units / sold, bait = bait}
        end
    end
    return best
end

-- the share of the player's gold a purchase of this cost binds, in percent, when it is over
-- FLIP_GOLD_SHARE (a deal's note, Window\Detail.lua); nil otherwise
function ns.buyup_binds(cost)
    local gold = GetMoney and GetMoney() or 0
    if gold > 0 and cost and cost > gold * FLIP_GOLD_SHARE then
        return percent(cost / gold)
    end
end

-- The units to stock of an item to sell into its next jump (Flips.lua; the companion's app, fetcher/jumps.py
-- buy_units, the same rule): what FLIP_GOLD_SHARE of the gold buys at the price, at most what sells in
-- BUY_DAYS where that is known (sold a day), less what is held; 0 at least
function ns.stock_units(price, sold, held, gold)
    if not (price and price > 0 and gold and gold > 0) then
        return 0
    end
    local units = floor(FLIP_GOLD_SHARE * gold / price)
    if sold then
        units = min(units, floor(sold * BUY_DAYS))
    end
    return max(0, units - (held or 0))
end

-- that rule's two figures, for its words: the share of the gold in percent, the days of sales
function ns.stock_rule()
    return floor(FLIP_GOLD_SHARE * 100 + .5), BUY_DAYS
end

---------------------------------------------------------------------------------------------------
-- an item

-- what is worked out once and kept a while: the items judged ([key] = {entry or false, reading, at}),
-- the deals by key, the player's craft costs by item
-- (anew too when candidates were found: a full scan's walk makes deals without a reading, Live.lua; or when what
-- a vendor asks is another, Vendors.lua)
local kept, kept_version, kept_gold, kept_till, kept_found = {}, nil, nil, 0, nil
local deal_by, craft_by
local function fresh()
    local version, gold, now = ns.live_version() .. ':' .. ns.vendor_version(), GetMoney and GetMoney() or 0, GetTime()
    local found = ns.live_found and select(2, ns.live_found()) or 0
    if version ~= kept_version or gold ~= kept_gold or now >= kept_till or found ~= kept_found then
        kept, kept_version, kept_gold, kept_till, kept_found = {}, version, gold, now + KEEP, found
        deal_by, craft_by = nil, nil
    end
end

local function deals_by_key()
    if not deal_by then
        deal_by = {}
        -- (the deals as the Deals tab has them: fitted to the gold, or not with that setting off)
        local budget = GetMoney and GetMoney() or 0
        if ns.budget then
            budget = ns.budget()
        end
        for _, deal in ipairs(ns.deals and (ns.deals(budget)) or {}) do
            deal_by[deal.key] = deal
        end
    end
    return deal_by
end

local function craft_costs()
    if not craft_by then
        craft_by = {}
        for _, craft in ipairs(ns.crafts and (ns.crafts()) or {}) do
            local key, yield = craft.item_key, craft.yield
            if type(craft.cost) == 'number' and type(yield) == 'number' and yield > 0 and key then
                local one = craft.cost / yield
                craft_by[key] = craft_by[key] and min(craft_by[key], one) or one
            end
        end
    end
    return craft_by
end

-- What is said of buying up an item now, worked out anew: {key, id, up (ns.buyup_plan), reset
-- (ns.buyup_reset), deal (the item's deal, if it is one), sold (units a day it went by), by (whose figure
-- that is: 'f' Forever AH, 't' TradeSkillMaster; for the journal)}; nil when neither.
local function judge(key, id, reading)
    if not reading or reading.absent or not reading.tiers[1] then
        return
    end
    id = id or tonumber(strmatch(key, '^%d+'))
    local check, _, both = ns.check_price(key, id)
    local sold, by
    if check and ns.sold_a_day then
        sold, by = ns.sold_a_day(key)
    end
    if not sold then
        return
    end
    local sell, gold = floor(check), GetMoney and GetMoney() or 0
    -- (the price trusted as the deals trust it)
    local deal = deals_by_key()[key]
    if deal then
        if not (type(deal.trust) == 'number' and deal.trust >= ns.rule.trust_maybe) then
            return
        end
    elseif not both or (ns.asking_price and ns.asking_price(key, sell)) then
        return
    end
    -- (the bait's reference: the price level, Level.lua; after a fall the cheapest real units are no bait)
    local usual = ns.level_price and ns.level_price(key) or sell
    local own, held = ns.held_of(key, id)
    local up = ns.buyup_plan(reading.tiers, sell, sold, gold, {usual = usual, held = held, own = own, scan = reading.scan})
    local reset = ns.buyup_reset(reading.tiers, sell, sold, gold, {trusted = true, listed = reading.units, craft = craft_costs()[key],
        usual = usual, scan = reading.scan})
    -- (none that buys at what a vendor asks or more, and no reset to a price at which he undercuts it)
    if up and ns.vendor_beats(key, up.limit) then
        up = nil
    end
    if reset and (ns.vendor_beats(key, reset.limit) or ns.vendor_beats(key, reset.price)) then
        reset = nil
    end
    if up or reset then
        return {key = key, id = id, up = up, reset = reset, deal = deal, sold = sold, by = by}
    end
end

-- The same, kept for KEEP seconds while nothing is read, the gold is the same and the item's reading
-- is the one it was judged by.
function ns.buyup(key, id)
    fresh()
    local reading = ns.live(key)
    local had = kept[key]
    if not had or had[2] ~= reading or (reading and reading.at ~= had[3]) then
        had = {judge(key, id, reading) or false, reading, reading and reading.at}
        kept[key] = had
    end
    return had[1] or nil
end

---------------------------------------------------------------------------------------------------
-- in words

-- "12 units", "one unit"
local function units_text(n)
    return n == 1 and L.UNITS_ONE or format(L.UNITS, ns.count_text(n))
end
ns.buyup_units = units_text

-- how long selling takes, as an estimate from the known rate
local function days_text(days)
    if days < 1 then
        return L.BUY_DAYS_UNDER
    end
    local n = floor(days + .5)
    return n == 1 and L.BUY_DAYS_ONE or format(L.BUY_DAYS_N, n)
end

local function wall_words(wall)
    if not wall.sellers then
        return format(L.BUY_WALL_SOME, units_text(wall.units), ns.money(wall.price))
    end
    local sellers = wall.least and format(L.SELLERS_LEAST, wall.sellers) or wall.sellers == 1 and L.SELLERS_ONE or format(L.SELLERS, wall.sellers)
    return format(wall.bulk * 2 > wall.units and L.BUY_WALL_MOST or L.BUY_WALL_LOT, units_text(wall.units), ns.money(wall.price), units_text(wall.bulk), sellers)
end
ns.buyup_wall_words = wall_words

-- The sentences of an entry (ns.buyup): the buy-up, what it brings and how long it takes, what it binds
-- of the gold, a wall; then the reset with its two outcomes and its standing cautions. name: the
-- item's, for the companion's page (nil: said of the item shown).
function ns.buyup_words(entry, name)
    local said = {}
    local up = entry and entry.up
    if up then
        if up.shrunk then
            said[#said + 1] = format(L.BUY_UP_PART, units_text(up.units), ns.money(up.cost), ns.money(up.average),
                units_text(up.whole_units), ns.money(up.whole_cost))
        else
            said[#said + 1] = format(L.BUY_UP, units_text(up.units), ns.money(up.cost), ns.money(up.average))
        end
        -- (listed just under others where they would sell first at the usual price)
        said[#said + 1] = format(up.price < up.sell and L.BUY_UP_GAIN_UNDER or L.BUY_UP_GAIN, ns.money(up.price), ns.money(up.profit))
        if up.ahead > 0 then
            said[#said + 1] = format(L.BUY_UP_DAYS_AHEAD, units_text(up.ahead), ns.sold_text(up.sold), days_text(up.days))
        else
            said[#said + 1] = format(L.BUY_UP_DAYS, ns.sold_text(up.sold), days_text(up.days))
        end
        if up.share then
            said[#said + 1] = format(L.BUY_UP_GOLD, percent(up.share))
        end
        if up.wall then
            said[#said + 1] = wall_words(up.wall)
        end
    end
    local reset = entry and entry.reset
    if reset then
        said[#said + 1] = name and format(L.ADV_RESET, name, units_text(reset.units), ns.money(reset.limit), ns.money(reset.cost),
            ns.money(reset.average), ns.money(reset.price))
            or format(L.RESET, units_text(reset.units), ns.money(reset.limit), ns.money(reset.cost), ns.money(reset.average), ns.money(reset.price))
        if reset.capped then
            said[#said + 1] = format(L.RESET_CAPPED, min(RESET_CAP, ns.rule.lone_over))
        end
        if reset.bait > 0 then
            said[#said + 1] = L.RESET_BAIT
        end
        said[#said + 1] = format(L.RESET_HOLDS, ns.money(reset.holds), days_text(reset.days), percent(reset.share), percent(reset.bought))
        said[#said + 1] = reset.falls >= 0 and format(L.RESET_FALLS_GAIN, ns.money(reset.falls)) or format(L.RESET_FALLS_LOSS, ns.money(-reset.falls))
        said[#said + 1] = L.RESET_CAUTION
    end
    return concat(said, ' ')
end

-- The same for the side's few sentences (ItemText.lua): the reset (else the buy-up) in one sentence
-- with its figures that matter; nil without either.
function ns.buyup_short(entry)
    local reset, up = entry and entry.reset, entry and entry.up
    if reset then
        -- (the risk in the same sentence, a half clause: what is lost should the price fall back to the
        -- usual one, and bait left out; the rest of the caveats under "More")
        local said = format(L.RESET_SHORT, units_text(reset.units), ns.money(reset.cost), ns.money(reset.price), ns.money(reset.holds))
        local extra = ''
        if reset.falls < 0 then
            extra = extra .. format(L.RESET_SHORT_LOSS, ns.money(-reset.falls))
        end
        if reset.bait > 0 then
            extra = extra .. format(L.RESET_SHORT_BAIT, reset.bait)
        end
        return extra ~= '' and (gsub(said, '%.$', '')) .. extra .. '.' or said
    elseif up then
        return format(L.BUY_UP_SHORT, units_text(up.units), ns.money(up.cost), ns.money(up.price), ns.money(up.profit))
    end
end

-- And the rest of it for "More" under them, a line each: the buy-up in its sentences (where the reset
-- took the short one), the reset as a small table (to buy up to, cost, the mean, to list again at, the
-- gain if the price holds and if it falls back, the gold it binds, its share of what is listed), then
-- what it leaves out and its standing caveat. The same figures as ns.buyup_words, nothing worked anew.
function ns.buyup_more(entry)
    local lines = {}
    local reset, up = entry and entry.reset, entry and entry.up
    if up then
        lines[#lines + 1] = ns.buyup_words({up = up})
    end
    if reset then
        lines[#lines + 1] = L.MORE_R_HEAD
        lines[#lines + 1] = format(L.MORE_R_LIMIT, ns.money(reset.limit))
        lines[#lines + 1] = format(L.MORE_R_COST, ns.money(reset.cost), units_text(reset.units))
        lines[#lines + 1] = format(L.MORE_R_AVERAGE, ns.money(reset.average))
        lines[#lines + 1] = format(L.MORE_R_PRICE, ns.money(reset.price))
        lines[#lines + 1] = format(L.MORE_R_GAIN, ns.money(reset.holds), days_text(reset.days))
        lines[#lines + 1] = reset.falls >= 0 and format(L.MORE_R_FALLS_GAIN, ns.money(reset.falls)) or format(L.MORE_R_FALLS_LOSS, ns.money(-reset.falls))
        lines[#lines + 1] = format(L.MORE_R_BINDS, percent(reset.share))
        lines[#lines + 1] = format(L.MORE_R_SHARE, percent(reset.bought))
        local caveat = {}
        if reset.capped then
            caveat[#caveat + 1] = format(L.RESET_CAPPED, min(RESET_CAP, ns.rule.lone_over))
        end
        if reset.bait > 0 then
            caveat[#caveat + 1] = L.RESET_BAIT
        end
        caveat[#caveat + 1] = L.RESET_CAUTION
        lines[#lines + 1] = concat(caveat, ' ')
    end
    return lines
end

---------------------------------------------------------------------------------------------------
-- the candidates: the deals, and what the last full scan read

-- The walk through the scan's items: {version, gold, keys, at, found (keys of those with something to
-- say), began}. The last whole walk's items are used until a new one is through; walks: how many were.
local walking, last_found, walks = nil, {}, 0
local function step(w)
    if w ~= walking then
        return
    end
    local last = min(#w.keys, w.at + SLICE)
    fresh()
    for i = w.at + 1, last do
        local key = w.keys[i]
        if judge(key, nil, ns.live(key)) then
            w.found[#w.found + 1] = key
        end
    end
    w.at = last
    if last < #w.keys then
        C_Timer.After(0, function()
            step(w)
        end)
    else
        w.done, last_found, walks = true, w.found, walks + 1
        if ns.watch_refresh then
            ns.watch_refresh()
        end
    end
end

-- how far the walk is: items judged, of how many, and whether it is through
function ns.buyup_progress()
    if not walking then
        return 0, 0, true
    end
    return walking.at, #walking.keys, walking.done == true
end

-- how many walks through the scan's items are through (the companion's page is said anew after one)
function ns.buyup_walks()
    return walks
end

-- The items worth buying up now, the most profit first: entries of ns.buyup with an `up`; second
-- value the resets, the least bad should the price fall back first. The scan's items are judged in
-- steps (they come once the walk is through).
function ns.buyup_list()
    local version, gold, now = ns.live_version(), GetMoney and GetMoney() or 0, GetTime()
    local keys = ns.live_scan_keys and ns.live_scan_keys() or {}
    local w = walking
    if not w or w.gold ~= gold or w.keys ~= keys or (w.done and w.version ~= version and now - w.began >= WALK_AGAIN) then
        w = {version = version, gold = gold, keys = keys, at = 0, found = {}, began = now}
        walking = w
        if #keys > 0 then
            C_Timer.After(0, function()
                step(w)
            end)
        else
            w.done, last_found = true, {}
        end
    end
    local ups, resets, seen = {}, {}, {}
    local function add(key, id)
        if seen[key] then
            return
        end
        seen[key] = true
        local entry = ns.buyup(key, id)
        if entry then
            ups[#ups + 1] = entry.up and entry or nil
            resets[#resets + 1] = entry.reset and entry or nil
        end
    end
    fresh()
    for key, deal in pairs(deals_by_key()) do
        add(key, deal.id)
    end
    for _, key in ipairs(w.done and w.found or last_found) do
        add(key)
    end
    sort(ups, function(a, b)
        if a.up.profit ~= b.up.profit then
            return a.up.profit > b.up.profit
        end
        return a.key < b.key
    end)
    sort(resets, function(a, b)
        if a.reset.falls ~= b.reset.falls then
            return a.reset.falls > b.reset.falls
        end
        return a.key < b.key
    end)
    return ups, resets
end
