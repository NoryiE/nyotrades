-- WoW Retail's window (on Forever not loaded; its first line leaves at once should a client load it all
-- the same): what the game says of the recipe chosen, and only of that one, so that opening the window
-- walks no recipe's schematic.
--   schematic   its material slots (GetRecipeSchematic): per slot the items of its quality tiers (each tier
--               its own item ID), the units, the game's slot kinds; how many tiers the recipe has is read
--               from its slots, never assumed (a slot with fewer takes its highest for a tier above)
--   reagents    a choice of tier as the game's craftingReagents argument, as its own window passes a manual
--               choice (Blizzard_ProfessionsTransaction.lua, CreateCraftingReagentInfoTbl): one entry
--               {reagent = {itemID}, dataSlotIndex, quantity} per required slot whose data kind is a
--               modified reagent (TradeskillSlotDataType 2); plain slots are not passed
--   operation   what the game predicts for a choice, with and without concentration
--               (GetCraftingOperationInfo): kept by recipe, tier and concentration while the skill stays
--               the same (ns.skill_moved: equipment, specialization points; the profession's skill) and the
--               game's list does not change (ns.operations_drop); an answer of none is not kept: the game may
--               still be loading its data, and is asked again at the next drawing
--   product     the items a recipe makes, one per quality (GetRecipeQualityItemIDs); none is not kept either
--   finds       the items a gathering entry finds, one per quality: the game names them in one of several
--               ways, tried in turn (ns.find_items); what it names is kept, none is not
--   gathering   a gathering entry's skill against its difficulty (GetGatheringOperationInfo), asked anew
--   pool        the concentration of the expansion shown (GetConcentrationCurrencyID, C_CurrencyInfo)
local _, ns = ...
if not (ns.nt and ns.nt.game and ns.nt.game.id == 'retail') then
    return
end

local ipairs, type, tostring, tonumber, pcall, max, min = ipairs, type, tostring, tonumber, pcall, math.max, math.min

local MODIFIED = 2

-- (the game's number for a modified reagent's slot, where the client names it; else its documentation's)
local function modified_kind()
    local data = Enum and Enum.TradeskillSlotDataType
    return type(data) == 'table' and data.ModifiedReagent or MODIFIED
end

-- kept by recipe ID till another profession is open (Retail\List.lua, ns.profession_kept)
local schematics, products, found, kept_turn = {}, {}, {}, nil
local function keep()
    local turn = ns.profession_kept()
    if turn ~= kept_turn then
        kept_turn, schematics, products, found = turn, {}, {}, {}
    end
end

-- A recipe's schematic: {item (what the game names it makes), yield (the middle of its least and most),
-- recipe_type (the game's), slots = {{items (an item ID per tier), units, modified (passed as a reagent),
-- data_index}}, tiers (the most any slot has, 1 without tiers)}. Optional slots and slots without items
-- (a currency) are left out. nil while the game has not answered (asked again at the next drawing).
function ns.schematic(id)
    keep()
    local got = schematics[id]
    if got then
        return got
    end
    local ok, s = pcall(C_TradeSkillUI.GetRecipeSchematic, id, false)
    if not (ok and type(s) == 'table' and type(s.reagentSlotSchematics) == 'table') then
        return nil
    end
    local modified = modified_kind()
    got = {item = type(s.outputItemID) == 'number' and s.outputItemID or nil, slots = {}, tiers = 1, recipe_type = s.recipeType}
    local least = tonumber(s.quantityMin) or 1
    local most = tonumber(s.quantityMax) or least
    got.yield = max(1, (least + most) / 2)
    for _, slot in ipairs(s.reagentSlotSchematics) do
        if slot.required == true then
            local items = {}
            for _, reagent in ipairs(type(slot.reagents) == 'table' and slot.reagents or {}) do
                if type(reagent) == 'table' and type(reagent.itemID) == 'number' then
                    items[#items + 1] = reagent.itemID
                end
            end
            local units = type(slot.quantityRequired) == 'number' and slot.quantityRequired or 0
            if #items > 0 and units > 0 then
                local entry = {items = items, units = units, modified = slot.dataSlotType == modified, data_index = slot.dataSlotIndex}
                got.slots[#got.slots + 1] = entry
                if entry.modified then
                    got.tiers = max(got.tiers, #items)
                end
            end
        end
    end
    schematics[id] = got
    return got
end

-- the item of a slot at a tier (a slot with fewer tiers: its highest; one without tiers: its one item)
function ns.slot_item(slot, tier)
    if not slot.modified then
        return slot.items[1]
    end
    return slot.items[min(tier, #slot.items)]
end

-- A tier chosen as the game's craftingReagents: one entry per required modified-reagent slot
function ns.reagents_for(schematic, tier)
    local out = {}
    for _, slot in ipairs(schematic.slots) do
        if slot.modified then
            out[#out + 1] = {reagent = {itemID = ns.slot_item(slot, tier)}, dataSlotIndex = slot.data_index, quantity = slot.units}
        end
    end
    return out
end

-- What moves the game's predictions: the profession's skill (as Retail\List.lua reads it), and the
-- events that may change it unseen (ns.skill_moved: equipment, specialization points; Retail\Frame.lua)
local moved = 0
function ns.skill_moved()
    moved = moved + 1
end
local function skill_stamp()
    local p = ns.profession()
    return tostring(p.level) .. ':' .. tostring(p.bonus) .. ':' .. moved
end
ns.skill_stamp = skill_stamp

-- The game's prediction for a recipe at a tier, with concentration or not: {quality (1..), cost (of
-- concentration), stats (its bonusStats)}; nil where the game predicts nothing now (not kept: asked again).
-- Kept while the skill stamp holds and the list stands; a new stamp or list lets all of them go.
local operations, operations_stamp = {}, nil
local asked = 0
-- (the predictions let go: an answer still owed gets new tries; Retail\Frame.lua, ns.retry_reset)
local function dropped()
    operations = {}
    if ns.retry_reset then
        ns.retry_reset()
    end
end
function ns.operations_drop()
    dropped()
end
function ns.operation(id, tier, concentration)
    local stamp = skill_stamp()
    if stamp ~= operations_stamp then
        dropped()
        operations_stamp = stamp
    end
    local key = id .. ':' .. tier .. ':' .. (concentration and 1 or 0)
    local got = operations[key]
    if got then
        return got
    end
    local schematic = ns.schematic(id)
    local f = ns.api('GetCraftingOperationInfo')
    if not (schematic and f) then
        return nil
    end
    asked = asked + 1
    local ok, info = pcall(f, id, ns.reagents_for(schematic, tier), nil, concentration and true or false)
    local quality = ok and type(info) == 'table' and tonumber(info.craftingQuality)
    if not (quality and quality > 0) then
        return nil
    end
    got = {quality = quality, cost = tonumber(info.concentrationCost) or 0, stats = info.bonusStats}
    operations[key] = got
    return got
end
-- (how often the game was asked: the checks see that a drawing asks it no more)
function ns.operations_asked()
    return asked
end

-- The items of a recipe or gathering entry by quality (GetRecipeQualityItemIDs), nil where the game names
-- none now (not kept: asked again)
function ns.quality_items(id)
    keep()
    local list = products[id]
    if list then
        return list
    end
    list = ns.call('GetRecipeQualityItemIDs', id)
    if type(list) ~= 'table' or #list == 0 then
        return nil
    end
    products[id] = list
    return list
end

-- (a list of the game's of item or quality numbers, as it is; nil where it has none, or an entry that is no
-- number above 0: such a list is not taken in part, its places would no longer be the game's)
local function numbers(list)
    if type(list) ~= 'table' or #list == 0 then
        return nil
    end
    for _, value in ipairs(list) do
        if type(value) ~= 'number' or value <= 0 then
            return nil
        end
    end
    return list
end
-- (the item the game names for a recipe or entry, at one of its qualities or at none: the game's own
-- window asks so for an item of a quality, with no materials chosen; Blizzard_ProfessionsTemplates.lua)
local function output_item(id, quality)
    local data = ns.call('GetRecipeOutputItemData', id, {}, nil, quality)
    local item = type(data) == 'table' and data.itemID
    return type(item) == 'number' and item > 0 and item or nil
end

-- The items a gathering entry finds, one per quality the game names for it, in the game's order. The game
-- names them in one of these ways, tried in turn till one answers (the first look in the game: its list by
-- quality is empty for a gathering entry):
--   1  its items by quality (GetRecipeQualityItemIDs)
--   2  the same list on the entry itself (GetRecipeInfo, qualityItemIDs)
--   3  the item it names at each of the entry's qualities (the entry's qualityIDs, else
--      GetQualitiesForRecipe; GetRecipeOutputItemData), each item once
--   4  the one item its schematic names (outputItemID)
--   5  the one item it names for the entry at no quality (GetRecipeOutputItemData)
-- What a way names is kept by entry till another profession is open, as the schematics are. Second value:
-- whether the game still owes items (asked again, nothing kept): none of the ways names one now, or way 3
-- names one for only some of the qualities (those are given meanwhile). Nothing is told from names or from
-- the numbers of other items.
function ns.find_items(id)
    keep()
    local list = found[id]
    if list then
        return list, false
    end
    list = ns.quality_items(id)
    local info = not list and ns.call('GetRecipeInfo', id) or nil
    info = type(info) == 'table' and info or nil
    list = list or info and numbers(info.qualityItemIDs)
    local part = false
    if not list then
        local qualities = info and numbers(info.qualityIDs) or numbers((ns.call('GetQualitiesForRecipe', id)))
        local seen, items = {}, {}
        for _, quality in ipairs(qualities or {}) do
            local item = output_item(id, quality)
            part = part or not item
            if item and not seen[item] then
                seen[item] = true
                items[#items + 1] = item
            end
        end
        list = #items > 0 and items or nil
    end
    if not list then
        -- (no item at any quality: that way does not answer for this entry; its one item)
        part = false
        local schematic = ns.schematic(id)
        local item = schematic and schematic.item or output_item(id)
        list = item and {item} or nil
    end
    local owed = list == nil or part
    if not owed then
        found[id] = list
    end
    return list, owed
end

-- The item a recipe makes at a quality: the game's item of that quality, else the item it names for the
-- recipe
function ns.product(id, quality)
    local list = quality and ns.quality_items(id)
    local schematic = ns.schematic(id)
    return list and list[quality] or schematic and schematic.item or nil
end

-- A gathering entry's operation (GetGatheringOperationInfo): {difficulty, skill, bonus, stats
-- ({name, value, percent})}; nil where the game says none. Asked anew at each drawing of the entry chosen
-- (one call; the skill it says moves with every point gathered)
function ns.gathering(id)
    local info = ns.call('GetGatheringOperationInfo', id)
    if type(info) ~= 'table' then
        return nil
    end
    local got = {difficulty = tonumber(info.maxDifficulty), skill = tonumber(info.baseSkill), bonus = tonumber(info.bonusSkill) or 0, stats = {}}
    for _, stat in ipairs(type(info.bonusStats) == 'table' and info.bonusStats or {}) do
        if type(stat) == 'table' and type(stat.bonusStatName) == 'string' then
            got.stats[#got.stats + 1] = {name = stat.bonusStatName, value = tonumber(stat.bonusStatValue), percent = tonumber(stat.ratingPct)}
        end
    end
    return got
end

-- The concentration of the expansion shown: {now, most}; nil where the game names none
function ns.pool()
    local shown = ns.expansion()
    local currency = shown and ns.call('GetConcentrationCurrencyID', shown.id)
    if not (type(currency) == 'number' and currency > 0 and C_CurrencyInfo and C_CurrencyInfo.GetCurrencyInfo) then
        return nil
    end
    local ok, info = pcall(C_CurrencyInfo.GetCurrencyInfo, currency)
    if ok and type(info) == 'table' and type(info.quantity) == 'number' then
        return {now = info.quantity, most = tonumber(info.maxQuantity) or 0}
    end
end
