-- Selling: the figures and sentences the Sell tab and the player's auctions share, in one place, so
-- that the list, the side and the companion's page (Advisor.lua) say one thing. No window here
-- (Window\SellTab.lua and Window\AuctionsTab.lua draw it).
--
--   ns.sell_lowest(key, tiers, id)   the cheapest price others list an item at that is no bait
--   ns.undercut_facts(auction)       an auction others undercut: by how much, the units ahead, how long
--                                    they take to sell, whether to leave it or take it down and post it
--                                    again, and what taking it down costs
--   ns.undercut_words(auction)       the same in sentences
--   ns.sell_breakdown(...)           what a post brings: price, the house's cut, what arrives, the
--                                    deposit, the profit against what the units cost
--   ns.house_compare(key, here)      the price here against the neutral house's (Blackwater)
--
-- Nothing here is a forecast: the time ahead is the units ahead at what sells in a day (TSM's region
-- figure for one house), and others may list cheaper meanwhile.
local _, ns = ...
local L = ns.L

local floor, ceil, min, max, ipairs, type, format, tostring, concat = floor, ceil, min, max, ipairs, type, format, tostring, table.concat

local DAY = 86400
local CUT = ns.game.cut -- percent the auction house keeps of a sale (Game.lua)
-- The neutral house's cut, in percent (Game.lua; nil: not known); when set, the comparison shows the
-- figure after the cut and may add the sentence. (The addon has no figure for it, and none is assumed.)
local NEUTRAL_CUT = ns.game.neutral_cut
-- How much more an item must bring in the neutral house after both cuts, in percent, before that is
-- said: the trip there takes time, and it may sell slower (an estimate)
local HOUSE_GAP = 20
-- What decides between leaving an auction up and taking it down (ns.undercut_facts; estimates, no
-- figure of their own): the units ahead of it must sell, at what sells in a day, within the time the
-- auction has left, else it is taken down and posted again at the price the Sell tab would start with
-- (Window\SellTab.lua, post_price). It is left up instead where only bait lies under it, where the game did not
-- say how long it has left (nothing is assumed), where posting again would bring less after the cut
-- than a vendor pays ('keep'), or less than the units cost ('hold': the deposit is lost on top).

local GREEN, RED, GRAY, ORANGE = '|cff40c040', '|cffe05050', '|cff9d9d9d', '|cffff9933'
-- A price to post at this many times under the cheapest other one gives much away: the Sell tab does
-- not start with what a deal counted on then (Window\SellTab.lua, post_price), and says so of a price typed.
local FAR_UNDER = 2

-- whether a price to post at is FAR_UNDER times under the cheapest other one (nil: none known)
function ns.far_under(price, cheapest)
    return price ~= nil and price > 0 and cheapest ~= nil and price * FAR_UNDER < cheapest
end

-- The price near the usual one to post at: the price from which the goods advise to sell (ware.sell_at),
-- at most a copper under the cheapest other one (lowest, nil: none known); nil without a usual price.
-- The Sell tab's button "usual" and the side's words (Window\GoodsTab.lua, item_words) say the same.
function ns.usual_post(ware, lowest)
    return ware and ware.usual and ware.sell_at and (lowest and min(ware.sell_at, max(1, lowest - 1)) or ware.sell_at) or nil
end

-- A copper under the cheapest is the price to start with, but where a copper is more than MATCH_SHARE
-- percent of it (under 20c: 5c, 4c is a fifth less) the very price: being as cheap puts the units in
-- line all the same. For the Sell tab's price (Window\SellTab.lua, post_price) and posting again (undercut_facts,
-- through it); the button "undercut" still goes a copper under. (An estimate.)
local MATCH_SHARE = 5

-- how many copper under the cheapest other price to start at: 1, or 0 where a copper is too much of it
function ns.undercut_by(cheapest)
    return cheapest and 100 > MATCH_SHARE * cheapest and 0 or 1
end

local function after_cut(price, cut)
    return floor(price * (100 - (cut or CUT)) / 100)
