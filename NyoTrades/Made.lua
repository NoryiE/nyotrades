-- What the player makes: every making of a recipe the character knows (Crafts.lua), written down once
-- the bags show it. No window here: the ledger's book (Ledger.lua) carries what the materials cost on to
-- what was made of them, and the Results tab (Results.lua) shows it.
--
-- How a making is told. The order and content of these events on this client are not known until seen
-- in game: every event is asked for guarded, every call to the game too, and none is relied on alone.
--   - A cast of the player's (UNIT_SPELLCAST_SENT or UNIT_SPELLCAST_START) of a spell that is one of the
--     character's recipes (by its ID, which is the recipe's; else by its name, as the older functions
--     keep recipes) notes what the bags hold of the recipe's product and materials, before they change
--     (the note holds for the cast's success NOTE_SECONDS).
--   - The cast succeeding (UNIT_SPELLCAST_SUCCEEDED; TRADE_SKILL_ITEM_CRAFTED_RESULT where the client has
--     it) says that a making happened. With no cast seen before it, the bags are noted then: if they had
--     changed already, nothing is seen, and nothing is written.
--   - The bags settling (BAG_UPDATE_DELAYED) confirm it: the product grew and every material shrank
--     since the note. What changed is written down, not what the recipe says (a making may yield more
--     or less than it says, a material may be spared). Several castings ("create 5") are a line each as
--     far as the bags settle between them, else one line for those together: the sums are what the bags
--     show either way.
--   - Nothing is written when the bags do not confirm it within CONFIRM_SECONDS of the last casting, for
--     a spell that is no recipe the character knows (disenchanting; an enchantment: Crafts.lua keeps only
--     recipes that make an item), for a recipe whose product is also one of its materials, or when the
--     game does not say what the bags hold.
-- (Trade Prince's profession log, TradePrince_Professions core/profession_log.lua, MIT licence, tells a
-- making by UNIT_SPELLCAST_SUCCEEDED and the spell's ID as the recipe's; the bags' confirmation is ours.)
--
-- Kept account-wide in NyoTradesDB.made, a line a making, oldest first:
--   "time;character;recipe;item:units:price;reagent:units:price,...;name"
-- time: the server's seconds; character: name-realm; recipe: the recipe's ID (the spell's), or the key
-- Crafts.lua keeps it by ("i" and the item: the older functions); item:units: the product and how many
-- the bags gained; reagent:units: each material and how many the bags lost; price: the usual price of
-- one at that moment (ns.usual_price, copper; 0: not known), kept so that what the materials would have
-- brought sold as they were does not drift later; name: the product's name as the game gave it (a sale
-- is told by its name; empty when the game had none).
-- A line carries the auction house it was written at on its time, after an "@"
-- ("time@house;character;..."): the house's key as the journal writes it (Prices.lua's ns.house_key; "?"
-- while not known). Lines written before that have none ("time;character;..."); the character after the
-- time tells the two apart. The house is kept, not used yet.
-- After the house, after another "@", the character's skill in the recipe's profession as the line was
-- written ("time@house@skill;character;..."), where the recipe still gave points (skill_now): what a point
-- cost is told from it. Lines without it read the same; versions from before it take it for a part of the
-- house.
-- For KEEP_DAYS days (as the ledger) and MOST lines at most, the oldest let go first.
local _, ns = ...

local ipairs, pairs, type, tonumber, tostring, floor, format, strmatch, gmatch, select, pcall, tremove, sort, next =
    ipairs, pairs, type, tonumber, tostring, floor, format, strmatch, gmatch, select, pcall, tremove, sort, next
local concat, min, max, ceil = table.concat, min, max, ceil

local KEEP_DAYS, MOST, DAY = 90, 3000, 86400
local CONFIRM_SECONDS = 5 -- after a casting, how long the bags have to show it (an estimate of a slow settle)
local NOTE_SECONDS = 30 -- a note taken as a cast began holds for its success this long (longer than a cast takes: an estimate)
-- after a success the bags are looked at again by themselves these many seconds later (they may have
-- settled before the success was told, and then no settling follows it)
local LOOK_AGAIN = {.3, 1.5}
local REFRESH_SECONDS = 1 -- the window is drawn anew this long after the last making written (not at every one of many)

local frame
local version = 0 -- moves with every line written or let go
-- the makings waiting for the bags, by recipe: {key, recipe, before {[id] = count}, noted (when),
-- casts (succeeded since the note), till, wrote (when a line was last written of it)}
local sessions = {}
local refresh_at -- when the window is to be drawn anew (REFRESH_SECONDS after the last line written)

local function me()
    return (UnitName and UnitName('player') or '?') .. '-' .. (GetRealmName and GetRealmName() or '?')
end

local function lines()
    if type(NyoTradesDB) ~= 'table' then
        return {}
    end
    if type(NyoTradesDB.made) ~= 'table' then
        NyoTradesDB.made = {}
    end
    return NyoTradesDB.made
end

local function changed()
    version = version + 1
    -- (the ledger's book is worked out anew: Ledger.lua)
    if ns.ledger_touch then
        ns.ledger_touch()
    end
end

local function item_name(id)
    local get = C_Item and C_Item.GetItemInfo or GetItemInfo
    local ok, name = false, nil
    if get then
        ok, name = pcall(get, 'item:' .. id)
    end
    return ok and type(name) == 'string' and name ~= '' and name or nil
end

-- a line as a making: {at, who, recipe, item, units, price (nil: not known), reagents {{id, n, price}},
-- name, house (as written, "?" not known; nil: a line of before the houses), skill (nil: none noted)}; nil
-- for anything else
local function parse(line)
    local text, house, skill = type(line) == 'string' and line or '', nil, nil
    local t, who, recipe, item, units, price, reagents, name = strmatch(text, '^(%d+);([^;]*);([^;]*);(%d+):(%d+):(%d+);([%d:,]+);(.*)$')
    if not t then
        t, house, who, recipe, item, units, price, reagents, name = strmatch(text,
            '^(%d+)@([^;]*);([^;]*);([^;]*);(%d+):(%d+):(%d+);([%d:,]+);(.*)$')
    end
    if not t or tonumber(units) < 1 then
        return
    end
    local bare, level = strmatch(house or '', '^(.*)@(%d+)$')
    if bare then
        house, skill = bare, tonumber(level)
    end
    local list = {}
    for id, n, each in gmatch(reagents, '(%d+):(%d+):(%d+)') do
        if tonumber(n) > 0 then
            list[#list + 1] = {id = tonumber(id), n = tonumber(n), price = tonumber(each) > 0 and tonumber(each) or nil}
        end
    end
    if #list == 0 then
        return
    end
    return {at = tonumber(t), who = who, recipe = recipe, item = tonumber(item), units = tonumber(units),
        price = tonumber(price) > 0 and tonumber(price) or nil, reagents = list, name = name, house = house, skill = skill}
end
ns.made_parse = parse

-- old lines let go, at login (a line this version cannot read is kept: it may be of a later one; only
-- the line count bounds it)
local function prune()
    local oldest, kept = ns.now() - KEEP_DAYS * DAY, {}
    for _, line in ipairs(lines()) do
        local made = parse(line)
        if not made or made.at >= oldest then
            kept[#kept + 1] = line
        end
    end
    while #kept > MOST do
        tremove(kept, 1)
    end
    NyoTradesDB.made = kept
    changed()
end

-- The makings kept, oldest first, each as parse gives it (worked out once per change; read only)
local list_kept, list_key, list_of
function ns.made_list()
    local list = lines()
    local key = version .. ':' .. #list
    if list_key ~= key or list_of ~= list then
        local out = {}
        for i, line in ipairs(list) do
            local made = parse(line)
            if made and made.name == '' then
                -- (written while the game had no name for the product: named now, if it has one by now)
                local real = item_name(made.item)
                if real and not strmatch(real, '[;\n]') then
                    list[i] = line .. real
                    made.name = real
                end
            end
            if made then
                made.index = i
                out[#out + 1] = made
            end
        end
        sort(out, function(a, b)
            if a.at ~= b.at then
                return a.at < b.at
            end
            return a.index < b.index
        end)
        list_kept, list_key, list_of = out, key, list
    end
    return list_kept
end

function ns.made_version()
    return version
end

-- how many of an item the character holds: the bags, and where the game's count takes them (its
-- include-bank and include-reagent-bank flags; a client without them leaves them out) the bank and the
-- reagent bank too, so that a making with materials from there is seen; nil when the game does not say
local function count(id)
    local get = C_Item and C_Item.GetItemCount or GetItemCount
    if not get then
        return nil
    end
    local ok, n = pcall(get, id, true, false, true)
    return ok and tonumber(n) or nil
end

-- what one of an item usually goes for now, whole copper; 0 when not known
local function usual(id)
    if not ns.usual_price then
        return 0
    end
    local ok, price = pcall(ns.usual_price, tostring(id))
    return ok and type(price) == 'number' and price > 0 and floor(price + .5) or 0
end

-- a spell's name; nil when the game does not say
local function spell_name(id)
    if type(id) ~= 'number' then
        return nil
    end
    local ok, name = false, nil
    if C_Spell and C_Spell.GetSpellName then
        ok, name = pcall(C_Spell.GetSpellName, id)
    end
    if not (ok and type(name) == 'string') and GetSpellInfo then
        ok, name = pcall(GetSpellInfo, id)
    end
    return ok and type(name) == 'string' and name ~= '' and name or nil
end

-- the character's recipes by name ([name] = key), looked up anew only when Crafts.lua read them anew
-- (or the character's book is another)
local index, index_version, index_of
local function by_name()
    local book, now = ns.crafts_book(), ns.crafts_version and ns.crafts_version() or 0
    if not index or index_of ~= book or index_version ~= now then
        index, index_version, index_of = {}, now, book
        for key, line in pairs(book) do
            local recipe = ns.crafts_parse(key, line)
            if recipe then
                index[recipe.name] = key
            end
        end
    end
    return index
end

-- The character's recipe a spell is, by its ID, else by one of its names: {key, item, ids (the product
-- first, then each material once), needs ([material] = units), most (of the product a making gives), profession (its name), difficulty (0-3, as
-- Crafts.lua keeps it)}; nil for none, or for one whose product is also a material
local function recipe_of(id, names)
    if not (ns.crafts_book and ns.crafts_parse) then
        return nil
    end
    local book = ns.crafts_book()
    local key = id and book[id] ~= nil and id or nil
    if not key then
        local named = by_name()
        for name in pairs(names) do
            key = key or named[name]
        end
    end
    local recipe = key and ns.crafts_parse(key, book[key])
    if not recipe then
        return nil
    end
    local ids, needs = {recipe.item}, {}
    for _, reagent in ipairs(recipe.reagents) do
        if reagent[1] == recipe.item then
            return nil
        end
        if not needs[reagent[1]] then
            ids[#ids + 1] = reagent[1]
        end
        needs[reagent[1]] = (needs[reagent[1]] or 0) + reagent[2]
    end
    return {key = key, item = recipe.item, ids = ids, needs = needs, most = recipe.most, profession = recipe.profession, difficulty = recipe.difficulty}
end

-- what a spell's event says: the spell's ID (its last number) and every name in it
local function cast_of(...)
    local id, names = nil, {}
    for i = 2, select('#', ...) do
        local value = select(i, ...)
        if type(value) == 'number' then
            id = value
        elseif type(value) == 'string' and value ~= '' then
            names[value] = true
        end
    end
    local name = spell_name(id)
    if name then
        names[name] = true
    end
    return id, names
end

-- what the bags hold of a recipe's items now; nil when the game does not say of one
local function counts(ids)
    local now = {}
    for _, id in ipairs(ids) do
        now[id] = count(id)
        if now[id] == nil then
            return nil
        end
    end
    return now
end

-- a making noted (a cast begun): the bags as they are, unless castings of it still wait for them.
-- fresh: a note taken in the last NOTE_SECONDS will do too (a success after its cast began: the bags may
-- have changed between the two)
local function begin(recipe, fresh)
    local key = tostring(recipe.key)
    local s = sessions[key]
    if s and (s.casts > 0 or fresh and GetTime() - s.noted <= NOTE_SECONDS) then
        return s
    end
    local before = counts(recipe.ids)
    if not before then
        sessions[key] = nil
        return nil
    end
    s = {key = key, recipe = recipe, before = before, noted = GetTime(), casts = 0, till = GetTime() + CONFIRM_SECONDS}
    sessions[key] = s
    return s
end

-- the window drawn anew REFRESH_SECONDS after the last making written: many makings in a row ("create
-- 200") draw it once at their end, not once each
local function refresh_later()
    refresh_at = GetTime() + REFRESH_SECONDS
    local function look()
        if not refresh_at then
            return
        elseif GetTime() < refresh_at then
            C_Timer.After(refresh_at - GetTime(), look)
            return
        end
        refresh_at = nil
        if ns.watch_refresh then
            ns.watch_refresh()
        end
    end
    if C_Timer and C_Timer.After then
        C_Timer.After(REFRESH_SECONDS, look)
    elseif ns.watch_refresh then
        ns.watch_refresh()
    end
end

-- the character's skill in a recipe's profession now, without what adds to it, told by the profession's name;
-- nil for a recipe that gives no point any more (grey: what is made of it is no cost of skilling), or where
-- the client does not say
local function skill_now(recipe)
    if type(GetProfessions) ~= 'function' or type(GetProfessionInfo) ~= 'function' or (recipe.difficulty or 3) >= 3 then
        return nil
    end
    local got = {pcall(GetProfessions)}
    for i = 2, got[1] and 8 or 1 do
        if got[i] then
            local ok, name, _, level = pcall(GetProfessionInfo, got[i])
            if ok and type(name) == 'string' and name == recipe.profession and type(level) == 'number' and level > 0 then
                return floor(level)
            end
        end
    end
    return nil
end

local function write(s, made, used)
    local list, recipe = lines(), s.recipe
    local parts = {}
    for i, use in ipairs(used) do
        parts[i] = use[1] .. ':' .. use[2] .. ':' .. usual(use[1])
    end
    -- (the product's name as the game gives it now; without one, empty, and named when it is read later:
    -- ns.made_list, else by the book from its purchases' name. The recipe's own name is not the item's.)
    local name = item_name(recipe.item)
    -- (the house it was made at, as the journal writes it; "?" while not known)
    local house = ns.house_key and ns.house_key()
    house = type(house) == 'string' and house ~= '' and (house:gsub('[;\r\n]', ',')) or '?'
    local skill = skill_now(recipe)
    house = skill and house .. '@' .. skill or house
    list[#list + 1] = format('%d@%s;%s;%s;%d:%d:%d;%s;%s', ns.now(), house, (me():gsub(';', ',')), (tostring(recipe.key):gsub(';', ',')), recipe.item,
        made, usual(recipe.item), concat(parts, ','), name and not strmatch(name, '[;\n]') and name or '')
    while #list > MOST do
        tremove(list, 1)
    end
    -- (news for the companion until the next reload: Reload.lua)
    if ns.record_added then
        ns.record_added()
    end
    changed()
    refresh_later()
end

-- A making is written (made: units of its product, used: {{material, units}}; its note still the one of before):
-- what it took and gave is taken out of the notes of the others that share an item with it, so that it is not
-- taken for theirs too. Only that: of a material no more than the recipe needs for so many makings, for the rest of
-- what is gone may be another's, whose product is not in the bags yet; and of what a note taken later has already
-- without it (the two notes' difference), nothing again. But one with a product of its own that the bags show
-- more of already is left as it is: that is a making of its own.
local function renote(s, made, used)
    local recipe = s.recipe
    local makings = min(s.casts, max(1, ceil(made / max(1, recipe.most or 1))))
    local change = {[recipe.item] = made}
    for _, use in ipairs(used) do
        change[use[1]] = -min(use[2], recipe.needs[use[1]] * makings)
    end
    for key, other in pairs(sessions) do
        local shares = false
        for _, id in ipairs(other.recipe.ids) do
            shares = shares or change[id] ~= nil
        end
        if other ~= s and shares then
            local now, item = counts(other.recipe.ids), other.recipe.item
            if not now then
                sessions[key] = nil
            elseif item == recipe.item or now[item] <= other.before[item] then
                for _, id in ipairs(other.recipe.ids) do
                    local by = change[id]
                    if by then
                        local had = other.before[id] - s.before[id]
                        had = by > 0 and max(0, min(by, had)) or by <= 0 and min(0, max(by, had))
                        other.before[id] = other.before[id] + by - had
                    end
                end
            end
        end
    end
end

-- the bags settled: every making waiting for them that they show (the product more, every material
-- less than at the note) is written down as they show it, and noted anew from there. One where an item
-- went the wrong way (a material more, the product less: looted, sent, sold meanwhile) is let go: what
-- changed cannot be told apart from the making. Those of more items come first, and what one of them took is
-- no other's (renote): of two recipes for one product, one's materials among the other's, only that is written.
local function settle()
    local order = {}
    for key in pairs(sessions) do
        order[#order + 1] = key
    end
    sort(order, function(a, b)
        local x, y = #sessions[a].recipe.ids, #sessions[b].recipe.ids
        if x ~= y then
            return x > y
        end
        return a < b
    end)
    for _, key in ipairs(order) do
        local s = sessions[key]
        -- (none: let go meanwhile, renote)
        local now = s and s.casts > 0 and counts(s.recipe.ids)
        if now then
            local item = s.recipe.item
            local used, all, wrong = {}, true, now[item] < s.before[item]
            for i = 2, #s.recipe.ids do
                local id = s.recipe.ids[i]
                used[#used + 1] = {id, s.before[id] - now[id]}
                all, wrong = all and s.before[id] > now[id], wrong or now[id] > s.before[id]
            end
            if wrong then
                sessions[key] = nil
            elseif all and now[item] > s.before[item] then
                write(s, now[item] - s.before[item], used)
                renote(s, now[item] - s.before[item], used)
                s.before, s.casts, s.noted, s.wrote = now, 0, GetTime(), GetTime()
            end
        end
    end
end

-- a making's time is up: let go; and so is every note no cast succeeded for in NOTE_SECONDS (a cast
-- broken off)
local function expire(s)
    if sessions[s.key] == s and GetTime() >= s.till then
        sessions[s.key] = nil
    end
    for key, other in pairs(sessions) do
        if other.casts == 0 and GetTime() - other.noted > NOTE_SECONDS then
            sessions[key] = nil
        end
    end
end

-- a casting succeeded: the bags have CONFIRM_SECONDS to show it; they are looked at by themselves too,
-- LOOK_AGAIN seconds after
local function succeeded(recipe)
    local s = begin(recipe, true)
    if not s then
        return
    end
    s.casts, s.till = s.casts + 1, GetTime() + CONFIRM_SECONDS
    if C_Timer and C_Timer.After then
        for _, seconds in ipairs(LOOK_AGAIN) do
            C_Timer.After(seconds, function()
                pcall(settle)
            end)
        end
        C_Timer.After(CONFIRM_SECONDS + .1, function()
            pcall(expire, s)
        end)
    end
end

local CASTS = {UNIT_SPELLCAST_SENT = true, UNIT_SPELLCAST_START = true, UNIT_SPELLCAST_SUCCEEDED = true}

local function handle(event, ...)
    if event == 'BAG_UPDATE_DELAYED' then
        settle()
        return
    elseif event == 'TRADE_SKILL_ITEM_CRAFTED_RESULT' then
        -- (what the game says was made: of the recipe it names, else of the making waiting that makes
        -- that item; nothing else is told by it. Said after the bags already showed it and it was
        -- written, it is that making's word: not a new one)
        local data = ...
        if type(data) ~= 'table' then
            return
        end
        local recipe = type(data.recipeID) == 'number' and recipe_of(data.recipeID, {}) or nil
        for _, s in pairs(sessions) do
            if not recipe and s.recipe.item == data.itemID then
                recipe = s.recipe
            end
        end
        local s = recipe and sessions[tostring(recipe.key)]
        if s and s.casts == 0 and s.wrote and GetTime() - s.wrote < CONFIRM_SECONDS then
            return
        end
        if recipe then
            succeeded(recipe)
        end
        return
    end
    if not CASTS[event] or (...) ~= 'player' then
        return
    end
    local recipe = recipe_of(cast_of(...))
    if not recipe then
        return
    elseif event == 'UNIT_SPELLCAST_SUCCEEDED' then
        succeeded(recipe)
    else
        begin(recipe)
    end
end

ns.on_login(function()
    NyoTradesDB = type(NyoTradesDB) == 'table' and NyoTradesDB or {}
    prune()
    -- (no makings are told where crafting is off: Game.lua)
    if not ns.game.crafting then
        return
    end
    frame = CreateFrame('Frame')
    for _, event in ipairs({'UNIT_SPELLCAST_SENT', 'UNIT_SPELLCAST_START', 'UNIT_SPELLCAST_SUCCEEDED', 'TRADE_SKILL_ITEM_CRAFTED_RESULT', 'BAG_UPDATE_DELAYED'}) do
        -- (the casts only of the player where the client can say so, so that a raid's casts never come
        -- here; an event this client does not know raises an error when asked for)
        local ok = CASTS[event] and frame.RegisterUnitEvent and pcall(frame.RegisterUnitEvent, frame, event, 'player')
        if not ok then
            pcall(frame.RegisterEvent, frame, event)
        end
    end
    frame:SetScript('OnEvent', function(_, event, ...)
        -- (nothing here may break the game's own handling of the event)
        pcall(handle, event, ...)
    end)
end)
