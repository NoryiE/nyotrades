-- The shopping plan: of the deals now, the lots that together fit the player's gold and bring the most,
-- a lot whose gold comes back soon weighing more than one that lies for days. The Deals tab's fourth
-- list shows it (Window\PlanTab.lua), the start page's buy rows are its lots, and the companion's page
-- says it in a sentence (Advisor.lua).
--
-- The rules:
--   gold      the player's now (GetMoney), also with the setting "only deals I can pay for" off
--   deals     the good ones of the mass goods (deal.safe; a vendor's deal read live, deal.sure, among
--             them); no gear. Taken before the gold leaves out a deal whose whole lot costs more
--             (Deals.lua, ns.deals): a part of such a lot may still fit
--   steps     a deal is taken a tier at a time, the cheapest first; where the gold or a cap ends inside a
--             tier, as many units of it as fit. A step's cost and profit are the deal's own figures for
--             its first units (ns.deal_part): the plan never promises more than the deal does
--   worth     a step's profit / its cost x speed; speed = a day / the guessed time the lot up to and with
--             that step takes to sell (Window\Trade.lua's sell_forecast, as the side says it), held
--             between FASTEST and SLOWEST; where nothing says, UNKNOWN; a sure vendor's deal FASTEST. So a
--             lot back in a few hours is worth up to three times one that takes a day, one that lies
--             three days a third
--   order     the step worth the most that still fits is taken, until none fits (among equals the
--             deals' own order); the lots in the order they were first taken
--   per item  ITEM_SHARE at most in one item of what the player trades with: the gold now and what the
--             goods bought through NyoTrades and not sold yet cost (Results.lua, ns.held_goods: the
--             ledger's lots); what is held of an item counts against its share. So the plan's lots are
--             bought one after the other without the next ones shrinking: what a purchase takes from the
--             gold it adds to the goods. Not for a sure vendor's deal (its gold is back at the vendor)
--   least     a lot that makes less than a deal must make at the least (Deals.lua's MIN_PROFIT,
--             ns.DEAL_RULES.min_profit) is dropped, the one that makes least first, and the plan worked
--             out again without it, one at a time: its gold goes to the others, and a lot that makes the
--             least with it stays
--   deposit   the game says a deposit only at the auction house, for what is in the bags. What one unit
--             cost at the player's last post of the item is kept by its name (Sell.lua, NyoTradesDB.
--             deposits; an estimate: that post's hours may be others): that much is left unspent for each
--             unit planned. Where none is kept, none is left. Not for a vendor's deal (not posted)
--   lost      a lot that takes longer to sell than one listing of LISTING (the longest the game has: 24
--             hours) is posted again, and each listing that runs out loses its deposit (Ledger.lua: given
--             back on a sale, lost when it runs out). With S the guessed time to sell (the one worth goes by,
--             held at SLOWEST at most) and P = S / LISTING rounded up, the units still unsold at each
--             posting again lose theirs, the lot taken to sell evenly: lost = deposit kept x units x the
--             sum over k = 1 .. P - 1 of (1 - k x LISTING / S). It comes off the step's profit (so off worth,
--             least, and the lot's profit and expected). A lot sold within one listing loses none; where
--             nothing says how long it takes, or no deposit is kept, none is counted. The deposit kept is
--             taken as it is, whatever the hours of the post it was kept from (never scaled: the addon has
--             no rule for how a deposit grows with the hours). The gold left unspent stays one deposit a
--             unit: only one listing's is laid down at a time.
-- Kept until the deals (a new list of them: Deals.lua), the gold or the ledger change; nothing per frame.
-- Not kept where deposits are kept and the game had not loaded a lot's name yet (its deposit not known):
-- worked out again at the next asking.
local _, ns = ...

local floor, ceil, min, max, ipairs, pairs, type, next = floor, ceil, min, max, ipairs, pairs, type, next

local DAY = 86400
local FASTEST, SLOWEST, UNKNOWN = 8 * 3600, 3 * DAY, 2 * DAY
local ITEM_SHARE = .5
-- seconds: the longest listing the game has, the last of its durations (Game.lua, hours: 24 h on
-- Forever); a lot slower than one is posted again
local LISTING = ns.game.hours[#ns.game.hours] * 3600

-- The deposits a lot of units is guessed to lose by running out and being posted again (see the top):
-- each (copper a unit), secs (the guess to sell all; nil: none counted)
local function lost_deposits(each, units, secs)
    if not (secs and each > 0 and units > 0) then
        return 0
    end
    local s = min(secs, SLOWEST)
    local share = 0
    for k = 1, ceil(s / LISTING) - 1 do
        share = share + (1 - k * LISTING / s)
    end
    -- (to the copper: the shares are floats, 0.8 may come out a hair under or over)
    return floor(each * units * share + .5)
end
ns.plan_lost_deposits = lost_deposits

-- The seconds the first units of a deal are guessed to take to sell, nil where nothing says (a
-- vendor's deal: 0, a vendor buys at once).
local function seconds(deal, units)
    if deal.vendor then
        return 0
    end
    local forecast = ns.window_kit and ns.window_kit.sell_forecast
    if not forecast then
        return nil
    end
    local reading = ns.live(deal.key)
    local _, secs = forecast(deal.key, deal.id, deal.sell, units, reading and reading.tiers, units)
    return secs
end

-- What one unit's posting is left unspent for (see the top): copper, 0 where nothing is kept. Second
-- value true where deposits are kept but the game has not loaded the item's name yet (it is asked for).
local function deposit_each(deal)
    local db = type(NyoTradesDB) == 'table' and NyoTradesDB or nil
    if deal.vendor or not (db and type(db.deposits) == 'table' and next(db.deposits)) then
        return 0
    end
    local info = C_Item and C_Item.GetItemInfo or GetItemInfo
    local name = info and info('item:' .. deal.id)
    if not name then
        if ns.item_info then
            ns.item_info(deal.key)
        end
        return 0, true
    end
    local each = db.deposits[name]
    return type(each) == 'number' and each > 0 and each or 0
end

-- How many units of a deal's next step fit (s: the deal as planned so far), the unit price of that
-- step, and whether the cap per item is what holds it back: the rest of the tier its units end in, no
-- more than the gold left (with the deposit) and the cap leave room for.
local function next_step(s, left)
    local deal, start = s.deal, 0
    for _, tier in ipairs(deal.tiers or {}) do
        local stop = min(start + tier[2], deal.units)
        if stop > s.units then
            local price = tier[1]
            local n = min(stop - s.units, floor(left / (price + s.each)))
            local capped = false
            if not deal.sure then
                local room = max(0, floor((s.cap - s.cost) / price))
                capped = room < n
                n = min(n, room)
            end
            -- (the deposit is rounded up for the whole lot: one unit fewer where that tips it over)
            while n > 0 and price * n + ceil(s.each * (s.units + n)) - s.deposit > left do
                n = n - 1
            end
            return max(0, n), price, capped
        end
        start = start + tier[2]
        if start >= deal.units then
            break
        end
    end
    return 0
end

-- the plan by the greedy rule (see the top) over the deals not dropped; caps: [item ID] = copper the
-- item may still take
local function fill(gold, deals, dropped, caps)
    local states, taken, left, unnamed = {}, {}, gold, false
    for _, deal in ipairs(deals) do
        if not dropped[deal] then
            local each, unknown = deposit_each(deal)
            unnamed = unnamed or unknown == true
            states[#states + 1] = {deal = deal, units = 0, cost = 0, profit = 0, deposit = 0, each = each, cap = caps[deal.id] or 0}
        end
    end
    while true do
        local best
        for _, s in ipairs(states) do
            -- (a deal's next step stays what it was while the deal is not taken from and the step still
            -- fits the gold left: the gold only goes down, and what did not fit before does not now;
            -- one with no step that fits has none later either: done)
            if not s.done and (not s.next or s.next.need > left) then
                local n, price = next_step(s, left)
                s.next, s.done = nil, n == 0
                if n > 0 then
                    local units, cost, profit = ns.deal_part(s.deal, s.units + n)
                    local secs = seconds(s.deal, units)
                    local held = s.deal.sure and FASTEST or max(FASTEST, min(SLOWEST, secs or UNKNOWN))
                    local deposit = ceil(s.each * units)
                    -- (the deposits lost to listings run out come off the profit, not the gold set aside)
                    local lost = lost_deposits(s.each, units, secs)
                    profit = profit - lost
                    s.next = {units = units, cost = cost, profit = profit, deposit = deposit, price = price, lost = lost, secs = secs,
                        need = cost - s.cost + deposit - s.deposit, worth = (profit - s.profit) / max(1, cost - s.cost) * DAY / held}
                end
            end
            if s.next and (not best or s.next.worth > best.next.worth) then
                best = s
            end
        end
        if not best then
            break
        end
        local step = best.next
        left = left - step.need
        if best.units == 0 then
            taken[#taken + 1] = best
        end
        best.units, best.cost, best.profit, best.deposit, best.limit, best.next = step.units, step.cost, step.profit, step.deposit, step.price, nil
        best.lost, best.secs = step.lost, step.secs
    end
    -- (a lot the cap held back: with the gold that is left, the cap alone keeps it from another unit)
    for _, s in ipairs(taken) do
        local _, _, capped = next_step(s, left)
        s.capped = capped
    end
    return taken, unnamed
end

-- the lot of a deal as planned: the deal itself with the planned units, what they cost and make, the
-- dearest unit price among them; whole (the deal), secs (the guess, as seconds), deposit (left
-- unspent), lost (the deposits guessed lost, already off profit), capped (the cap per item held it back)
local function lot_of(s)
    local lot = {}
    for k, v in pairs(s.deal) do
        lot[k] = v
    end
    lot.units, lot.cost, lot.profit, lot.limit = s.units, s.cost, s.profit, s.limit
    lot.expected = floor(s.profit * s.deal.trust / 100 + .5)
    lot.score = lot.expected
    lot.whole, lot.deposit, lot.planned, lot.capped = s.deal, s.deposit, true, s.capped or nil
    -- (the guess of its last step, made for these very units: not asked again)
    lot.secs, lot.lost = s.secs, s.lost or 0
    return lot
end

-- The plan for the player's gold now: {gold, lots (in order, each a deal of its planned units: lot_of),
-- cost, profit (after the cut, the deals' own figures), expected (by the trust), deposit (left unspent),
-- left (the gold not spent on the lots), secs (the longest guess till a lot is sold; nil where one of
-- them has none), capped (the lots the cap per item held back, in order), why (when there are no lots:
-- the deals' own why, 'nodata', 'unchecked', 'alone', 'none'; else 'nosafe' no good deal, or 'gold'
-- none of them fits the gold)}.
local kept
function ns.shopping_plan()
    local gold = GetMoney and GetMoney() or 0
    local deals, why = ns.deals(nil)
    local ledger = ns.ledger_version and ns.ledger_version() or 0
    if kept and kept.deals == deals and kept.gold == gold and kept.ledger == ledger then
        return kept.plan
    end
    local safe = {}
    for _, deal in ipairs(deals) do
        if deal.safe and not deal.gear then
            safe[#safe + 1] = deal
        end
    end
    -- (what each item may take: its share of what the player trades with, less what is held of it)
    local goods, held = 0, {}
    if ns.held_goods then
        goods, held = ns.held_goods()
    end
    local caps = {}
    for _, deal in ipairs(safe) do
        caps[deal.id] = max(0, floor((gold + goods) * ITEM_SHARE) - (held[deal.id] or 0))
    end
    local least, dropped, taken, unnamed = ns.DEAL_RULES.min_profit, {}, nil, false
    while true do
        taken, unnamed = fill(gold, safe, dropped, caps)
        local worst
        for _, s in ipairs(taken) do
            if s.profit < least and (not worst or s.profit < worst.profit) then
                worst = s
            end
        end
        if not worst then
            break
        end
        dropped[worst.deal] = true
    end
    local plan = {gold = gold, lots = {}, cost = 0, profit = 0, expected = 0, deposit = 0, secs = 0, capped = {}}
    for i, s in ipairs(taken) do
        local lot = lot_of(s)
        plan.lots[i] = lot
        plan.cost, plan.profit, plan.expected = plan.cost + lot.cost, plan.profit + lot.profit, plan.expected + lot.expected
        plan.deposit = plan.deposit + lot.deposit
        plan.secs = plan.secs and lot.secs and max(plan.secs, lot.secs) or nil
        plan.capped[#plan.capped + 1] = lot.capped and lot or nil
    end
    plan.left = gold - plan.cost
    if #plan.lots == 0 then
        plan.secs = nil
        plan.why = #deals == 0 and (why or 'none') or #safe == 0 and 'nosafe' or 'gold'
    end
    kept = not unnamed and {deals = deals, gold = gold, ledger = ledger, plan = plan} or nil
    return plan
end

ns.shopping_plan = ns.timed('plan', ns.shopping_plan)

-- the Deals tab's fourth list shown (kept with the settings, NyoTradesDB.deal_list; Gear.lua's switch)
function ns.plan_list_on()
    return type(NyoTradesDB) == 'table' and NyoTradesDB.deal_list == 'plan'
end
