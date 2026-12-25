-- The list as drawn, from the rows List.lua keeps: grouped by the game's categories, the favourites first,
-- folded where the player folded a group, filtered by the search and our own filters. Nothing drawn here
-- (Frame.lua and Extras.lua draw it), and the game's own filters are never set (C_TradeSkillUI's
-- SetOnlyShow… would change its window too): ours run on the list kept.
--   groups      a recipe's category (List.lua, GetCategoryInfo) in the game's order of them (uiOrder, then
--               the name; Blizzard_Professions.lua, SortRootData), a recipe without one under "Other"
--               last; inside a group by name, as before. A profession of one category shows no heads.
--   not learned a group of their own at the end, whatever their category, its head with their count and how
--               many can be learned now: those first, then by the skill needed (Trainer.lua), then those
--               nothing is known of, by name. Neither makeable nor giving skill: hidden by those filters
--   favourites  a group of their own at the top while there are any (the game's "Favourites", which it
--               leaves out while searching: so here too, the matches stand once, under their category)
--   folds       a click on a group's head folds or unfolds it, remembered per profession skill line and
--               group in NyoTradesDB.craft_folds[skill line][group]; a search shows every match, folds aside
--   filters     state.makeable (the bags make it: List.lua, ns.makeable), state.skill (it can still raise
--               the skill: List.lua's recipe.skill), state.slot (the equip slot of what it makes, by its
--               name: C_Item.GetItemInfoInstant, whose equip location's name is the game's global of
--               it); not saved
-- Worked out again only when the rows, the search, a filter, a fold or a favourite changed.
local _, ns = ...
local L = ns.L
local state = ns.state

local ipairs, type, tostring, pcall, sort, concat = ipairs, type, tostring, pcall, sort, table.concat
local strlower, strfind, format = strlower, strfind, string.format

local FAVOURITES, OTHER, UNLEARNED = 'fav', 'other', 'unlearned'

-- a change of folds or favourites (the list is worked out again)
local changes = 0

-- The folds of the profession open, {[group] = true}; made where asked to (create), else nil without
-- any. Its skill line and a category's ID are kept as strings (no gaps in the saved table's keys).
local function folds(create)
    local line = ns.open_line()
    if not (type(NyoTradesDB) == 'table' and line) then
        return nil
    end
    local all = NyoTradesDB.craft_folds
    if type(all) ~= 'table' then
        if not create then
            return nil
        end
        all = {}
        NyoTradesDB.craft_folds = all
    end
    local key = tostring(line)
    if type(all[key]) ~= 'table' and create then
        all[key] = {}
    end
    return type(all[key]) == 'table' and all[key] or nil
end

-- a group's head clicked: folded, or unfolded again (none kept then)
function ns.fold_toggle(key)
    local kept = key and folds(true)
    if kept then
        kept[key] = not kept[key] or nil
        changes = changes + 1
    end
end

-- In the player's click on a recipe's star: a favourite of the game's (SetRecipeFavorite), or no longer.
-- Whether the game was asked.
function ns.favourite_toggle(recipe)
    local set = ns.api('SetRecipeFavorite')
    if not (set and recipe) then
        return false
    end
    local on = not recipe.favorite
    if not pcall(set, recipe.id, on) then
        return false
    end
    recipe.favorite = on
    changes = changes + 1
    return true
end

-- whether any of our filters is set; all of them off
function ns.filters_on()
    return state.makeable == true or state.skill == true or state.slot ~= nil
end
function ns.filters_reset()
    state.makeable, state.skill, state.slot = nil, nil, nil
end

-- An equip location's name as the game says it (its global of that name, INVTYPE_HEAD "Head"), nil for
-- none
function ns.slot_name(location)
    if type(location) ~= 'string' or location == '' then
        return nil
    end
    local name = _G[location]
    return type(name) == 'string' and name ~= '' and name or location
end