end

-- what a vendor gives for one of an item: the game's figure, else Forever AH's; nil when nothing says
local function vendor_of(id)
    local info = C_Item and C_Item.GetItemInfo or GetItemInfo
    local vendor = info and id and select(11, info('item:' .. id))
    if type(vendor) == 'number' and vendor > 0 then
        return vendor
    end
    local known = ns.known and ns.known(id)
    return known and type(known.vendor) == 'number' and known.vendor > 0 and known.vendor or nil
end
-- (the tooltip's line of it, Tooltip.lua)
ns.vendor_of = vendor_of

-- What the units of an item in the bags bring at the price the Sell tab would start with (Window\SellTab.lua,
-- post_price, of the reading given), after the cut, less what they cost (Results.lua,
-- ns.held_cost_known: only units whose cost is known for sure, never a guess). For the Sell tab's
-- column "profit", so that a row says what the side's "profit against your purchase" says. The deposit
-- is not in it. nil where no unit's cost is known, or no price. {units (those of a known cost), of (all
-- in the bags), price, net, cost, profit, part (true: some units' cost is not known, left out)}.
-- Kept until the readings, the ledger or the data change, a lot is marked done, or GAIN_SECONDS pass (a deal's price, the
-- setting of undercutting): a list of the bags is drawn often.
local GAIN_SECONDS = 30
local gain_kept, gain_stamp = {}, nil
function ns.bag_gain(carried, tiers)
    if not (carried and type(carried.id) == 'number' and carried.count and ns.post_price and ns.held_cost_known) then
        return
    end
    local stamp = tostring(ns.live_version and ns.live_version()) .. ':' .. tostring(ns.ledger_version and ns.ledger_version()) .. ':'
        .. tostring(ns.prices_made and ns.prices_made()) .. ':' .. floor(GetTime() / GAIN_SECONDS)
        .. ':' .. tostring(ns.results_done_version and ns.results_done_version())
    if stamp ~= gain_stamp then
        gain_kept, gain_stamp = {}, stamp
    end
    -- (and by what the price to start with goes by: the price and the usual one the goods take)
    local ware = carried.ware
    local key = carried.key .. ':' .. carried.count .. ':' .. tostring(ware and ware.price) .. ':' .. tostring(ware and ware.usual)
    local kept = gain_kept[key]
    if kept == nil then
        kept = false
        local units, spent, part = ns.held_cost_known(carried.id, carried.count, 'bags')
        if units > 0 then
            local price = ns.post_price(carried, tiers)
            if price and price > 0 then
                -- (what one cost, a part of a copper a whole one, as the side counts it)
                local cost, net = ceil(spent / units) * units, after_cut(price) * units
                kept = {units = units, of = carried.count, price = price, net = net, cost = cost, profit = net - cost, part = part or nil}
            end
        end
        gain_kept[key] = kept
    end
    return kept or nil
end

-- A percent as it is said: "<1" for one that rounds to nothing.
local function percent_text(percent)
    return percent >= 1 and tostring(percent) or '<1'
end

-- The cheapest price others list an item at that is no bait (the rules bait_share and bait_units, as
-- the price to post at is found: Window\SellTab.lua, post_price): nil and why when there is none ('none':
-- nobody else lists it, 'bait': only bait). A reading leaves the player's own listings out (Live.lua,
-- Search.lua), so they are never the cheapest here.
function ns.sell_lowest(key, tiers, id)
    if not (tiers and tiers[1]) then
        return nil, 'none'
    end
    local e = ns.price(key)
    -- (the price level, Level.lua: after a fall of over half, the units at the new level are no bait)
    local usual = ns.level_price(key) or ns.check_price and ns.check_price(key, id) or e and e.market
    local bait = 0
    for _, tier in ipairs(tiers) do
        if usual and tier[1] < usual * ns.rule.bait_share / 100 and bait + tier[2] <= ns.rule.bait_units then
            bait = bait + tier[2]
        else
            return tier[1]
        end
    end
    return nil, 'bait'
