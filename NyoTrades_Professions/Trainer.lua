-- What the profession trainers teach, read while the player has one's window open, and what it says of a
-- recipe not learned yet (both games' windows: Groups.lua orders by it, Frame.lua, Detail.lua and
-- Retail\Frame.lua show it).
--   reading   on the trainer window's events the services the game lists then are read, once a burst: name,
--             skill needed, level needed, cost, whether an ability is asked besides. Read only: no filter
--             set, nothing selected or bought, the game's window untouched. What the player's filter there
--             hides is not listed, so a reading adds to what is kept and takes nothing away. Left out: the
--             next rank of the profession and the profession itself, a service without its name yet (the
--             game says when it has it) or without a skill needed
--   kept      NyoTradesDB.craft_trainer = {locale, lines = {[the skill's name] = {[the recipe's name] =
--             'skill;level;copper;1 or 0 (an ability is asked besides)'}}}: the game gives names alone, no
--             IDs, so another language of the client begins anew. At most MOST_LINE recipes a skill and
--             MOST in all; nothing of a character in it
--   a fact    what is kept of a recipe held against the character now (ns.trainer_finder): never saved
--   tables    what the game's own data tables say of a recipe (Recipes\Forever.lua, Recipes\Retail.lua, both
--             generated): the skills its colors change at, the items that teach it (ns.recipe_fact); the
--             trainer's word goes before theirs
--   source    where a recipe not learned comes from, in lines (ns.source_words)
-- NyoTrades loads this addon at a profession trainer (its House.lua), so that the first talk counts.
local _, ns = ...
local nt = ns.nt
local L = ns.L

local type, pairs, ipairs, pcall, select, tonumber, tostring, format, floor, min = type, pairs, ipairs, pcall, select, tonumber, tostring, string.format, math.floor, math.min
local strmatch, gmatch = string.match, string.gmatch