-- What each recipe makes is worn where: {[recipe ID] = slot name, or false for none}, kept by recipe ID
-- till another profession is open (List.lua, ns.profession_kept: what a recipe makes does not change), the
-- game asked only for IDs not yet known; and the slots there are, sorted by name, gathered again as the
-- recipes are read again. None where the client cannot say without the item cache.
-- (pending: a recipe whose materials the game has not given yet was passed over: looked at again at the
-- next asking, till it has them)
local slots_turn, slots_read, slot_of, choices, pending = nil, nil, {}, {}, false
-- (the slot name of what a recipe's materials say it makes, nil for none; info: GetItemInfoInstant)
local function slot_made(info, materials)
    if info and materials.item then
        local ok, _, _, _, location = pcall(info, materials.item)
        return ok and location ~= 'INVTYPE_NON_EQUIP_IGNORE' and ns.slot_name(location) or nil
    end
end
local function instant()
    return type(C_Item) == 'table' and type(C_Item.GetItemInfoInstant) == 'function' and C_Item.GetItemInfoInstant or nil
end
local function slots(recipes)
    if slots_read == recipes and not pending and slots_turn == ns.profession_kept() then
        return slot_of
    end
    if slots_turn ~= ns.profession_kept() then
        slots_turn, slot_of = ns.profession_kept(), {}
    end
    slots_read, choices, pending = recipes, {}, false
    local info = instant()
    local seen = {}
    for _, recipe in ipairs(info and recipes or {}) do
        -- (one not learned offers no slot and is not asked for here: unlearned_slot)
        local name = recipe.learned and slot_of[recipe.id]
        if name == nil then
            local materials = ns.materials(recipe.id)
            name = slot_made(info, materials)
            -- (not kept while the game has not said what it makes: asked again as the recipes are read)
            if materials.unknown then
                pending = true
            else
                slot_of[recipe.id] = name or false
            end
        end
        if name and not seen[name] then
            seen[name] = true
            choices[#choices + 1] = name
        end
    end
    sort(choices)
    return slot_of
end

-- The slot of what a recipe not learned makes, asked only while the slot filter is on, once a recipe till
-- another profession is open, whatever the game answered. Kept apart from slot_of: no answer is none for
-- this alone, and one learned later is asked as any learned one
local asked_turn, asked_slot = nil, {}
local function unlearned_slot(recipe)
    if asked_turn ~= ns.profession_kept() then
        asked_turn, asked_slot = ns.profession_kept(), {}
    end
    local name = asked_slot[recipe.id]
    if name == nil then
        name = slot_made(instant(), ns.materials(recipe.id)) or false
        asked_slot[recipe.id] = name
    end
    return name
end

-- the slot names to choose from in the open profession (empty: no choice to offer)
function ns.slot_choices()
    slots((ns.recipes()))
    return choices
end

-- In the player's click on the slot choice: the next slot (after the last, all again), or all at once
-- (back)
function ns.slot_step(back)
    local list = ns.slot_choices()
    if back or #list == 0 then
        state.slot = nil
        return
    end
    local next_one = list[1]
    for i, name in ipairs(list) do
        if name == state.slot then
            next_one = list[i + 1]
        end
    end
    state.slot = next_one
end

-- (whether a row passes the search and the filters)
local function passes(entry, find, worn)
    local recipe = entry.recipe
    if find and not strfind(strlower(recipe.name), find, 1, true) then
        return false
    end
    -- (one whose materials the game has not given yet stays: whether it can be made is not known)
    if state.makeable and not ((entry.can or 0) > 0) and not entry.unknown then
        return false
    end
    if state.skill and not recipe.skill then
        return false
    end
    if not state.slot then
        return true
    end
    return (recipe.learned and worn[recipe.id] or not recipe.learned and unlearned_slot(recipe)) == state.slot
end

local function by_name(a, b)
    return a.recipe.name < b.recipe.name
end
-- (those not learned: learnable now, then by the skill needed, then without a fact; alike ones by name)
local function by_learning(a, b)
    local x, y = a.learn, b.learn
    if x and y then
        if x.now ~= y.now then
            return x.now
        elseif x.rank ~= y.rank then
            return x.rank < y.rank
        end
    elseif x or y then
        return x ~= nil
    end
    return a.recipe.name < b.recipe.name
end
local function by_order(a, b)
    if a.order ~= b.order then
        return a.order < b.order
    end
    return a.name < b.name
end

-- the rows passing, by group: groups in the order met, how many categories the profession has, the
-- favourites, those not learned
local function gather(entries, find, worn)
    local groups, by_key, counted, categories, favourites, unlearned = {}, {}, {}, 0, {}, {}
    for _, entry in ipairs(entries) do
        local recipe = entry.recipe
        local category = recipe.category
        local key = category and tostring(category.id) or OTHER
        if not recipe.learned then
            if passes(entry, find, worn) then
                unlearned[#unlearned + 1] = entry
            end
        elseif not counted[key] then
            counted[key], categories = true, categories + 1
        end
        if recipe.learned and passes(entry, find, worn) then
            local group = by_key[key]
            if not group then
                group = {key = key, name = category and category.name or L.OTHER, order = category and category.order or 1e9, entries = {}}
                by_key[key], groups[#groups + 1] = group, group
            end
            group.entries[#group.entries + 1] = entry
            if recipe.favorite and not find then
                favourites[#favourites + 1] = entry
            end
        end
    end
    return groups, categories, favourites, unlearned
end

-- (a group put in the list: its head, {head, key, folded, count}, and its rows unless folded)
local function put(out, kept, key, name, entries, order)
    local folded = kept ~= nil and kept[key] == true
    out[#out + 1] = {head = name, key = key, folded = folded, count = #entries}
    sort(entries, order or by_name)
    if not folded then
        for _, entry in ipairs(entries) do
            out[#out + 1] = entry
        end
    end
end

-- The list as drawn: heads {head = a group's name, key, folded, count} and rows {recipe = …, can, all,
-- profit, learn (what a trainer says of one not learned: Trainer.lua)} in order. search: words a recipe's name has (not minding case), '' for all. Second value:
-- every recipe of the open profession by its ID, search and filters aside.
local shown, shown_of = nil, nil
function ns.list(search)
    local entries = ns.rows()
    local recipes, known = ns.recipes()
    search = search or ''
    local line = ns.open_line()
    local of = concat({tostring(entries), search, tostring(state.makeable), tostring(state.skill), tostring(state.slot), changes, tostring(line), ns.trainer_stamp()}, '\1')
    if shown and shown_of == of then
        return shown, known
    end
    local find = search ~= '' and strlower(search) or nil
    local worn = state.slot and slots(recipes) or slot_of
    local groups, categories, favourites, unlearned = gather(entries, find, worn)
    local out = {}
    local named = false
    for _, entry in ipairs(entries) do
        named = named or entry.recipe.learned and entry.recipe.category ~= nil
    end
    -- (a search ignores the folds)
    local kept = not find and folds(false) or nil
    if #favourites > 0 or named and categories > 1 then
        if #favourites > 0 then
            put(out, kept, FAVOURITES, L.FAVOURITES, favourites)
        end
        sort(groups, by_order)
        for _, group in ipairs(groups) do
            put(out, kept, group.key, group.name, group.entries)
        end
    else
        for _, group in ipairs(groups) do
            for _, entry in ipairs(group.entries) do
                out[#out + 1] = entry
            end
        end
        sort(out, by_name)
    end
    if #unlearned > 0 then
        local learn, now = ns.trainer_finder(), 0
        for _, entry in ipairs(unlearned) do
            entry.learn = learn(entry.recipe)
            now = now + (entry.learn and entry.learn.now and 1 or 0)
        end
        put(out, kept, UNLEARNED, now > 0 and format(L.U_HEAD_NOW, #unlearned, now) or format(L.U_HEAD, #unlearned), unlearned, by_learning)
    end
    shown, shown_of = out, of
    return out, known
end
