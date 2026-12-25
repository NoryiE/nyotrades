-- WoW Retail's window, the profession open (NyoTrades' Game.lua: ns.game; on Forever this file is not
-- loaded, its .toc line is bound to Retail, and its first line leaves at once should a client load it all
-- the same). What the open profession has: its name and skill, its expansions (the game's child
-- professions), the recipes of the expansion chosen by the game's categories, learned or not. What
-- List.lua is on Forever, for the parts both windows share: Groups.lua (the list's groups, favourites,
-- folds, search), Extras.lua (the stars, fold signs, links), Dialog.lua, Park.lua (the game's window parked
-- and ours shown). Nothing drawn here (Retail\Frame.lua draws it).
-- The game is asked as its own window asks it (Retail's interface source, Blizzard_Professions and
-- Blizzard_ProfessionsTemplates): every function looked for first (ns.api) and called under pcall. The
-- expansion is chosen by our own filter (IsRecipeInSkillLine), as List.lua on Forever keeps a profession's
-- recipes: the game's own choice of it (SetProfessionChildSkillLineID) is never changed from here.
local _, ns = ...
if not (ns.nt and ns.nt.game and ns.nt.game.id == 'retail') then
    return
end
local state = ns.state

local ipairs, type, tostring, pcall = ipairs, type, tostring, pcall

-- the functions without which there is no window of ours: the game's stays
local NEEDED = {'GetAllRecipeIDs', 'GetRecipeInfo', 'GetRecipeSchematic', 'GetBaseProfessionInfo', 'CraftRecipe'}
-- another's recipes (a link, the guild's, an NPC's, runeforging): the game's window stays (its
-- Professions.InLocalCraftingMode and IsViewingExternalCraftingList)
local FOREIGN = {'IsTradeSkillLinked', 'IsTradeSkillGuild', 'IsTradeSkillGuildMember', 'IsNPCCrafting', 'IsRuneforging'}

local function call(name, ...)
    local f = ns.api(name)
    if f then
        local ok, a, b = pcall(f, ...)
        if ok then
            return a, b
        end
    end
end
ns.call = call

-- Forever's parts that the shared files ask for, none on Retail: the secure spell button (Spells.lua),
-- our overview page (the game's own profession book stays the game's)
function ns.spell_button_hide() end
function ns.overview_ready()
    return false
end

