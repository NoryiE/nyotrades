-- WoW Retail's window (on Forever not loaded; its first line leaves at once should a client load it all
-- the same): what the recipe chosen is worth, per tier of its materials, and NyoTrades' judgement of it in
-- words. No frame here (Retail\Frame.lua draws it).
--   a tier      every material slot with tiers at that tier (Retail\Quality.lua): what its units cost
--               bought now, the quality the game predicts, the item made at it and what the units made
--               bring sold, the profit; with concentration the same again, and the profit it adds per
--               concentration point. Reckoned by NyoTrades' own reckoning of a recipe's row (Crafts.lua:
--               ns.craft_material_cost walks a live reading's tiers for the units needed and takes a
--               vendor's guess where the house lists none; ns.craft_product_brings takes a price only asked
--               at its usual price and caps a price over what its level carries, then the cut), so that a
--               tier is reckoned as Forever's rows are
--   the word    NyoTrades' one rule (Crafts.lua: ns.craft_judge, ns.craft_verdict) over the best tier's
--               plain making: all materials bought, no concentration
--   sentences   one: with which materials it pays and whether concentration raises it; then, as on
--               Forever (its Advice.lua, the same texts), what the sales say or what a skill point costs.
--               The sentence never says more than the word: where only concentration would make it pay,
--               it says first that it does not pay without. A figure not worked out is never said.
-- A recipe not learned is judged the same where the game predicts for it (asked once, never waited for:
-- foreseen); where it does not, one that makes qualities has its costs and one sentence.
-- One that makes gear (no price for gear on Retail: Prices.lua, ns.unpriced_gear),
-- one the game predicts no quality for, one without usable materials: its one sentence, and no profit.
local _, ns = ...
if not (ns.nt and ns.nt.game and ns.nt.game.id == 'retail') then
    return
end
local nt = ns.nt
local L = ns.L

local ipairs, type, tostring, format, floor, ceil, max = ipairs, type, tostring, format, math.floor, math.ceil, math.max

local function money(copper)
    return nt.money(max(0, floor(copper + .5)))
end
ns.retail_money = money

local function name_of(id)
    return (nt.item_info and (nt.item_info(tostring(id)))) or format(nt.L.ADV_NAMELESS, tostring(id))
end
ns.retail_name = name_of

-- (names the game had not loaded yet: what was worked out with them is worked out again)
local names = 0
function ns.names_moved()
    names = names + 1
end
function ns.names_turn()
    return names
end

