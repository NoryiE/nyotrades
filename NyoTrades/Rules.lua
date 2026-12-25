-- The rules: the figures the addon's advice turns on, in one place. Each has the value it comes with
-- and the least and the most it may be. The companion (fetcher/companion.py) may give other values,
-- worked out from what came of the advice (Journal.lua): Companion.lua's NyoTradesCompanion.rules,
-- {name = value}. A value given is kept within its rule's bounds; a name that is no rule, or a value
-- that is no number, is left out. Without the companion, or with NyoTradesDB.rules_off set, every rule
-- has the value it comes with.
--
-- ns.rule.<name> is a rule's value now; ns.RULES the rules as {name, value it comes with, least, most,
-- how it is said ('percent': against usual, with its sign; 'share': a percentage; else a plain figure)},
-- in the order they are shown in.
-- "percent against usual": 5 is 5 % over what the item usually goes for, -10 is 10 % under it.
local _, ns = ...

local ipairs, type, min, max = ipairs, type, math.min, math.max

ns.RULES = {
    -- the advice on an item (Window\GoodsTab.lua, ware_of)
    {'sell_over', 5, 2, 25, 'percent'},       -- percent against usual from which it is "sell"
    {'hold_under', -10, -25, -3, 'percent'},  -- percent against usual from which down it is "hold"
    {'buy_under', -20, -40, -8, 'percent'},   -- percent against usual from which down it is "buy more", when it sells
    {'buy_sold', 5, 1, 30},        -- units sold a day an item needs for "buy more"
    {'grows', 25, 10, 60, 'share'},         -- percent more posted than gone from which the supply grows
    {'shrinks', 10, 5, 40, 'share'},        -- percent more gone than posted from which it shrinks
    -- a few units far under the usual price are bait, not the price
    {'bait_share', 50, 30, 70, 'share'},    -- percent of the usual price under which a listing may be bait
    {'bait_units', 5, 1, 20},      -- units together at most
    -- a price far over the usual one that hardly anyone asks is theirs, not the market's
    {'lone_over', 50, 25, 150, 'percent'},    -- percent against usual, while few list it
    {'lone_sellers', 2, 1, 4},     -- sellers at most
    {'lone_units', 5, 1, 20},      -- units at most, where the game does not say how many sellers
    {'lone_far', 200, 100, 500, 'percent'},   -- percent against usual, while nothing says how much is listed
    -- how well an item sells, in words
    {'sells_fast', 50, 10, 200},   -- units a day from which it "sells fast"
    {'sells_ok', 5, 1, 20},        -- units a day from which it "sells"
    -- the colours of "against usual" for a buyer (the search)
    {'seek_cheap', -10, -30, -3, 'percent'},  -- percent from which down a price is green
    {'seek_dear', 20, 5, 60, 'percent'},      -- percent from which up it is orange
    -- the player's own prices
    {'own_dear', 20, 5, 60, 'percent'},       -- percent against usual from which an auction's price is orange
    {'own_far', 50, 25, 150, 'percent'},      -- percent from which the cheapest auction is "too dear" all the same
    {'post_low', -10, -30, -3, 'percent'},    -- percent against usual under which a price to post at is warned of
    -- the deals (Deals.lua)
    {'trust_good', 70, 55, 90},    -- trust from which a deal is a good one
    {'trust_maybe', 40, 25, 60},   -- trust from which it may be one
    -- the chance to sell at a price (Chance.lua)
    {'chance_sold', 70, 30, 100, 'share'},  -- percent of the units gone a day counted as sold
    {'chance_under', 30, 0, 80, 'share'},   -- percent of what others list anew that comes in ahead while waiting
    {'chance_spread', 40, 20, 100},         -- how far the figure a day may stray, in hundredths (the least)
    {'chance_spread_tsm', 80, 40, 200},     -- the same for TSM's figure of the region
    {'chance_high', 70, 50, 90, 'share'},   -- percent from which the chance is "high"
    {'chance_mid', 40, 20, 60, 'share'},    -- percent from which it is "medium"
    {'chance_most', 90, 70, 95, 'share'},   -- the most a chance is said to be
}

ns.rule = {}

-- Sets every rule: the value given for it, kept within its bounds, else the one it comes with (off:
-- all as they come). Returns how many rules have a value of their own.
function ns.rules_apply(given, off)
    local own = 0
    for _, rule in ipairs(ns.RULES) do
        local name, value = rule[1], rule[2]
        local other = not off and type(given) == 'table' and given[name] or nil
        if type(other) == 'number' and other == other then
            other = max(rule[3], min(rule[4], other))
            if other ~= value then
                value, own = other, own + 1
            end
        end
        ns.rule[name] = value
    end
    -- (pairs stay in order: the second of each no further than the first)
    local rule = ns.rule
    rule.sells_ok = min(rule.sells_ok, rule.sells_fast)
    rule.trust_maybe = min(rule.trust_maybe, rule.trust_good)
    rule.hold_under = min(rule.hold_under, rule.sell_over)
    rule.buy_under = min(rule.buy_under, rule.hold_under)
    rule.chance_high = min(rule.chance_high, rule.chance_most)
    rule.chance_mid = min(rule.chance_mid, rule.chance_high)
    return own
end

ns.rules_apply()

ns.on_login(function()
    ns.rules_apply(type(NyoTradesCompanion) == 'table' and NyoTradesCompanion.rules or nil,
        type(NyoTradesDB) == 'table' and NyoTradesDB.rules_off)
end)
