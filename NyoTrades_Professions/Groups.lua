-- The list as drawn, from the rows List.lua keeps: grouped by the game's categories, the favourites first,
-- folded where the player folded a group, filtered by the search and our own filters. Nothing drawn here
-- (Frame.lua and Extras.lua draw it), and the game's own filters are never set (C_TradeSkillUI's
-- SetOnlyShow… would change its window too): ours run on the list kept.
--   groups      a recipe's category (List.lua, GetCategoryInfo) in the game's order of them (uiOrder, then
--               the name; Blizzard_Professions.lua, SortRootData), a recipe without one under "Other"
--               last; inside a group by name, as before. A profession of one category shows no heads.
--   not learned not in this list: a list of their own in its place (state.unlearned), whatever their category.
--               On Forever the page "Learn" (ns.rubric_set), under heads that say what keeps them from being
--               learned and fold as the others (Learn.lua). On Retail the button under the list
--               (ns.view_toggle), under one head that does not fold, with their
--               count and how many can be learned now: those first, then by the skill needed (Trainer.lua),
--               then those nothing is known of, by name. The search holds there too, the slot is a choice of
--               its own there, the other two filters do not hold and keep their state for the learned ones.
--               Never saved: the window opened anew, and the learned ones stand there; so on Retail with
--               another profession, while "Learn" stays (ns.view_reset)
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

local ipairs, type, tostring, pcall, sort, concat, insert = ipairs, type, tostring, pcall, sort, table.concat, table.insert
local strlower, strfind, format = strlower, strfind, string.format

local FAVOURITES, OTHER = 'fav', 'other'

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

-- whether any of our filters that hold in the list shown is set; all of those off
function ns.filters_on()
    return not state.unlearned and (state.makeable == true or state.skill == true) or state.slot ~= nil
end
function ns.filters_reset()
    state.slot = nil
    if not state.unlearned then
        state.makeable, state.skill = nil, nil
    end
end

-- In the player's click: the list of those not learned in the place of the learned ones', or back. Nothing
-- chosen then (Frame.lua takes the first row's), the list at its top; each list has a slot chosen of its
-- own, the other's kept meanwhile (state.other_slot)
function ns.view_toggle()
    state.unlearned = not state.unlearned or nil
    state.selected, state.amount, state.first_row = nil, 1, 0
    state.slot, state.other_slot = state.other_slot, state.slot
end
-- the learned ones' list again (but on "Learn", whose list is the others'), no slot chosen in either (the
-- window opened, another profession)
function ns.view_reset()
    if state.unlearned and state.rubric == 'learn' then
        state.selected, state.amount, state.first_row = nil, 1, 0
    elseif state.unlearned then
        ns.view_toggle()
    end
    state.slot, state.other_slot = nil, nil
end
-- a page of the head's row shown ('craft', 'skill', 'learn', 'earn', 'balance'), with the list that belongs to it
-- ("Skill up", "Earn" and "Balance" show none; "Earn" begins with its suggestion each time,
-- "Skill up" with the first step)
function ns.rubric_set(key)
    state.rubric, state.earn_pick, state.skill_pick = key, nil, nil
    if key ~= 'skill' and key ~= 'earn' and key ~= 'balance' and (key == 'learn') ~= (state.unlearned == true) then
        ns.view_toggle()
    end
end
-- whether a recipe is of the list shown (its learned ones or the others; the search and filters aside)
function ns.in_view(recipe)
    return recipe ~= nil and recipe.learned ~= (state.unlearned == true)
end

-- What the game's difficulties of recipes not learned are worth, over all of them as read (List.lua,
-- Retail\List.lua): .told on each recipe only where it says one below 3 (trivial) for at least one of them;
-- 3 or nothing for every one says nothing. And each one's .would: it would still raise the skill, by the
-- game's own word alone.
function ns.rate_unlearned(recipes)
    local told = false
    for _, recipe in ipairs(recipes) do
        told = told or not recipe.learned and recipe.rated and recipe.difficulty < 3
    end
    for _, recipe in ipairs(recipes) do
        recipe.told = told
        recipe.would = told and not recipe.learned and recipe.rated and recipe.can_up and recipe.difficulty < 3
    end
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
        -- (one not learned offers no slot and is not asked for here: unlearned_choices)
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

