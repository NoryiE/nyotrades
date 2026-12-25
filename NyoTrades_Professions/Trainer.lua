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
-- NyoTrades loads this addon at a profession trainer (its House.lua), so that the first talk counts.
local _, ns = ...
local nt = ns.nt
local L = ns.L

local type, pairs, ipairs, pcall, tonumber, tostring, format, floor, strmatch = type, pairs, ipairs, pcall, tonumber, tostring, string.format, math.floor,
    string.match

local GRAY, GREEN, HEADING = nt.window_dash.GRAY, nt.window_dash.GREEN, nt.window_dash.HEADING
-- the most recipes kept a skill and in all, the longest name kept, how long a burst of events is waited
-- for (estimates)
local MOST_LINE, MOST, LONGEST, SETTLE = 400, 4000, 120, .2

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
-- ability is asked besides), skilled (the skill is reached), now (it can be learned: skill and level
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
                return {rank = rank, level = needs, cost = cost, extra = extra, skilled = skilled, now = skilled and grown and not extra}
            end
        end
    end, #own > 0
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

-- Where a recipe not learned comes from, as lines of words: the game's own text (GetRecipeSourceText, a
-- function its documentation does not name), then the trainer's line and a sentence. The first has the
-- heading before it. Empty for a learned one.
function ns.source_words(recipe)
    if not recipe or recipe.learned ~= false then
        return {}
    end
    local out = {}
    local source = ns.api('GetRecipeSourceText')
    if source then
        local ok, said = pcall(source, recipe.id)
        if ok and type(said) == 'string' and strmatch(said, '%S') then
            out[1] = said
        end
    end
    local find, known = ns.trainer_finder()
    local fact = find(recipe)
    if fact then
        local levelled, paid = fact.level > 1, fact.cost > 0
        local words = L[levelled and (paid and 'U_TRAINER_LEVEL' or 'U_TRAINER_LEVEL_FREE') or paid and 'U_TRAINER' or 'U_TRAINER_FREE']
        local cost = paid and nt.money(fact.cost) or nil
        words = levelled and format(words, fact.rank, fact.level, cost) or format(words, fact.rank, cost)
        out[#out + 1] = words .. (fact.now and '\n' .. L.U_S_NOW or '')
    else
        out[#out + 1] = known and L.U_S_NOT_SEEN or L.U_S_NO_DATA
    end
    out[1] = HEADING .. L.U_SOURCE .. '|r  ' .. out[1]
    return out
end
