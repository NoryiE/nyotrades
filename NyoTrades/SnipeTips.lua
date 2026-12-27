-- Snipe suggestions: items worth putting on the snipe list (Snipes.lua), each with why, for the
-- companion's page (Advisor.lua: a paragraph and a short list at the right, Window\AdvisorTab.lua draws them).
-- Nothing is put on the list here but by the player's click (ns.snipe_tip_add).
--
-- A good snipe (a) sells fast enough to get rid of what a snipe buys: its sales a day (ns.sold_a_day)
-- are SELL_TIMES what a snipe buys at least (SELL_TIMES_LEFT where the figure is Forever AH's, which
-- counts all that leaves the lists, cancelled and run out too, and runs high); (b) is seen now and then
-- under the price suggested (ns.snipe_suggest); (c) is worth it: what one unit leaves at the reference
-- after the cut, less that price, times the units a snipe buys, is WORTH_LEAST at least; and (d) the
-- player's gold pays for AFFORD_LEAST units of it at that price at least (or for all a snipe buys, where
-- that is fewer): the units counted are cut to what the gold pays for.
-- What (b) stands on (both are said where both hold; they compete in the order by how many days of a
-- month they say the item was that cheap, times what a snipe of it leaves):
--   deals  deals NyoTrades itself saw of the item go, read live (Fleeting.lua's samples of the last
--          DEAL_DAYS days whose end was seen): DEALS_LEAST of them on DEAL_DAYS_LEAST different days at
--          least, and how many went within FAST_SECONDS. A sample whose end was not seen is not counted:
--          the player's own purchases end a sample so (Fleeting.lua), and nothing else tells them apart.
--          A deal is units under the reference by Deals.lua's margin after the cut: as cheap as the price
--          suggested, near enough (the samples keep no price).
--   days   the days of the price history (ns.series: the fetcher's day value is the middle of that day's
--          market prices, the addon's own the mean of the day's cheapest listing) at or under the price
--          suggested: HISTORY_HITS of the last HISTORY_DAYS at least, of which HISTORY_KNOWN have a price
--          at least, and no more than HIT_SHARE_MOST of those: an item that is mostly that cheap does not
--          dip, its reference is old or high. So is one whose reference lies over the middle of those
--          days by more than Deals.lua's margin: it is left out whatever else stands for it.
-- A price near the target now is no evidence and is not used. Said besides, never a reason: how often
-- the player resold the item with a profit (Results.lua's lots), and in a row's tooltip when it is
-- cheapest by the time of day (Hours.lua).
-- Left out: an item on the snipe list already (one put there from here this session stays, said as
-- added), without a reference or a price suggested, of a reference Deals.lua would doubt as resting on
-- one price only (its 'one'), whose price now is only asked (Window\GoodsTab.lua's ware.lone: bait or one seller's
-- own), whose deals bought before brought less than they said (Deals.lua's 'missed', ns.ledger_record),
-- and the keys of gear with an ending ("4575:12726": the snipe list takes plain items only).
-- Left out too: an item whose price level is still falling or whose history is too short (or too old,
-- or too cheap) to tell
-- (Level.lua): a dip under the price suggested is no dip there, the price may simply go on down. Where
-- that is what leaves nothing to suggest, the page says so ('level').
-- No item can be hidden by the player yet, so none is left out for that.
-- Which items are looked at: those that turn over most at the house (the fetcher's ns.outlook().trade),
-- those NyoTrades saw deals of, and those the player bought. The cost, never at a drawing: the facts and
-- the cheap gates once per data (in slices over frames where many items are new); then only the items
-- whose samples or purchases changed are judged again; the snipe list, the gold and the readings (once a
-- minute) only redo the last step, which asks the readings of the few best alone.
--
--   ns.snipe_tips()                    {candidates (the best first), full, why when none: 'data' (no prices),
--                                      'listed' (all that would be are on the list), 'level' (those that
--                                      would be have a level still falling or too little history),
--                                      'sales' (no sales figures),
--                                      'few' (few deals seen, and no item's days say anything), 'none',
--                                      'working' (being worked out in slices)}
--   ns.snipe_tips_advice(named, here)  the companion page's words, its list's rows, its tips for the journal
--   ns.snipe_tip_add(key)              the click: on the list at the price suggested, source 'advisor'
--   ns.snipe_tips_hint()               a sentence for the empty Snipes tab, nil without suggestions; by what
--                                      the companion's page last worked out, never anew
local _, ns = ...
local L = ns.L

local format, floor, min, max, ipairs, pairs, type, tonumber, tostring, sort, concat, strmatch = format, floor, min, max, ipairs, pairs, type, tonumber,
    tostring, sort, table.concat, strmatch

-- All estimates, to be tuned by use:
-- items suggested at most
local MOST_TIPS = 4
-- the days Fleeting.lua keeps samples of (its KEEP_DAYS), and the samples it keeps of an item at most
-- (its KEEP_SAMPLES): from that many on, older ones may have gone, and it is said "at least"
local DEAL_DAYS, SAMPLES_KEPT = 30, 12
-- deals seen going of an item for them to count, on so many different days at least (one afternoon of a
-- few auctions listed again and again is no pattern); a deal gone within FAST_SECONDS was "gone in under
-- a minute"
local DEALS_LEAST, DEAL_DAYS_LEAST, FAST_SECONDS = 3, 3, 60
-- the days of the history looked at, of them the days with a price needed, the days at or under the
-- price suggested needed (one alone may be a fluke), and the share of them at most
local HISTORY_DAYS, HISTORY_KNOWN, HISTORY_HITS, HIT_SHARE_MOST = 14, 7, 2, .5
-- the units a snipe buys where the player's own purchases of the item do not say (their middle one)
local TYPICAL_UNITS = 20
-- a day's sales at least this many times what a snipe buys; of Forever AH's count of what leaves the lists
local SELL_TIMES, SELL_TIMES_LEFT = 5, 10
-- units the gold must pay for at least (all a snipe buys, where that is fewer)
local AFFORD_LEAST = 5
-- copper a snipe of those units must leave after the cut
local WORTH_LEAST = 500
-- deals seen at this house in all under which "too few seen yet" is said when nothing is suggested
local FEW_SEEN = 10
-- the share of what the item's deals said that must have come (Deals.lua's MISSED)
local MISSED = .95
local GREEN, GRAY = '|cff40c040', '|cff9d9d9d'
local DAY = 86400

local function plain(key)
    return type(key) == 'string' and strmatch(key, '^%d+$') and key or nil
end

---------------------------------------------------------------------------------------------------
-- the facts of the data, once per data

local facts, facts_for = {}, nil

local function data_key()
    return tostring(ns.house_key and ns.house_key()) .. ':' .. tostring(ns.prices_made and ns.prices_made()) .. ':' .. tostring(ns.prices_alone and ns.prices_alone())
        .. ':' .. ns.vendor_version()
end

-- of the last HISTORY_DAYS of an item's history (today the last): the days at or under limit, the days
-- with a price, the days looked at, and the middle price of the days with one (nil without any)
local function history_of(key, limit)
    local s = ns.series and ns.series(key)
    if not s then
        return 0, 0, 0
    end
    local first = max(1, s.last - HISTORY_DAYS + 1)
    local hits, values = 0, {}
    for i = first, s.last do
        local value = s.values[i]
        if value then
            values[#values + 1] = value
            hits = hits + (value <= limit and 1 or 0)
        end
    end
    sort(values)
    return hits, #values, s.last - first + 1, values[floor((#values + 1) / 2)]
end

-- {ref (as the data's market moves it, Snipes.lua), net, limit (the price suggested), each (what one
-- leaves), sold, by (whose figure: 'f' Forever AH's,
-- 't' TradeSkillMaster's), shaky, stale, hits, known, span}; sold nil where nothing says how much sells.
-- nil without a reference or a price suggested, or where a vendor sells it for that or less (Vendors.lua).
local function fact(key)
    local f = facts[key]
    if f == nil then
        f = false
        -- (by the data alone: what is worked out here is kept for the data, not moved by a reading)
        local ref, net, limit = ns.snipe_value(key, true)
        local sold, by
        if ns.sold_a_day then
            sold, by = ns.sold_a_day(key)
        end
        if limit and net and not ns.vendor_beats(key, limit) then
            -- (base: the data's reference itself, unmoved, for whether it is outdated against the history)
            local base, tsm, both = ns.check_price(key, tonumber(key))
            local hits, known, span, mid = history_of(key, limit)
            f = {ref = ref, net = net, limit = limit, each = net - limit, sold = type(sold) == 'number' and sold or nil, by = by, hits = hits,
                known = known, span = span,
                -- (Deals.lua's 'one': TradeSkillMaster there without what buyers paid, and one price left)
                shaky = tsm and not ((tsm.paid or 0) > 0) and not both or false,
                -- (the data's reference over the middle of the days by more than a deal's margin: old or
                -- high. Not the moved one: a market over it that the level carries is no outdated figure)
                stale = known >= HISTORY_KNOWN and mid and base * 100 > mid * (100 + ns.DEAL_RULES.margin) or false}
        end
        facts[key] = f
    end
    return f or nil
end

---------------------------------------------------------------------------------------------------
-- the candidates

local added = {} -- [key] = true: put on the list from here this session (said as such while it is there)
local clicks = 0 -- moves with a click here
local kept

local function fleeting_house()
    local all = type(NyoTradesDB) == 'table' and NyoTradesDB.fleeting
    local h = type(all) == 'table' and ns.house_key and all[ns.house_key()]
    return type(h) == 'table' and h or nil
end

-- the player's purchases by item ID: {units (of each), won (of those sold whole, with a profit)}
local function own_trades()
    local by = {}
    local v = ns.results_period and ns.results_period(nil)
    for _, lot in ipairs(v and v.lots or {}) do
        if not lot.made and type(lot.id) == 'number' and type(lot.units) == 'number' then
            local its = by[lot.id]
            if not its then
                its = {units = {}, won = 0}
                by[lot.id] = its
            end
            its.units[#its.units + 1] = lot.units
            if lot.left == 0 and lot.used == 0 and not lot.uncertain and (lot.profit or 0) > 0 then
                its.won = its.won + 1
            end
        end
    end
    return by
end

local function middle(list)
    local sorted = {}
    for i, n in ipairs(list) do
        sorted[i] = n
    end
    sort(sorted)
    return sorted[floor((#sorted + 1) / 2)]
end

-- What the items that may be snipes turn on: the data, the samples, the ledger (not the snipe list,
-- the clicks, the gold or the readings: those only the last step, finish, below)
local function input_key()
    return data_key() .. ':' .. (ns.fleeting_version and ns.fleeting_version() or 0) .. ':' .. (ns.ledger_version and ns.ledger_version() or 0)
        .. ':' .. (ns.results_done_version and ns.results_done_version() or 0)
end

-- An item as it may be a snipe at the price suggested, before the snipe list, the gold and the readings
-- (f its facts, samples Fleeting.lua's, mine the player's purchases of it, days whether its days say it
-- dips): what finish needs, or nil. Only arithmetic: the cheap gates.
local function judge(key, f, samples, mine, days)
    local typical = mine and middle(mine.units) or TYPICAL_UNITS
    if f.sold < (f.by == 'f' and SELL_TIMES_LEFT or SELL_TIMES) * typical or f.each * typical < WORTH_LEAST then
        return nil
    end
    -- (the deals seen to go, and on how many different days; one whose end was not seen is not counted)
    local gone, fast, on_days, day_seen = 0, 0, 0, {}
    for _, s in ipairs(samples) do
        if s[3] then
            gone, fast = gone + 1, fast + (s[3] < FAST_SECONDS and 1 or 0)
            local day = floor(s[1] / DAY)
            if not day_seen[day] then
                day_seen[day], on_days = true, on_days + 1
            end
        end
    end
    local deals = gone >= DEALS_LEAST and on_days >= DEAL_DAYS_LEAST
    if not (deals or days) then
        return nil
    end
    return {key = key, net = f.net, target = f.limit, typical = typical, sold = f.sold, by = f.by, deals = deals, n = gone, on_days = on_days,
        at_least = #samples >= SAMPLES_KEPT, fast = fast, days = days, hits = f.hits, known = f.known, span = f.span, won = mine and mine.won or 0,
        -- (the days of a month it was this cheap, by either: the deals' days, or the history's share)
        often = max(deals and on_days or 0, days and f.hits / f.known * DEAL_DAYS or 0)}
end

-- The items looked at, kept once per data and brought up to date item by item: the turnover's items (the
-- fetcher's ns.outlook().trade) always, those with samples, those the player bought and those put on the
-- list from here while they are so. members[key] = {text (its samples' text), typical, won, n (its
-- samples), priced, counted (1 where it has a price suggested, and sales figures too), days, c (judge's,
-- or false)}; ranked: the c's, the best first by what a snipe of typical units leaves times how often
-- (base); totals: the samples, the priced, the counted and the items whose days say something.
local members, ranked, totals = {}, {}, nil
local traded, with_text, with_own = {}, {}, {}
local building -- while the members are first made: ranked is sorted once at the end

local function before(a, b)
    if a.base ~= b.base then
        return a.base > b.base
    end
    return a.key < b.key
end

local function unrank(c)
    for i = 1, #ranked do
        if ranked[i] == c then
            table.remove(ranked, i)
            return
        end
    end
end

local function rank(c)
    if building then
        ranked[#ranked + 1] = c
        return
    end
    local lo, hi = 1, #ranked + 1
    while lo < hi do
        local mid = floor((lo + hi) / 2)
        if before(ranked[mid], c) then
            lo = mid + 1
        else
            hi = mid
        end
    end
    table.insert(ranked, lo, c)
end

-- An item brought up to date (h: the house's samples, own: the player's purchases by ID): judged again only
-- when its samples or the player's purchases of it changed; let go when nothing keeps it looked at.
local function update(key, h, own)
    local text = h and h[key] or false
    local mine = own[tonumber(key)]
    local typical, won = mine and middle(mine.units) or TYPICAL_UNITS, mine and mine.won or 0
    local its = members[key]
    if its and its.text == text and its.typical == typical and its.won == won then
        return
    end
    if its then
        totals.observed, totals.priced, totals.counted = totals.observed - its.n, totals.priced - its.priced, totals.counted - its.counted
        totals.dated = totals.dated - (its.days and 1 or 0)
        totals.leveled = totals.leveled - its.leveled
        if its.c then
            unrank(its.c)
        end
        members[key] = nil
    end
    with_text[key], with_own[key] = text and true or nil, mine and true or nil
    if not (traded[key] or text or mine or added[key]) then
        return
    end
    local f = fact(key)
    local days = f and f.known >= HISTORY_KNOWN and f.hits >= HISTORY_HITS and f.hits <= HIT_SHARE_MOST * f.known or false
    local samples = text and ns.fleeting_samples(key) or {}
    local c = f and f.sold and not f.shaky and not f.stale and judge(key, f, samples, mine, days) or false
    -- (a level still falling, or too little history to tell: left out, and counted for why there are none)
    local level = c and ns.level_of and ns.level_of(key)
    local leveled = level and (level.kind == 'falling' or level.kind == 'short' or level.kind == 'unknown') and 1 or 0
    if leveled > 0 then
        c = false
    end
    if c then
        c.base = (c.net - c.target) * c.typical * c.often
        rank(c)
    end
    its = {text = text, typical = typical, won = won, n = #samples, priced = f and 1 or 0, counted = f and f.sold and 1 or 0, days = days, c = c, leveled = leveled}
    members[key] = its
    totals.observed, totals.priced, totals.counted = totals.observed + its.n, totals.priced + its.priced, totals.counted + its.counted
    totals.dated = totals.dated + (days and 1 or 0)
    totals.leveled = totals.leveled + leveled
end

-- the items that may have changed since: those with samples now or before, those the player bought now or
-- before, those put on the list from here
local function touched(h, own)
    local keys, seen = {}, {}
    local function add(key)
        key = plain(key)
        if key and not seen[key] then
            seen[key], keys[#keys + 1] = true, key
        end
    end
    for key in pairs(h or {}) do
        add(key)
    end
    for key in pairs(with_text) do
        add(key)
    end
    for id in pairs(own) do
        add(tostring(id))
    end
    for key in pairs(with_own) do
        add(key)
    end
    for key in pairs(added) do
        add(key)
    end
    return keys
end

-- The members first made: synchronously where few items are new, else in slices of SLICE items a frame
-- (a house's data: some thousand items, some 0.05 ms each outside the game: a slice of a few ms): meanwhile the page says so,
-- and it is said anew once they are through.
local SLICE = 50
local made, slicing -- made: the members are there for this data; slicing: the list of keys a run works on
local function make(keys, h, own)
    building = true
    for _, key in ipairs(keys) do
        update(key, h, own)
    end
    building = false
    sort(ranked, before)
end

local function slices(keys)
    local function go()
        if slicing ~= keys then
            return
        end
        local h, own = fleeting_house(), own_trades()
        building = true
        local done = 0
        while keys[1] and done < SLICE do
            update(table.remove(keys), h, own)
            done = done + 1
        end
        building = false
        if keys[1] then
            C_Timer.After(0, go)
            return
        end
        sort(ranked, before)
        slicing, made = nil, true
        if ns.learn then
            ns.learn.page_at = nil
        end
        if ns.watch_refresh then
            ns.watch_refresh()
        end
    end
    slicing = keys
    C_Timer.After(0, go)
end

-- the members brought up to date for a version of the inputs (input_key); false while being first made
local function work_out()
    local h, own = fleeting_house(), own_trades()
    if made then
        for _, key in ipairs(touched(h, own)) do
            update(key, h, own)
        end
        return true
    elseif slicing then
        return false
    end
    totals = {observed = 0, priced = 0, counted = 0, dated = 0, leveled = 0}
    local keys, seen = {}, {}
    local outlook = ns.outlook and ns.outlook()
    for _, line in ipairs(outlook and outlook.trade or {}) do
        local key = plain(line.key)
        if key and not seen[key] then
            seen[key], traded[key], keys[#keys + 1] = true, true, key
        end
    end
    for _, key in ipairs(touched(h, own)) do
        if not seen[key] then
            seen[key], keys[#keys + 1] = true, key
        end
    end
    if #keys > SLICE then
        slices(keys)
        return false
    end
    make(keys, h, own)
    made = true
    return true
end

-- An item's score by the gold: what a snipe of it leaves, its units cut to what the gold pays for
-- (AFFORD_LEAST at least), times how often; false where it does not hold. Then its price and units.
local function scored(c, limit, gold)
    local units = limit > 0 and min(c.typical, floor(gold / limit)) or c.typical
    local worth = (c.net - limit) * units
    return units >= min(c.typical, AFFORD_LEAST) and worth >= WORTH_LEAST and worth * c.often or false, units
end

-- The last step, cheap: the price on the list where an item is on it, the gold, and the order by that;
-- only the best few are looked at (pool: none further down can beat them, as the gold only takes away);
-- the readings asked only of those (Window\GoodsTab.lua's ware.lone) and the ledger's record of their deals, until
-- MOST_TIPS are found. Items on the list (not put there from here) that would be suggested count for the
-- reason "all on the list".
local POOL = 16
local function finish(gold)
    local on_list = {}
    for _, s in ipairs(ns.snipe_list()) do
        on_list[s.key] = s.limit
    end
    for key in pairs(added) do
        if not on_list[key] then
            added[key] = nil
        end
    end
    local list, listed, size, at, pool = {}, 0, POOL, 1, {}
    while #list < MOST_TIPS do
        -- (the pool filled: so many scored, and the next one's best cannot beat the least of them; on a tie
        -- the one further down has the later key and loses)
        local least
        while ranked[at] do
            local c = ranked[at]
            local limit = on_list[c.key] or c.target
            if #pool >= size and least and c.base <= least and limit >= c.target then
                break
            end
            local score = scored(c, limit, gold)
            if score then
                pool[#pool + 1] = {c = c, score = score, limit = limit}
                least = least and min(least, score) or score
            end
            at = at + 1
        end
        sort(pool, function(a, b)
            if a.score ~= b.score then
                return a.score > b.score
            end
            return a.c.key < b.c.key
        end)
        for _, p in ipairs(pool) do
            if not p.done and #list < MOST_TIPS then
                p.done = true
                local b = p.c
                local record = ns.ledger_record and ns.ledger_record(tonumber(b.key))
                local ware = ns.ware_of and ns.ware_of(b.key)
                if not (record and record.factor < MISSED or ware and ware.lone) then
                    if on_list[b.key] and not added[b.key] then
                        listed = listed + 1
                    else
                        local c = {}
                        for k, v in pairs(b) do
                            c[k] = v
                        end
                        c.limit = p.limit
                        c.each = b.net - p.limit
                        c.score, c.units = scored(b, p.limit, gold)
                        c.worth, c.added = c.each * c.units, added[b.key] or nil
                        list[#list + 1] = c
                    end
                end
            end
        end
        if not ranked[at] or #list >= MOST_TIPS then
            break
        end
        -- (too many of the pool were left out: look further down)
        local left = {}
        for _, p in ipairs(pool) do
            if not p.done then
                left[#left + 1] = p
            end
        end
        pool, size = left, size * 4
    end
    local why
    if #list == 0 then
        why = not (ns.prices_made() or ns.tsm_here()) and 'data' or listed > 0 and 'listed' or totals.leveled > 0 and 'level'
            or totals.priced > 0 and totals.counted == 0 and 'sales'
            or totals.observed < FEW_SEEN and totals.dated == 0 and 'few' or 'none'
    end
    return {candidates = list, why = why, full = #ns.snipe_list() >= ns.SNIPE_MOST}
end

-- (the snipe list, a click, the gold and the readings move often: only the last step is done again for
-- them, for the readings once a minute)
local pre_for, kept_for
local WORKING = {candidates = {}, why = 'working', full = false}
function ns.snipe_tips()
    local key = data_key()
    if facts_for ~= key then
        facts, facts_for = {}, key
        members, ranked, totals, traded, with_text, with_own, made, slicing = {}, {}, nil, {}, {}, {}, false, nil
        pre_for = nil
    end
    key = input_key()
    local fresh = pre_for ~= key
    if fresh then
        if not work_out() then
            kept = WORKING
            return kept
        end
        pre_for = key
    end
    local last = ns.snipe_version() .. ':' .. clicks .. ':' .. (GetMoney and GetMoney() or 0) .. ':' .. floor((GetTime and GetTime() or 0) / 60)
    if fresh or kept_for ~= last then
        kept, kept_for = finish(GetMoney and GetMoney() or 0), last
    end
    return kept
end

---------------------------------------------------------------------------------------------------
-- the words, the rows, the click

-- an item's sentences ({}: its name is still loading)
local function sentences(c, name)
    local said = {}
    if c.deals then
        -- (what is counted: the deals seen to go, on how many days; "at least" where Fleeting.lua keeps no more)
        said[#said + 1] = format(L.SNT_DEALS, name, DEAL_DAYS, c.on_days, c.at_least and format(L.SNT_AT_LEAST, c.n) or tostring(c.n))
        if c.fast == 1 then
            said[#said + 1] = L.SNT_FAST_ONE
        elseif c.fast > 1 then
            said[#said + 1] = format(L.SNT_FAST, c.fast)
        end
    end
    if c.days then
        local mid = ns.prices_alone() and L.SNT_MID_OWN or L.SNT_MID
        said[#said + 1] = c.known == c.span and format(L.SNT_DAYS, name, c.hits, c.span, mid, ns.money(c.target))
            or format(L.SNT_DAYS_SOME, name, c.hits, c.known, c.span, mid, ns.money(c.target))
    end
    -- (Forever AH's figure is of what leaves the lists, not of what sells: said as such)
    said[#said + 1] = format(c.by == 'f' and L.SNT_LEFT or L.SNT_SOLD, ns.sold_text(c.sold))
    said[#said + 1] = format(L.SNT_EACH, ns.money(c.limit), ns.money(c.each))
    if c.won > 0 then
        said[#said + 1] = c.won == 1 and format(L.SNT_RESOLD_ONE, name) or format(L.SNT_RESOLD, name, c.won)
    end
    if c.added then
        said[#said + 1] = format(L.SNT_ADDED, name)
    end
    return said
end

-- The companion page's paragraph, list rows and tips. named(key): the item's name as the page says it,
-- nil while it loads (Advisor.lua). The rows: a click on the name searches for the item at the auction
-- house (an item put on the list from here: to the Snipes tab), the deed at the right puts it on the list.
function ns.snipe_tips_advice(named, here)
    local tips = ns.snipe_tips()
    local said, rows, noted, loading, open = {}, {}, {}, false, 0
    for _, c in ipairs(tips.candidates) do
        local name = named(c.key)
        if name then
            local words = concat(sentences(c, name), ' ')
            said[#said + 1] = words
            local key, limit = c.key, c.limit
            local plain_name = ns.item_info(key)
            local hours = plain_name and ns.hours_words and ns.hours_words(key, 'buy', plain_name)
            local act = not c.added and not tips.full
            open = open + (c.added and 0 or 1)
            rows[#rows + 1] = {key = key, value = c.added and GRAY .. L.SNT_L_ADDED .. '|r' or tips.full and GREEN .. '+' .. ns.money(c.each) .. '|r'
                or GREEN .. L.SNT_L_ADD .. '|r',
                act = act and {click = function()
                    ns.snipe_tip_add(key)
                end, tip = format(L.SNT_L_ADD_TIP, name, ns.money(limit))} or nil,
                view = c.added and 'snipes' or nil, select = c.added and key or nil, search = not c.added and key or nil,
                away = not c.added and not here or nil, tip = hours and words .. '\n' .. hours or words}
            if not c.added then
                -- (units: the estimate of what a snipe buys, cut to the gold; no advice to buy so many)
                noted[#noted + 1] = {sort = 'snipe', key = key, said = true, units = c.units, price = limit, expect = c.worth, sold = c.sold, by = c.by}
            end
        else
            loading = true
        end
    end
    if tips.full and open > 0 then
        said[#said + 1] = format(L.SNT_FULL, ns.SNIPE_MOST)
    elseif open > 0 then
        said[#said + 1] = format(L.SNT_CLICK, L.SNT_L_TITLE)
    end
    if loading then
        said[#said + 1] = L.ADV_LOADING
    elseif #said == 0 then
        local why = tips.why
        said[1] = why == 'working' and L.SNT_WORKING or L['SNT_NONE' .. (why == 'data' and '_DATA' or why == 'listed' and '_LISTED' or why == 'level' and '_LEVEL' or why == 'sales' and '_SALES' or why == 'few' and '_FEW' or '')]
    end
    return concat(said, ' '), rows, noted
end

-- The click: the item on the list at the price suggested, said in the chat (Snipes.lua), with the source
-- 'advisor'; noted in the journal as a tip of the sort snipeadd. The row then says it is on the list.
-- A suggestion gone since the page was drawn (what it stood on moved): said in the chat, the page anew.
function ns.snipe_tip_add(key)
    local c
    for _, its in ipairs(ns.snipe_tips().candidates) do
        if its.key == key and not its.added then
            c = its
        end
    end
    if not c then
        local name, link = ns.item_info(key)
        ns.say(format(L.SNT_GONE, link or name or tostring(key)))
        if ns.learn then
            ns.learn.page_at = nil
        end
        if ns.watch_refresh then
            ns.watch_refresh()
        end
        return false, 'gone'
    end
    -- (marked first: the page is said anew while the item is put on the list)
    added[key], clicks = true, clicks + 1
    local ok, why = ns.snipe_add_said(key, c.limit, 'advisor')
    if ok then
        if ns.journal_tips then
            ns.journal_tips({{sort = 'snipeadd', key = key, said = true, units = c.units, price = c.limit, expect = c.worth}})
        end
    else
        added[key], clicks = nil, clicks + 1
    end
    return ok, why
end

-- For the empty Snipes tab: that the companion has suggestions not on the list, by what its page last
-- worked out (nil before it was built this session). Nothing is worked out here: the tab draws often.
function ns.snipe_tips_hint()
    local n = 0
    for _, c in ipairs(kept and kept.candidates or {}) do
        n = n + ((c.added or ns.snipe_limit(c.key)) and 0 or 1)
    end
    if n == 0 then
        return nil
    end
    return n == 1 and L.SNT_EMPTY_HINT_ONE or format(L.SNT_EMPTY_HINT, n)
end