end

-- What taking an auction down costs: the deposit. Exact where NyoTrades saw its posting made with its
-- deposit (Ledger.lua's postings, by the auction's ID; through the Sell tab or the game's own window):
--   'exact'     that posting's deposit for one, times the units still up
-- Else known only of an auction NyoTrades posted (the journal's line of the post, by the auction's ID;
-- one whose posting was seen without a deposit is 'none'). It is an estimate: what one unit of the item cost in
-- deposit at its last post (Sell.lua keeps it by the item's name, with that post's hours since this
-- was made) times the units still up. How a deposit grows with the hours the addon has no rule for (the
-- game works it out: Sell.lua, ns.post_deposit), so it is never scaled:
--   'same'      the journal's line and the deposit kept say the same hours: the estimate
--   'maybe'     the journal's line says no hours: the estimate, said with "the duration may differ"
--   'hours'     the two say other hours: no figure (stored, hours: which)
--   'none'      NyoTrades posted it, but no deposit is kept, or one without hours while the line has them
--   'elsewhere' its posting not seen
-- Returns the copper (nil when not told), the kind, and for 'hours' the hours of the deposit kept and of
-- the auction.
local function deposit_of(auction)
    local seen = ns.ledger_posting and ns.ledger_posting(auction.id)
    if seen and seen.deposit > 0 and seen.n > 0 then
        return max(1, floor(seen.deposit / seen.n * auction.count + .5)), 'exact'
    end
    local posted = ns.journal_post and ns.journal_post(auction.id)
    if not posted then
        return nil, seen and 'none' or 'elsewhere'
    end
    local name = ns.item_info and ns.item_info(auction.key)
    local db = type(NyoTradesDB) == 'table' and NyoTradesDB or {}
    local each = name and type(db.deposits) == 'table' and db.deposits[name]
    local stored = name and type(db.deposit_hours) == 'table' and db.deposit_hours[name]
    stored = type(stored) == 'number' and stored or nil
    if type(each) ~= 'number' or each <= 0 then
        return nil, 'none'
    elseif posted.hours and stored and posted.hours ~= stored then
        return nil, 'hours', stored, posted.hours
    elseif posted.hours and not stored then
        return nil, 'none'
    end
    return max(1, floor(each * auction.count + .5)), posted.hours and 'same' or 'maybe'
end

-- "3 hours", "1 hour", "8 days": how long the units ahead take
local function span_words(seconds)
    local days = seconds / DAY
    if days >= 2 then
        return format(L.UC_DAYS, floor(days + .5))
    end
    local hours = max(1, floor(seconds / 3600 + .5))
    return hours == 1 and L.UC_HOURS_ONE or format(L.UC_HOURS, hours)
end
-- (the same words for the units a deal leaves before its own: Window\Detail.lua)
ns.span_words = span_words

-- An auction others undercut, by the live reading of its item; nil when it is not undercut or nothing
-- was read (or the reading is old: ns.live). {ahead (units listed under its price), lowest (the cheapest
-- other price that is no bait, when it is under the auction's; nil: only bait is, bait_only), under and
-- percent (by how much: copper and percent of its price), sold (units a day, TSM; nil when not known),
-- seconds (how long the units ahead take to sell at that), left_unknown (the game did not say how long
-- it has left), relist (the price the Sell tab would start with: Window\SellTab.lua's post_price, its lift to
-- what the units cost included), compete (that price before the lift: the one that undercuts), net and
-- compete_net (one after the cut at each), vendor, cost and cost_basis (what one of the units up cost:
-- Results.lua's ns.held_cost, 'lots' or 'mean'), loss (compete_net under cost), below_vendor (net under
-- the vendor's price), advice, deposit, deposit_kind (deposit_of), deposit_hours {kept, auction}}.
-- advice: 'wait' (only bait under it; its time left not known; or the units ahead are gone before it
-- ends), 'keep' (posting again brings less than a vendor pays), 'hold' (posting again under the others
-- brings less than the units cost), 'cancel' (take it down and post it again), nil (sales not known).
-- The one rule for the list, the side and the companion's page (Window\AuctionsTab.lua's ns.auction_advice).
function ns.undercut_facts(auction)
    local reading = not auction.sold and ns.live(auction.live or auction.key)
    if not reading then
        return
    end
    local ahead = 0
    for _, tier in ipairs(reading.tiers) do
        if tier[1] < auction.price then
            ahead = ahead + tier[2]
        end
    end
    if ahead == 0 then
        return
    end
    local f = {ahead = ahead, left_unknown = ns.auction_left(auction) == nil}
    local lowest = ns.sell_lowest(auction.key, reading.tiers, auction.item)
    if lowest and lowest < auction.price then
        f.lowest, f.under = lowest, auction.price - lowest
        f.percent = floor(f.under / auction.price * 100 + .5)
        local cost, basis
        if ns.held_cost then
            -- (units up as auctions: of the oldest lots, Results.lua)
            cost, basis = ns.held_cost(auction.item, auction.count)
        end
        f.cost, f.cost_basis = cost and ceil(cost) or nil, cost and basis or nil
        local as_carried = {key = auction.key, id = auction.item, count = auction.count, ware = ns.ware_of and ns.ware_of(auction.key) or nil, up = true}
        if ns.post_price then
            f.relist, f.compete = ns.post_price(as_carried, reading.tiers)
        end
        f.relist = f.relist and f.relist > 0 and f.relist or max(1, lowest - ns.undercut_by(lowest))
        f.compete = f.compete and f.compete > 0 and f.compete or f.relist
        f.net, f.compete_net = after_cut(f.relist), after_cut(f.compete)
        f.vendor = vendor_of(auction.item)
        f.loss = f.cost ~= nil and f.compete_net < f.cost
        f.below_vendor = f.vendor ~= nil and f.net < f.vendor
    else
        f.bait_only = true
    end
    local tsm = ns.tsm(auction.item, auction.key)
    if tsm and (tsm.sold or 0) > 0 then
        f.sold = tsm.sold
        f.seconds = ahead / tsm.sold * DAY
    end
    if f.bait_only or f.left_unknown or f.seconds and f.seconds <= ns.auction_left(auction) then
        f.advice = 'wait'
    elseif f.below_vendor then
        f.advice = 'keep'
    elseif f.loss then
        f.advice = 'hold'
    elseif f.sold then
        f.advice = 'cancel'
    end
    local kept, auction_hours
    f.deposit, f.deposit_kind, kept, auction_hours = deposit_of(auction)
    f.deposit_hours = kept and {kept, auction_hours} or nil
    return f
end

-- what one of the units cost, in words, by its basis: what was paid for the oldest lots, the mean, or
-- what the materials of what the player made cost (as far as known)
local function cost_words(f)
    local key = f.cost_basis == 'mean' and 'UC_PAID_MEAN' or f.cost_basis == 'made' and 'UC_PAID_MADE' or f.cost_basis == 'made_part' and 'UC_PAID_MADE_PART'
        or 'UC_PAID_LOTS'
    return format(L[key], ns.money(f.cost))
end

-- The facts in sentences: by how much and how many are ahead; at what sells a day when it is the
-- auction's turn, or how long the units ahead take; what taking it down costs; and posting it again,
-- at what and what that brings. Never advised under what a vendor pays or what the units cost, nor on
-- a time left that is not known, nor against bait. nil when the auction is not undercut.
-- split: two lists instead, what the side says first (the first two sentences and a warning: posting
-- again under what a vendor pays or what the units cost) and the rest, for "More" (ItemText.lua's rule).
function ns.undercut_words(auction, f, split)
    f = f or ns.undercut_facts(auction)
    if not f then
        return nil
    end
    local money = ns.money
    local said, warn = {}, {}
    local function finish()
        if not split then
            return concat(said, ' ')
        end
        local lead, rest = {}, {}
        for i, sentence in ipairs(said) do
            local into = (i <= 2 or warn[i]) and lead or rest
            into[#into + 1] = sentence
        end
        return lead, rest
    end
    if f.under then
        said[1] = format(f.ahead == 1 and L.UC_BY_ONE or L.UC_BY, money(f.under), percent_text(f.percent), f.ahead)
    else
        said[1] = format(f.ahead == 1 and L.UC_AHEAD_ONE or L.UC_AHEAD, f.ahead)
    end
    if f.bait_only then
        said[2] = L.UC_BAIT
        return finish()
    end
    local rate = f.sold and (f.sold >= 1 and format(L.UC_RATE, floor(f.sold + .5)) or L.UC_RATE_FEW)
    if f.left_unknown then
        -- (the facts, how long the units ahead take where that is known, and that its time is not)
        if rate then
            said[#said + 1] = format(L.UC_TAKES, rate, span_words(f.seconds))
        end
        said[#said + 1] = L.UC_LEFT_UNKNOWN
        return finish()
    elseif f.advice == 'wait' then
        said[2] = f.seconds < DAY and format(L.UC_WAIT_DAY, rate) or format(L.UC_WAIT, rate, floor(f.seconds / 3600 + .5))
        return finish()
    end
    said[2] = rate and format(L.UC_LONG, rate, span_words(f.seconds)) or L.UC_NO_RATE
    if f.advice == 'keep' then
        said[#said + 1] = format(L.UC_VENDOR, money(f.relist), money(f.net), money(f.vendor))
        warn[#said] = true
        return finish()
    elseif f.advice == 'hold' then
        said[#said + 1] = format(L.UC_HOLD, money(f.compete), money(f.compete_net), cost_words(f))
        warn[#said] = true
        return finish()
    end
    local kind = f.deposit_kind
    said[#said + 1] = kind == 'exact' and format(L.UC_COST_EXACT, money(f.deposit)) or kind == 'same' and format(L.UC_COST, money(f.deposit)) or kind == 'maybe' and format(L.UC_COST_MAYBE, money(f.deposit))
        or kind == 'hours' and format(L.UC_COST_HOURS, f.deposit_hours[1], f.deposit_hours[2])
        or kind == 'none' and L.UC_COST_NONE or L.UC_COST_UNKNOWN
    said[#said + 1] = format(L.UC_RELIST, money(f.relist), money(f.net))
    return finish()
end

-- What a post of n units at a unit price brings, as short lines {label, value}: the price (one and all),
-- the house's cut, what arrives; the deposit (nil: the game did not say) with what becomes of it; and
-- where what one unit cost is known (paid: Results.lua's ns.held_cost, by its basis 'lots' or 'mean'),
-- the profit or loss against it, the mean said as such. Made goods (basis 'made', 'made_part'): against
-- what their materials cost; where that is known only in part, said so (and with none of it known, only
-- that). Empty without a price.
-- The cut is taken of one unit and times the units: a trade good's units may sell to several buyers, each
-- sale cut by itself, so that is what arrives at the least (at most n copper under a cut of the whole),
-- and it agrees with every other "after the cut" of the window (Window\GoodsTab.lua, ware.net and the side's lines).
-- name: the item's (nil: none said). Where units of it came back unsold since its last sale (Ledger.lua,
-- ns.ledger_returns), a sentence of that takes the deposit's note's place (with or without a deposit
-- said); its third field, 2, is its rank when the side is too low (Window\Trade.lua: after the notes).
function ns.sell_breakdown(unit, n, deposit, paid, basis, name)
    if not (type(unit) == 'number' and unit > 0 and type(n) == 'number' and n > 0) then
        return {}
    end
    local money = ns.money
    local gross, net = unit * n, after_cut(unit) * n
    local lines = {
        {L.SB_PRICE, format(L.SB_PRICE_EACH, money(unit), money(gross))},
        {format(L.SB_CUT, CUT), '-' .. money(gross - net)},
        {L.SB_GET, GREEN .. money(net) .. '|r'},
    }
    if type(deposit) == 'number' then
        lines[#lines + 1] = {L.SB_DEPOSIT, money(deposit)}
    end
    local back = name and ns.ledger_returns and ns.ledger_returns(name)
    if back then
        -- (the postings seen are fewer than the mails where they were not all seen: those not said)
        lines[#lines + 1] = {ORANGE .. (back.posted >= back.back and format(L.SB_RETURNS, back.posted, back.back, money(back.lost))
            or format(L.SB_RETURNS_BACK, back.back, money(back.lost))) .. '|r', '', 2}
    elseif type(deposit) == 'number' then
        lines[#lines + 1] = {GRAY .. L.SB_DEPOSIT_NOTE .. '|r', ''}
    end
    local made = basis == 'made' or basis == 'made_part'
    if type(paid) == 'number' and paid > 0 then
        local profit = net - floor(paid * n + .5)
        lines[#lines + 1] = profit >= 0 and {made and L.SB_PROFIT_MADE or L.SB_PROFIT, GREEN .. '+' .. money(profit) .. '|r'}
            or {made and L.SB_LOSS_MADE or L.SB_LOSS, RED .. '-' .. money(-profit) .. '|r'}
        if basis == 'mean' then
            lines[#lines + 1] = {GRAY .. L.SB_MEAN_NOTE .. '|r', ''}
        elseif basis == 'made_part' then
            lines[#lines + 1] = {GRAY .. L.SB_MADE_PART_NOTE .. '|r', ''}
        end
    elseif basis == 'made_part' then
        lines[#lines + 1] = {GRAY .. L.SB_MADE_NONE_NOTE .. '|r', ''}
    end
    return lines
end

-- An item's price here (here: one unit's, as the side shows it) against what the neutral house lists it
-- at (the data's market there); nil without both. {here, there, here_net (after this house's cut), sold
-- (units a day here, nil when not known; the neutral house's is not known), cut (the neutral house's,
-- nil: not known), there_net and worth (only with a cut: whether it brings HOUSE_GAP percent more there)}.
-- cut: the neutral house's cut to take (the tests); NEUTRAL_CUT when not given.
function ns.house_compare(key, here, cut)
    if cut == nil then
        cut = NEUTRAL_CUT
    end
    local entry = key and ns.price(key, true)
    local there = entry and entry.market
    if not (type(here) == 'number' and here > 0 and type(there) == 'number' and there > 0) then
        return nil
    end
    local c = {here = here, there = there, here_net = after_cut(here), sold = ns.sold_a_day and ns.sold_a_day(key) or nil, cut = cut}
    if type(cut) == 'number' then
        c.there_net = after_cut(there, cut)
        c.worth = c.there_net >= c.here_net * (1 + HOUSE_GAP / 100)
    end
    return c
end

-- the comparison as aligned lines {label, value}: here, the neutral house, and without its cut a line
-- that it is not known and not taken off
function ns.house_lines(c)
    local money = ns.money
    local sold = c.sold and format(L.HC_SOLD, c.sold >= 1 and tostring(floor(c.sold + .5)) or '<1')
    local lines = {
        {L.HC_HERE, money(c.here) .. '  \194\183  ' .. format(L.HC_NET, money(c.here_net)) .. (sold and '  \194\183  ' .. sold or '')},
        {L.TT_BLACKWATER, money(c.there) .. (c.there_net and '  \194\183  ' .. format(L.HC_NET, money(c.there_net)) or '')},
    }
    if not c.there_net then
        lines[3] = {GRAY .. L.HC_CUT_UNKNOWN .. '|r', ''}
    end
    return lines
end

-- a sentence only where the neutral house's cut is known and it brings enough more there; nil otherwise
function ns.house_words(c)
    if not (c and c.worth) then
        return nil
    end
    return format(L.HC_SAY, ns.money(c.there_net), ns.money(c.here_net))
end
