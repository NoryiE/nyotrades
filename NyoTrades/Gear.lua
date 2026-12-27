-- Gear: the second list of the Deals tab, armor and weapons ("Ausrüstung"), with rules of its own. The
-- mass goods' list (Deals.lua) never shows gear, this one never shows anything else.
--
-- Why a list of its own: gear exists in countless variants ("4575:12726": the item and the bonus IDs of
-- its ending), a piece sells about once a day or less, and its prices are a handful of listings. The mass
-- goods' rules (high turnover, compared with the usual price) never let it through. So:
--
--   which items      ns.deal_kind(key, id): armor and weapons by the game's item class
--                    (C_Item.GetItemInfoInstant's sixth value, Enum.ItemClass Weapon 2, Armor 4: the
--                    client's own table, there without the item cached). Where the game does not say
--                    (an item it does not know at all): a key with bonus IDs is gear, a plain key is not.
--   quality          poor and common never; uncommon, rare and epic (and better, as epic) each with
--                    their own floor of sales a day and margin (RULES.quality). Unknown quality (the item
--                    not cached yet): no deal until it is (the game is asked to load it).
--   sales a day      what leaves the lists a day by the fetcher (ns.flow, per key, so per ending) times
--                    SELL_SHARE, the share of that which sells (Deals.lua's NO_SHARE: TSM has nothing of an
--                    ending). Not known: no deal (a vendor deal needs none). What leaves the lists is
--                    sold, cancelled or run out, and nothing in them says which; where the program followed
--                    the key's own auctions (Lives.lua) and RANOUT_LEAST or more of them probably ran out
--                    unsold, the share is no more than that of those ends it found probably bought.
--   only asked       such a key (RANOUT_LEAST or more probably ran out unsold) of which nothing was found
--                    bought (its variants' pooled sales do not stand in: an ending nobody took is its
--                    own market), or of which no sale price counts ((d) below) while its runs out have
--                    a ceiling: its prices are only asked, a piece relisted over and over looks like a
--                    market and is none. No resale deal (a vendor deal all the same).
--   resale           the most cautious of (a) the price a deal is checked against (Deals.lua,
--                    ns.check_price: the usual price of the key), (b) the middle of the key's daily prices
--                    of the last HISTORY_DAYS days (the data's market of a day: for gear its cheapest
--                    listing), (c) just under the next listing once the deal's units are bought, and
--                    (d) the middle of the key's probable sales the program saw (Lives.lua,
--                    ns.gear_learned: where their trust is medium or firm; for a key without its own,
--                    its item ID's variants pooled). (c) far over the history (the rule lone_over,
--                    Rules.lua: as a price only asked is told) is a wish and no reference. Without (a)
--                    or (b) the data is too thin: no deal. Where auctions of the key repeatedly ran out
--                    unsold from a price on (trust medium or firm), the resale stays under it. Where (d)
--                    or that ceiling made the resale, its verdict says so; the findings' words go
--                    under "More". While the findings cover fewer than 3 days they are not used.
--   margin           every unit must make the quality's margin between its price and the resale after
--                    the cut AND after the deposits expected; the deal then MIN_PROFIT at least.
--   deposits         a posting of POSTING_HOURS: what NyoTrades saw the game ask for that item's posting of
--                    those hours (Sell.lua keeps it by name, NyoTradesDB.deposits), else DEPOSIT_SHARE of
--                    what a vendor pays (Trade Prince saw 60% for 24 hours on five items on Forever, core/
--                    deposits.lua, 2026-11-24; the game itself says a deposit only for an item in the bags),
--                    and DEPOSIT_LEAST where no vendor price is known (never none), times the postings
--                    expected: one per POSTING_HOURS of the expected wait's longer end. (The deposit of the
--                    posting that sells comes back: counting it too is the cautious side.)
--   expected wait    the units listed at or under the resale (the player's own among them) and the deal's
--                    own, at the sales a day: from (ahead + 1) / sold to (ahead + units) / sold * SPREAD
--                    days. Past WAIT_MOST days (by (ahead + units) / sold) no deal.
--   trust            0 to 100 on the deals' scale (Rules.lua trust_good, trust_maybe): days of history,
--                    sales a day against the quality's floor, how close the reference candidates are, and
--                    whether it stands on a reading now or on the data; by the data alone never a good one
--                    (under trust_good).
--   unproven         a resale nobody was found paying. It is paid where a sale price counts ((d), the
--                    key's own or its variants' pooled: the resale is then at or under it), or where
--                    sales of the key itself, however few, have their middle at or over it. (Its
--                    variants' sales that do not count do not stand in.) Unproven, the price is only
--                    asked so far: never a good one (under trust_good); the deal stays in the list and
--                    says so (deal.unproven, the risk word 'unproven').
--   vendor deals     units listed under what a vendor pays for the piece go to the vendor: no cut, no wait.
--                    What a vendor pays: by the link of the very listing read (its level and ending in it,
--                    kept with the reading: Search.lua), else by the data key's link, an estimate for the
--                    piece listed (GetItemInfo's sell price; none: none). Both read (the listing live, the
--                    vendor price by its link): trust 100, a sure profit, and first in the list. Else each
--                    unit VENDOR_MARGIN under the vendor price, the deal VENDOR_LEAST at least, trust
--                    VENDOR_DATA_TRUST (under trust_good), unchecked, ranked by what it is expected to make
--                    among the others.
--
-- Where the candidates come from: the program's offers (Data.lua's deals: its tiers and the market of the
-- rest, for gear the next listing or so), the items the rounds and full scans found cheap (Live.lua's
-- found: plain keys), and a full scan's readings of keys with bonus IDs, looked through a part a frame
-- (SLICE). What is live: a key with a reading now (ns.live): a full scan's (Scan.lua reads gear under its
-- bonus key), the read when the deal is chosen (Window\Trade.lua's deal_result, Search.lua: one read
-- per choice, as for the mass goods, and where the piece's key is not known one browse by its name before
-- it), or the live rounds' (Live.lua, Pieces.lua): while this list is shown and the rounds are on, its
-- rows in view with bonus IDs are read in the rounds' own slots, those without a reading first, then
-- each again once its reading is two minutes old; rows out of view, other lists and the rounds off: never.
-- A piece the rounds read as not listed leaves the list until new data or a full scan (ns.piece_gone).
-- The first list of a data is worked out in parts of SLICE_FIT keys a frame; each key's result is kept
-- while what it stands on stays (its reading, the data, its offer, the player's own listings of it, and
-- whether it was read as not listed).
-- Everything else is the data's and said "unchecked".
local _, ns = ...
local L = ns.L