-- The slots of what the recipes not learned make: by recipe ID (asked_slot; false for none), asked of the
-- game once a recipe till another profession is open, and those there are, sorted by name (offered). Gathered
-- as the recipes are read again, and in a click on the slot choice (ask) while the game has not said what
-- some of them need and make (offered_pending): no answer of those is kept, they are asked again. Kept apart
-- from slot_of: one learned later is asked as any learned one
local asked_slot, offered, offered_read, offered_turn, offered_pending = {}, {}, nil, nil, false
local function unlearned_choices(recipes, ask)
    if offered_read ~= recipes or ask and offered_pending then
        if offered_turn ~= ns.profession_kept() then
            asked_slot = {}
        end
        offered, offered_read, offered_turn, offered_pending = {}, recipes, ns.profession_kept(), false
        local info, seen = instant(), {}
        for _, recipe in ipairs(recipes) do
            local name = not recipe.learned and asked_slot[recipe.id]
            if name == nil then
                local materials = ns.materials(recipe.id)
                name = slot_made(info, materials) or false
                if materials.unknown then
                    offered_pending = true
                else
                    asked_slot[recipe.id] = name
                end
            end
            if name and not seen[name] then
                seen[name] = true
                offered[#offered + 1] = name
            end
        end
        sort(offered)
    end
    return offered
end

-- The slot names to choose from in the list shown (empty: no choice to offer), and whether they are known:
-- those of the recipes not learned are asked of the game only once the player clicks the slot choice over
-- their list (ask), and are not all known while it still owes an answer
function ns.slot_choices(ask)
    local recipes = ns.recipes()
    if not state.unlearned then
        slots(recipes)
        return choices, true
    elseif ask or offered_turn == ns.profession_kept() then
        return unlearned_choices(recipes, ask), not offered_pending
    end
    return {}, false
end

-- In the player's click on the slot choice: the next slot (after the last, all again), or all at once
-- (back)
function ns.slot_step(back)
    local list = back and {} or ns.slot_choices(true)
    if #list == 0 then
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

-- (whether a row passes the search and the filters: a learned one, one not learned)
local function found(recipe, find)
    return not find or strfind(strlower(recipe.name), find, 1, true) ~= nil
end
local function passes(entry, find, worn)
    local recipe = entry.recipe
    if not found(recipe, find) then
        return false
    end
    -- (one whose materials the game has not given yet stays: whether it can be made is not known)
    if state.makeable and not ((entry.can or 0) > 0) and not entry.unknown then
        return false
    end
    if state.skill and not recipe.skill then
        return false
    end
    return not state.slot or worn[recipe.id] == state.slot
end
local function passes_unlearned(recipe, find)
    return found(recipe, find) and (not state.slot or asked_slot[recipe.id] == state.slot)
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

-- the learned rows passing, by group: groups in the order met, how many categories the profession has, the
-- favourites
local function gather(entries, find, worn)
    local groups, by_key, counted, categories, favourites = {}, {}, {}, 0, {}
    for _, entry in ipairs(entries) do
        local recipe = entry.recipe
        local category = recipe.category
        local key = category and tostring(category.id) or OTHER
        if recipe.learned and not counted[key] then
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
    return groups, categories, favourites
end

-- (a group put in the list: its head, {head, key, folded, count}, and its rows, by name or by order, unless
-- folded)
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

-- the list of those not learned on "Learn": a head a group with its rows (Learn.lua)
local function learn_list(entries, find)
    local passing, out = {}, {}
    for _, entry in ipairs(entries) do
        if not entry.recipe.learned and passes_unlearned(entry.recipe, find) then
            passing[#passing + 1] = entry
        end
    end
    -- (a search ignores the folds)
    local kept = not find and folds(false) or nil
    for _, group in ipairs(ns.learn_groups(passing)) do
        put(out, kept, group.key, group.name, group.entries, ns.learn_order)
    end
    return out
end

-- and on Retail: their head (without a key: it does not fold) and their rows; empty where
-- none passes
local function unlearned_list(entries, find)
    local out, now, learn = {}, 0, ns.learn_finder()
    for _, entry in ipairs(entries) do
        if not entry.recipe.learned and passes_unlearned(entry.recipe, find) then
            entry.learn = learn(entry.recipe)
            now = now + (entry.learn and entry.learn.now and 1 or 0)
            out[#out + 1] = entry
        end
    end
    if #out > 0 then
        sort(out, by_learning)
        insert(out, 1, {head = now > 0 and format(L.U_HEAD_NOW, #out, now) or format(L.U_HEAD, #out), count = #out})
    end
    return out
end

-- the list of the learned ones: the favourites, then a head a category with its rows
local function learned_list(entries, find, worn)
    local groups, categories, favourites = gather(entries, find, worn)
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
    return out
end

-- The list as drawn, of the learned recipes or (state.unlearned) of the others: heads {head = a group's
-- name, key, folded, count} and rows {recipe = …, can, all, profit, learn (what a trainer, else the
-- game's tables, say of learning one not learned: Trainer.lua, ns.learn_finder), offer (on "Learn": its
-- cells, Learn.lua)} in order. search: words a
-- recipe's name has (not minding case), '' for all. Second value: every recipe of the open profession by
-- its ID, learned or not, search and filters aside; third: whether the profession has any recipe of the
-- list shown, search and filters aside.
local shown, shown_of, shown_any = nil, nil, false
function ns.list(search)
    -- (the rows first: another profession than before puts the view back, List.lua)
    local entries = ns.rows()
    local recipes, known = ns.recipes()
    search = search or ''
    local line = ns.open_line()
    local of = concat({tostring(entries), search, tostring(state.makeable), tostring(state.skill), tostring(state.slot), changes, tostring(line), ns.trainer_stamp(),
        tostring(state.unlearned), state.unlearned and ns.learn_book and ns.learn_book().turn or 0}, '\1')
    if shown and shown_of == of then
        return shown, known, shown_any
    end
    local find = search ~= '' and strlower(search) or nil
    -- (all of them, those the search leaves out too: one of those may stay chosen)
    if state.unlearned then
        ns.shade_unlearned(recipes)
    end
    local out = state.unlearned and (ns.learn_book and learn_list or unlearned_list)(entries, find) or learned_list(entries, find, state.slot and slots(recipes) or slot_of)
    shown_any = false
    for _, recipe in ipairs(recipes) do
        shown_any = shown_any or ns.in_view(recipe)
    end
    shown, shown_of = out, of
    return out, known, shown_any
end
