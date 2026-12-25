-- Kinds: what the game says of every item the companion's data holds (class, subclass, equip place; the
-- quality and the required level where the client has the item), written down for the companion's search
-- in its Items view (fetcher/learn.py's read_kinds). No window, no text, no tooltip line, no chat line, no
-- auction-house query, nothing in combat, nothing before WAIT seconds after login.
--
-- NyoTradesDB.kinds = {v = 1, [bucket] = "line;line;..."}: bucket the item ID // 1000, a line
--   "offset,class,sub,equip,quality,level": offset the ID % 1000; equip the index of the equip token in
--   EQUIP (0: none, '?': a token not in the list); quality and level empty while not known (the required
--   level: 0 none). Base item IDs only (the part of a key before the colon). MOST IDs a pass; the stored
--   lines are cut back to the pass's only when there are more than MOST of them (another character's
--   houses keep theirs otherwise).
-- NyoTradesDB.kind_names = {["c"] = the class's name, ["c.s"] = the subclass's}: the game's own names
--   (C_Item.GetItemClassInfo, GetItemSubClassInfo), NAMES_MOST pairs, NAME_MOST bytes each, one line.
--
-- How, in two loops:
-- - The fill (a step every STEP seconds): the data's keys gathered PORTION a step and grouped by bucket;
--   then a bucket's lines filled, PORTION a step: the class at once (GetItemInfoInstant), quality and level
--   where C_Item.IsItemDataCachedByID says the client has the item. It only reads: an item the client does
--   not have goes into the queue of the ask loop. Buckets noted "to read again" are filled again (only
--   their lines that are not whole), one every REREAD seconds.
-- - The ask loop (a step every ASK_EVERY seconds): waits that ended (the item there now, or PENDING_SECONDS
--   gone) are forgotten and their bucket noted to read again; while fewer than PENDING_MOST wait, the next
--   ID of the queue is asked for (RequestLoadItemDataByID; one the client has meanwhile is only noted).
--   Each ID once a session.
-- Both stop when nothing is left to do; in combat they come back after COMBAT seconds.
local _, ns = ...

local type, pairs, tonumber, tostring, floor, pcall, next = type, pairs, tonumber, tostring, floor, pcall, next
local strmatch, gsub, concat, gmatch, sort = strmatch, gsub, table.concat, string.gmatch, table.sort

local MOST, PORTION, STEP, WAIT, COMBAT = 40000, 150, 0.1, 30, 1
local ASK_EVERY, PENDING_MOST, PENDING_SECONDS, REREAD = 0.5, 10, 30, 10
local NAMES_MOST, NAME_MOST = 400, 60
local LINE = '^%d+,%d+,%d+,[%d?]+,%d*,%d*$'
local EQUIP = {'INVTYPE_HEAD', 'INVTYPE_NECK', 'INVTYPE_SHOULDER', 'INVTYPE_BODY', 'INVTYPE_CHEST', 'INVTYPE_ROBE', 'INVTYPE_WAIST',
    'INVTYPE_LEGS', 'INVTYPE_FEET', 'INVTYPE_WRIST', 'INVTYPE_HAND', 'INVTYPE_FINGER', 'INVTYPE_TRINKET', 'INVTYPE_CLOAK', 'INVTYPE_WEAPON',
    'INVTYPE_SHIELD', 'INVTYPE_2HWEAPON', 'INVTYPE_WEAPONMAINHAND', 'INVTYPE_WEAPONOFFHAND', 'INVTYPE_HOLDABLE', 'INVTYPE_RANGED',
    'INVTYPE_RANGEDRIGHT', 'INVTYPE_THROWN', 'INVTYPE_RELIC', 'INVTYPE_TABARD', 'INVTYPE_BAG', 'INVTYPE_AMMO', 'INVTYPE_QUIVER'}
local EQUIP_INDEX = {}
for i, token in pairs(EQUIP) do
    EQUIP_INDEX[token] = i
end

local function bucket_key(b)
    return type(b) == 'number' and b >= 0 and b < 100000 and floor(b) == b
end

local checked = false
local function store()
    if type(NyoTradesDB) ~= 'table' then
        return nil
    end
    if type(NyoTradesDB.kinds) ~= 'table' or NyoTradesDB.kinds.v ~= 1 then
        NyoTradesDB.kinds = {v = 1}
    end
    if type(NyoTradesDB.kind_names) ~= 'table' then
        NyoTradesDB.kind_names = {}
    end
    if not checked then
        -- (once a session: what is no bucket of lines goes)
        checked = true
        local kinds = NyoTradesDB.kinds
        for b, text in pairs(kinds) do
            if b ~= 'v' and not (bucket_key(b) and type(text) == 'string') then
                kinds[b] = nil
            end
        end
    end
    return NyoTradesDB.kinds
