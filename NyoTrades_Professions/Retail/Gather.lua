-- WoW Retail's window (on Forever not loaded; its first line leaves at once should a client load it all
-- the same): the gathering entries of the expansion shown (herbs, ores, …: the game's gathering recipes,
-- Retail\List.lua's recipe.gathering), what their finds are worth and what is worth gathering. No frame
-- here (Retail\Frame.lua draws it).
--   a find      per quality tier the game names an item for (Retail\Quality.lua, ns.find_items: the ways
--               it may name them, down to the one item of the entry; none, and its row says "no price"): its price as
--               NyoTrades reckons a product's (Crafts.lua, ns.craft_product_brings: a price only asked at
--               its usual price, capped at what its level carries), what one brings after the cut, how
--               many sell a day on this realm (NyoTrades' reader, ns.sold_a_day; none yet: too little data)
--   the words   what is worth gathering: of the finds that sell (the rule sells_ok), the one that brings the
--               most; else the dearest of those whose sales are known, that nothing sells much; with none
--               known, that sales are too little data yet; then what still gives skill
-- Nothing is guessed from names, and gold per hour is not said: that needs the player's own gathering.
local _, ns = ...
if not (ns.nt and ns.nt.game and ns.nt.game.id == 'retail') then
    return
end
local nt = ns.nt
local L = ns.L

local ipairs, type, tostring, format, concat = ipairs, type, tostring, format, table.concat

-- how many entries the skill sentence names at most (the rest: "+N")
local NAMED = 3

-- The finds of a gathering entry: {{tier, item, sell, net, sold}}, the tiers as the game names them; one
-- without an item where it names none. Second value: whether the game still owed the items.
function ns.finds(recipe)
    -- (owed: no way of the game's names an item now, or only for some of the qualities; asked again)
    local items, owed = ns.find_items(recipe.id)
    local out = {}
    for tier, item in ipairs(items or {}) do
        local net, sell = nt.craft_product_brings(item, 1)
        out[tier] = {tier = tier, item = item, sell = sell, net = net, sold = nt.sold_a_day and nt.sold_a_day(tostring(item)) or nil}
    end
    if #out == 0 then
        out[1] = {tier = 1}
    end
    return out, owed
end

-- what is worked out for the profession's gathering entries, while the list, the prices and the names stay
local kept, kept_of = nil, nil

-- The words over all gathering entries of the expansion shown: a list of sentences, nil where it has none
function ns.gather_words()
    local recipes = ns.recipes()
    local of = tostring(recipes) .. ':' .. ns.prices_stamp() .. ':' .. ns.names_turn()
    if kept and kept_of == of then
        return kept
    end
    local owed = false
    -- (the best of those that sell; the dearest of those whose sales are known, and of all)
    local best, dearest, dearest_any, priced = nil, nil, nil, false
    local skill, entries = {}, 0
    for _, recipe in ipairs(recipes) do
        if recipe.gathering then
            entries = entries + 1
            local finds, missing = ns.finds(recipe)
            owed = owed or missing
            for _, find in ipairs(finds) do
                if find.net then
                    priced = true
                    find.many = #finds > 1
                    if not dearest_any or find.net > dearest_any.net then
                        dearest_any = find
                    end
                    if find.sold ~= nil then
                        if not dearest or find.net > dearest.net then
                            dearest = find
                        end
                        if find.sold >= nt.rule.sells_ok and (not best or find.net > best.net) then
                            best = find
                        end
                    end
                end
            end
            if recipe.skill then
                skill[#skill + 1] = recipe.name
            end
        end
    end
    if entries == 0 then
        return nil, owed
    end
    local said = {}
    local name = ns.retail_name
    local money = ns.retail_money
    if not priced then
        said[1] = L.R_G_NOPRICE
    elseif best then
        said[1] = best.many and format(L.R_G_BEST, name(best.item), money(best.sell), best.tier, nt.sold_text(best.sold))
            or format(L.R_G_BEST_ONE, name(best.item), money(best.sell), nt.sold_text(best.sold))
    elseif dearest then
        said[1] = format(L.R_G_NONE_SELL, name(dearest.item), money(dearest.sell))
    else
        said[1] = format(L.R_G_FEW_DATA, name(dearest_any.item), money(dearest_any.sell))
    end
    if #skill > 0 then
        local named = {}
        for i = 1, math.min(NAMED, #skill) do
            named[i] = skill[i]
        end
        local list = concat(named, ', ') .. (#skill > NAMED and ' ' .. format(L.MORE_MATERIALS, #skill - NAMED) or '')
        said[#said + 1] = format(L.R_G_SKILL, list)
    else
        said[#said + 1] = L.R_G_NO_SKILL
    end
    kept, kept_of = not owed and said or nil, not owed and of or nil
    return said, owed
end
