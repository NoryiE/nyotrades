-- What the open profession has: whether it is the player's own, its name and skill, its recipes
-- by the game's categories (those not learned apart), each recipe's materials and how often the bags (and the bank) make it, and
-- NyoTrades' profit of it. Nothing drawn here (Frame.lua draws it).
-- The game is asked as its own profession window asks it (the client's interface source, branch forever
-- 1.60.1: Blizzard_ProfessionsTemplates\Blizzard_Professions.lua, Professions.GetProfessionInfo and
-- GenerateCraftingDataProvider; Blizzard_ProfessionsRankBar.lua): every function beyond those NyoTrades'
-- Crafts.lua uses is looked for first (ns.api) and called under pcall, and what it would give is left out
-- where it is not there.
local _, ns = ...
-- (WoW Forever's window alone: on another game this file leaves at once, should a client load it despite
-- its .toc line; Retail\Probe.lua counts such loads)
if not (ns.nt and ns.nt.game and ns.nt.game.id == 'forever') then
    ns.forever_loaded = (ns.forever_loaded or 0) + 1
    return
end
local nt = ns.nt
local state = ns.state

local ipairs, pairs, type, tostring, tonumber, pcall, floor, min = ipairs, pairs, type, tostring, tonumber, pcall, floor, min

-- the functions without which there is no window of ours: the game's stays
local NEEDED = {'GetAllRecipeIDs', 'GetRecipeInfo', 'GetRecipeSchematic', 'GetBaseProfessionInfo', 'CraftRecipe'}
-- another's recipes (a link, the guild's, an NPC's, runeforging): the game's window stays (as Professions.
-- InLocalCraftingMode and IsViewingExternalCraftingList ask)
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