local GRAY, GREEN, HEADING = nt.window_dash.GRAY, nt.window_dash.GREEN, nt.window_dash.HEADING
-- the most recipes kept a skill and in all, the longest name kept, how long a burst of events is waited
-- for (estimates)
local MOST_LINE, MOST, LONGEST, SETTLE = 400, 4000, 120, .2
-- whether this is WoW Forever (else Retail); the items that teach a recipe shown at most; the game's
-- bindType of an item bound when picked up (C_Item.GetItemInfo's 14th value)
local FOREVER, MOST_ITEMS, BIND_PICKUP = nt.game.id == 'forever', 2, 1

-- moves when a reading brought something new
local version = 0

-- a function of the game's by its name under pcall, up to four values; nil without it
local function ask(name, ...)
    local f = _G[name]
    if type(f) == 'function' then
        local ok, a, b, c, d = pcall(f, ...)
        if ok then
            return a, b, c, d
        end
    end
end

-- the lines kept in this client's language, nil without any; create: made, another language's let go
local function kept(create)
    if type(NyoTradesDB) ~= 'table' then
        return nil
    end
    local all, locale = NyoTradesDB.craft_trainer, GetLocale()
    if type(all) == 'table' and all.locale == locale and type(all.lines) == 'table' then
        return all.lines
    elseif create then
        all = {locale = locale, lines = {}}
        NyoTradesDB.craft_trainer = all
        return all.lines
    end
end

-- a value kept taken apart: skill, level, copper, whether an ability is asked; nil for anything else
local function parse(value)
    local rank, level, cost, extra = strmatch(type(value) == 'string' and value or '', '^(%d+);(%d+);(%d+);([01])$')
    if rank then
        return tonumber(rank), tonumber(level), tonumber(cost), extra == '1'
    end
end

local function whole(value)
    return type(value) == 'number' and value >= 0 and value < 2 ^ 31 and floor(value) or nil
end
local function is_name(value)
    return type(value) == 'string' and value ~= '' and #value <= LONGEST
end

-- a service of the trainer's by its number: {name, skill (its name), rank, level, cost, extra}, nil for
-- one that is no recipe (above)
local function service(i, step)
    local name, _, _, level = ask('GetTrainerServiceInfo', i)
    local skill, rank = ask('GetTrainerServiceSkillReq', i)
    local cost, profession = ask('GetTrainerServiceCost', i)
    rank = whole(rank)
    if i == step or profession or not (is_name(name) and is_name(skill) and rank) then
        return nil
    end
    return {name = name, skill = skill, rank = rank, level = whole(level) or 0, cost = whole(cost) or 0,
        extra = (whole((ask('GetTrainerServiceNumAbilityReq', i))) or 0) > 0}
end

local function read()
    local count = nt.at_profession_trainer() and whole((ask('GetNumTrainerServices'))) or 0
    local step, found = count > 0 and ask('GetTrainerServiceStepIndex') or nil, {}
    for i = 1, count do
        found[#found + 1] = service(i, step)
    end
    local lines = #found > 0 and kept(true)
    if not lines then
        return
    end
    local total, sizes, moved = 0, {}, false
    for skill, line in pairs(lines) do
        sizes[skill] = 0
        for _ in pairs(type(line) == 'table' and line or {}) do
            sizes[skill], total = sizes[skill] + 1, total + 1
        end
    end
    for _, one in ipairs(found) do
        local line = lines[one.skill]
        line = type(line) == 'table' and line or nil
        local was = line and line[one.name]
        local size = sizes[one.skill] or 0
        if was ~= nil or total < MOST and size < MOST_LINE then
            if not line then
                line = {}
                lines[one.skill] = line
            end
            -- (one learned already may name no cost: the one known stays)
            local _, _, was_cost = parse(was)
            local value = format('%d;%d;%d;%d', one.rank, one.level, one.cost > 0 and one.cost or was_cost or 0, one.extra and 1 or 0)
            if was == nil then
                sizes[one.skill], total = size + 1, total + 1
            end
            if was ~= value then
                line[one.name], moved = value, true
            end
        end
    end
    if moved then
        version = version + 1
        ns.redraw_soon()
    end
end

-- once a burst; nothing any more where the trainer was left meanwhile
local waiting, open = false, false
local function read_soon()
    open = true
    if waiting then
        return
    end
    waiting = true
    C_Timer.After(SETTLE, function()
        waiting = false
        if open then
            read()
        end
    end)
end

local events = CreateFrame('Frame')
for _, event in ipairs({'TRAINER_SHOW', 'TRAINER_UPDATE', 'TRAINER_SERVICE_INFO_NAME_UPDATE', 'TRAINER_CLOSED'}) do
    -- (an event this client does not know raises an error when asked for)
    pcall(events.RegisterEvent, events, event)
end
events:SetScript('OnEvent', function(_, event)
    if event == 'TRAINER_CLOSED' then
        open = false
    elseif nt.at_profession_trainer() then
        read_soon()
    end
end)
-- (loaded while a trainer's window opens: its event may have gone round already)
if nt.at_profession_trainer() then
    read_soon()
end

-- the character's skill in the profession shown (without a bonus: that a trainer does not count it is
-- assumed, so nothing is called learnable too early) and level; nil where the game does not say
local function character()
    return ns.profession().level, (whole((ask('UnitLevel', 'player'))))
end

-- what the list's order and cells go by, for whoever keeps them (Groups.lua)
function ns.trainer_stamp()
    local skill, level = character()
    return version .. ':' .. tostring(skill) .. ':' .. tostring(level)
end

-- the kept lines in which two recipes of the profession shown occur by name (a trainer may call the skill
-- otherwise than the profession's window does; one name alone another profession may share). Worked out
-- once till a reading brings something new or the window's recipes are read anew
local alike, alike_version, alike_lines, alike_recipes
local function lines_alike(lines)
    local recipes = ns.recipes()
    if alike and alike_version == version and alike_lines == lines and alike_recipes == recipes then
        return alike
    end
    alike, alike_version, alike_lines, alike_recipes = {}, version, lines, recipes
    for _, line in pairs(lines) do
        local first
        for _, recipe in ipairs(type(line) == 'table' and recipes or {}) do
            if recipe.name ~= first and parse(line[recipe.name]) then
                if first then
                    alike[#alike + 1] = line
                    break
                end
                first = recipe.name
            end
        end
    end
    return alike
end

-- What the trainers say of the profession shown: a function (recipe) -> its fact, nil without one; and
-- whether anything is kept of the profession. A fact: {rank, level, cost (copper, 0: not known), extra (an
-- ability is asked besides), skilled (the skill is reached), above (it is not: the character's skill is
-- known and lower), now (it can be learned: skill and level
-- reached, no ability asked: whether the character has that one is not known)}. The skill's name is the
-- profession's or, on Retail, may be the expansion's: both are looked under; nothing there, the lines that
-- have its recipes (lines_alike).
function ns.trainer_finder()
    local lines, own = kept(false), {}
    local skill, level = character()
    local ask_base, base = ns.api('GetBaseProfessionInfo'), nil
    if ask_base then
        local ok, info = pcall(ask_base)
        base = ok and info or nil
    end
    for _, info in ipairs({ns.profession().info or false, base or false}) do
        for _, key in ipairs({'professionName', 'parentProfessionName'}) do
            local line = lines and type(info) == 'table' and type(info[key]) == 'string' and lines[info[key]]
            if type(line) == 'table' and next(line) ~= nil then
                own[#own + 1] = line
            end
        end
    end
    if lines and #own == 0 then
        own = lines_alike(lines)
    end
    return function(recipe)
        for _, line in ipairs(own) do
            local rank, needs, cost, extra = parse(line[recipe.name])
            if rank then
                local skilled = skill ~= nil and rank <= skill
                local grown = needs <= 1 or level ~= nil and needs <= level
                return {rank = rank, level = needs, cost = cost, extra = extra, skilled = skilled, above = skill ~= nil and rank > skill,
                    now = skilled and grown and not extra}
            end
        end
    end, #own > 0
end

-- What the game's data tables say of a recipe (Recipes\, generated: ns.recipe_facts), nil for one they do
-- not have or without the files: {learn (the skill it can be learned at, nil where they state none: 1 or
-- less), yellow, grey (the skills at which it turns so; nil both where they state none), ups (the skill
-- points a making gives), items (the IDs of the items that teach it)}. Kept by ID. The other game's
-- tables, should a client load both files despite their .toc lines, are not read (by the build they are of).
local facts, own_tables = {}, nil
function ns.recipe_fact(id)
    if own_tables == nil then
        own_tables = type(ns.recipe_facts) == 'table' and (strmatch(tostring(ns.recipe_build), '^1%.') ~= nil) == FOREVER
    end
    local fact = facts[id]
    if fact == nil then
        local learn, yellow, grey, ups, items = strmatch(own_tables and ns.recipe_facts[id] or '', '^(%d+),(%d+),(%d+),(%d+),%d+,([%d/]*)$')
        fact = false
        if learn then
            learn, yellow, grey = tonumber(learn), tonumber(yellow), tonumber(grey)
            local stated = yellow > 0 or grey > 0
            fact = {learn = learn > 1 and learn or nil, yellow = stated and yellow or nil, grey = stated and grey or nil, ups = tonumber(ups), items = {}}
            for item in gmatch(items, '%d+') do
                fact.items[#fact.items + 1] = tonumber(item)
            end
        end
        facts[id] = fact
    end
    return fact or nil
end

-- the difficulty a recipe has at a skill by those tables, as the game counts it (0 orange .. 3 grey; green
-- from the middle of yellow and grey); nil without a skill or where they state none
function ns.fact_color(fact, skill)
    if not (fact and fact.yellow and skill) then
        return nil
    end
    return skill < fact.yellow and 0 or skill < (fact.yellow + fact.grey) / 2 and 1 or skill < fact.grey and 2 or 3
end

-- Each recipe not learned given its .shade, the difficulty the tables give it at the character's skill,
-- nil where the game's own word (Groups.lua, ns.rate_unlearned) decides its color: on Forever only where
-- the tables have none, on Retail wherever the game tells any, and without an expansion shown, whose skill
-- the tables' figures are of. And its .shade_ups: the skill points beside that color, none on a grey one.
function ns.shade_unlearned(recipes)
    local skill = character()
    if not FOREVER and not ns.expansion() then
        skill = nil
    end
    for _, recipe in ipairs(recipes) do
        if not recipe.learned then
            local fact = (FOREVER or not (recipe.told and recipe.rated)) and ns.recipe_fact(recipe.id) or nil
            recipe.shade = ns.fact_color(fact, skill)
            recipe.shade_ups = recipe.shade and recipe.shade < 3 and fact.ups or nil
        end
    end
end

-- As ns.trainer_finder's function, for the list's cells and order: where no trainer says anything of a
-- recipe, the skill the tables state ({rank, tables = true}: never learnable now, what teaches it is not
-- said by it)
function ns.learn_finder()
    local find = ns.trainer_finder()
    return function(recipe)
        local fact = find(recipe)
        local stated = not fact and ns.recipe_fact(recipe.id)
        return fact or stated and stated.learn and {rank = stated.learn, now = false, tables = true} or nil
    end
end

-- a recipe's cell in the list: "from 125", "level 20" (the skill reached, the level not), "learnable"; ''
-- without a fact
function ns.learn_cell(fact)
    if not fact then
        return ''
    elseif fact.now then
        return GREEN .. L.U_NOW .. '|r'
    end
    return GRAY .. (fact.skilled and not fact.extra and format(L.U_LEVEL, fact.level) or format(L.U_FROM, fact.rank)) .. '|r'
end

-- whether the game says an item binds when picked up (false where it does not know the item yet)
function ns.bound(id)
    local get = C_Item and C_Item.GetItemInfo or GetItemInfo
    if type(get) ~= 'function' then
        return false
    end
    local ok, bind = pcall(function()
        return (select(14, get('item:' .. tostring(id))))
    end)
    return ok and bind == BIND_PICKUP
end

-- what an item that teaches a recipe costs at the auction house: NyoTrades' price of it now, as its goods
-- have it (ware_of); else that nobody offers it (ware_of puts the usual price in the place of an offer
-- there: not said here), or that it is not traded. Grey by the rule by which NyoTrades' goods list greys how
-- far a price is off the usual one (NyoTrades\Window\GoodsTab.lua:163, ware.lone and not ware.jump): the
-- price is only asked, not the market's. That is a price far over the usual one which a seller or two ask
-- alone, or at which nothing shows the item sells, however many ask it (GoodsTab.lua:201-234, 345); not one
-- in a price jump now
local function item_price(id)
    local key = tostring(id)
    if ns.bound(id) then
        return L.U_BOUND
    end
    local ware, reading = nt.ware_of(key), nt.live(key)
    if not (ware and ware.price) or reading and reading.absent then
        return L.U_AH_NONE
    end
    local words = format(L.U_AH, nt.money(ware.price))
    return ware.lone and not ware.jump and GRAY .. words .. '|r' or words
end

-- Where a recipe not learned comes from, as lines {text, item (the ID of the item the line names)}: the
-- game's own text (GetRecipeSourceText, a function its documentation does not name); the trainer's line,
-- where one visited lists it; the items that teach it by the game's tables, each with its price under it
-- once its name is there. Without any of these it is not known; on Forever a trainer is likely then where
-- the tables have the recipe and no trainer of the profession was visited yet. The first line has the
-- heading before it. Empty for a learned one.
function ns.source_words(recipe)
    if not recipe or recipe.learned ~= false then
        return {}
    end
    local out = {}
    local function add(words, item)
        out[#out + 1] = {text = words, item = item}
    end
    local source = ns.api('GetRecipeSourceText')
    if source then
        local ok, said = pcall(source, recipe.id)
        if ok and type(said) == 'string' and strmatch(said, '%S') then
            add(said)
        end
    end
    local find, known = ns.trainer_finder()
    local fact, stated = find(recipe), ns.recipe_fact(recipe.id)
    if fact then
        local levelled, paid = fact.level > 1, fact.cost > 0
        local words = L[levelled and (paid and 'U_TRAINER_LEVEL' or 'U_TRAINER_LEVEL_FREE') or paid and 'U_TRAINER' or 'U_TRAINER_FREE']
        local cost = paid and nt.money(fact.cost) or nil
        words = levelled and format(words, fact.rank, fact.level, cost) or format(words, fact.rank, cost)
        add(words .. (fact.now and '\n' .. L.U_S_NOW or ''))
    end
    local items = stated and stated.items or {}
    for i = 1, min(#items, MOST_ITEMS) do
        local name, _, quality = nt.item_info(tostring(items[i]))
        add(nt.window_dash.colored_name(name, quality, tostring(items[i])), items[i])
        if name then
            add(item_price(items[i]))
        end
    end
    if #items > MOST_ITEMS then
        add(format(L.MORE_MATERIALS, #items - MOST_ITEMS))
    end
    if #out == 0 then
        if FOREVER and stated and not known then
            add(L.U_TEACHER_GUESS)
        else
            add(L.U_UNKNOWN)
            if FOREVER and known then
                add(L.U_S_NOT_SEEN)
            end
        end
    end
    out[1].text = HEADING .. L.U_SOURCE .. '|r  ' .. out[1].text
    return out
end
