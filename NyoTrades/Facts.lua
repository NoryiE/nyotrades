-- Facts: what the game itself says of a piece of gear (armour and weapons), written down for the companion
-- (fetcher/learn.py reads it; its AI's research on an item takes the facts from here, never from memory).
-- No window here, and nothing in the game reads it. No auction-house query, no tooltip read.
--
-- NyoTradesDB.item_facts[key] = {f = facts, at = when last seen, n = name}, key a price key (with its ending:
-- "4575:12726"), facts one line, language-neutral:
--   "equip;class;subclass;item level;required level;quality;STAT=n,STAT=n,..."
--   equip      the equip location's token as the game gives it (INVTYPE_CHEST; empty: none)
--   class      the item class (2 weapon, 4 armour), subclass its subclass (armour 1 cloth ... 4 plate)
--   stats      C_Item.GetItemStats's table, each token without ITEM_MOD_ in front and _SHORT or _NAME
--              behind (STRENGTH, STAMINA, RESISTANCE0 the armour), whole numbers only; as many pairs as fit
--              in FACTS_BYTES (none where the call is missing or says nothing)
-- n: the piece's name (with its ending), NAME_MOST bytes at most, kept with its facts and going with them
-- (not in NyoTradesDB.names, which nothing prunes): the companion names a key by it where it has no other.
--
-- Which keys: gear held (bags, the bank as last read), listed (this character's auctions up), watched,
-- the gear deals shown (Gear.lua's ns.gear_shown) and the keys the companion asks for
-- (NyoTradesCompanion.research_wanted, WANTED_MOST at most). Only items the client has already cached
-- (C_Item.IsItemDataCachedByID): one not cached is left for the next pass. The client is asked to load a
-- wanted key only, one every ASK_EVERY seconds at most, each once a session.
-- When: in small portions while playing, PORTION keys every STEP seconds, never in combat; the keys are
-- gathered anew at most every GATHER seconds, a while after login (nothing before) and after a change of
-- the bags (the gear list last shown is taken then: nothing is started from inside its drawing); the wanted
-- keys first, what the game says at once is no gear left out, keys still waiting kept before new ones. At
-- logout only pruning: entries not seen for KEEP_DAYS days go, then the oldest past MOST.
-- Never a character's or realm's name in anything written here.
local _, ns = ...

local type, pairs, ipairs, tostring, tonumber, floor, sort, pcall, select = type, pairs, ipairs, tostring, tonumber, floor, sort, pcall, select
local strmatch, gsub, concat = strmatch, gsub, table.concat

local MOST, KEEP_DAYS, FACTS_BYTES = 200, 30, 120
local PORTION, STEP, GATHER = 5, 10, 300
local WANTED_MOST, ASK_EVERY = 20, 20
-- a key's characters at most, a name's bytes at most, a stat token's letters at most
local KEY_MOST, NAME_MOST, TOKEN_MOST = 60, 120, 24
local GEAR = {[2] = true, [4] = true}

local function key_ok(key)
    return type(key) == 'string' and #key <= KEY_MOST and strmatch(key, '^%d+[%d:]*$') ~= nil
end

-- the link the game reads for a key (Window\Core.lua's key_link: the bonus IDs after eleven empty fields)
local function link_of(key)
    local id, bonus = strmatch(key, '^(%d+):?([%d:]*)$')
    if bonus and bonus ~= '' then
        local _, count = gsub(bonus, '%d+', '')
        return 'item:' .. id .. '::::::::::::' .. count .. ':' .. bonus
    end
    return 'item:' .. id
end

local function whole(value)
    return type(value) == 'number' and value == value and value > -1e9 and value < 1e9 and tostring(floor(value + .5)) or ''
end

-- a stat's token as kept: ITEM_MOD_ and _SHORT or _NAME left off, letters, digits and _ only
local function token(name)
    if type(name) ~= 'string' then
        return nil
    end
    name = gsub(gsub(gsub(name, '^ITEM_MOD_', ''), '_SHORT$', ''), '_NAME$', '')
    return strmatch(name, '^[%u%d_]+$') and #name <= TOKEN_MOST and name or nil
end

-- (facts, name) of a key the client has cached and that is gear; nil else (nothing asked of the server)
local function facts_of(key)
    local id = tonumber(strmatch(key, '^(%d+)'))
    local instant = C_Item and C_Item.GetItemInfoInstant
    local cached = C_Item and C_Item.IsItemDataCachedByID
    if not (id and instant and cached and cached(id)) then
        return nil
    end
    local _, _, _, equip, _, class, subclass = instant(id)
    if not GEAR[class] then
        return nil
    end
    local get = C_Item.GetItemInfo or GetItemInfo
    local link = link_of(key)
    local name, _, quality, level, required = get(link)
    if type(name) ~= 'string' then
        return nil
    end
    -- (the piece's own level where the client works it out for the link, its ending's scaling in it)
    local detailed = C_Item.GetDetailedItemLevelInfo or GetDetailedItemLevelInfo
    if detailed then
        local ok, effective = pcall(detailed, link)
        if ok and type(effective) == 'number' and effective > 0 then
            level = effective
        end
    end
    local head = concat({type(equip) == 'string' and strmatch(equip, '^[%u%d_]+$') and #equip <= 30 and equip or '', whole(class), whole(subclass),
        whole(level), whole(required), whole(quality)}, ';')
    local pairs_of = {}
    local stats_of = C_Item.GetItemStats or GetItemStats
    local ok, stats = false, nil
    if stats_of then
        ok, stats = pcall(stats_of, link)
    end
    if ok and type(stats) == 'table' then
        for name_of, value in pairs(stats) do
            local t, n = token(name_of), whole(value)
            if t and n ~= '' then
                pairs_of[#pairs_of + 1] = t .. '=' .. n
            end
        end
        sort(pairs_of)
    end
    local facts = head .. ';'
    for i, pair in ipairs(pairs_of) do
        local more = (i > 1 and ',' or '') .. pair
        if #facts + #more > FACTS_BYTES then
            break
        end
        facts = facts .. more
    end
    return facts, #name <= NAME_MOST and name or nil
end

-- the keys the companion asks for (Companion.lua's research_wanted), read as everything read from there
local function wanted()
    local list = type(NyoTradesCompanion) == 'table' and NyoTradesCompanion.research_wanted
    local keys = {}
    if type(list) ~= 'table' then
        return keys
    end
    for i = 1, WANTED_MOST do
        local key = list[i]
        if key == nil then
            break
        end
        if key_ok(key) then
            keys[#keys + 1] = key
        end
    end
    return keys
end

-- whether a key may be gear: false only where the game tells at once (the instant call) that it is not
local function maybe_gear(key)
    local instant = C_Item and C_Item.GetItemInfoInstant
    if not instant then
        return true
    end
    local ok, _, _, _, _, _, class = pcall(instant, tonumber(strmatch(key, '^(%d+)')))
    return not (ok and type(class) == 'number' and not GEAR[class])
end

-- the keys to look at, the wanted ones first: wanted, held, listed, watched, the gear shown (each once;
-- what the game says at once is no gear left out)
local function gather()
    local keys, seen = {}, {}
    local function add(key)
        if key_ok(key) and not seen[key] then
            seen[key] = true
            if maybe_gear(key) then
                keys[#keys + 1] = key
            end
        end
    end
    local function each(f)
        local ok, list = pcall(f)
        for _, item in ipairs(ok and type(list) == 'table' and list or {}) do
            add(type(item) == 'table' and item.key or item)
        end
    end
    each(wanted)
    if ns.held_items then
        each(function() return (ns.held_items()) end)
        each(function() return select(2, ns.held_items()) end)
    end
    if ns.own_auctions then
        each(function()
            local up = {}
            for _, auction in ipairs((ns.own_auctions())) do
                if type(auction) == 'table' and not auction.sold then
                    up[#up + 1] = auction.key
                end
            end
            return up
        end)
    end
    each(function() return type(NyoTradesDB) == 'table' and type(NyoTradesDB.watch) == 'table' and NyoTradesDB.watch or {} end)
    if ns.gear_shown then
        each(ns.gear_shown)
    end
    return keys
end

local function store()
    if type(NyoTradesDB) ~= 'table' then
        return nil
    end
    NyoTradesDB.item_facts = type(NyoTradesDB.item_facts) == 'table' and NyoTradesDB.item_facts or {}
    return NyoTradesDB.item_facts
end

-- the oldest entries past `most` gone (an entry that is no table, or has no time, counts as the oldest; a
-- key that is no text, as a file edited by hand may have, goes at once)
local function bound(facts, most)
    local keys = {}
    for key in pairs(facts) do
        if type(key) == 'string' then
            keys[#keys + 1] = key
        else
            facts[key] = nil
        end
    end
    if #keys <= most then
        return
    end
    local function at(key)
        local e = facts[key]
        return type(e) == 'table' and type(e.at) == 'number' and e.at or -1
    end
    sort(keys, function(a, b)
        if at(a) ~= at(b) then
            return at(a) < at(b)
        end
        return a < b
    end)
    for i = 1, #keys - most do
        facts[keys[i]] = nil
    end
end

local queue, gathered, armed, asked, asked_at, ready = {}, nil, false, {}, nil, false
-- the wanted keys not cached, waiting for their turn to be asked for (WANTED_MOST at most: they come from there)
local waiting, waits = {}, {}

-- One key's facts kept now, where the client has it cached and it is gear (its name too); true when they
-- were. Nothing is asked of the server. (The entry point for one key at once: ns.facts_collect.)
local function collect(key, now)
    local facts = store()
    if not (facts and key_ok(key)) then
        return false
    end
    local ok, found, name = pcall(facts_of, key)
    if not (ok and found) then
        return false
    end
    if facts[key] == nil then
        bound(facts, MOST - 1)
    end
    -- (its name with the facts, bounded and going with them: never into NyoTradesDB.names, which nothing prunes)
    facts[key] = {f = found, at = floor(now or ns.now()), n = name}
    return true
end
-- a single key's facts at once, if the client has it cached (for a click that asks for research: the
-- facts then travel with the request at the next /reload); true when they were kept
ns.facts_collect = function(key)
    return collect(key)
end

local step
local function arm()
    if not armed and (#queue > 0 or #waiting > 0) and C_Timer then
        armed = true
        C_Timer.After(STEP, function() pcall(step) end)
    end
end

-- a portion of the queue: the facts of the keys the client has; a wanted key it has not goes to the
-- waiting list (no slot of the queue), of which one is asked for when its time has come (one every
-- ASK_EVERY seconds at most, each once a session)
function step()
    armed = false
    if InCombatLockdown and InCombatLockdown() then
        arm()
        return
    end
    local facts = store()
    if not facts then
        return
    end
    local now = floor(ns.now())
    local want = {}
    for _, key in ipairs(wanted()) do
        want[key] = true
    end
    for _ = 1, PORTION do
        local key = table.remove(queue, 1)
        if not key then
            break
        end
        if not collect(key, now) and want[key] and not asked[key] and not waits[key] then
            waits[key] = true
            waiting[#waiting + 1] = key
        end
    end
    -- (a client that cannot be asked to load an item: nothing waits for it, the timer not armed for ever)
    if not (C_Item and C_Item.RequestLoadItemDataByID) then
        waiting, waits = {}, {}
    end
    -- (the client's own clock: seconds since it started)
    local clock = #waiting > 0 and (GetTime and GetTime() or now)
    if clock and C_Item and C_Item.RequestLoadItemDataByID and (not asked_at or clock - asked_at >= ASK_EVERY) then
        local key = table.remove(waiting, 1)
        waits[key] = nil
        asked[key], asked_at = true, clock
        pcall(C_Item.RequestLoadItemDataByID, tonumber(strmatch(key, '^(%d+)')))
    end
    arm()
end

-- the keys gathered anew (at most every GATHER seconds, never before the wait after login is over) and the
-- portions begun; keys still waiting stay first, a new key goes behind them, each key once
local function refill()
    -- (the client's own clock: seconds since it started)
    local now = GetTime and GetTime() or ns.now()
    if not ready or gathered and now - gathered < GATHER then
        return
    end
    gathered = now
    local ok, keys = pcall(gather)
    if ok then
        local queued = {}
        for _, key in ipairs(queue) do
            queued[key] = true
        end
        -- (a wanted key goes to the front, though it waits already)
        local want = {}
        for _, key in ipairs(wanted()) do
            want[key] = true
        end
        local front, back = {}, {}
        for _, key in ipairs(keys) do
            if want[key] then
                front[#front + 1] = key
            elseif not queued[key] then
                back[#back + 1] = key
            end
        end
        for _, key in ipairs(queue) do
            if not want[key] then
                front[#front + 1] = key
            end
        end
        for _, key in ipairs(back) do
            front[#front + 1] = key
        end
        queue = front
    end
    arm()
end
ns.facts_refill = refill

-- at logout: pruning only (entries not seen for KEEP_DAYS days, then the oldest past MOST)
local function prune()
    local facts = store()
    if not facts then
        return
    end
    local now = ns.now()
    for key, entry in pairs(facts) do
        -- (a time more than a day ahead of the clock goes too: it would never age)
        if not (key_ok(key) and type(entry) == 'table' and type(entry.f) == 'string' and type(entry.at) == 'number'
            and now - entry.at <= KEEP_DAYS * 86400 and entry.at <= now + 86400) then
            facts[key] = nil
        end
    end
    bound(facts, MOST)
end

-- (the first pass a while after login: nothing gathered before, whatever the events at login say)
ns.on_login(function()
    if C_Timer then
        C_Timer.After(GATHER / 10, function()
            ready = true
            pcall(refill)
        end)
    end
end)
local events = CreateFrame('Frame')
events:RegisterEvent('BAG_UPDATE_DELAYED')
events:RegisterEvent('PLAYER_LOGOUT')
events:SetScript('OnEvent', function(_, event)
    if event == 'PLAYER_LOGOUT' then
        pcall(prune)
    else
        pcall(refill)
    end
end)

-- (for the checks: a pass begun now, the gathering's wait aside; the pruning as at logout)
ns.facts_now = function()
    gathered, ready = nil, true
    refill()
end
ns.facts_prune = function()
    return pcall(prune)
end