-- the skill line of the profession open now (the base's), nil while none is
function ns.open_line()
    local base = call('GetBaseProfessionInfo')
    local id = type(base) == 'table' and base.professionID
    return type(id) == 'number' and id ~= 0 and id or nil
end

-- Which view of ours the game's profession window stands for now: 'profession' (one of the player's own
-- professions open on its crafting page), 'overview' (its overview page, the BookPage, or no profession
-- open), or nil: the game's window as it is (hidden, the functions missing, another's recipes). Asked of
-- the game anew each time; ours alone is the page the player last chose (state.page: our tabs, the game's
-- BookPage shown, TRADE_SKILL_SHOW; Park.lua), and without it the game's page counts.
function ns.own_view(window)
    if not (type(window) == 'table' and window:IsShown()) then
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
    -- (open: as ever, unless the game says no profession with an ID 0)
    local base = call('GetBaseProfessionInfo')
    local open = not (type(base) == 'table' and base.professionID == 0)
    local book = type(window.BookPage) == 'table' and window.BookPage.IsShown and window.BookPage:IsShown()
    local page = state.page or (book and 'overview' or 'profession')
    if open and page == 'profession' then
        return 'profession'
    end
    -- (no overview of ours without the game's functions for it: its page stays)
    return ns.overview_ready() and 'overview' or nil
end

-- the page our window draws: the view of the game's window, the profession's where it stands for none
-- (still parked in combat while another's recipes came up: Park.lua)
function ns.page()
    return ns.own_view(ProfessionsFrame) or 'profession'
end

-- The open profession: {name, level, most, bonus, info (the game's table, for the bar's art)}; parts the
-- game does not say are nil. As the game's own: the child profession's (the expansion's) where it has an
-- ID, else the base's; the name the base's.
function ns.profession()
    local out = {}
    local base = call('GetBaseProfessionInfo')
    local child = call('GetChildProfessionInfo')
    local info = type(child) == 'table' and child.professionID ~= 0 and child or type(base) == 'table' and base or nil
    if type(base) == 'table' and type(base.professionName) == 'string' and base.professionName ~= '' then
        out.name = base.professionName
    elseif info and type(info.professionName) == 'string' then
        out.name = info.professionName
    end
    if info and type(info.skillLevel) == 'number' and type(info.maxSkillLevel) == 'number' and info.maxSkillLevel > 0 then
        out.level, out.most = info.skillLevel, info.maxSkillLevel
        out.bonus = type(info.skillModifier) == 'number' and info.skillModifier or 0
    end
    out.info = info
    return out
end

-- The game's skill bar art for the profession: the first picture of its fill (the game animates a sheet
-- of them, "Skillbar_Fill_Flipbook_<kind>", two columns of 34 high pictures; Blizzard_ProfessionsRankBar
-- .lua, Update): file and its corners {left, right, top, bottom}; and the whole sheet for its animation
-- {atlas, rows (its height / 34, as the game counts them), corners}. Nil where the client lacks a part.
local BAR_FRAME = 34
function ns.bar_art(info)
    if not (C_Texture and type(C_Texture.GetAtlasInfo) == 'function') then
        return
    end
    -- (the kind: the game's helper where it is loaded, else the name Enum.Profession has for the profession)
    local kind
    if type(Professions) == 'table' and type(Professions.GetAtlasKitSpecifier) == 'function' then
        local ok, got = pcall(Professions.GetAtlasKitSpecifier, info)
        kind = ok and type(got) == 'string' and got or nil
    end
    if not kind and type(info) == 'table' and info.profession ~= nil and Enum and type(Enum.Profession) == 'table' then
        for name, value in pairs(Enum.Profession) do
            if value == info.profession and type(name) == 'string' then
                kind = name
                break
            end
        end
    end
    for _, name in ipairs({kind and 'Skillbar_Fill_Flipbook_' .. kind or nil, 'Skillbar_Fill_Flipbook_DefaultBlue'}) do
        local ok, atlas = pcall(C_Texture.GetAtlasInfo, name)
        if ok and type(atlas) == 'table' and atlas.file and type(atlas.height) == 'number' and atlas.height >= BAR_FRAME
            and type(atlas.leftTexCoord) == 'number' and type(atlas.rightTexCoord) == 'number'
            and type(atlas.topTexCoord) == 'number' and type(atlas.bottomTexCoord) == 'number' then
            local left, top = atlas.leftTexCoord, atlas.topTexCoord
            local sheet = {atlas = name, rows = floor(atlas.height / BAR_FRAME),
                corners = {left, atlas.rightTexCoord, top, atlas.bottomTexCoord}}
            return atlas.file, {left, left + (atlas.rightTexCoord - left) / 2, top, top + (atlas.bottomTexCoord - top) * BAR_FRAME / atlas.height}, sheet
        end
    end
end

-- What is kept, so that a drawing asks the game again only when something changed: the recipes read
-- with what of them can change (learned, favourite, difficulty, skill points: till the game's list
-- changes, ns.list_changed, on TRADE_SKILL_LIST_UPDATE, DATA_SOURCE_CHANGED, NEW_RECIPE_LEARNED, another
-- profession opened, ours shown); the rows with their counts and profits (also till the bags change,
-- ns.counts_changed, or NyoTrades' recipes or bank move). What cannot change while the profession stays
-- the same, each recipe's materials (GetRecipeSchematic) and the categories (GetCategoryInfo), is kept by
-- recipe and category ID till another profession is open (ns.profession_kept; Groups.lua keeps the slots
-- so too), asked only for IDs not yet known. The list as grouped and filtered is Groups.lua's. A scroll
-- step or a key in the search box reads no recipe again.
local read, materials_of, categories = nil, {}, {}
local rows, rows_of = nil, nil
local counts = 0
-- (how often a recipe's materials were asked of the game without an answer: the rows are kept only for
-- the drawing they were made in while one is missing; ns.materials)
local unknown = 0
-- when the game was first asked for a recipe's materials without an answer (GetTime), by recipe ID; and
-- how long an answer is waited for: after that the recipe is taken to have none and kept so, till another
-- profession is open
local asked_at, GIVE_UP = {}, 10
-- the profession whose materials and categories are kept, and how often another came (Groups.lua)
local kept_line, kept_turn = nil, 0
function ns.list_changed()
    read, rows = nil, nil
end
function ns.counts_changed()
    counts = counts + 1
end
-- (another profession open than the one kept for: what was kept of it dropped)
local function keep_for(line)
    if line ~= kept_line then
        kept_line, materials_of, categories, asked_at = line, {}, {}, {}
        kept_turn = kept_turn + 1
        -- (another profession begins with its learned recipes: Groups.lua)
        ns.view_reset()
    end
end
-- which profession what is kept by recipe ID belongs to: a number that changes as another is open
function ns.profession_kept()
    return kept_turn
end

-- A recipe's materials by its ID, {{item, units}} (and .item: what it makes; .plain: whether our buttons
-- may make it). Each slot's first item. Ours makes only a recipe whose every slot is a required plain
-- material of one item alone, whose recipe makes an item (recipeType Item, the default) and is no recraft:
-- a slot that offers a choice of items, an optional or a special one, an enchantment (a target to choose:
-- CraftEnchant), a salvage, a recraft are the game's window's, which passes the reagents chosen
-- (CraftRecipe's reagent list; Blizzard_ProfessionsTransaction.lua). Without the enum, only one that
-- names an item made.
-- Kept only once the game has answered: no schematic yet (none, or one that names neither an item made
-- nor a material, where its type is an item's or not known: not loaded yet) is .unknown, kept for nothing
-- and asked again at the next drawing (the window's redraws and the game's events; never each frame).
-- An enchantment names no item but its type says what it is, and its materials. Still without an answer
-- GIVE_UP seconds after it was first asked (the game's clock): kept as the game said it, none.
local function unanswered(schematic, got)
    if type(schematic) ~= 'table' then
        return true
    end
    local types = Enum and Enum.TradeskillRecipeType
    local item_kind = schematic.recipeType == nil or type(types) == 'table' and schematic.recipeType == types.Item
    return item_kind and got.item == nil and #got == 0
end
function ns.materials(id)
    local got = materials_of[id]
    if got then
        return got
    end
    got = {}
    local ok, schematic = pcall(C_TradeSkillUI.GetRecipeSchematic, id, false)
    local basic = Enum and Enum.CraftingReagentType and Enum.CraftingReagentType.Basic
    if ok and type(schematic) == 'table' then
        local plain = true
        for _, slot in ipairs(type(schematic.reagentSlotSchematics) == 'table' and schematic.reagentSlotSchematics or {}) do
            local reagents = type(slot.reagents) == 'table' and slot.reagents or {}
            local first = reagents[1]
            local units = type(slot.quantityRequired) == 'number' and slot.quantityRequired > 0 and slot.quantityRequired or nil
            if not (type(first) == 'table' and type(first.itemID) == 'number' and units and #reagents == 1 and slot.required ~= false
                and (basic == nil or slot.reagentType == nil or slot.reagentType == basic)) then
                plain = false
            end
            if type(first) == 'table' and type(first.itemID) == 'number' and units and slot.required ~= false then
                got[#got + 1] = {first.itemID, units}
            end
        end
        got.item = type(schematic.outputItemID) == 'number' and schematic.outputItemID or nil
        local types = Enum and Enum.TradeskillRecipeType
        if type(types) == 'table' and types.Item ~= nil then
            plain = plain and (schematic.recipeType == nil or schematic.recipeType == types.Item)
        else
            plain = plain and got.item ~= nil
        end
        got.plain = plain and schematic.isRecraft ~= true
    end
    if not ok or unanswered(schematic, got) then
        local now = GetTime()
        asked_at[id] = asked_at[id] or now
        if now - asked_at[id] < GIVE_UP then
            got.unknown = true
            unknown = unknown + 1
            return got
        end
    end
    asked_at[id] = nil
    materials_of[id] = got
    return got
end

-- A counter for one drawing: count(item) gives the units in the bags and in the bank (bound ones too:
-- materials; NyoTrades' Bank.lua), each item asked once.
function ns.counter()
    local bags, banks = {}, {}
    local get = C_Item and C_Item.GetItemCount or GetItemCount
    return function(id)
        if not bags[id] then
            bags[id] = type(get) == 'function' and tonumber((get(id))) or 0
            banks[id] = nt.bank_count and nt.bank_count(id, true) or 0
        end
        return bags[id], banks[id]
    end
end

-- how often the materials make it: from the bags, from bags and bank together; 0, 0 without materials;
-- nil, nil for one ours does not make (its count would be wrong: a slot with a choice of items), and
-- for one whose materials the game has not given yet
function ns.makeable(materials, count)
    -- (nor while the game has not said what it needs: not known, nothing false said; ns.materials)
    if not materials.plain or materials.unknown then
        return nil, nil
    end
    local can, all
    for _, material in ipairs(materials) do
        local bags, bank = count(material[1])
        can = min(can or bags, floor(bags / material[2]))
        all = min(all or (bags + bank), floor((bags + bank) / material[2]))
    end
    return can or 0, all or 0
end

-- a category's ID, name and order by its ID (GetCategoryInfo: {name, uiOrder, parentCategoryID}); nil
-- where the client does not say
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

-- The open profession's recipes: {id, name, difficulty (0 optimal .. 3 trivial), category ({id,
-- name, order} or nil), icon, favorite, skill (it can still raise the skill: the game's canSkillUp, and
-- not grey), ups (the skill points one making gives), learned, rated (the game said a difficulty: without
-- one it is 3 here), can_up (the game's canSkillUp is true)}, and by their IDs. One not learned is no
-- favourite, gives no skill (whether it would: .would, Groups.lua, ns.rate_unlearned) and has no category
-- (Groups.lua lists them by themselves). Of the profession shown alone, as the game's list keeps them
-- (IsRecipeInSkillLine with the profession's ID), where the client has that and it leaves any. Read once
-- till the list changes (above); a favourite set from our window is changed here too (Groups.lua).
function ns.recipes()
    if read then
        return read, read.by_id
    end
    local out, by_id = {}, {}
    keep_for(ns.open_line())
    local ok, ids = pcall(C_TradeSkillUI.GetAllRecipeIDs)
    ids = ok and type(ids) == 'table' and ids or {}
    local profession = ns.profession().info
    local line = type(profession) == 'table' and type(profession.professionID) == 'number' and profession.professionID ~= 0 and profession.professionID
    if line and ns.api('IsRecipeInSkillLine') then
        local kept = {}
        for _, id in ipairs(ids) do
            if call('IsRecipeInSkillLine', id, line) then
                kept[#kept + 1] = id
            end
        end
        ids = #kept > 0 and kept or ids
    end
    for _, id in ipairs(ids) do
        local got, info = pcall(C_TradeSkillUI.GetRecipeInfo, id)
        if got and type(info) == 'table' and type(info.name) == 'string' then
            local learned = info.learned ~= false
            local difficulty = type(info.relativeDifficulty) == 'number' and info.relativeDifficulty or 3
            difficulty = difficulty < 0 and 0 or difficulty > 3 and 3 or difficulty
            out[#out + 1] = {id = id, name = info.name, difficulty = difficulty, category = learned and category(info.categoryID) or nil, icon = info.icon,
                favorite = learned and (info.favorite == true or info.favorite == nil and call('IsRecipeFavorite', id) == true), learned = learned,
                skill = learned and info.canSkillUp ~= false and difficulty < 3,
                ups = type(info.numSkillUps) == 'number' and info.numSkillUps or 1,
                rated = type(info.relativeDifficulty) == 'number', can_up = info.canSkillUp == true}
            by_id[id] = out[#out]
        end
    end
    ns.rate_unlearned(out)
    out.by_id = by_id
    read = out
    return out, by_id
end

-- Every recipe's row: {recipe, can, all, craft (NyoTrades' row of the recipe: Crafts.lua; nil where it
-- has none), judge (NyoTrades' judgement of it, by the bags now: ns.craft_judge), profit (the list's
-- cell: where materials are held, the gap the judgement rests on, so that its sign agrees with the
-- word; else NyoTrades' profit), sells (NyoTrades' sign that the product sells)}, and by recipe ID
-- (.of). Kept till the recipes, the bags, NyoTrades' bank or a vendor's price move, or NyoTrades works its rows out anew
-- (a new table of them: every figure of a judgement is of one working out). A new table each time:
-- Groups.lua keeps its list by it. While a recipe's materials are not known yet (ns.materials), kept only
-- for the drawing they were made in (ns.draw_turn, Frame.lua): asked again at the next, built once in one.
local crafts_seen, pending_turn
function ns.rows()
    local recipes = ns.recipes()
    local of = tostring(counts) .. ':' .. tostring(nt.crafts_version and nt.crafts_version()) .. ':' .. tostring(nt.bank_version and nt.bank_version())
        .. ':' .. tostring(nt.vendor_version and nt.vendor_version())
    local crafts = nt.crafts and nt.crafts(true) or nil
    if rows and rows_of == of and crafts_seen == crafts and (pending_turn == nil or pending_turn == ns.draw_turn) then
        return rows
    end
    local count = ns.counter()
    local craft_of = {}
    local missing = unknown
    for _, craft in ipairs(crafts or {}) do
        craft_of[craft.key] = craft
    end
    rows, rows_of, crafts_seen = {of = {}}, of, crafts
    local judge = nt.craft_judge
    for i, recipe in ipairs(recipes) do
        local craft = craft_of['c' .. tostring(recipe.id)]
        local judged = craft and judge and judge(craft, count)
        local row = {recipe = recipe, craft = craft, judge = judged, sells = craft and craft.sells, profit = craft and craft.profit}
        if judged and judged.held > 0 then
            row.profit = judged.gap
        end
        -- (one not learned cannot be made: its materials are not asked of the game for the list)
        if recipe.learned then
            local materials = ns.materials(recipe.id)
            row.can, row.all = ns.makeable(materials, count)
            -- (its materials not given by the game yet: how often it can be made is not known; Groups.lua)
            row.unknown = materials.unknown
        end
        rows[i], rows.of[recipe.id] = row, row
    end
    -- (a recipe whose materials the game has not given yet: asked again at the next drawing)
    pending_turn = unknown ~= missing and (ns.draw_turn or 0) or nil
    return rows
end

-- NyoTrades' row of a recipe (Crafts.lua) by its ID, from the rows as they stand; nil where it has none
function ns.craft_row(id)
    local row = id and ns.rows().of[id]
    return row and row.craft or nil
end