-- the skill line of the profession open now (the base's), nil while none is
function ns.open_line()
    local base = call('GetBaseProfessionInfo')
    local id = type(base) == 'table' and base.professionID
    return type(id) == 'number' and id ~= 0 and id or nil
end

-- Which view of ours the game's window stands for (Park.lua): 'profession' while one of the player's own
-- professions is open in it, nil otherwise (hidden, functions missing, another's recipes, none open)
-- (Our window failed to draw this session: none, the game's shown; Retail\Frame.lua, ns.retail_error)
function ns.own_view(window)
    if ns.retail_error or not (type(window) == 'table' and window:IsShown()) then
        return nil
    end
    for _, name in ipairs(NEEDED) do
        if not ns.api(name) then
            return nil
        end
    end
    for _, name in ipairs(FOREIGN) do
        if call(name) then
            return nil
        end
    end
    return ns.open_line() and 'profession' or nil
end
function ns.page()
    return 'profession'
end

-- What is kept, so that a drawing asks the game again only when something changed: the expansions and
-- the recipes read, till the game's list changes for good (ns.list_changed: DATA_SOURCE_CHANGED,
-- NEW_RECIPE_LEARNED, another profession or expansion, ours shown); the categories by ID till another
-- profession is open (ns.profession_kept counts those turns; Retail\Quality.lua keeps the schematics by
-- it). TRADE_SKILL_LIST_UPDATE, which the game's window (parked) fires in bursts, only touches the list
-- (ns.list_touched): it is read again only where its signature moved (how many recipe IDs the game has,
-- the expansion, its skill: the difficulties' colours follow the skill). The predictions kept go with
-- the list (Retail\Quality.lua, ns.operations_drop). The list as grouped and searched is Groups.lua's.
local read, rows, expansions, categories = nil, nil, nil, {}
local touched = false
local kept_line, kept_turn = nil, 0
function ns.list_changed()
    read, rows, expansions, touched = nil, nil, nil, false
    if ns.operations_drop then
        ns.operations_drop()
    end
end
function ns.list_touched()
    touched = true
end
function ns.counts_changed() end
local function keep_for(line)
    if line ~= kept_line then
        kept_line, categories = line, {}
        kept_turn = kept_turn + 1
        state.expansion = nil
        -- (another profession begins with its learned recipes: Groups.lua)
        ns.view_reset()
    end
end
function ns.profession_kept()
    return kept_turn
end

-- The expansions of the profession open, as the game's own choice of them lists them (GetChildProfessionInfos):
-- {id, name, level, most, bonus, info}, the newest first as the game gives them. Empty where it names none.
function ns.expansions()
    if expansions then
        return expansions
    end
    keep_for(ns.open_line())
    local out = {}
    local infos = call('GetChildProfessionInfos')
    for _, info in ipairs(type(infos) == 'table' and infos or {}) do
        if type(info) == 'table' and type(info.professionID) == 'number' and info.professionID ~= 0 then
            local name = type(info.expansionName) == 'string' and info.expansionName ~= '' and info.expansionName or info.professionName
            out[#out + 1] = {id = info.professionID, name = type(name) == 'string' and name or tostring(info.professionID),
                level = info.skillLevel, most = info.maxSkillLevel, bonus = info.skillModifier, info = info}
        end
    end
    expansions = out
    return out
end

-- The expansion shown: the player's choice while the profession has it, else the game's own (its child
-- profession now), else the first. nil where the game names none (then the base's recipes, unfiltered).
function ns.expansion()
    local list = ns.expansions()
    local child = call('GetChildProfessionInfo')
    local game_id = type(child) == 'table' and child.professionID
    if #list == 0 then
        if type(game_id) == 'number' and game_id ~= 0 then
            return {id = game_id, name = child.expansionName or child.professionName, info = child}
        end
        return nil
    end
    local found, game_one
    for _, one in ipairs(list) do
        if one.id == state.expansion then
            found = one
        end
        if one.id == game_id then
            game_one = one
        end
    end
    return found or game_one or list[1]
end

-- In the player's click on the expansion: the next one (back: the one before), the list read anew
function ns.expansion_step(back)
    local list = ns.expansions()
    if #list < 2 then
        return
    end
    local now = ns.expansion()
    local at = 1
    for i, one in ipairs(list) do
        if now and one.id == now.id then
            at = i
        end
    end
    at = (at + (back and -2 or 0)) % #list + 1
    state.expansion = list[at].id
    state.selected, state.first_row = nil, 0
    read, rows = nil, nil
end

-- The open profession: {name (the base's), level, most, bonus (of the expansion shown), info}
function ns.profession()
    local out = {}
    local base = call('GetBaseProfessionInfo')
    if type(base) == 'table' and type(base.professionName) == 'string' and base.professionName ~= '' then
        out.name = base.professionName
    end
    -- (the skill as the game says it now: its own expansion asked anew, another as read with the list)
    local shown = ns.expansion()
    local child = call('GetChildProfessionInfo')
    local info = shown and type(child) == 'table' and child.professionID == shown.id and child or shown and shown.info or base
    if type(info) == 'table' and type(info.skillLevel) == 'number' and type(info.maxSkillLevel) == 'number' and info.maxSkillLevel > 0 then
        out.level, out.most = info.skillLevel, info.maxSkillLevel
        out.bonus = type(info.skillModifier) == 'number' and info.skillModifier or 0
    end
    out.info = info
    return out
end

-- a category's ID, name and order (GetCategoryInfo); nil where the client does not say
local function category(id)
    if type(id) ~= 'number' then
        return
    end
    local got = categories[id]
    if got == nil then
        local info = call('GetCategoryInfo', id)
        got = type(info) == 'table' and type(info.name) == 'string' and info.name ~= ''
            and {id = id, name = info.name, order = type(info.uiOrder) == 'number' and info.uiOrder or 0} or false
        categories[id] = got
    end
    return got or nil
end

-- the list's signature (above), from the game's IDs as just asked
local function signature(ids)
    local shown = ns.expansion()
    local p = ns.profession()
    return #ids .. ':' .. tostring(shown and shown.id) .. ':' .. tostring(p.level) .. ':' .. tostring(p.bonus)
end

-- The recipes of the expansion shown, learned or not: {id, name, difficulty (0 optimal .. 3 trivial),
-- category, icon, favorite, learned, skill (it can still raise the skill), ups, qualities (it makes
-- qualities: supportsQualities), gathering (a gathering entry: a herb, an ore; Retail\Gather.lua),
-- enchanting, salvage, recraft (the game's flags), rated (the game said a difficulty: without one it is 3
-- here), can_up (the game's canSkillUp)}, and by their IDs; of one not learned whether it would give skill
-- (.would: Groups.lua, ns.rate_unlearned). Read once till the list changes or its signature moves (above).
function ns.recipes()
    local ok, ids
    if read and touched then
        touched = false
        ok, ids = pcall(C_TradeSkillUI.GetAllRecipeIDs)
        ids = ok and type(ids) == 'table' and ids or {}
        if signature(ids) ~= read.signature then
            read, rows = nil, nil
            if ns.operations_drop then
                ns.operations_drop()
            end
        end
    end
    if read then
        return read, read.by_id
    end
    keep_for(ns.open_line())
    local out, by_id = {}, {}
    if not ids then
        ok, ids = pcall(C_TradeSkillUI.GetAllRecipeIDs)
        ids = ok and type(ids) == 'table' and ids or {}
    end
    out.signature = signature(ids)
    local shown = ns.expansion()
    if shown and ns.api('IsRecipeInSkillLine') then
        local kept = {}
        for _, id in ipairs(ids) do
            if call('IsRecipeInSkillLine', id, shown.id) then
                kept[#kept + 1] = id
            end
        end
        ids = kept
    end
    for _, id in ipairs(ids) do
        local got, info = pcall(C_TradeSkillUI.GetRecipeInfo, id)
        if got and type(info) == 'table' and type(info.name) == 'string' then
            local difficulty = type(info.relativeDifficulty) == 'number' and info.relativeDifficulty or 3
            difficulty = difficulty < 0 and 0 or difficulty > 3 and 3 or difficulty
            local learned = info.learned ~= false
            out[#out + 1] = {id = id, name = info.name, difficulty = difficulty, category = category(info.categoryID), icon = info.icon,
                favorite = learned and info.favorite == true, learned = learned, skill = learned and info.canSkillUp == true and difficulty < 3,
                ups = type(info.numSkillUps) == 'number' and info.numSkillUps or 1, qualities = info.supportsQualities == true,
                gathering = info.isGatheringRecipe == true, rated = type(info.relativeDifficulty) == 'number', can_up = info.canSkillUp == true,
                enchanting = info.isEnchantingRecipe == true, salvage = info.isSalvageRecipe == true, recraft = info.isRecraft == true}
            by_id[id] = out[#out]
        end
    end
    ns.rate_unlearned(out)
    out.by_id = by_id
    read = out
    return out, by_id
end

-- Every recipe's row for Groups.lua: {recipe}, and by recipe ID (.of); a new table each time the recipes
-- are read (Groups.lua keeps its list by it). No counts nor profits in the list yet.
function ns.rows()
    local recipes = ns.recipes()
    if rows and rows.recipes == recipes then
        return rows
    end
    rows = {of = {}, recipes = recipes}
    for i, recipe in ipairs(recipes) do
        rows[i] = {recipe = recipe}
        rows.of[recipe.id] = rows[i]
    end
    return rows
end

-- (Groups.lua's slot filter, which this window does not offer, would ask for a recipe's product: none
-- read for it, so that no list of all schematics is ever walked)
function ns.materials()
    return {}
end