-- whether making it may still raise the skill (as Forever's Advice.lua: 0 sure, 1 likely)
local function for_skill(recipe)
    return recipe.skill and recipe.difficulty <= 1
end

-- NyoTrades' prices as they stand (a live reading, the data): what is worked out with them holds till
-- they move
function ns.prices_stamp()
    return tostring(nt.live_version and nt.live_version()) .. ':' .. tostring(nt.prices_made and nt.prices_made())
        .. ':' .. tostring(nt.vendor_version and nt.vendor_version())
end

-- what is worked out, by recipe ID, while NyoTrades' prices, the skill, the names, the profession and the
-- game's list as read stay (Retail\List.lua reads it anew as it changes); never where the game still owed
-- an answer (a prediction, the items of a quality): asked again then
local kept = {}
local function stamp(recipe)
    return ns.prices_stamp() .. ':' .. ns.skill_stamp() .. ':' .. names .. ':' .. ns.profession_kept() .. ':' .. tostring(recipe.learned)
        .. ':' .. tostring((ns.recipes()))
end

-- Whether the game predicts for a recipe not learned that makes qualities: every tier's plain making, and
-- its items by quality. The game is asked for it once; a none is remembered till the list is read anew, and
-- so is one with concentration (with_none).
local refused, with_none, refused_of = {}, {}, nil
local function foreseen(id, tiers)
    local list = ns.recipes()
    if refused_of ~= list then
        refused, with_none, refused_of = {}, {}, list
    end
    if refused[id] then
        return false
    end
    for tier = 1, tiers do
        if not ns.operation(id, tier, false) then
            refused[id] = true
            return false
        end
    end
    refused[id] = not ns.quality_items(id) or nil
    return not refused[id]
end

-- The worth of a recipe (from Retail\List.lua): {case, tiers, many, kind, said}, nil while the game has
-- not said its materials. case: 'unlearned' (not learned, and nothing
-- predicted of its qualities), 'gear', 'none' (it makes no item: nothing to judge),
-- 'nomaterials' (no required material the window can price), 'noforecast' (it makes qualities, but the
-- game predicts none), 'priced' (the judgement). tiers: {tier, cost (nil: a material without any price),
-- quality, item, brings, profit, conc = {quality, cost, brings, profit, per_point}}; profit only in the
-- case 'priced'.
function ns.worth(recipe)
    local s = recipe and ns.schematic(recipe.id)
    if not s then
        return nil
    end
    local now = stamp(recipe)
    local k = kept[recipe.id]
    if k and k.stamp == now then
        return k.worth
    end
    local id = recipe.id
    local owed = false
    local costs, brought = {}, {}
    local function cost_of(item, units)
        local key = item .. 'x' .. units
        if costs[key] == nil then
            costs[key] = nt.craft_material_cost(item, units) or false
        end
        return costs[key] or nil
    end
    local function brings(item)
        if not item then
            return nil
        end
        if brought[item] == nil then
            brought[item] = nt.craft_product_brings(item, s.yield) or false
        end
        return brought[item] or nil
    end
    local w = {case = 'priced', tiers = {}, many = s.tiers > 1}
    -- (w.owed: the game still owes an answer; Retail\Frame.lua asks again a few times, and says it loads)
    local forecast = recipe.qualities and (recipe.learned or foreseen(id, s.tiers))
    local predicted = false
    for tier = 1, s.tiers do
        local t = {tier = tier, cost = 0}
        for _, slot in ipairs(s.slots) do
            local cost = cost_of(ns.slot_item(slot, tier), slot.units)
            t.cost = t.cost and cost and t.cost + cost or nil
        end
        local op = forecast and ns.operation(id, tier, false) or nil
        owed = owed or forecast and not op
        t.quality = op and op.quality or nil
        predicted = predicted or op ~= nil
        if t.quality then
            owed = owed or not ns.quality_items(id)
        end
        t.item = ns.product(id, t.quality)
        t.brings = brings(t.item)
        -- (a learned one is asked as ever, whatever the game answered before it was learned)
        local with = op and (recipe.learned or not with_none[id]) and ns.operation(id, tier, true) or nil
        if op and not with and not recipe.learned then
            with_none[id] = true
        end
        owed = owed or op ~= nil and not with
        if with and with.cost > 0 then
            t.conc = {quality = with.quality, cost = with.cost, brings = brings(ns.product(id, with.quality))}
        end
        w.tiers[tier] = t
    end
    -- (nothing is waited for of one not learned)
    owed = owed and recipe.learned
    local first = w.tiers[1].item or s.item
    if not first then
        w.case = 'none'
    elseif not recipe.learned and recipe.qualities and not forecast then
        w.case = 'unlearned'
    elseif nt.unpriced_gear(first) then
        w.case = 'gear'
    elseif #s.slots == 0 then
        w.case = 'nomaterials'
    elseif recipe.qualities and not predicted then
        w.case = 'noforecast'
    end
    if w.case ~= 'priced' then
        w.said = w.case == 'unlearned' and {L.R_UNLEARNED} or w.case == 'gear' and {L.R_GEAR} or w.case == 'noforecast' and {L.R_NO_FORECAST}
            or w.case == 'nomaterials' and {L.NO_MATERIALS} or {}
        w.owed = owed or nil
        kept[id] = not owed and {stamp = now, worth = w} or nil
        return w
    end
    -- the profits; the best tier by its plain making (the lowest of equal ones)
    local best
    for _, t in ipairs(w.tiers) do
        t.profit = t.cost and t.brings and t.brings - t.cost or nil
        local c = t.conc
        if c and t.cost and c.brings then
            c.profit = c.brings - t.cost
            c.per_point = t.profit and (c.profit - t.profit) / c.cost or nil
        end
        if t.profit and (not best or t.profit > best.profit) then
            best = t
        end
    end
    -- NyoTrades' judgement of the best tier's plain making (all bought: nothing held is counted), or of the
    -- first where none has a profit (it then says what has no price)
    local t = best or w.tiers[1]
    local row = {reagents = {}, brings = t.brings, yield = s.yield}
    for _, slot in ipairs(s.slots) do
        local item = ns.slot_item(slot, t.tier)
        local cost = cost_of(item, slot.units)
        -- (nothing is held in the plain making: no value of one held is needed)
        row.reagents[#row.reagents + 1] = {item, slot.units, unit = cost and cost / slot.units}
    end
    local key = t.item and tostring(t.item)
    row.sold = key and nt.sold_a_day and nt.sold_a_day(key) or nil
    row.sells = row.sold ~= nil and row.sold >= nt.rule.sells_ok or nil
    local judge = nt.craft_judge(row)
    w.judge = judge
    w.kind = judge and nt.craft_verdict(judge, for_skill(recipe)) or nil
    w.best = best
    w.said = ns.worth_words(w, recipe)
    w.owed = owed or nil
    kept[id] = not owed and {stamp = now, worth = w} or nil
    return w
end

-- the tier whose concentration brings the most profit, where any brings one: that tier
local function best_with_concentration(w)
    local best
    for _, t in ipairs(w.tiers) do
        local c = t.conc
        if c and c.profit and c.profit > 0 and (not best or c.profit > best.conc.profit) then
            best = t
        end
    end
    return best
end

-- The sentences of a judged recipe (case 'priced'): the materials and concentration in one, then the
-- sales or the skill as Forever's window says them
function ns.worth_words(w, recipe)
    local said = {}
    local function say(sentence)
        said[#said + 1] = sentence
    end
    local judge, kind, best = w.judge, w.kind, w.best
    if not judge then
        return said
    end
    if kind == 'noprice' then
        say(judge.unknown == 0 and L.ADVICE_S_NOPRICE_PRODUCT or format(L.ADVICE_S_NOPRICE_MATERIAL, name_of(judge.unknown)))
        return said
    end
    local one = not w.many
    if best.profit > 0 then
        local c = best.conc
        if not (c and c.profit and c.per_point) then
            say(one and format(L.R_PAYS_ONE, money(best.profit)) or format(L.R_PAYS, best.tier, money(best.profit)))
        elseif c.profit > best.profit then
            say(one and format(L.R_PAYS_CONC_ONE, money(best.profit), money(c.profit), money(c.per_point))
                or format(L.R_PAYS_CONC, best.tier, money(best.profit), money(c.profit), money(c.per_point)))
        else
            say(one and format(L.R_PAYS_NOCONC_ONE, money(best.profit)) or format(L.R_PAYS_NOCONC, best.tier, money(best.profit)))
        end
    else
        local conc = best_with_concentration(w)
        local c = conc and conc.conc
        if c and c.per_point then
            say(one and format(L.R_CONC_ONLY_ONE, money(c.profit), money(c.per_point)) or format(L.R_CONC_ONLY, conc.tier, money(c.profit), money(c.per_point)))
        elseif c then
            say(one and format(L.R_CONC_ONLY_ONE_NP, money(c.profit)) or format(L.R_CONC_ONLY_NP, conc.tier, money(c.profit)))
        elseif best.profit == 0 then
            say(L.R_EVEN)
        else
            -- (a tier without a price is not judged: then only those with one are spoken of)
            local unpriced = false
            for _, tier in ipairs(w.tiers) do
                unpriced = unpriced or tier.profit == nil
            end
            say(one and format(L.R_LOSES_ONE, money(-best.profit)) or format(unpriced and L.R_LOSES_PRICED or L.R_LOSES, best.tier, money(-best.profit)))
        end
    end
    -- (as Forever's Advice.lua says them, by the same texts)
    if kind == 'pays' then
        say(format(L.ADVICE_S_SELLS, nt.sold_text(judge.sold)))
    elseif kind == 'unsold' then
        local sold = judge.sold
        say(sold == nil and L.ADVICE_S_SALES_FEW or sold > 0 and format(L.ADVICE_S_SALES_LOW, nt.sold_text(sold)) or L.ADVICE_S_SALES_NONE)
    elseif kind == 'skill' then
        local word = nt.L['CRAFT_SKILL_' .. recipe.difficulty]
        local gap, sure = judge.gap, recipe.difficulty == 0
        say(gap == 0 and format(L.ADVICE_S_SKILL_FREE, word) or format(sure and L.ADVICE_S_SKILL or L.ADVICE_S_SKILL_LEAST, word,
            money(sure and ceil(-gap / max(1, recipe.ups or 1)) or -gap)))
    end
    return said
end
