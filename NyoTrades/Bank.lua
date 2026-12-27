-- The bank: what this character keeps there, read while the bank is open and remembered. No window
-- here: the Sell tab lists the bank's goods beside the bags' (Window\Rows.lua, ns.held_items), and
-- what says how much the player holds counts them (Deals.lua, Results.lua, Crafts.lua, Chains.lua, the
-- goods, the companion).
--
-- Which bank the client has is asked, never assumed: the reworked bank's tabs (C_Bank's
-- FetchPurchasedBankTabIDs for the character's bank: the bag IDs of the tabs bought), else the old
-- containers (BANK_CONTAINER and its bags after the equipped ones, the reagent bank where the client has
-- one; only those whose globals exist), else none: then nothing is read or said, and the addon is as
-- it was without a bank. Every call to the game is guarded. Not read: the account (warband) bank and
-- the guild bank.
--
-- When: only between BANKFRAME_OPENED and BANKFRAME_CLOSED, whether the game answers for a bank's
-- slots while it is closed is not documented. At the opening, once more READ_AGAIN seconds later
-- (item data may come late), and on the change events while it is open: one reading SETTLE seconds
-- after the last event of a burst. Never at or after the closing. A reading counts only where at least
-- one of the bank's containers reports slots; one that sees no slot at all leaves what is remembered
-- untouched (and where nothing is remembered yet, remembers that the bank was opened, empty). A
-- reading that sees slots but no item (the client's item data not there yet) empties a remembered
-- bank that has goods only when a second reading of the same visit says the same.
-- The game does not craft from the bank and nothing is posted from it, so what was read stays true
-- until the next visit (unless the bank was used with the addon switched off).
--
-- What is read: the items as the bags' are taken (Live.lua, ns.bag_items: bound items, and quest items
-- nothing has a price for, left out; a price key by the item's link, its item ID where the data has nothing of the key), without
-- where they lie; and apart the bound ones by item ID, which count only as materials (Crafts.lua,
-- Chains.lua: the game crafts with them as with any), never as goods to sell. Remembered by character
-- in NyoTradesDB.bank["name-realm"] = {at (the server's time of the reading), items {"id;units" or
-- "id;units;key" where the key is not the bare ID}, bound {"id;units"}}; another character sees only
-- its own. ns.bank_version moves when what is remembered changes: what is worked out of counts (the
-- recipes, the lots' states) is worked out anew by it, and the window is drawn anew.
-- /nyo bank (a tool for development, not in the help) says what was probed and read.
local _, ns = ...
local L = ns.L

local ipairs, pairs, type, tonumber, tostring, format, pcall, sort, concat = ipairs, pairs, type, tonumber, tostring, format, pcall, sort, table.concat
local strmatch, max = strmatch, max

local READ_AGAIN = 1.5 -- seconds after the bank opened: read once more (an estimate: item data the client loads late)
local SETTLE = .3 -- seconds the bank's change events must have been still before it is read (an estimate)
-- the events the bank's contents change by, while it is open (one the client does not know is skipped)
local CHANGES = {'PLAYERBANKSLOTS_CHANGED', 'PLAYERREAGENTBANKSLOTS_CHANGED', 'BANK_TABS_CHANGED', 'BAG_UPDATE', 'BAG_UPDATE_DELAYED'}

local open = false -- between BANKFRAME_OPENED and BANKFRAME_CLOSED
local version = 0
local waiting = nil -- the visit a reading is set to come for (SETTLE), nil: none
local changed_at = 0 -- GetTime of the last change event
local visit = 0 -- moves at each opening and closing: a reading set for one visit does not run in another
local empty_in = nil -- the visit in which a reading saw slots but no item (a second one confirms it)
local bags_seen = 0 -- moves at each change of the bags (BAG_UPDATE, BAG_UPDATE_DELAYED): ns.held_items
-- (for /nyo bank: the last try, what was probed, the events seen this session)
local tried, seen = nil, {}

local function me()
    return (UnitName and UnitName('player') or '?') .. '-' .. (GetRealmName and GetRealmName() or '?')
end

local function redraw()
    if ns.watch_refresh then
        ns.watch_refresh()
    end
    ns.tracker_refresh()
end

-- The bank this client has: 'tabs' (C_Bank), 'old' (the old containers) or nil, and its containers'
-- bag IDs (asked of the game each time: tabs bought change them)
local function containers()
    local bank = C_Bank
    if type(bank) == 'table' and bank.FetchPurchasedBankTabIDs and C_Container and C_Container.GetContainerNumSlots then
        local kind = Enum and Enum.BankType and Enum.BankType.Character or 0
        local ok, ids = pcall(bank.FetchPurchasedBankTabIDs, kind)
        local list = {}
        for _, id in ipairs(ok and type(ids) == 'table' and ids or {}) do
            if type(id) == 'number' then
                list[#list + 1] = id
            end
        end
        return 'tabs', list
    end
    local index = Enum and Enum.BagIndex
    local main = BANK_CONTAINER or index and index.Bank
    if type(main) == 'number' and C_Container and C_Container.GetContainerNumSlots then
        local list = {main}
        -- (the bank's bags come after the bags the character wears: the reagent bag among those where
        -- the client has one)
        local worn = NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS
        if type(worn) == 'number' and type(NUM_BANKBAGSLOTS) == 'number' then
            for bag = worn + 1, worn + NUM_BANKBAGSLOTS do
                list[#list + 1] = bag
            end
        end
        local reagents = REAGENTBANK_CONTAINER or index and index.Reagentbank
        if type(reagents) == 'number' then
            list[#list + 1] = reagents
        end
        return 'old', list
    end
    return nil, {}
end

-- whether this client has a bank the addon can read (containers, without asking the game for them:
-- the counts are asked often)
local function available()
    if not (C_Container and C_Container.GetContainerNumSlots) then
        return false
    end
    local index = Enum and Enum.BagIndex
    return type(C_Bank) == 'table' and C_Bank.FetchPurchasedBankTabIDs ~= nil or type(BANK_CONTAINER or index and index.Bank) == 'number'
end

-- this character's bank as remembered: {at, items, bound}; nil when never opened
local function kept()
    local all = type(NyoTradesDB) == 'table' and NyoTradesDB.bank
    local mine = type(all) == 'table' and all[me()]
    return type(mine) == 'table' and type(mine.items) == 'table' and mine or nil
end

-- a saved list's lines as one text, whatever stands in it (a line no text and no figure is skipped):
-- to tell whether a reading changed anything
local function joined(list)
    local said = {}
    for _, line in ipairs(type(list) == 'table' and list or {}) do
        if type(line) == 'string' or type(line) == 'number' then
            said[#said + 1] = tostring(line)
        end
    end
    return concat(said, '|')
end

-- units by line ("id" or "id;key") as saved lines, in their order
local function as_lines(units, by)
    sort(by)
    local list = {}
    for i, line_key in ipairs(by) do
        local id, key = strmatch(line_key, '^(%d+);?(.*)$')
        list[i] = id .. ';' .. units[line_key] .. (key ~= '' and ';' .. key or '')
    end
    return list
end

-- The bank read now, while it is open: remembered where at least one container reports slots
local function read()
    if not open or type(NyoTradesDB) ~= 'table' then
        return
    end
    local kind, ids = containers()
    local slots, units, by, bound, bound_by, bags = 0, {}, {}, {}, {}, {}
    for _, bag in ipairs(ids) do
        local ok, n = pcall(C_Container.GetContainerNumSlots, bag)
        n = ok and tonumber(n) or 0
        slots = slots + n
        bags[#bags + 1] = bag .. ':' .. n
        for slot = 1, n do
            local got, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
            -- (a quest item only where nothing says it is traded: Live.lua, ns.quest_unsold)
            local link = got and type(info) == 'table' and type(info.hyperlink) == 'string' and ns.link_key and ns.link_key(info.hyperlink) or nil
            if got and type(info) == 'table' and type(info.itemID) == 'number' and not (ns.quest_unsold and ns.quest_unsold(bag, slot, info.itemID, link)) then
                local id = tostring(info.itemID)
                local stack = tonumber(info.stackCount) or 1
                if info.isBound then
                    -- (bound: a material only, by its ID)
                    if not bound[id] then
                        bound_by[#bound_by + 1] = id
                    end
                    bound[id] = (bound[id] or 0) + stack
                else
                    local key = link
                    -- (as said: the ID alone where the key is the bare ID)
                    local line_key = id .. (key and key ~= id and ';' .. key or '')
                    if not units[line_key] then
                        by[#by + 1] = line_key
                    end
                    units[line_key] = (units[line_key] or 0) + stack
                end
            end
        end
    end
    tried = {kind = kind, bags = concat(bags, ', '), slots = slots, at = ns.now()}
    NyoTradesDB.bank = type(NyoTradesDB.bank) == 'table' and NyoTradesDB.bank or {}
    local was = kept()
    if slots == 0 then
        -- (nothing to read: what is remembered stays; where nothing is, that the bank was opened, empty)
        if not was then
            NyoTradesDB.bank[me()] = {at = ns.now(), items = {}, bound = {}}
            version = version + 1
            redraw()
        end
        return
    end
    local items, bound_items = as_lines(units, by), as_lines(bound, bound_by)
    -- (slots but no item where goods are remembered: the item data may not be there yet; only a second
    -- reading of this visit that says the same empties it)
    if #items + #bound_items == 0 and was and joined(was.items) .. joined(was.bound) ~= '' and empty_in ~= visit then
        empty_in = visit
        return
    end
    local same = was and joined(was.items) == joined(items) and joined(was.bound) == joined(bound_items)
    NyoTradesDB.bank[me()] = {at = ns.now(), items = items, bound = bound_items}
    if not same then
        version = version + 1
        redraw()
    end
end

-- one reading SETTLE seconds after the last change event of a burst (a timer of an earlier visit does nothing)
local function soon()
    changed_at = GetTime()
    if waiting == visit or not C_Timer then
        return
    end
    waiting = visit
    local this = visit
    local function check()
        if waiting ~= this or visit ~= this then
            return
        end
        local still = GetTime() - changed_at
        if still < SETTLE then
            C_Timer.After(SETTLE - still, check)
            return
        end
        waiting = nil
        read()
    end
    C_Timer.After(SETTLE, check)
end

ns.on_login(function()
    local frame = CreateFrame('Frame')
    for _, event in ipairs({'BANKFRAME_OPENED', 'BANKFRAME_CLOSED'}) do
        -- (an event this client does not know raises an error when asked for)
        pcall(frame.RegisterEvent, frame, event)
    end
    for _, event in ipairs(CHANGES) do
        pcall(frame.RegisterEvent, frame, event)
    end
    frame:SetScript('OnEvent', function(_, event)
        seen[event] = (seen[event] or 0) + 1
        if event == 'BAG_UPDATE' or event == 'BAG_UPDATE_DELAYED' then
            bags_seen = bags_seen + 1
        end
        if event == 'BANKFRAME_OPENED' then
            open, visit, waiting = true, visit + 1, nil
            read()
            -- (once more a moment later, the item data the client had not yet)
            local this = visit
            if C_Timer then
                C_Timer.After(READ_AGAIN, function()
                    if visit == this then
                        read()
                    end
                end)
            end
            redraw()
        elseif event == 'BANKFRAME_CLOSED' then
            -- (nothing is read at the closing: what the bank holds is what was read while it was open)
            open, visit, waiting = false, visit + 1, nil
            redraw()
        elseif open then
            soon()
        end
    end)
end)

---------------------------------------------------------------------------------------------------
-- what the rest of the addon asks

-- 'none' (this client has no bank the addon can read), 'never' (not opened yet for this character),
-- 'open' (open now: read as it changes), 'kept' (as read at the last visit)
function ns.bank_state()
    if not available() then
        return 'none'
    elseif open and kept() then
        return 'open'
    end
    return kept() and 'kept' or 'never'
end

-- moves when what is remembered of the bank changes
function ns.bank_version()
    return version
end

-- when the bank was read, the server's time; nil when never (or no bank the addon can read)
function ns.bank_at()
    local mine = available() and kept()
    return mine and tonumber(mine.at) or nil
end

-- What is remembered, taken apart once a reading: {lines ({id, units, key (the link's)}), by_id,
-- bound ([id] = units of bound ones)}
local parsed, parsed_of
local function lines()
    local mine = available() and kept()
    if not mine then
        return nil
    end
    if parsed_of ~= mine then
        parsed, parsed_of = {lines = {}, by_id = {}, bound = {}}, mine
        for _, line in ipairs(mine.items) do
            local id, units, key = strmatch(type(line) == 'string' and line or '', '^(%d+);(%d+);?(.*)$')
            id, units = tonumber(id), tonumber(units)
            if id and units and units > 0 then
                parsed.lines[#parsed.lines + 1] = {id = id, units = units, key = key ~= '' and key or nil}
                parsed.by_id[id] = (parsed.by_id[id] or 0) + units
            end
        end
        for _, line in ipairs(type(mine.bound) == 'table' and mine.bound or {}) do
            local id, units = strmatch(type(line) == 'string' and line or '', '^(%d+);(%d+)')
            id, units = tonumber(id), tonumber(units)
            if id and units and units > 0 then
                parsed.bound[id] = (parsed.bound[id] or 0) + units
            end
        end
    end
    return parsed
end

-- How many units of an item (by its ID) the bank holds; 0 where none, never read, or no bank. Goods
-- alone (bound ones left out); materials (true): the bound ones too, as the game crafts with them.
function ns.bank_count(id, materials)
    local got = lines()
    id = tonumber(id) or 0
    return got and (got.by_id[id] or 0) + (materials and got.bound[id] or 0) or 0
end

-- The bank's goods as the bags' are listed (ns.bag_items): {key, id, count (units in the bank)}, each
-- once, those priced; second value those neither the data nor a reading has anything of (unpriced =
-- true). The price key by the bags' rule, at each asking (a reading may come meanwhile). Empty lists
-- where never read. Bound ones are no goods: not among them.
function ns.bank_items()
    local items, unpriced, by = {}, {}, {}
    local got = lines()
    for _, line in ipairs(got and got.lines or {}) do
        local key = line.key
        if not key or (ns.prices_made() and not ns.price(key)) then
            key = tostring(line.id)
        end
        local item = by[key]
        if item then
            item.count = item.count + line.units
        else
            item = {key = key, id = line.id, count = line.units}
            by[key] = item
            if ns.bag_priced and ns.bag_priced(key) then
                items[#items + 1] = item
            else
                item.unpriced = true
                unpriced[#unpriced + 1] = item
            end
        end
    end
    return items, unpriced
end

-- The bags' goods and the bank's, a key once, as the Sell tab lists them: each {key, id, count (units
-- in the bags, 0 for one only in the bank), bank (units in the bank, 0 for none), bag, slot (where its
-- first stack lies in the bags; nil for one only in the bank), unpriced}. The bags' first in their
-- order, then what only the bank holds. Second value the unpriced ones, alike.
-- Worked out once until the bags change (BAG_UPDATE), the bank, a reading or the data: many parts ask
-- for it at each drawing. Each asking gets its own copies (a caller may write into them).
local held_kept, held_stamp
local function copies(list)
    local out = {}
    for i, item in ipairs(list) do
        local copy = {}
        for k, v in pairs(item) do
            copy[k] = v
        end
        out[i] = copy
    end
    return out
end
function ns.held_items()
    local stamp = bags_seen .. ':' .. version .. ':' .. tostring(ns.live_version and ns.live_version()) .. ':' .. tostring(ns.prices_made and ns.prices_made())
        .. ':' .. tostring(ns.bag_items) .. ':' .. tostring(C_Container) .. ':' .. me() .. ':' .. tostring(available())
    if not held_kept or held_stamp ~= stamp then
        local items, unpriced = ns.bag_items()
        local bank, bank_unpriced = ns.bank_items()
        for _, pair in ipairs({{items, bank}, {unpriced or {}, bank_unpriced}}) do
            local list, by = pair[1], {}
            for _, item in ipairs(list) do
                item.bank, by[item.key] = 0, item
            end
            for _, kept_item in ipairs(pair[2]) do
                local item = by[kept_item.key]
                if item then
                    item.bank = item.bank + kept_item.count
                else
                    item = {key = kept_item.key, id = kept_item.id, count = 0, bank = kept_item.count, unpriced = kept_item.unpriced}
                    list[#list + 1], by[item.key] = item, item
                end
            end
        end
        held_kept, held_stamp = {items, unpriced or {}}, stamp
    end
    return copies(held_kept[1]), copies(held_kept[2])
end

-- How old the bank's reading is, in words ("2 h"); nil when never read. While it is open: nil too
-- (what is shown is what it holds now).
function ns.bank_age()
    local at = ns.bank_state() == 'kept' and ns.bank_at()
    return at and ns.age_text(max(0, ns.now() - at)) or nil
end

-- /nyo bank: what was probed, the containers of the last try with their slots, what is remembered and
-- since when, and the bank's events seen this session (whether the client fires them)
function ns.bank_lines()
    local kind, ids = containers()
    local said = {format(L.BANK_DEV_HEAD, kind == 'tabs' and L.BANK_DEV_TABS or kind == 'old' and L.BANK_DEV_OLD or L.BANK_DEV_NONE,
        #ids > 0 and concat(ids, ', ') or '-', ns.bank_state())}
    if tried then
        said[#said + 1] = format(L.BANK_DEV_TRIED, tried.bags ~= '' and tried.bags or '-', tried.slots, ns.age_text(max(0, ns.now() - tried.at)))
    end
    local got, at = lines(), ns.bank_at()
    if got and at then
        local units = 0
        for _, line in ipairs(got.lines) do
            units = units + line.units
        end
        local items, unpriced = ns.bank_items()
        said[#said + 1] = format(L.BANK_DEV_KEPT, #items, #unpriced, units, ns.age_text(max(0, ns.now() - at)))
    else
        said[#said + 1] = L.BANK_DEV_NEVER
    end
    local events = {}
    for event, n in pairs(seen) do
        events[#events + 1] = event .. ' ' .. n
    end
    sort(events)
    said[#said + 1] = format(L.BANK_DEV_EVENTS, #events > 0 and concat(events, ', ') or '-')
    return said
end