local floor, ceil, min, max, ipairs, pairs, type, tonumber, tostring, format, sort = floor, ceil, min, max, ipairs, pairs, type, tonumber, tostring, format, sort
local strmatch, strfind, gsub, concat, huge = strmatch, strfind, gsub, table.concat, math.huge

-- All estimates, to be tuned by use.
local RULES = {
    -- by quality (2 uncommon, 3 rare, 4 epic): the least sold a day, the margin in percent
    quality = {[2] = {sold = .5, margin = 35}, [3] = {sold = .15, margin = 50}, [4] = {sold = .15, margin = 50}},
    cut = ns.game.cut, -- percent the house keeps (Game.lua)
    min_profit = 1000, -- copper a gear deal makes at the least (a vendor deal: Deals.lua's)
    sell_share = .4, -- of what leaves the lists, the share that sells (Deals.lua's NO_SHARE)
    ranout_least = 2, -- auctions of a key that probably ran out unsold from which on they count (lives.py's MIN_RANOUT)
    history_days = 30, history_least = 3, -- days of prices (b) is the middle of, and the least
    -- (the deposit's estimate is the game's: Game.lua, deposit_hours, deposit_share, deposit_least)
    posting_hours = ns.game.deposit_hours, deposit_share = ns.game.deposit_share,
    deposit_least = ns.game.deposit_least, -- copper a posting's deposit is taken for at least where no vendor price is known (an estimate)
    wait_most = 14, spread = 2, -- days; the longer end of the wait is this many times the shorter
    most_units = 3, -- units of one key a deal buys at most
    vendor_data_trust = 50,
    vendor_margin = 20, vendor_least = 100, -- a vendor deal not read whole: percent over a unit's price, copper at least
    thin_days = 7, -- under so many days of prices it is said
    full_days = 14, -- days of history from which they take nothing off the trust
    level_factor = .8, -- what a price level still falling takes off the trust (Level.lua; Deals.lua's LEVEL_FACTOR)
}
ns.GEAR_RULES = RULES

local CHEAP = 85 -- percent of the reference a full scan's reading must be under to be looked at (Live.lua's)
local SLICE = 400
local MOST = 50
local KEEP_LIVE = 30

-- (the fourth reference candidate and the ceiling, what the program learned from following single
-- auctions: ns.gear_learned, Lives.lua)

---------------------------------------------------------------------------------------------------
-- what an item is

local kind_of = {}
-- 'gear' for armor and weapons, else 'mass' (see the top)
function ns.deal_kind(key, id)
    id = id or tonumber(strmatch(key or '', '^%d+'))
    local kind = id and kind_of[id]
    if kind then
        return kind
    end
    local instant = C_Item and C_Item.GetItemInfoInstant
    local class = instant and id and select(6, instant(id))
    if type(class) == 'number' then
        local classes = Enum and Enum.ItemClass or {}
        kind = (class == (classes.Weapon or 2) or class == (classes.Armor or 4)) and 'gear' or 'mass'
        kind_of[id] = kind
        return kind
    end
    return strfind(key or '', ':', 1, true) and 'gear' or 'mass'
end

local function link_of(key)
    local id, bonus = strmatch(key, '^(%d+):?([%d:]*)$')
    if bonus and bonus ~= '' then
        local _, count = gsub(bonus, '%d+', '')
        return 'item:' .. id .. '::::::::::::' .. count .. ':' .. bonus
    end
    return 'item:' .. (id or key)
end

local function info(key)
    local get = C_Item and C_Item.GetItemInfo or GetItemInfo
    if not get then
        return
    end
    local name, _, quality, _, _, _, _, _, _, _, sell = get(link_of(key))
    if not name and ns.item_info then
        -- (the game is asked to load it; the window is drawn again when it comes)
        ns.item_info(key)
    end
    return quality, type(sell) == 'number' and sell > 0 and sell or nil
end

-- the middle of the key's daily prices of the last HISTORY_DAYS days before the data's own, and how many days
local function history_middle(key)
    local series = ns.series(key)
    if not series then
        return nil, 0
    end
    local values = {}
    for i = max(1, series.last - RULES.history_days), series.last - 1 do
        local v = series.values[i]
        if v then
            values[#values + 1] = v
        end
    end
    if #values < RULES.history_least then
        return nil, #values
    end
    sort(values)
    local n = #values
    return n % 2 == 1 and values[(n + 1) / 2] or floor((values[n / 2] + values[n / 2 + 1]) / 2 + .5), n
end

-- the deposit of one posting of POSTING_HOURS of one unit, and whether it was seen (true) or estimated;
-- third: true where it is only the least taken (no vendor price known)
local function deposit_of(key, name, vendor)
    local db = type(NyoTradesDB) == 'table' and NyoTradesDB or {}
    local each = name and type(db.deposits) == 'table' and db.deposits[name]
    local hours = name and type(db.deposit_hours) == 'table' and db.deposit_hours[name]
    if type(each) == 'number' and each >= 0 and hours == RULES.posting_hours then
        return floor(each + .5), true
    end
    if not vendor then
        return RULES.deposit_least, false, true
    end
    return max(1, floor(vendor * RULES.deposit_share + .5)), false
end
-- (the same for what NyoTrades Professions advises to list; vendor: what a vendor pays, nil: not known)
function ns.posting_deposit(key, vendor)
    return (deposit_of(key, ns.item_info and ns.item_info(key) or nil, vendor))
end

---------------------------------------------------------------------------------------------------
-- a candidate as a deal

-- c: {key, id, prices (unit prices, cheapest first), buyable (how many of them may be bought), live,
-- vendor (what a vendor pays for the very listing read, by its link; nil: not read)}. A vendor deal, a
-- resale deal, or nil and why not.
-- sure: the vendor price is the listing's own (else an estimate by the data key)
local function vendor_deal(c, vendor, sure)
    local checked = c.live and sure
    local units, cost, limit = 0, 0, nil
    for i = 1, c.buyable do
        local price = c.prices[i]
        if price >= vendor or not checked and price * (100 + RULES.vendor_margin) > vendor * 100 then
            break
        end
        units, cost, limit = units + 1, cost + price, price
    end
    local profit = units * vendor - cost
    if units == 0 or profit < (checked and ns.DEAL_RULES.min_profit or max(ns.DEAL_RULES.min_profit, RULES.vendor_least)) then
        return
    end
    local trust = checked and 100 or min(RULES.vendor_data_trust, ns.rule.trust_good - 1)
    local verdict = trust >= ns.rule.trust_good and 'good' or trust >= ns.rule.trust_maybe and 'maybe' or 'skip'
    local tiers = {}
    for i = 1, units do
        tiers[i] = {c.prices[i], 1}
    end
    local expected = floor(profit * trust / 100 + .5)
    return {key = c.key, id = c.id, units = units, limit = limit, cost = cost, sell = vendor, net = vendor, profit = profit,
        trust = trust, verdict = verdict, safe = checked and verdict == 'good', expected = expected, score = checked and profit or expected,
        live = c.live, unverified = not c.live or nil, sure = checked or nil, vendor = true, gear = c.gear, risks = {}, tiers = tiers}
end

local function resale_deal(c, quality, vendor, name)
    local q = RULES.quality[min(quality, 4)]
    local learned = ns.gear_learned and ns.gear_learned(c.key)
    local l_price, ceiling = learned and learned.price, learned and learned.ceiling
    -- (what the key's own auctions did, where the findings are used at all: not while they are too short)
    local own = learned and not learned.short and ns.lives and ns.lives(c.key) or nil
    local ranout = own and own.ranout or 0
    local share = RULES.sell_share
    if ranout >= RULES.ranout_least then
        local bought = own.bought or 0
        if bought == 0 or ceiling and not l_price then
            -- (they kept running out, and nothing of the key was found bought (what its variants sold
            -- for says little of an ending nobody took), or a price was found from which on they run
            -- out and none they sell at. Only asked: see the top)
            return nil, 'asked'
        end
        share = min(share, bought / (bought + ranout))
    end
    local flow = ns.flow(c.key)
    local sold = flow and flow.gone * share
    if not sold or sold <= 0 then
        return nil, 'unknown'
    elseif sold < q.sold then
        return nil, 'slow'
    end
    local a = ns.check_price(c.key, c.id)
    local b, days = history_middle(c.key)
    if not (a or b) then
        return nil, 'thin'
    end
    local hist = a and b and min(a, b) or a or b
    local mine_up = ns.held_of(c.key, c.id)
    local deposit, seen, least = deposit_of(c.key, name, vendor)
    local best
    local cost = 0
    for n = 1, min(c.buyable, RULES.most_units) do
        local price = c.prices[n]
        cost = cost + price
        local nxt = c.prices[n + 1]
        local under = nxt and max(1, nxt - ns.undercut_by(nxt)) or nil
        local wish = under ~= nil and under > hist * (1 + ns.rule.lone_over / 100)
        local cands = {a, b, not wish and under or nil}
        local resale, top
        for i = 1, 3 do
            local v = cands[i]
            if v then
                resale, top = min(resale or v, v), max(top or v, v)
            end
        end
        -- (d) only where it is under the others: then it is the resale, and counts in their agreement;
        -- at or over them it changes nothing, neither price nor trust. The ceiling holds the resale under
        -- where they ran out unsold (the agreement stays that of the candidates); one under 2 copper is
        -- no finding.
        local by
        if l_price and l_price < resale then
            resale, by = l_price, 'price'
        end
        local agree = resale / top
        if ceiling and ceiling >= 2 and resale >= ceiling then
            resale, by = ceiling - 1, 'ceiling'
        end
        resale = floor(resale)
        -- the units listed at or under it that sell first: others' left after the buy and the player's own
        local ahead = 0
        for i = n + 1, #c.prices do
            if c.prices[i] <= resale then
                ahead = ahead + 1
            end
        end
        for _, mine in ipairs(mine_up or {}) do
            if mine[1] <= resale then
                ahead = ahead + mine[2]
            end
        end
        if (ahead + n) / sold > RULES.wait_most then
            break
        end
        local low, high = (ahead + 1) / sold, (ahead + n) / sold * RULES.spread
        local postings = max(1, ceil(high * 24 / RULES.posting_hours))
        local net = floor(resale * (100 - RULES.cut) / 100) - deposit * postings
        local profit = n * net - cost
        if price * (100 + q.margin) <= net * 100 and profit >= RULES.min_profit and (not best or profit > best.profit) then
            local tiers = {}
            for i = 1, n do
                tiers[i] = {c.prices[i], 1}
            end
            best = {key = c.key, id = c.id, units = n, limit = price, cost = cost, sell = resale, net = net, profit = profit,
                gear = true, live = c.live, unverified = not c.live or nil, tiers = tiers, sold = sold, quality = quality,
                wait = {max(1, floor(low + .5)), max(1, ceil(high))}, ahead = ahead, deposit = deposit, deposit_seen = seen, deposit_least = least,
                postings = postings, days = days, cands = {a = a, b = b, c = not wish and under or nil, wish = wish and nxt or nil, learned = learned},
                agree = agree, by_learned = by, risks = {}}
        end
    end
    if not best then
        return nil, 'margin'
    end
    -- the trust: days of history, sales against the floor, how close the candidates are, read live or not
    local f_days = .5 + .5 * min(1, best.days / RULES.full_days)
    local f_sold = .6 + .4 * min(1, sold / (3 * q.sold))
    local f_agree = .5 + .5 * best.agree
    local f_live = c.live and 1 or .75
    -- (its price level still falling, Level.lua: sold into a market that may be lower tomorrow; as the
    -- mass goods' 'level', Deals.lua)
    local falling = ns.level_moving and ns.level_moving(c.key) == 'falling'
    local f_level = falling and RULES.level_factor or 1
    local trust = floor(95 * f_days * f_sold * f_agree * f_live * f_level + .5)
    -- (whether somebody was found paying the resale: a sale price that counts (the resale is at or under
    -- it already: (d) and the ceiling only lower it), or sales of the key itself, however few, with their
    -- middle at or over it. See the top)
    local paid = l_price
    if not paid and learned and learned.sales then
        local sales, pooled = ns.lives_sales(c.key)
        paid = sales and not pooled and sales.mid or nil
    end
    local unproven = not (paid and best.sell <= paid)
    if not c.live or unproven then
        -- (by the data alone, or at a price only asked so far: never a good one)
        trust = min(trust, ns.rule.trust_good - 1)
    end
    local risks = best.risks
    if best.days < RULES.thin_days then risks[#risks + 1] = 'thin' end
    if f_sold < .8 then risks[#risks + 1] = 'slow' end
    if f_agree < .8 then risks[#risks + 1] = 'disagree' end
    if not c.live then risks[#risks + 1] = 'unchecked' end
    if unproven then risks[#risks + 1] = 'unproven' end
    if falling then risks[#risks + 1] = 'level' end
    best.unproven = unproven or nil
    best.trust = trust
    best.verdict = trust >= ns.rule.trust_good and 'good' or trust >= ns.rule.trust_maybe and 'maybe' or 'skip'
    best.safe = best.verdict == 'good'
    best.expected = floor(best.profit * trust / 100 + .5)
    best.score = best.expected
    return best
end

-- A candidate as the gear list's deal: a vendor deal where it makes as much as the resale is expected
-- to, else the resale; nil and why not ('kind', 'quality', 'loading' (the game has not loaded the item
-- yet), 'asked' (its auctions kept running out and no sale price counts), 'unknown', 'slow', 'thin',
-- 'margin', 'none')
function ns.gear_fit(c)
    if ns.deal_kind(c.key, c.id) ~= 'gear' then
        return nil, 'kind'
    end
    local quality, vendor = info(c.key)
    c.gear = true
    -- (what a vendor pays for the very listing read, where it was: that, not the estimate)
    -- (a plain key is one item: what a vendor pays by its ID is that of every listing of it)
    local sure = c.vendor ~= nil or c.key == tostring(c.id)
    vendor = c.vendor or vendor
    local v = vendor and vendor_deal(c, vendor, sure)
    if not quality or quality < 2 then
        -- (a vendor deal of poor and common gear is one all the same: what a vendor pays does not hang on the market)
        return v, quality and 'quality' or 'loading'
    end
    local name = ns.item_info and ns.item_info(c.key)
    local deal, why = resale_deal(c, quality, vendor, name)
    if v and (not deal or v.expected >= deal.expected) then
        return v
    end
    return deal, why
end

-- a candidate's listings: from a reading now, else the data's offer (its lot, then the market of the rest
-- as one listing that is not bought)
local function candidate(key, id, offer)
    local reading = ns.live(key)
    if reading and reading.absent then
        return
    elseif not reading and ns.piece_gone and ns.piece_gone(key) then
        -- (the rounds read it as not listed, and that stands: Pieces.lua)
        return
    end
    local prices, buyable = {}, 0
    if reading then
        for _, tier in ipairs(reading.tiers) do
            for _ = 1, tier[2] do
                if #prices >= MOST then
                    break
                end
                prices[#prices + 1] = tier[1]
            end
        end
        buyable = #prices
    elseif offer and offer.tiers then
        for _, tier in ipairs(offer.tiers) do
            for _ = 1, tier[2] do
                prices[#prices + 1] = tier[1]
            end
        end
        buyable = #prices
        if offer.rest then
            prices[#prices + 1] = offer.rest
        end
    end
    -- (a plain piece a vendor sells without a limit: only those listed for less than there; Vendors.lua)
    while buyable > 0 and ns.vendor_beats(key, prices[buyable]) do
        buyable = buyable - 1
    end
    if buyable == 0 then
        return
    end
    return {key = key, id = id, prices = prices, buyable = buyable, live = reading ~= nil, vendor = reading and reading.vendor}
end

---------------------------------------------------------------------------------------------------
-- a full scan's gear, a part a frame

local walk, walk_version = nil, 0
local function walk_step(w)
    if w ~= walk then
        return
    end
    local keys = w.keys
    local last = min(#keys, w.at + SLICE)
    for i = w.at + 1, last do
        local key = keys[i]
        if strfind(key, ':', 1, true) then
            local reading = ns.live(key)
            local first = reading and reading.tiers[1]
            if first then
                local e = ns.price(key)
                local ref = e and e.usual
                if ref and first[1] * 100 <= ref * CHEAP then
                    w.found[#w.found + 1] = key
                end
            end
        end
    end
    w.at = last
    if last < #keys then
        C_Timer.After(0, function()
            walk_step(w)
        end)
        return
    end
    w.done = true
    walk_version = walk_version + 1
    if ns.watch_refresh then
        ns.watch_refresh()
    end
end
walk_step = ns.timed('list', walk_step)

local function scan_found()
    local at = ns.live_scan_at and ns.live_scan_at()
    if not at then
        walk = nil
        return {}
    end
    if not walk or walk.scan ~= at then
        walk = {scan = at, keys = ns.live_scan_keys(), at = 0, found = {}}
        walk_step(walk)
    end
    return walk.found
end

-- how far the walk through the last full scan's gear is (for the tests): judged, of how many, done
function ns.gear_walk()
    return walk and walk.at or 0, walk and #walk.keys or 0, walk and walk.done or false
end

---------------------------------------------------------------------------------------------------
-- the list

local kept
local fits, fits_base = {}, nil
local function own_version()
    return (ns.auctions_version and ns.auctions_version() or 0) .. ':' .. (ns.ledger_version and ns.ledger_version() or 0)
end

-- What a key's fit stands on of the player's own: their listings of it (ns.held_of; their lots and bags
-- count for no gear deal), as a text by key, made anew when their auctions change. A purchase or a post
-- then fits again only the keys it touched.
local up_of, up_version = {}, nil
local function own_up()
    local version = ns.auctions_version and ns.auctions_version() or 0
    if version ~= up_version then
        up_version, up_of = version, {}
        for _, auction in ipairs(ns.own_auctions and (ns.own_auctions()) or {}) do
            if not auction.sold and auction.key then
                up_of[auction.key] = (up_of[auction.key] or '') .. tostring(auction.price) .. 'x' .. tostring(auction.count) .. ';'
            end
        end
    end
    return up_of
end

-- Items the game has not loaded yet ([item ID] = true): fitted at each list, not kept; the list is made
-- anew (info_version) when one comes, and the window drawn again, once for a burst of them.
local loading, info_version, info_frame = {}, 0, nil
local function wait_info(id)
    loading[id] = true
    if info_frame or not CreateFrame then
        return
    end
    info_frame = CreateFrame('Frame')
    info_frame:SetScript('OnEvent', function(_, _, item)
        if not loading[item] then
            return
        end
        loading[item] = nil
        info_version = info_version + 1
        if not info_frame.due then
            info_frame.due = true
            C_Timer.After(.5, function()
                info_frame.due = nil
                if ns.watch_refresh then
                    ns.watch_refresh()
                end
            end)
        end
    end)
    info_frame:RegisterEvent('GET_ITEM_INFO_RECEIVED')
end

-- a key fitted and kept ({key, id, offer, its}); the deal or nil
local function fit_one(e)
    local c = candidate(e.key, e.id, e.offer)
    local deal, why
    if c then
        deal, why = ns.gear_fit(c)
    end
    if why == 'loading' then
        wait_info(e.id)
        fits[e.key] = nil
    else
        fits[e.key] = {its = e.its, deal = deal}
    end
    return deal
end

-- many keys to fit at once (the first list of a data): SLICE_FIT a frame; the list is made anew when
-- they are through (fits_version)
local SLICE_FIT = 50
local slicing, fits_version = nil, 0
local function slice_step(s)
    if s ~= slicing then
        return
    end
    local last = min(#s.list, s.at + SLICE_FIT)
    for i = s.at + 1, last do
        local e = s.list[i]
        local had = fits[e.key]
        if not (had and had.its == e.its) then
            fit_one(e)
        end
    end
    s.at = last
    if last < #s.list then
        C_Timer.After(0, function()
            slice_step(s)
        end)
        return
    end
    slicing, fits_version = nil, fits_version + 1
    if ns.watch_refresh then
        ns.watch_refresh()
    end
end
slice_step = ns.timed('list', slice_step)

-- how far the first list's parts are (for the tests): fitted, of how many; nil when none is under way
function ns.gear_slicing()
    if slicing then
        return slicing.at, #slicing.list
    end
end

local function by_rank(a, b)
    -- (a vendor deal read whole first: what it makes is sure; one by the data among the others)
    if (a.sure or false) ~= (b.sure or false) then
        return a.sure == true
    elseif a.verdict ~= b.verdict then
        return a.verdict == 'good' or (a.verdict == 'maybe' and b.verdict == 'skip')
    elseif a.score ~= b.score then
        return a.score > b.score
    end
    return a.key < b.key
end

local function all_gear()
    -- (a game whose gear is not judged yet, Retail: no list, and why: 'off'; Game.lua, gear)
    if not ns.game.gear then
        return {}, 'off'
    end
    local offers = ns.offers() or {}
    local _, found_v = ns.live_found()
    local stamp = tostring(offers) .. ':' .. ns.live_version() .. ':' .. found_v .. ':' .. walk_version .. ':' .. (GetMoney and GetMoney() or 0)
        .. ':' .. own_version() .. ':' .. tostring(ns.prices_made()) .. ':' .. tostring(ns.live_scan_at and ns.live_scan_at())
        .. ':' .. fits_version .. ':' .. info_version .. ':' .. ns.vendor_version()
    local found = scan_found()
    if kept and kept.stamp == stamp and GetTime() < kept.till then
        return kept.deals, kept.why
    end
    local deals, seen, any, todo = {}, {}, false, {}
    -- (a vendor's price learned: all fitted anew)
    local base = tostring(ns.prices_made()) .. ':' .. ns.vendor_version()
    if fits_base ~= base then
        fits, fits_base, slicing = {}, base, nil
    end
    local up = own_up()
    local function try(key, id, offer)
        if seen[key] then
            return
        end
        seen[key] = true
        if ns.deal_kind(key, id) ~= 'gear' then
            return
        end
        any = true
        -- (each key's fit kept while what it stands on is the same: its reading, the data, its offer, the
        -- player's own listings of it; a reading of any other item then costs a look, not a fit. One the
        -- game is still loading is fitted at once: without its quality that is little.)
        local reading = ns.live(key)
        local its = (reading and reading.at .. ':' .. reading.units or ns.piece_gone and ns.piece_gone(key) and 'g' or 'd') .. ':' .. tostring(offer) .. ':' .. (up[key] or '')
        local had = fits[key]
        local e = {key = key, id = id, offer = offer, its = its}
        if had and had.its == its then
            deals[#deals + 1] = had.deal
        elseif id and loading[id] then
            deals[#deals + 1] = fit_one(e)
        else
            todo[#todo + 1] = e
        end
    end
    for _, offer in ipairs(offers) do
        try(offer.key, offer.id, offer)
    end
    for _, c in ipairs((ns.live_found())) do
        try(c.key, c.id)
    end
    for _, key in ipairs(found) do
        try(key, tonumber(strmatch(key, '^%d+')))
    end
    -- (many to fit: in parts, a frame each; what is fitted is shown meanwhile, and the list says so)
    local working = #todo > SLICE_FIT
    if working and not slicing then
        local s = {list = todo, at = 0}
        slicing = s
        C_Timer.After(0, function()
            slice_step(s)
        end)
    elseif not working then
        for _, e in ipairs(todo) do
            deals[#deals + 1] = fit_one(e)
        end
    end
    sort(deals, by_rank)
    local till = huge
    for _, deal in ipairs(deals) do
        if deal.live then
            till = GetTime() + KEEP_LIVE
            break
        end
    end
    local why = #deals == 0 and (not ns.offers() and 'nodata' or working and 'working' or any and 'none' or 'nogear') or nil
    if working then
        kept = nil
        return deals, why
    end
    kept = {stamp = stamp, deals = deals, till = till, why = why}
    return kept.deals, kept.why
end

-- The gear list, the best first, MOST at most; with money (the setting "only deals I can pay for") those
-- whose whole cost is more left out, and counted (the third value), as ns.deals does. Second value when
-- there are none: 'nodata', 'nogear' (no offer of gear at all), 'working' (the first list is still being
-- worked out), 'none', 'gold', 'off' (the game's gear is not judged: Game.lua, gear).
-- (the list last given, for the facts of the gear shown: Facts.lua takes it at its next pass; nothing is
-- started from here, inside a drawing)
local shown
function ns.gear_deals(money)
    local deals, why = all_gear()
    local list, hidden = {}, 0
    for _, deal in ipairs(deals) do
        if #list >= MOST then
            break
        elseif not money or deal.cost <= money then
            list[#list + 1] = deal
        else
            hidden = hidden + 1
        end
    end
    shown = list
    return list, why or (#list == 0 and 'gold' or nil), hidden > 0 and hidden or nil
end
-- the keys of the gear deals last shown (Facts.lua)
function ns.gear_shown()
    local keys = {}
    for i, deal in ipairs(shown or {}) do
        keys[i] = deal.key
    end
    return keys
end
ns.gear_deals = ns.timed('deals', ns.gear_deals)

-- the list shown on the Deals tab: true for gear (kept with the settings, NyoTradesDB.deal_list)
function ns.gear_list_on()
    return type(NyoTradesDB) == 'table' and NyoTradesDB.deal_list == 'gear'
end

---------------------------------------------------------------------------------------------------
-- in words

local function decimal(x)
    local said = format('%.1f', x)
    return (gsub(said, '%.', L.GEAR_DECIMAL))
end

local function days_text(wait)
    local low, high = wait[1], wait[2]
    if high <= 1 then
        return L.GEAR_DAYS_ONE
    elseif low >= high then
        return format(L.GEAR_DAYS_ABOUT, high)
    end
    return format(L.GEAR_DAYS, low, high)
end
ns.gear_days_text = days_text

-- the row's wait: "3-5 d"
function ns.gear_wait_cell(deal)
    local wait = deal.wait
    if not wait then
        return ''
    end
    return wait[1] >= wait[2] and format(L.TIME_D, wait[2]) or format(L.GEAR_WAIT_CELL, wait[1], wait[2])
end

-- What a deal by the data alone has to say of its listings, by where their read stands (Search.lua,
-- ns.search_state, else the live rounds': Pieces.lua, ns.piece_state): read as soon as it is chosen,
-- read shortly by the rounds (its row in view while they read the gear list: ns.piece_soon), being
-- read, not answered, its piece not to be told among the listings, read and not listed; away from the
-- auction house only checked there. nil for a deal read live.
local function read_note(deal)
    if not deal.unverified then
        return nil
    elseif not (ns.at_house and ns.at_house()) then
        return L.GEAR_N_AWAY
    end
    local state = ns.search_state and ns.search_state(deal.key) or ns.piece_state and ns.piece_state(deal.key)
    return state == 'notfound' and L.GEAR_N_NOT_FOUND or state == 'failed' and L.GEAR_N_FAILED or state == 'gone' and L.GEAR_N_GONE
        or state and L.GEAR_N_READING or ns.piece_soon and ns.piece_soon(deal.key) and L.GEAR_N_SOON or L.GEAR_N_UNCHECKED
end

-- The side's text of a gear deal or of any vendor deal, by ItemText.lua's rule: {situation, verdict,
-- notes, more} (ns.item_text makes it short).
function ns.gear_parts(deal, name)
    local money = ns.money
    local parts = {notes = {}, more = {}}
    local function note(rank, text)
        if text then
            parts.notes[#parts.notes + 1] = {rank = rank, text = text}
        end
    end
    if deal.vendor then
        parts.situation = format(deal.units == 1 and L.GEAR_V_SIT_ONE or L.GEAR_V_SIT, name, money(deal.limit), deal.units)
        -- (a sure profit only where the listing and what a vendor pays for that very piece were read)
        parts.verdict = format(deal.sure and L.GEAR_V_SAY or L.GEAR_V_SAY_EST, money(deal.sell))
        note(1, read_note(deal))
        return parts
    end
    local cands = deal.cands
    if cands.c then
        parts.situation = format(L.GEAR_SIT_NEXT, name, money(deal.limit), money(cands.c + ns.undercut_by(cands.c)))
    elseif cands.wish then
        parts.situation = format(L.GEAR_SIT_WISH, name, money(deal.limit), money(cands.wish))
    else
        parts.situation = format(L.GEAR_SIT_ALONE, name, money(deal.limit))
    end
    local verdict = deal.verdict == 'good' and 'GEAR_VERDICT_GOOD' or deal.verdict == 'maybe' and 'GEAR_VERDICT_MAYBE' or 'GEAR_VERDICT_SKIP'
    -- (where the probable sales or the ceiling made the resale, a clause says so after it)
    -- (the item ID's variants pooled said so)
    local why = deal.by_learned == 'ceiling' and L.GEAR_BY_CEILING or deal.by_learned == 'price'
        and (cands.learned and cands.learned.pooled and L.GEAR_BY_POOLED or L.GEAR_BY_SALES) or ''
    parts.verdict = format(L[verdict], money(deal.sell) .. why, days_text(deal.wait))
    -- the one note: a warning first
    note(1, read_note(deal))
    if deal.unproven then
        note(1, L.GEAR_N_UNPROVEN)
    end
    if ns.level_moving and ns.level_moving(deal.key) == 'falling' then
        note(1, L.GEAR_N_LEVEL)
    end
    if deal.days < RULES.thin_days then
        note(1, format(L.GEAR_N_THIN, deal.days))
    end
    if deal.postings > 1 or deal.sold < 2 then
        note(1, format(L.GEAR_N_SLOW, decimal(deal.sold), money(deal.deposit)))
    end
    -- "More": the three candidates, the deposits, what stands ahead
    local more = parts.more
    more[#more + 1] = L.GEAR_M_HEAD
    more[#more + 1] = format(L.GEAR_M_A, cands.a and money(cands.a) or L.GEAR_M_NONE)
    more[#more + 1] = format(L.GEAR_M_B, deal.days, cands.b and money(cands.b) or L.GEAR_M_NONE)
    more[#more + 1] = cands.c and format(L.GEAR_M_C, money(cands.c)) or cands.wish and format(L.GEAR_M_C_WISH, money(cands.wish)) or format(L.GEAR_M_C, L.GEAR_M_NONE)
    if cands.learned and cands.learned.words then
        more[#more + 1] = cands.learned.words
    end
    more[#more + 1] = format(deal.deposit_seen and L.GEAR_M_DEPOSIT_SEEN or deal.deposit_least and L.GEAR_M_DEPOSIT_LEAST or L.GEAR_M_DEPOSIT,
        money(deal.deposit), RULES.posting_hours, deal.postings)
    more[#more + 1] = format(L.GEAR_M_AHEAD, deal.ahead, decimal(deal.sold))
    return parts
end

-- the figures under the curve, as {label, value}
function ns.gear_lines(deal)
    local money = ns.money
    local lines = {}
    lines[#lines + 1] = {L.COL_BUY, money(floor(deal.cost / deal.units + .5))}
    lines[#lines + 1] = {deal.vendor and L.D_VENDOR_AT or L.COL_GEAR_RESALE, money(deal.sell)}
    lines[#lines + 1] = {L.D_COST, money(deal.cost)}
    lines[#lines + 1] = {deal.vendor and L.D_VENDOR_PROFIT or L.GEAR_L_PROFIT, '|cff40c040+' .. money(deal.profit) .. '|r'}
    if deal.wait then
        lines[#lines + 1] = {L.COL_WAIT, ns.gear_wait_cell(deal)}
    end
    lines[#lines + 1] = {L.GEAR_L_STATE, deal.unverified and L.DEAL_UNCHECKED or L.GEAR_L_LIVE}
    return lines
end

-- The companion page's paragraph: how many gear deals there are now and the best one; nil without any.
-- named(key): the item's name, nil while it loads.
-- (as the Deals tab shows them: held against the gold as it is set, ns.budget, and only those it shows)
function ns.gear_advice(named)
    local money
    if ns.budget then
        money = ns.budget()
    else
        money = GetMoney and GetMoney() or nil
    end
    local deals = {}
    for _, deal in ipairs((ns.gear_deals(money))) do
        if not ns.deal_shown or ns.deal_shown(deal) then
            deals[#deals + 1] = deal
        end
    end
    if #deals == 0 then
        return nil
    end
    local best = deals[1]
    local name = named(best.key)
    if not name then
        return nil
    end
    local count = #deals == 1 and L.GEAR_ADV_ONE or format(L.GEAR_ADV_MANY, #deals)
    if best.vendor then
        return count .. ' ' .. format(best.sure and L.GEAR_ADV_BEST_VENDOR or L.GEAR_ADV_BEST_VENDOR_EST, name, ns.money(best.cost), ns.money(best.profit))
    end
    return count .. ' ' .. format(L.GEAR_ADV_BEST, name, ns.money(best.cost), ns.money(best.sell), ns.money(best.profit), days_text(best.wait))
end

---------------------------------------------------------------------------------------------------
-- the switch over the table: "Mass goods | Gear | Weekly plan | Shopping plan", alone in its row over
-- the headings (Window\Frame.lua moves the Deals tab's headings and rows a row down for it), at the
-- left; the weekly plan is Weekly.lua's and Window\WeekTab.lua's, the shopping plan Plan.lua's and
-- Window\PlanTab.lua's

-- the list a part of the switch stands for, its word and its tip
local SWITCH_WORDS = {gear = {'GEAR_SWITCH', 'GEAR_SWITCH_TIP'}, week = {'WK_LIST', 'WK_LIST_TIP'}, plan = {'PLAN_LIST', 'PLAN_LIST_TIP'},
    mass = {'GOODS_LIST', 'GOODS_LIST_TIP'}}

function ns.gear_switch(parent, heads)
    local box = CreateFrame('Frame', nil, parent)
    box:SetSize(352, 18)
    box:SetPoint('BOTTOMLEFT', heads, 'TOPLEFT', 2, 4)
    box.parts = {}
    for i, which in ipairs({'mass', 'gear', 'week', 'plan'}) do
        local b = CreateFrame('Button', nil, box)
        b:SetSize(86, 18)
        b:SetPoint('LEFT', (i - 1) * 88, 0)
        b.back = b:CreateTexture(nil, 'BACKGROUND')
        b.back:SetAllPoints()
        local lit = b:CreateTexture(nil, 'HIGHLIGHT')
        lit:SetColorTexture(1, 1, 1, .08)
        lit:SetAllPoints()
        b.label = b:CreateFontString(nil, 'OVERLAY', 'GameFontHighlightSmall')
        b.label:SetAllPoints()
        b.which = which
        b:SetScript('OnClick', function(self)
            ns.gear_list_set(self.which ~= 'mass' and self.which)
        end)
        b:SetScript('OnEnter', function(self)
            GameTooltip:SetOwner(self, 'ANCHOR_TOPRIGHT')
            GameTooltip:SetText(L[SWITCH_WORDS[self.which][2]], 1, 1, 1, 1, true)
            GameTooltip:Show()
        end)
        b:SetScript('OnLeave', function()
            GameTooltip:Hide()
        end)
        box.parts[i] = b
    end
    return box
end

-- the switch drawn: shown on the Deals tab only, the list shown lit
function ns.gear_switch_draw(box, shown)
    box:SetShown(shown)
    local list = ns.gear_list_on() and 'gear' or ns.week_list_on and ns.week_list_on() and 'week' or ns.plan_list_on and ns.plan_list_on() and 'plan' or 'mass'
    for _, b in ipairs(box.parts) do
        local on = b.which == list
        b.back:SetColorTexture(1, .82, 0, on and .25 or .06)
        b.label:SetText((on and '|cffffd100' or '|cffc0c0c0') .. L[SWITCH_WORDS[b.which][1]] .. '|r')
    end
end

-- another list chosen (not while something is bought: the deal bought might leave the list): gear true
-- or 'gear', 'week' the weekly plan, 'plan' the shopping plan, else the mass goods
function ns.gear_list_set(gear)
    if ns.buying and ns.buying() or type(NyoTradesDB) ~= 'table' then
        return
    end
    NyoTradesDB.deal_list = (gear == 'week' or gear == 'plan') and gear or gear and 'gear' or nil
    if ns.window_kit then
        ns.window_kit.reset()
    end
    if ns.watch_refresh then
        ns.watch_refresh()
    end
end

-- The game's item key a gear deal's listings are asked for by, and whether it is surely that piece's
-- (true) or one of several that fit: the one the round's list of the house gave for its ending (Live.lua),
-- where the ending is known (Search.lua learns it from a listing's link) and listed on one level only
-- (sure; on several the search finds the piece among them, not sure); else the one the search
-- found for it this session (Search.lua, ns.search_piece_key), or the live rounds found (Pieces.lua,
-- ns.piece_found_key). nil where none is known: the search then finds the piece first. (The key with no
-- ending, the item's ID alone, finds no listing of a piece with one.) Its rows are told apart by their
-- links all the same (Search.lua, exact). The game's own keys carry the level: none is made here.
function ns.gear_item_key(key, id)
    -- (the endings of this key alone: Pieces.lua keeps them the other way round, not all walked)
    local several = false
    for _, ending in ipairs(ns.endings_of and ns.endings_of(key) or {}) do
        if ns.live_ending_key then
            local item_key, known = ns.live_ending_key(ending)
            if item_key then
                return item_key, true
            end
            several = several or known > 1
        end
    end
    local item_key, sure
    if ns.search_piece_key then
        item_key, sure = ns.search_piece_key(key)
    end
    if not item_key and ns.piece_found_key then
        item_key, sure = ns.piece_found_key(key)
    end
    if item_key then
        return item_key, sure and not several
    end
end
