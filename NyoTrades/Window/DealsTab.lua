-- The Deals tab: which deals it shows, and what a deal bought does. (Window\Core.lua says which
-- file of the window holds what.)
local _, ns = ...
local dash = ns.window_dash

local type = type
-- (the window's parts from its earlier files: Core.lua says which file holds what)
local bought_deals, bought_units = dash.bought_deals, dash.bought_units

-- What a purchase that starts now is bought as, at the click (Search.lua keeps it until the purchase is
-- made, so that a drawing or another tab in between changes nothing): on the Deals tab its row's deal
-- (of the mass goods, gear or the shopping plan), on the Snipes tab the hit as its buy panel has it,
-- before the gold is spent (Snipes.lua's ns.snipe_deal offers only the units the gold pays for); false
-- on any other tab (the Bags tab's rows are no advice to buy: what dash.deal_of still holds of the last
-- Deals drawing is not what was bought).
function ns.deal_buying(key)
    if dash.view == 'snipes' and key then
        return (ns.snipe_deal(key)) or false
    elseif dash.view == 'deals' and key then
        return dash.deal_of[key] or false
    end
    return false
end

-- What the journal notes of where a purchase came from (Journal.lua's o, r, g, x, y): its list, the
-- risk words it carried, the kind of the item's price level then (Level.lua; none where unknown or
-- short), for a snipe hit the price for one it was judged to resell at, for a gear deal the longer end
-- of the wait it named (days).
local function note_from(key, from, deal, expect)
    if ns.journal_from then
        local level = ns.level_of and ns.level_of(key)
        local kind = level and level.kind ~= 'unknown' and level.kind ~= 'short' and level.kind or nil
        local wait = type(deal.wait) == 'table' and tonumber(deal.wait[2]) or nil
        ns.journal_from(key, from, deal.risks, kind, expect, wait)
    end
end

-- Units of a deal were bought (Search.lua): the next deal is chosen at the next drawing. A deal of
-- single auctions is bought one a click: it stays chosen while more of it are listed at its price.
-- row: what it was bought as at the click (ns.deal_buying; false: no row of the Deals or Snipes tab);
-- nil where nothing was kept (a call of its own): then the row of the tab shown, the same rule.
-- A snipe hit is no deal: journaled as a snipe (no d, t, v), its resale price promised in the ledger as
-- a deal's is (Results.lua and the start page's hit rate count it); none without a price it was judged
-- against. A vendor's deal is journaled as one (o=vendor): its units go to a vendor, no sale is seen.
function ns.deal_bought(key, n, row)
    bought_units[key] = (bought_units[key] or 0) + (n or 1)
    if row == nil then
        row = ns.deal_buying(key)
    end
    local snipe = row and row.snipe and row or nil
    local deal, reading = row and not row.snipe and row or nil, ns.search_reading()
    if snipe then
        local sell = type(snipe.sell) == 'number' and snipe.sell >= 1 and snipe.sell or nil
        note_from(key, 'snipe', snipe, sell)
        if sell and ns.ledger_promised then
            ns.ledger_promised(snipe.id or tonumber(key), n or 1, sell)
        end
    end
    if deal and ns.journal_deal then
        ns.journal_deal(key, deal.sell, deal.trust, deal.verdict)
        note_from(key, deal.vendor and 'vendor' or deal.planned and 'plan' or deal.gear and 'gear' or 'deal', deal)
    end
    -- (what goes to a vendor is not listed: no price to list it at, nothing promised)
    if deal and not deal.vendor and type(deal.sell) == 'number' and deal.sell >= 1 then
        dash.db.deal_sell = type(dash.db.deal_sell) == 'table' and dash.db.deal_sell or {}
        dash.db.deal_sell[key] = {price = deal.sell, at = ns.now()}
        -- (and for the ledger: what the deal said, to be held against what comes of it)
        if ns.ledger_promised then
            ns.ledger_promised(deal.id, n or 1, deal.sell)
        end
    end
    if deal and reading and not reading.commodity and reading.auction and reading.auction.price <= deal.limit
        and bought_units[key] < deal.units then
        return
    end
    bought_deals[key] = true
    if dash.view == 'deals' and dash.selected == key then
        dash.selected = nil
    end
end

-- Whether the Deals tab shows a deal: only the safe ones, when the player has asked for that; and what
-- is better left not at all, unless the player wants to see those too. (What a full scan added is
-- counted by it too: Deals.lua, ns.scan_new_deals.)
-- (each list its own "only the safe ones": db.safe_only for the mass goods, db.gear_safe_only for gear)
function ns.deal_shown(deal)
    return (deal.safe or not (deal.gear and dash.db.gear_safe_only or not deal.gear and dash.db.safe_only)) and (dash.db.risky or deal.verdict ~= 'skip') and true or false
end
