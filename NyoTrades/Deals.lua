-- The deals: the fetcher's offers (units listed clearly under what the rest of an item's listings ask;
-- fetcher/deals.py) held against what the item is known to sell for; with that setting, only those the
-- player's gold pays for whole.
--
-- An offer's own market is only what others ask, and a few absurd listings make one. So a deal needs a
-- price to check that against: the item's usual price (our own history, once it has enough days) or
-- TSM's: what buyers paid over the region, and only where TSM does not know that, its long-run mean of
-- what was asked (asking prices run above what is paid: an item asked at 3s that sells for 94c is no
-- deal at 59c for 3s). The deal sells at the lowest of them. An offer with nothing to check it against is no deal.
-- A deal needs a usual price of this house, as with Trade Prince (core/deal_rule.lua, judge; core/price.lua,
-- usual and reference): our own, or while our history is too short TSM's market value of this house (so
-- there are deals on the first day). What buyers paid over the region and TSM's long-run mean say
-- nothing alone: an item that goes for 70c in this house is not sold at the region's 1s 15c. They can
-- only take the price down, and so can the market of TSM's latest look at this house.
-- Forever AH's market value of this house (Prices.lua, ns.known) is such a usual price too, from the
-- first day on and without TradeSkillMaster: where it and ours are both there, the lower counts.
-- A price that MARKET_SELLERS or more sellers ask is the market and no lot to buy under it (Trade
-- Prince's rest_market and market_now), unless its units are no more than sell in SALE_DAYS: then
-- buying them out is the deal. Told only of a reading at the auction house: the data has no sellers.
--
-- The lot is then cut: no more units than sell in SALE_DAYS (where TSM says how many sell), and every
-- unit bought must make MARGIN after the auction house's cut. What is left must make MIN_PROFIT at
-- least. The idea of a lot capped by its sales is Trade Prince's (core/deal_rule.lua). It is never cut
-- to the player's gold: a deal is always shown whole (a part of 200 units bought with the gold there is
-- is not that deal). With the setting "only deals I can pay for" (Window\Core.lua, ns.budget) a deal whose
-- whole cost is more than the gold is left out instead, and counted (ns.deals).
--
-- Units of the offer the player does not buy stay listed under them. A few are sold before the player's
-- are; many are the market the player sells into. So when more are left than sell in SALE_DAYS (than the
-- player bought, where the sales are not known), the deal sells at the cheapest of them, and is fitted
-- again at that price. Read live, that is every listing under the price to sell at that is not bought:
-- the lot's tiers left and the rest's cheaper ones alike (and the player's own); by the data's offer
-- only the lot's, as nothing more is known. These units are the deal's ahead.
-- The deposit is not counted: a sale gives it back.
--
-- A vendor's deal: units listed under what a vendor gives for the item (asked of the game: GetItemInfo's
-- sell price; an item without one has none) are bought and sold to a vendor. No cut, no waiting. Read at
-- the auction house just now, nothing to trust: its trust is 100, a sure profit (deal.sure), and it goes
-- first in the list. By the data's offer alone it is unchecked (deal.unverified): a listing that cheap is
-- gone in minutes, so its trust is VENDOR_DATA_TRUST until it is read (under trust_good), each unit must
-- be VENDOR_MARGIN under what a vendor gives and the deal make VENDOR_LEAST, and it ranks among the others
-- by what it is expected to make. It goes before a deal of the same item that is expected to make less.
-- (Trade Prince shows these too: core/deal_rule.lua, judge.)
--
-- Armor and weapons are not in this list: the gear list has its own rules (Gear.lua, ns.deal_kind).
--
-- Every deal has a trust, 0 to 100: how likely the lot is sold within two days at the price to list it
-- at, in percent, taken down by what speaks against it. The chance is Trade Prince's rule, with the
-- figures it fitted to sales followed listing by listing (core/outcomes.lua, posting_sells and sells;
-- core/tsm.lua, rule_share; MIT licence):
--   TSM's share of auctions that sell tells one posting's chance less sharply than it reads: it is
--   brought to the scale of the rule first (rule_share: TSM's 2% counts as 26%, its 90% as 52%). Where
--   nothing says, NO_SHARE.
--   Listed under what buyers paid by TSM, a posting sells a little more surely.
--   A lot larger than sells in a day sells less surely whole (Trade Prince counts every unit over one;
--   ours are trade goods mostly, sold a part at a time, so only what is over a day's sales counts,
--   and every unit where the sales are not known).
-- TSM's sales a day are its users' only: a house sells HOUSE_SOLD times that (Trade Prince's measure,
-- core/tsm.lua, SOLD_SCALE), and by that the doubts on sales count.
-- The doubts then, each a factor (deal.risks names them, what took most first):
--   'unknown'  nothing says how often the item sells (no TradeSkillMaster, or it has no sales of it)
--   'slow'     it sells rarely: under FEW_SOLD a day on a house, and more so under one a day
--   'one'      TSM is there but does not say what buyers paid, and only one price is left to check the
--              deal against: our history, or TSM's mean of what was asked
--   'falling'  its market now is under FALLING of its usual price (by the data, where nothing was read
--              live), or what the rest of its listings ask is under FALLING of TSM's price: the price
--              may be on its way down, or TSM's is of another time
--   'crowded'  more of it is listed than sell in CROWD_DAYS: the player's wait behind them; the more, the worse
--   'swing'    its market moved much over the days of its usual price: the highest over SWING above the lowest
--   'stale'    judged by data older than STALE_HOURS, not by a reading at the auction house
--   'missed'   the deals bought of it before brought less than they said, or did not sell (Ledger.lua, ns.ledger_record)
--   'sitting'  it has been listed this cheap for SAT_HOURS or more (by the fetcher's hourly lists): what
--              nobody takes in hours is no bargain but the price, or one on its way down; the longer, the worse
--   'ahead'    after the buy, more units stay listed under the price to sell at than sell in AHEAD_DAYS:
--              they sell first, and while they do others may list more as cheap (what is easily made
--              above all); the more days of sales lie ahead, the worse. Bought whole, a deal has none
--              (a day's sales: what leaves the house's lists a day by the fetcher, times the share of
--              auctions that sell by TSM, or TSM's own sales a day: the higher)
--   'rising'   more of it is listed anew a day on this house than leaves the lists (ns.flow): what is
--              listed grows, and the price gives way; the more, the worse
--   'unheld'   the fetcher's earlier offers of it mostly came to nothing: a day later the price they
--              named was not there, or the lot still lay unsold (fetcher/store.py, judge_offers). Counted
--              from HELD_JUDGED offers on, by the share that held, (took + 1) / (judged + 2)
--   'level'    its price level is still falling (Level.lua): the deal is sold into a market that may be
--              lower tomorrow; LEVEL_FACTOR
-- From the rule trust_good on a deal is a good one (deal.safe), from trust_maybe on it may be one, under that it is better
-- left. What a deal is expected to make is its profit by its trust; the good ones come first, each kind
-- by what it is expected to make.
--
-- At the auction house an item read live (Live.lua) is judged by what is listed right now instead of
-- the data's offer: split, the fetcher's rule again (fetcher/deals.py, where it is explained). A deal
-- the listings no longer hold is none.
local _, ns = ...

local floor, ceil, min, max, sort, ipairs, huge, exp, log = floor, ceil, min, max, sort, ipairs, math.huge, math.exp, math.log
local strmatch, type, select, tonumber = strmatch, type, select, tonumber

local CUT = ns.game.cut -- percent: what a faction's auction house keeps of a sale (Game.lua)
local MARGIN = 10 -- percent
local MIN_PROFIT = 20
-- (the same figures for the snipes' price suggested: Snipes.lua)
ns.DEAL_RULES = {cut = CUT, margin = MARGIN, min_profit = MIN_PROFIT}
local SALE_DAYS = 2
local MARKET_SELLERS = 3
-- how a deal counts whose share of auctions that sell is not known
local UNKNOWN_RATE = .3
local MOST = 50
local FEW_SOLD, SWING, FALLING, CROWD_DAYS, STALE_HOURS = 5, 1.5, .7, 7, 12
-- the share of what the item's earlier deals said that must have come, for them not to count against it
local MISSED = .95
-- on how many days Forever AH must have seen an item for its market value to count
local KNOWN_DAYS = 3
-- the trust of a vendor's deal by the data alone (an estimate: as likely there as not, once read)
local VENDOR_DATA_TRUST = 50
-- a vendor's deal by the data alone: percent each unit must be under what a vendor gives, and copper it
-- must make at the least (estimates: the listing may be gone, or not what the data says)
local VENDOR_MARGIN, VENDOR_LEAST = 20, 100
-- from how many hours on a cheap price that stays counts against a deal, and after how many it takes all it can
local SAT_HOURS, SAT_FULL, SAT_LEAST = 3, 12, .35
-- how many of an item's earlier offers must have been judged, under which share of them holding it
-- counts against a deal, and the most it takes
local HELD_JUDGED, HELD_SHARE, HELD_LEAST = 3, .5, .5
-- how many days of sales may stay listed cheaper than the deal's price before it counts, and the most it takes
local AHEAD_DAYS, AHEAD_LEAST = .5, .4
-- from how many times what goes a day the units listed anew count against a deal, from how many
-- units a day on, and the most it takes
local RISING, RISING_UNITS, RISING_LEAST = 1.25, 5, .5
-- what a level still falling takes (Level.lua; an estimate)
local LEVEL_FACTOR = .8
local HOUSE_SOLD, NO_SHARE = 3.65, .4
-- the share of what sells a day that is the player's own of what they make: a lot so large fits, every unit over it
-- takes from its trust (ns.lot_trust), and "Earn" of NyoTrades Professions counts as many for a day
local MADE_SHARE = .25
ns.DEAL_RULES.made_share = MADE_SHARE
-- Trade Prince's figures (see the top): a posting's chance, and TSM's share on the rule's scale
local POSTING_BASE, POSTING_SHARE, PRICE_UNDER, LOT, TWO_DAYS = 1.977, 1.112, -.218, -.741, .67
local TSM_BASE, TSM_SLOPE, OLD_BASE, OLD_SLOPE, NEW_BASE, NEW_SLOPE = .088, .352, .065, .83, .230, .396

local function logit(p)
    return log(p / (1 - p))
end
local function logistic(x)
    return 1 / (1 + exp(-x))
end
local function rule_share(tsm_share)
    local old = (TSM_BASE + TSM_SLOPE * min(1, max(0, tsm_share)) - OLD_BASE) / OLD_SLOPE
    return logistic(NEW_BASE + NEW_SLOPE * logit(old))
end

-- as in fetcher/deals.py
local LOT_SHARE, REST_SHARE, MIN_REST, MAX_TIERS, MIN_MARGIN = .25, .25, 3, 8, 5
-- (the snipes tell a hit from a fallen market by the same: Snipes.lua)
ns.DEAL_RULES.lot_share, ns.DEAL_RULES.min_rest = LOT_SHARE, MIN_REST

-- The market of listings ({unit price, units}, cheapest first) from the tier `from` on: the middle unit
-- of their cheapest REST_SHARE, as split takes the rest's; nil without units.
function ns.rest_market(tiers, from)
    local units = 0
    for i = from, #tiers do
        units = units + tiers[i][2]
    end
    local middle, seen = ceil(max(1, ceil(units * REST_SHARE)) / 2), 0
    for i = from, units > 0 and #tiers or 0 do
        seen = seen + tiers[i][2]
        if seen >= middle then
            return tiers[i][1]
        end
    end
end

-- Listings ({unit price, units}, cheapest first) as an offer: the market of the rest and the lot's
-- tiers; nil when they hold none.
local function split(tiers)
    local total = 0
    for _, tier in ipairs(tiers) do
        total = total + tier[2]
    end
    local best_rest, best_k, best_profit
    local lot_units, lot_cost = 0, 0
    for k = 1, min(#tiers - 1, MAX_TIERS) do
        local price = tiers[k][1]
        lot_units, lot_cost = lot_units + tiers[k][2], lot_cost + price * tiers[k][2]
        local rest_units = total - lot_units
        if rest_units < MIN_REST or lot_units > total * LOT_SHARE then
            break
        end
        -- the rest's market: the middle unit of its cheapest REST_SHARE
        local middle, seen, rest = ceil(max(1, ceil(rest_units * REST_SHARE)) / 2), 0, nil
        for i = k + 1, #tiers do
            seen = seen + tiers[i][2]
            if seen >= middle then
                rest = tiers[i][1]
                break
            end
        end
        local net = floor(rest * (100 - CUT) / 100)
        if price * (100 + MIN_MARGIN) <= net * 100 then
            local profit = lot_units * net - lot_cost
            if not best_profit or profit > best_profit then
                best_rest, best_k, best_profit = rest, k, profit
            end
        end
    end
    if best_k then
        local lot = {}
        for k = 1, best_k do
            lot[k] = tiers[k]
        end
        return best_rest, lot
    end
end
ns.deal_split = split

-- The price a deal is checked against: the lower of the item's usual price and what TradeSkillMaster
-- says it goes for (what was paid for it when known, else its mean); nil when neither says anything.
-- Where the item's level is still falling (Level.lua) its recent level is one more price taken the
-- lowest of: the mean of the week before lags behind such a price (not with no_level: the rounds ask
-- so first for every item of the house's list, Live.lua, the level then for the candidates alone).
-- Second value: TradeSkillMaster's entry; third: true when both prices were there.
-- (The rounds pick their candidates by it too, Live.lua.)
function ns.check_price(key, id, no_level)
    local e, tsm = ns.price(key), ns.tsm(id, key)
    local ours, house = e and e.usual, tsm and tsm.market
    local known = key == tostring(id) and ns.known and ns.known(id)
    if known and known.days >= KNOWN_DAYS then
        ours = ours and min(ours, known.market) or known.market
    end
    local check = ours and house and min(ours, house) or ours or house
    local theirs = tsm and ((tsm.paid or 0) > 0 and tsm.paid or tsm.mean) or 0
    local both = ours ~= nil and (house ~= nil or theirs > 0)
    if check and theirs > 0 then
        check = min(check, theirs)
    end
    if check and tsm and tsm.recent then
        check = min(check, tsm.recent)
    end
    local level = not no_level and ns.level_of and ns.level_of(key)
    if level and level.kind == 'falling' then
        check = check and min(check, level.recent) or level.recent
    end
    return check, tsm, both
end

-- The trust of a deal of units of an item to be listed at sell, 0 to 100, and what took something off
-- it as a list of words (see the top). rest: what the rest of its listings ask; reading: what was read
-- of it live, if anything. a_day: what sells of it a day as the pages name it, for a lot made alone
-- (ns.lot_trust; a deal has none): its size counts against MADE_SHARE of that, 'slow' goes by it.
local function trust_of(key, tsm, both, rest, sell, units, reading, sat, took, judged, ahead, a_day)
    local taken, e = {}, ns.price(key)
    local doubt = 1
    local function take(word, factor)
        taken[#taken + 1] = {word, factor}
        doubt = doubt * factor
    end
    local paid = tsm and (tsm.paid or 0) > 0 and tsm.paid or nil
    local theirs = paid or tsm and tsm.mean or 0
    local sold = tsm and tsm.sold and tsm.sold * HOUSE_SOLD
    local listed = reading and reading.units or e and e.units
    -- the chance a posting sells, then that it has sold within two days
    local x = POSTING_BASE + POSTING_SHARE * logit(tsm and tsm.rate and rule_share(tsm.rate) or NO_SHARE)
    if paid and sell > 0 and sell < paid then
        x = x + PRICE_UNDER * log(max(.25, sell / paid))
    end
    local pace, room = a_day or sold, a_day and a_day * MADE_SHARE or sold
    local lot = room and units / max(1, room) or units
    if lot > 1 then
        x = x + LOT * log(lot)
    end
    local sells = 1 - (1 - logistic(x)) ^ TWO_DAYS
    local slow = pace and pace < FEW_SOLD
    if not sold then
        take('unknown', .8)
    end
    if slow then
        take('slow', pace < 1 and .6 or .85)
    end
    if tsm and not paid and not both then
        take('one', .8)
    end
    if (not reading and e and e.usual and e.market and e.market < e.usual * FALLING) or rest < theirs * FALLING then
        take('falling', .7)
    end
    if sold and listed and listed > sold * CROWD_DAYS then
        -- (what sells rarely has lost for that already)
        take('crowded', max(slow and .7 or .4, (sold * CROWD_DAYS / listed) ^ .5))
    end
    if e and e.usual and e.lo and e.hi > e.lo * SWING then
        take('swing', max(.4, exp(-(e.hi / e.lo - SWING))))
    end
    local made = ns.prices_made()
    if not reading and made and ns.now() - made > STALE_HOURS * 3600 then
        take('stale', .9)
    end
    -- (the deals bought of this item before: when they brought less than they said, or did not sell)
    local record = ns.ledger_record and ns.ledger_record(tonumber(strmatch(key, '^%d+')))
    if record and record.factor < MISSED then
        take('missed', max(.5, record.factor))
    end
    if sat and sat >= SAT_HOURS then
        take('sitting', max(SAT_LEAST, 1 - sat / SAT_FULL))
    end
    -- (what sells a day here: of what leaves the lists, the share that sells, or TSM's own sales a day,
    -- as the most a deal may hold is by: SALE_DAYS; the higher of the two, the measure being young and
    -- running low)
    local flow = ns.flow and ns.flow(key)
    local sells_here = max(flow and flow.gone * (tsm and tsm.rate and rule_share(tsm.rate) or NO_SHARE) or 0, tsm and tsm.sold or 0)
    if ahead and ahead > 0 and sells_here > 0 then
        local days = ahead / max(1, sells_here)
        if days > AHEAD_DAYS then
            take('ahead', max(AHEAD_LEAST, (AHEAD_DAYS / days) ^ .5))
        end
    end
    if flow and flow.posted >= RISING_UNITS and flow.posted > flow.gone * RISING then
        take('rising', max(RISING_LEAST, flow.gone * RISING / flow.posted))
    end
    if judged and judged >= HELD_JUDGED then
        local share = ((took or 0) + 1) / (judged + 2)
        if share < HELD_SHARE then
            take('unheld', max(HELD_LEAST, share / HELD_SHARE))
        end
    end
    if ns.level_moving and ns.level_moving(key) == 'falling' then
        take('level', LEVEL_FACTOR)
    end
    -- (a stable order: what took most first, then as they were found)
    for i, t in ipairs(taken) do
        t[3] = i
    end
    sort(taken, function(a, b)
        if a[2] ~= b[2] then
            return a[2] < b[2]
        end
        return a[3] < b[3]
    end)
    local risks = {}
    for i, t in ipairs(taken) do
        risks[i] = t[1]
    end
    return floor(100 * sells * doubt + .5), risks
end

-- what a vendor gives for an item, by the game; nil when it does not say or gives nothing
local function vendor_price(id)
    local info = C_Item and C_Item.GetItemInfo or GetItemInfo
    local price = info and select(11, info(id))
    return type(price) == 'number' and price > 0 and price or nil
end

-- the units of a reading listed under what a vendor gives, as a deal; nil when none
local function fit_vendor(offer)
    local reading = ns.live(offer.key)
    local tiers = reading and reading.tiers or offer.tiers
    local vendor = tiers and offer.key == tostring(offer.id) and vendor_price(offer.id)
    if not vendor then
        return
    end
    local units, cost, limit = 0, 0, nil
    for _, tier in ipairs(tiers) do
        local price = tier[1]
        local n = price < vendor and (reading or price * (100 + VENDOR_MARGIN) <= vendor * 100) and tier[2] or 0
        if n <= 0 then
            break
        end
        units, cost, limit = units + n, cost + n * price, price
    end
    local profit = units * vendor - cost
    if units == 0 or profit < (reading and MIN_PROFIT or max(MIN_PROFIT, VENDOR_LEAST)) then
        return
    end
    if not reading then
        local trust = min(VENDOR_DATA_TRUST, ns.rule.trust_good - 1)
        local verdict = trust >= ns.rule.trust_good and 'good' or trust >= ns.rule.trust_maybe and 'maybe' or 'skip'
        return {key = offer.key, id = offer.id, units = units, limit = limit, cost = cost, sell = vendor, profit = profit,
            trust = trust, verdict = verdict, expected = floor(profit * trust / 100 + .5), score = floor(profit * trust / 100 + .5), live = false, risks = {'stale'},
            safe = false, vendor = true, unverified = true, net = vendor, tiers = tiers}
    end
    return {key = offer.key, id = offer.id, units = units, limit = limit, cost = cost, sell = vendor, profit = profit,
        trust = 100, verdict = 'good', expected = profit, score = profit, live = true, risks = {}, safe = true, vendor = true, sure = true,
        net = vendor, tiers = reading.tiers}
end

-- What the item's advice (Window\GoodsTab.lua's ware: verdict, sold, grows) says to someone about to buy a deal
-- of it, where the advice itself speaks to who holds it ("hold until the price recovers" reads as "do
-- not buy" there). The Deals tab says this instead; the goods and the bags keep the advice as it is:
--   'buy'      cheap, and it sells (the advice's "buy more")
--   'recover'  under its usual price, it sells and its supply is not seen to grow: buy, list once the
--              price is back at the usual one (the advice's "hold" for a holder). Where the flow of its
--              supply is not known this holds too: the sentence says nothing of the supply.
--   'slow'     under its usual price but it sells slowly: a poor outlook, said so
--   'unknown'  under its usual price, and nothing says how well it sells: said so
--   'grows'    under its usual price but more is listed than leaves: the price may fall further
--   'dear'     the price is over its usual one already (the advice's "sell")
--   'falling'  its price level is still falling (Level.lua, the advice's ware.moving): whatever the price
--              against it, what is bought now is sold into a market that may be lower tomorrow
-- nil: nothing to say (fair, or no advice).
function ns.deal_outlook(ware)
    local verdict = ware and ware.verdict
    if ware and ware.moving == 'falling' then
        return 'falling'
    elseif verdict == 'buy' then
        return 'buy'
    elseif verdict == 'sell' then
        return 'dear'
    elseif verdict ~= 'hold' then
        return nil
    elseif ware.grows then
        return 'grows'
    elseif ware.sold == nil then
        return 'unknown'
    elseif ware.sold < ns.rule.buy_sold then
        return 'slow'
    elseif ns.vendor_beats(ware.key, ware.price) then
        -- (no "buy" where a vendor sells it for as little: Vendors.lua)
        return nil
    end
    return 'recover'
end

-- whether a unit bought at price makes MARGIN after the cut, sold for net (one unit after the cut)
function ns.deal_pays(price, net)
    return price * (100 + MARGIN) <= net * 100
end

-- What the player has up of an item already, and what they hold of it: the list of their own
-- listings ({unit price, units}; nil when none), and the units held in all. A reading leaves the own
-- listings out (the data does not), but they are in the way like any other's: they sell before what
-- is bought now where cheaper, and count to what sells in the days a lot is cut to. What lies in the
-- bags or the bank (as remembered: Bank.lua) or was bought of late and has not sold counts to that too: the same deal is not made again and
-- again while the cheap listings last. (The buy-ups count it so too: Buyup.lua.)
function ns.held_of(key, id)
    local mine_up, held = ns.own_listed and ns.own_listed(key) or nil, 0
    for _, mine in ipairs(mine_up or {}) do
        held = held + mine[2]
    end
    if key == tostring(id) then
        -- (the bags', and what the bank holds as remembered: Bank.lua)
        local count = C_Item and C_Item.GetItemCount or GetItemCount
        held = max(held + (count and count(id) or 0) + (ns.bank_count and ns.bank_count(id) or 0), ns.ledger_open and ns.ledger_open(id) or 0)
    end
    return mine_up, held
end

-- The trust of units of an item the player makes, to be listed at sell (copper): the deals' own rule, so that
-- a lot reads the same wherever it is judged: trust (0 to 100), its verdict ('good', 'maybe', 'skip') and what
-- took something off it (as a deal's risks). Armor and weapons too: the gear list's rule (Gear.lua) judges a
-- few pieces listed and knows no lot. What is held or up already counts to the lot, as for a deal. A lot made
-- was no cheap listing and no offer of the fetcher: no hours it sat, no record. The rest is what its listings
-- ask, the units ahead those read under sell (without a reading: not known). Its size is held against the
-- player's share of what sells a day by the figure the pages name (ns.sold_a_day), not against all the house
-- sells; without that figure every unit counts.
function ns.lot_trust(key, id, sell, units)
    local _, tsm, both = ns.check_price(key, id)
    local reading, e = ns.live(key), ns.price(key)
    local mine_up, held = ns.held_of(key, id)
    local rest, ahead = e and e.market, nil
    if reading then
        rest, ahead = ns.rest_market(reading.tiers, 1) or rest, 0
        for _, list in ipairs({reading.tiers, mine_up or {}}) do
            for _, tier in ipairs(list) do
                ahead = ahead + (tier[1] < sell and tier[2] or 0)
            end
        end
    end
    local a_day = ns.sold_a_day and ns.sold_a_day(key) or nil
    local trust, risks = trust_of(key, tsm, both, rest or sell, sell, units + held, reading, nil, nil, nil, ahead, a_day)
    return trust, trust >= ns.rule.trust_good and 'good' or trust >= ns.rule.trust_maybe and 'maybe' or 'skip', risks
end

-- A lot of tiers ({unit price, units}, cheapest first) to be sold at sell: the cheapest units that make
-- MARGIN after the cut, most units at most, within budget (copper). The units not bought that are
-- listed under the price to sell at (own: the player's own listings, among them) sell first; when more
-- of them are left than most (whole: than most less the units bought), the lot is sold at the cheapest
-- of them instead (less step copper: 0 for the deals, at that very price) and fitted again at that
-- price. Returns units, cost, limit (the dearest unit price bought), net (one unit after the cut),
-- ahead (the units left under the price to sell at) and the price to sell at. (The deals and the
-- buy-ups, Buyup.lua, fit their lots by it.)
-- buyable: only the first so many tiers may be bought (nil: all). The deals pass all the tiers of a
-- reading with the lot's count: the tiers after the lot are never bought, but they are listed all the
-- same, and those under the price to sell at count to what is left before the player's units, as a
-- tier of the lot not bought does.
function ns.fit_lot(tiers, sell, most, budget, own, step, whole, buyable)
    local units, cost, limit, net, ahead, fitted
    -- (each pass lowers the price to a price listed under it, the own listings' too: as many passes as
    -- there are such prices, and one more, end it; what is returned is all of the last pass, its price
    -- with it)
    for _ = 1, #tiers + #(own or {}) + 1 do
        fitted = sell
        net = floor(sell * (100 - CUT) / 100)
        units, cost, limit = 0, 0, nil
        -- left: the units not bought that are listed under the price to sell at; under: their cheapest
        local left, under, cut = 0, nil, false
        for i, tier in ipairs(tiers) do
            local price = tier[1]
            local n = 0
            if not cut and (not buyable or i <= buyable) and ns.deal_pays(price, net) then
                n = max(0, min(tier[2], most - units, floor((budget - cost) / price)))
            end
            if n > 0 then
                units, cost, limit = units + n, cost + n * price, price
            end
            if n < tier[2] then
                cut = true
                if price < sell then
                    left, under = left + tier[2] - n, under or price
                end
            end
        end
        for _, mine in ipairs(own or {}) do
            if mine[1] < sell then
                left, under = left + mine[2], min(under or mine[1], mine[1])
            end
        end
        ahead = left
        if units == 0 or left <= (whole and most - units or most < huge and most or units) then
            break
        end
        sell = under - (step or 0)
    end
    return units, cost, limit, net, ahead, fitted
end

-- An offer as a deal; nil when it is none. Second value: true when nothing says what the item sells for.
local function fit_market(offer)
    local key = offer.key
    local check, tsm, both = ns.check_price(key, offer.id)
    if not check then
        return nil, true
    end
    local rest, tiers, reading = offer.rest, offer.tiers, ns.live(key)
    if reading then
        local first = reading.tiers[1]
        if first and (first[3] or 0) >= MARKET_SELLERS
            and not (tsm and (tsm.sold or 0) > 0 and first[2] <= max(1, floor(tsm.sold * SALE_DAYS))) then
            return
        end
        rest, tiers = split(reading.tiers)
        if not rest then
            return
        end
    elseif not tiers then
        -- (an item a round found cheap, Live.lua: an offer only by its reading)
        return
    end
    -- (what a vendor sells without a limit for as little or less is not bought here: only the listings under his
    -- price, none: no deal; Vendors.lua)
    local buyable, asks = #tiers, key == tostring(offer.id) and ns.vendor_cost(offer.id) or nil
    for i, tier in ipairs(asks and tiers or {}) do
        if tier[1] >= asks then
            buyable = i - 1
            break
        end
    end
    if buyable == 0 then
        return
    end
    local asked = rest
    local most = tsm and tsm.sold and max(1, floor(tsm.sold * SALE_DAYS)) or huge
    local mine_up, held = ns.held_of(key, offer.id)
    local own = reading and mine_up or nil
    if most < huge then
        most = max(0, most - held)
    end
    -- (with a reading the lot is fitted among all its listings: those after the lot under the price to
    -- sell at are no part of the deal, but they sell before its units and count to ahead; the data's
    -- offer knows only its lot)
    local units, cost, limit, net, ahead, sell = ns.fit_lot(reading and reading.tiers or tiers, floor(min(rest, check)), most, huge, own, nil, nil, buyable)
    local profit = units * net - cost
    if units == 0 or profit < MIN_PROFIT then
        return
    end
    -- (read live and the cheapest unit now costs more than what sat there: that is gone)
    local sat = offer.sat
    if sat and reading and offer.mean and tiers[1] and tiers[1][1] > offer.mean then
        sat = nil
    end
    local trust, risks = trust_of(key, tsm, both, asked, sell, units + held, reading, sat, offer.took, offer.judged, ahead)
    local expected = floor(profit * trust / 100 + .5)
    return {key = key, id = offer.id, units = units, limit = limit, cost = cost, sell = sell, profit = profit,
        trust = trust, verdict = trust >= ns.rule.trust_good and 'good' or trust >= ns.rule.trust_maybe and 'maybe' or 'skip', expected = expected,
        score = expected, live = reading ~= nil, risks = risks, safe = trust >= ns.rule.trust_good, ahead = ahead,
        net = net, tiers = tiers}
end

-- What the cheapest n units of a deal come to (as many as it has, at most): how many, their cost, and
-- what they make after the cut, sold at the deal's price.
function ns.deal_part(deal, n)
    n = max(0, min(n, deal.units))
    local left, cost = n, 0
    for _, tier in ipairs(deal.tiers or {}) do
        local take = min(left, tier[2])
        left, cost = left - take, cost + take * tier[1]
        if left == 0 then
            break
        end
    end
    return n, cost, n * deal.net - cost
end

local function fit(offer)
    local deal, unchecked = fit_market(offer)
    local vendor = fit_vendor(offer)
    if vendor and (not deal or vendor.expected >= deal.expected) then
        return vendor, unchecked
    end
    return deal, unchecked
end

-- The deals, the best first, MOST at most; with money (copper: the player's gold, with the setting "only
-- deals I can pay for") those whose whole cost is more left out before MOST are taken, and the number
-- left out ahead of the last one taken the third value (nil: none). A deal is never cut to the gold. Each {key, id, units (to buy),
-- limit (the highest unit price among them), cost (of all), sell (the unit price to list them at),
-- profit (of all, after the cut), live (true: by what was read at the auction house just now), trust
-- (0 to 100), verdict ('good', 'maybe', 'skip'), safe (a good one), expected (the profit by the trust),
-- risks (see the top), ahead (the units that stay listed under `sell` after the buy), net (what one
-- unit brings after the cut), tiers (the listings its units are the cheapest of), fresh (true: found by a round at the auction house, the data has no offer of it),
-- scan (found so by a full scan's readings: that scan's at, Live.lua),
-- vendor (true: sold to a vendor at `sell`, not listed)}.
-- The good ones first, then those that may be; in each kind the fresh ones first, then by what a deal is
-- expected to make.
-- Without the fetcher's data (none, or too old to show) the addon works alone: the deals are those the
-- rounds at the auction house find, checked against TradeSkillMaster; then, while there are none, the
-- second value is 'alone'. Without TradeSkillMaster too they are checked against what the addon saw
-- at the auction house itself (Prices.lua), once that is days enough; before it has seen anything: 'nodata'.
-- Second value, when there are none: 'nodata' (no offers in the data), 'unchecked' (offers, but nothing
-- to check any against), 'none', or 'gold' (there are some, but all cost more than the gold). Kept until
-- something is read live; with a deal by a reading among them, for KEEP_LIVE seconds at most: a reading
-- ages without anything saying so. (What the gold leaves out is worked out at each asking: it is little.)
local KEEP_LIVE = 30
local NO_OFFERS = {}
local kept
local function own_version()
    return (ns.auctions_version and ns.auctions_version() or 0) .. ':' .. (ns.ledger_version and ns.ledger_version() or 0)
end
local function all_deals()
    local offers = ns.offers()
    local alone = not offers or ns.prices_alone()
    if not offers then
        if not ns.tsm_here() then
            return {}, 'nodata'
        end
        offers = NO_OFFERS
    end
    local k = kept
    -- (the player's gold changes with what they buy and sell, and so does what they hold of an item
    -- (ns.held_of: the bags' count, and the bank's remembered: ns.bank_version) and what a vendor pays is read anew: the deals are worked out anew
    -- when it changes. They do not depend on the gold itself: that is ns.deals's to leave out.)
    local gold = GetMoney and GetMoney() or 0
    -- (and the candidates found: a walk through a full scan's readings adds them, and lets them go,
    -- without a reading: Live.lua)
    local _, found = ns.live_found()
    if k and k.gold == gold and k.offers == offers and k.version == ns.live_version() and k.own == own_version() and k.found == found and k.bank == (ns.bank_version and ns.bank_version())
        and k.vendors == ns.vendor_version() and GetTime() < k.till then
        return k.deals, k.why, k.top
    end
    local deals, checked, seen = {}, false, {}
    for _, offer in ipairs(offers) do
        -- (armor and weapons: the gear list's, Gear.lua)
        if ns.deal_kind(offer.key, offer.id) ~= 'gear' then
            local deal, unchecked = fit(offer)
            checked = checked or not unchecked
            deals[#deals + 1] = deal
        end
        seen[offer.key] = true
    end
    -- and the items the rounds at the auction house found cheap, which the data has no offer of
    -- (and the full scan's: scan, the at of the scan that found it. It stays that scan's when a round reads
    -- the item anew and it is a deal still: what the scan added is counted until the scan's readings age)
    for _, candidate in ipairs(ns.live_found()) do
        local reading = not seen[candidate.key] and ns.deal_kind(candidate.key, candidate.id) ~= 'gear' and ns.live(candidate.key)
        if reading then
            local deal = fit(candidate)
            if deal then
                deal.fresh = true
                deal.scan = candidate.scan
                deals[#deals + 1] = deal
            end
        end
    end
    sort(deals, function(a, b)
        if (a.sure or false) ~= (b.sure or false) then
            -- (the vendor's deals read live first: what they make is certain; one by the data among the others)
            return a.sure == true
        elseif a.verdict ~= b.verdict then
            return a.verdict == 'good' or (a.verdict == 'maybe' and b.verdict == 'skip')
        elseif (a.fresh or false) ~= (b.fresh or false) then
            -- (what was listed since the data was made goes first: it is gone soonest)
            return a.fresh == true
        elseif a.score ~= b.score then
            return a.score > b.score
        end
        return a.key < b.key
    end)
    -- (what became of the deals read live: how long deals last, Fleeting.lua)
    if ns.fleeting_saw then
        ns.fleeting_saw(deals)
    end
    -- (all of them, in order: MOST are taken only after the gold has left out what it does not pay for,
    -- ns.deals, so that a deal the gold pays for is not lost behind MOST it does not)
    local top = {}
    for i = 1, min(#deals, MOST) do
        top[i] = deals[i]
    end
    k = {deals = deals, top = top, gold = gold, offers = offers, version = ns.live_version(), till = huge, own = own_version(), found = found, bank = ns.bank_version and ns.bank_version(),
        vendors = ns.vendor_version()}
    for _, deal in ipairs(deals) do
        if deal.live then
            k.till = GetTime() + KEEP_LIVE
            break
        end
    end
    k.why = #deals == 0 and (alone and 'alone' or #offers == 0 and #ns.live_found() == 0 and 'nodata' or not checked and 'unchecked' or 'none') or nil
    kept = k
    return k.deals, k.why, k.top
end
function ns.deals(money)
    local deals, why, top = all_deals()
    if not money then
        return top or deals, why
    end
    -- (the first MOST the gold pays for; those left out are counted as far as the list is taken)
    local paid, hidden = {}, 0
    for _, deal in ipairs(deals) do
        if #paid >= MOST then
            break
        elseif deal.cost <= money then
            paid[#paid + 1] = deal
        else
            hidden = hidden + 1
        end
    end
    return paid, why or (#paid == 0 and 'gold' or nil), hidden > 0 and hidden or nil
end

ns.deals = ns.timed('deals', ns.deals)

-- How many of the deals the last full scan found that nothing had before (neither the data nor a round),
-- while that scan's readings count: those the Deals tab shows (with the setting "only deals I can pay
-- for" those the gold pays for; and by the player's choice of what to show, ns.deal_shown, Window\DealsTab.lua),
-- and as a second value those it hides by that choice (what the gold leaves out is not counted: the
-- player chose not to see it). The window's top and the companion say it.
function ns.scan_new_deals()
    local at = ns.live_scan_at and ns.live_scan_at()
    if not at then
        return 0, 0
    end
    local budget = GetMoney and GetMoney() or 0
    if ns.budget then
        budget = ns.budget()
    end
    local shown, hidden = 0, 0
    for _, deal in ipairs((ns.deals(budget))) do
        if deal.scan == at then
            if not ns.deal_shown or ns.deal_shown(deal) then
                shown = shown + 1
            else
                hidden = hidden + 1
            end
        end
    end
    return shown, hidden
end