end

local function clock()
    return GetTime and GetTime() or 0
end

local function fighting()
    return InCombatLockdown and InCombatLockdown()
end

-- a bucket's string as {offset = line}: lines not as they should be are left out
local function parse(text)
    local lines = {}
    if type(text) == 'string' then
        for line in gmatch(text, '[^;]+') do
            if #line <= 40 and strmatch(line, LINE) then
                local offset = tonumber(strmatch(line, '^(%d+),'))
                if offset < 1000 then
                    lines[offset] = line
                end
            end
        end
    end
    return lines
end

local function write(kinds, b, lines)
    local parts = {}
    for _, line in pairs(lines) do
        parts[#parts + 1] = line
    end
    if #parts == 0 then
        kinds[b] = nil
        return
    end
    sort(parts)
    kinds[b] = concat(parts, ';')
end

-- whether a line knows quality and level
local function whole(line)
    return line ~= nil and strmatch(line, ',%d+,%d+$') ~= nil
end

local function plain_name(text)
    if type(text) ~= 'string' then
        return nil
    end
    text = gsub(gsub(text, '[%c|]', ''), '^%s+', '')
    text = strmatch(text, '^(.-)%s*$')
    if text == '' or #text > NAME_MOST then
        return nil
    end
    return text
end

local names_count
local function put_name(names, key, get, a, b)
    if names[key] ~= nil or names_count >= NAMES_MOST or not get then
        return
    end
    local ok, name = pcall(get, a, b)
    name = ok and plain_name(name) or nil
    if name then
        names[key] = name
        names_count = names_count + 1
    end
end

-- the game's names of a class and a subclass, once each
local function note_names(class, sub)
    local names = NyoTradesDB.kind_names
    if names_count == nil then
        names_count = 0
        for _ in pairs(names) do
            names_count = names_count + 1
        end
    end
    put_name(names, tostring(class), C_Item.GetItemClassInfo, class)
    put_name(names, class .. '.' .. sub, C_Item.GetItemSubClassInfo, class, sub)
end

-- the pass (gathering, then filling), the buckets to read again, the ask loop's queue and waits
local todo, pass_ids, gather_house, gather_key, gathered_all, count, pruned = {}, {}, nil, nil, true, 0, true
local reread, reread_at = {}, nil
-- (the queue's two ends are counted: with its front emptied, # says nothing of a table)
local queue, queue_head, queue_tail, queued, queued_count, pending, pending_count = {}, 1, 0, {}, 0, {}, 0
local filling, asking = false, false
local fill_step, ask_step

local function fill_after(seconds)
    if not filling and C_Timer then
        filling = true
        C_Timer.After(seconds, function()
            filling = false
            pcall(fill_step)
        end)
    end
end

local function ask_after(seconds)
    if not asking and C_Timer then
        asking = true
        C_Timer.After(seconds, function()
            asking = false
            pcall(ask_step)
        end)
    end
end

local function cached(id)
    local is = C_Item.IsItemDataCachedByID
    return is and is(id) and true or false
end

-- an ID for the ask loop (each once a session, MOST at most)
local function enqueue(id)
    if queued[id] or queued_count >= MOST or not C_Item.RequestLoadItemDataByID then
        return
    end
    queued[id] = true
    queued_count = queued_count + 1
    queue_tail = queue_tail + 1
    queue[queue_tail] = id
    ask_after(ASK_EVERY)
end

-- one ID's line: the class at once; quality and level where the client has the item (else it is queued)
local function line_of(id, old)
    local instant = C_Item and C_Item.GetItemInfoInstant
    if not instant then
        return old
    end
    local ok, _, _, _, equip, _, class, sub = pcall(instant, id)
    if not ok or type(class) ~= 'number' or type(sub) ~= 'number' then
        return old
    end
    class, sub = floor(class), floor(sub)
    note_names(class, sub)
    local slot = type(equip) == 'string' and equip ~= '' and (EQUIP_INDEX[equip] or '?') or 0
    local quality, level = '', ''
    if cached(id) and C_Item.GetItemInfo then
        local got, name, _, q, _, l = pcall(C_Item.GetItemInfo, id)
        if got and name and type(q) == 'number' and type(l) == 'number' then
            quality, level = tostring(floor(q)), tostring(floor(l))
        end
    end
    if level == '' then
        enqueue(id)
    end
    return (id % 1000) .. ',' .. class .. ',' .. sub .. ',' .. slot .. ',' .. quality .. ',' .. level
end

-- the stored lines cut back to this pass's IDs, only when there are more than MOST
local function prune(kinds)
    local n = 0
    for b, text in pairs(kinds) do
        if b ~= 'v' and text ~= '' then
            -- (counted by the signs between them: no line is cut out for the count)
            local _, between = gsub(text, ';', ';')
            n = n + between + 1
        end
    end
    if n <= MOST then
        return
    end
    for b, text in pairs(kinds) do
        if b ~= 'v' then
            local lines = parse(text)
            for offset in pairs(lines) do
                if not pass_ids[b * 1000 + offset] then
                    lines[offset] = nil
                end
            end
            write(kinds, b, lines)
        end
    end
end

-- the data's houses and their item tables
local function houses()
    local data = type(NyoTradesData) == 'table' and NyoTradesData.houses
    return type(data) == 'table' and data or {}
end

function fill_step()
    if fighting() then
        fill_after(COMBAT)
        return
    end
    local kinds = store()
    if not kinds then
        return
    end
    if not gathered_all then
        -- (gathering: PORTION keys of the data a step, grouped by bucket)
        local list = houses()
        local n = 0
        while n < PORTION do
            local house = gather_house ~= nil and list[gather_house]
            local items = type(house) == 'table' and type(house.items) == 'table' and house.items or nil
            local key
            if items then
                key = next(items, gather_key)
            end
            if key == nil then
                gather_house, gather_key = next(list, gather_house), nil
                if gather_house == nil then
                    gathered_all = true
                    break
                end
            else
                gather_key = key
                local id = tonumber(strmatch(tostring(key), '^(%d+)'))
                if id and id > 0 and id < 100000000 and count < MOST and not pass_ids[id] then
                    local b = floor(id / 1000)
                    todo[b] = todo[b] or {}
                    todo[b][id % 1000] = true
                    pass_ids[id] = true
                    count = count + 1
                end
                n = n + 1
            end
        end
        fill_after(STEP)
        return
    end
    local b, offsets = next(todo)
    if b == nil then
        if not pruned then
            pruned = true
            prune(kinds)
            -- (the pass's IDs are needed no longer)
            pass_ids = {}
        end
        -- (a bucket to read again, one every REREAD seconds: its lines that are not whole)
        local again = next(reread)
        if again == nil then
            return
        end
        local wait = reread_at and REREAD - (clock() - reread_at) or 0
        if wait > 0 then
            fill_after(wait)
            return
        end
        reread[again], reread_at = nil, clock()
        local open = {}
        for offset, line in pairs(parse(kinds[again])) do
            if not whole(line) then
                open[offset] = true
            end
        end
        if next(open) then
            todo[again] = open
        end
        fill_after(STEP)
        return
    end
    -- (filling: PORTION lines of a bucket a step; a line handled leaves the set, whole or not)
    local lines = parse(kinds[b])
    local done = 0
    for offset in pairs(offsets) do
        if done >= PORTION then
            break
        end
        offsets[offset] = nil
        if not whole(lines[offset]) then
            lines[offset] = line_of(b * 1000 + offset, lines[offset])
        end
        done = done + 1
    end
    if next(offsets) == nil then
        todo[b] = nil
    end
    write(kinds, b, lines)
    fill_after(STEP)
end

local function note_again(id)
    reread[floor(id / 1000)] = true
    fill_after(STEP)
end

function ask_step()
    if fighting() then
        ask_after(COMBAT)
        return
    end
    local now = clock()
    -- (waits that ended: the item there now, or too long waited; its bucket read again)
    for id, since in pairs(pending) do
        local there = cached(id)
        if there or now - since > PENDING_SECONDS then
            pending[id] = nil
            pending_count = pending_count - 1
            note_again(id)
        end
    end
    -- (one ask a step at most: one the client has meanwhile is only noted, PORTION of those a step)
    local looked = 0
    while pending_count < PENDING_MOST and queue_head <= queue_tail and looked < PORTION do
        local id = queue[queue_head]
        queue[queue_head] = nil
        queue_head = queue_head + 1
        looked = looked + 1
        if cached(id) then
            note_again(id)
        else
            pending[id] = now
            pending_count = pending_count + 1
            pcall(C_Item.RequestLoadItemDataByID, id)
            break
        end
    end
    if queue_head > queue_tail then
        queue, queue_head, queue_tail = {}, 1, 0
    end
    if pending_count > 0 or queue_head <= queue_tail then
        ask_after(ASK_EVERY)
    end
end

-- a pass begun: the data's keys gathered anew (the lines already whole are passed over when filled)
local function pass()
    if not C_Item or not store() then
        return
    end
    todo, pass_ids, gather_key, gathered_all, count, pruned = {}, {}, nil, false, 0, false
    gather_house = next(houses())
    if gather_house == nil then
        gathered_all, pruned = true, true
        return
    end
    fill_after(STEP)
end
ns.kinds_pass = pass

ns.on_login(function()
    if C_Timer then
        C_Timer.After(WAIT, function() pcall(pass) end)
    end
end)
