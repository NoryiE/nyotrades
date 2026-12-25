-- Pieces: gear with an ending (a price key with bonus IDs, "4575:12726") at the auction house. How such a
-- piece is found among the game's item keys, which the search (Search.lua, a gear deal chosen) and the
-- live rounds (Live.lua) share; and the rounds' reads of the gear list's rows in view.
--
-- Finding a piece: the game lists gear with an ending under keys of its own (item ID, ending, level) that
-- only a browse gives, and the data's key (its bonus IDs) is not among them. The piece is the key whose
-- ending its data key is known under (NyoTradesDB.endings, learned from a listing's link), else the one
-- the game names as the piece is named (ns.piece_pick); first among the keys the rounds' list of the
-- house gave (Live.lua, ns.live_ending_keys), else among those of one browse by the item's own name
-- (ns.piece_find_query, ns.piece_keys_of). While names are still loading it is waited for.
--
-- The rounds' reads of gear (Live.lua chooses, one item at a time; every query is a slot of the rounds'
-- own, sent through their gate and pacing: ns.live_piece_send):
--   which      while the gear list is shown, the rounds are on (NyoTradesDB.rounds), at the auction
--              house, not listening to the snipes and no full scan running (ns.pieces_on): the list's rows
--              in view with bonus IDs (ns.window_items), those without a reading first, top down, then the
--              one read longest ago once its reading is older than the rounds' REFRESH.pieces (Live.lua:
--              every row in view without a reading before the round's list of the house, whatever is
--              known of its key, its first try only (ns.piece_untried); those due only to be read again,
--              or tried already since their last reading, do not hold the list back). A row
--              out of view is not read. The row chosen is the search's: not read while the search asks or
--              its own reading of it is younger than that age (ns.piece_age). Once the gear list is not
--              read any more, a read under way ends at once (Live.lua), nothing more of it sent. An error
--              in the rounds' step during a read leaves the piece alone as one not answered (ns.piece_error).
--   cost       the piece's key known (Gear.lua, ns.gear_item_key, which knows those found here too): one
--              search. Not known: picked among the keys known without a query, else one browse by the
--              item's name first, a slot of its own; the key found is kept for the session (found), its
--              ending for good (NyoTradesDB.endings). More of a list asked for is a slot as well.
--   apart      a browse of the rounds goes out only while the search neither asks nor waits for an
--              answer of a browse it has chosen away from (ns.search_busy, ns.search_find_stale), and not
--              within HOLD seconds of another's browse (ns.live_browse_free); the search is told its list
--              is lost (ns.search_lost) and sends no browse of its own while the rounds' is out, also
--              between its parts (ns.piece_browse_out). Another's call to the house meanwhile, or between
--              its parts, makes that list theirs: the read ends without taking it or asking for more of
--              it (lost, Live.lua's heard), and the piece waits NO_ANSWER seconds (TIMEOUT when the call
--              was the addon's own search: the rounds hold still while it asks). An answer whose rows
--              the game names, none with the name browsed for, is the list before, not this one's. A
--              browse sent again after the server dropped it goes through the same gates. A read given
--              up with its browse out leaves a tomb: no browse of anyone's in the addon until that answer
--              came (thrown away) or THROTTLE_PATIENCE passed.
--   outcomes   listings of that very piece (rows whose link is its key): its reading, as a choice read
--              writes it (ns.live_put, with what a vendor pays for it by its link). None of it in this
--              query's answer with its key the only one that fits, or no key of its item that fits in the
--              whole answer of its own browse by name (only the rounds' own query for that piece tells
--              "not listed"; the round's list of the house only teaches keys): a reading of none, and it
--              is not asked for again until new data or a full scan
--              (ns.piece_gone; the gear list leaves it out meanwhile). Its key one of several and none of
--              it listed, or a browse's answer cut short or with rows of unknown names still once the
--              pick has waited for them (TIMEOUT from the answer) that has no key that fits: it cannot
--              be told, so no reading; left alone EMPTY seconds. What the client
--              held without an answer of this query: its listings taken, none of it is no answer. No
--              answer within TIMEOUT (a browse:
--              BROWSE_TIMEOUT), or the browse refused: said (Gear.lua, GEAR_N_FAILED), not asked for again
--              before NO_ANSWER seconds; never sent again in the same slot. Names still loading: waited
--              for TIMEOUT seconds without a query, then as no answer.
--   the list  at the auction house the gear list shows only pieces read (Window\Rows.lua); the pieces of
--              the data it wants read to fill its rows in view (ns.window_gear_wanted) are read as rows in
--              view, after those (ns.pieces_in_view), and while one of them has no outcome yet the round's
--              list of the house waits (ns.pieces_wanted_open; Live.lua, LIST_WAIT at the longest). A
--              read refused at a gate before anything was sent is no first try (tried is let go): only the
--              wait keeps it from being chosen again at once. The next part of a piece's browse another has
--              asked for already (Live.lua, ns.live_more_asked) is not asked for again.
-- Nothing here runs a frame: the rounds' steps and the game's answers drive it.
local _, ns = ...

-- (what the rounds do, a line in the chat each, while traced: ReadTrace.lua, for development; it only prints)
local function trace(...)
    if ns.read_trace then
        ns.read_trace(...)
    end
end

local max, min, sort, ipairs, pairs, type, tonumber, select = max, min, sort, ipairs, pairs, type, tonumber, select
local strmatch, strfind, strlower = strmatch, strfind, strlower

local HUGE = math.huge
local MOST = 200 -- results of a browse taken before more are asked for (the search's MOST)

-- the piece's game key found by a read of the rounds, [key] = {item key, whether it was the only one that fits}
local found = {}
-- [key] = GetTime until which a piece is not asked for: rest after an answer that told nothing or none,
-- wait a moment (its browse could not go out yet); failed: no answer, said until then
local rest, wait, failed = {}, {}, {}
-- [key] = {offers, scan}: read as not listed, under the data's offers and the full scan of then
local gone = {}
-- [key] = GetTime when the rounds began a read of a piece, whatever came of it; let go once it has a
-- reading since (ns.piece_untried). under: the read begun last, until it is over or given up
local tried, under = {}, nil
-- moves on whenever a read of a piece is over, whatever came of it (the gear list's wanted, Window\Rows.lua)
local version = 0
function ns.piece_version()
    return version
end

local function endings(make)
    if type(NyoTradesDB) ~= 'table' then
        return {}
    end
    if type(NyoTradesDB.endings) ~= 'table' then
        if not make then
            return {}
        end
        NyoTradesDB.endings = {}
    end
    return NyoTradesDB.endings
end

-- The endings a data key is known under (NyoTradesDB.endings the other way round: [data key] = {"id.ending",
-- ...}), so that a piece's ending is found without walking them all (the rounds look for it at every
-- step). Made once from the saved table, anew when that is another table; kept in step by ns.ending_put,
-- which every file writing an ending goes through.
local by_key, by_key_of = {}, nil
local function reverse()
    local all = endings()
    if by_key_of ~= all then
        by_key, by_key_of = {}, all
        for ending, key in pairs(all) do
            local list = by_key[key] or {}
            list[#list + 1] = ending
            by_key[key] = list
        end
    end
    return by_key
end

-- the endings a data key is known under, as a list (not to be changed); nil where none is known
function ns.endings_of(key)
    return reverse()[key]
end

-- an ending learned: "id.ending" is the data key's (Search.lua, and the rounds' reads below)
function ns.ending_put(ending, key)
    local all = endings(true)
    local map = reverse()
    local old = all[ending]
    if old == key then
        return
    end
    all[ending] = key
    if old and map[old] then
        for i, its in ipairs(map[old]) do
            if its == ending then
                table.remove(map[old], i)
                break
            end
        end
    end
    local list = map[key] or {}
    list[#list + 1] = ending
    map[key] = list
end

---------------------------------------------------------------------------------------------------
-- finding a piece (the search's and the rounds')

-- A piece (key, its item's ID) among the game's keys in list: by the ending its data key is known under
-- (NyoTradesDB.endings), else by its name as the game names those keys. The key and whether it is the
-- only one that fits; false when none does; nil while names are still loading (late: decided by those
-- there are). Third value: whether names were still loading.
function ns.piece_pick(key, id, list, late)
    local known = ns.endings_of(key)
    local suffix = known and known[1] and tonumber(strmatch(known[1], '%.(%d+)$'))
    local name = not suffix and ns.item_info and ns.item_info(key) or nil
    local fit, loading, any = {}, not suffix and not name, false
    for _, item_key in ipairs(list) do
        any = any or item_key.itemID == id
    end
    if not any then
        return false
    end
    for _, item_key in ipairs(list) do
        if item_key.itemID == id and suffix then
            if (item_key.itemSuffix or 0) == suffix then
                fit[#fit + 1] = item_key
            end
        elseif item_key.itemID == id then
            local said = C_AuctionHouse.GetItemKeyInfo and C_AuctionHouse.GetItemKeyInfo(item_key)
            if said and said.itemName then
                fit[#fit + 1] = said.itemName == name and item_key or nil
            else
                loading = true
            end
        end
    end
    if loading and not late then
        return nil
    elseif #fit > 1 then
        -- (several fit, as one ending on several levels: the one of the piece's level first, where its
        -- link says it; not sure all the same)
        local _, link = ns.item_info and ns.item_info(key)
        local level_of = C_Item and C_Item.GetDetailedItemLevelInfo or GetDetailedItemLevelInfo
        local level = link and level_of and level_of(link)
        for _, item_key in ipairs(fit) do
            if level and item_key.itemLevel == level then
                return item_key, false, loading
            end
        end
        return fit[1], false, loading
    elseif fit[1] then
        return fit[1], not loading, loading
    end
    return false, nil, loading
end

-- the browse by an item's own name, the Search tab's way; nil while the game has no name for it
function ns.piece_find_query(id)
    local info = C_Item and C_Item.GetItemInfo or GetItemInfo
    local name = info and info('item:' .. id)
    if name and name ~= '' and C_AuctionHouse.SendBrowseQuery then
        return {searchString = name, sorts = {{sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false}}, filters = {},
            itemClassFilters = {}, minLevel = 0, maxLevel = 0}
    end
end

-- the keys of an item ID among a browse's answer (all: its rows), their endings learned for the rounds'
-- list (Live.lua)
function ns.piece_keys_of(id, all)
    local list = {}
    for _, row in ipairs(all or C_AuctionHouse.GetBrowseResults() or {}) do
        local item_key = row.itemKey
        if item_key and item_key.itemID == id then
            list[#list + 1] = item_key
            if (item_key.itemSuffix or 0) ~= 0 and ns.live_ending_learn then
                ns.live_ending_learn(item_key.itemID .. '.' .. item_key.itemSuffix, item_key)
            end
        end
    end
    return list
end

-- the game's key a read of the rounds found for a data key this session, and whether it was the only
-- one that fits (Gear.lua, ns.gear_item_key)
function ns.piece_found_key(key)
    local had = found[key]
    if had then
        return had[1], had[2]
    end
end

---------------------------------------------------------------------------------------------------
-- the rounds' reads

-- whether the rounds read the gear list's rows with bonus IDs now (see the top)
-- (not while a full scan runs: its list is the game's one answer, as for listening to the snipes, Scan.lua)
function ns.pieces_on()
    return ns.at_house and ns.at_house() and C_AuctionHouse ~= nil and C_AuctionHouse.SendBrowseQuery ~= nil
        and not (type(NyoTradesDB) == 'table' and NyoTradesDB.rounds == false)
        and not (ns.snipe_listening and ns.snipe_listening())
        and not (ns.scan_running and ns.scan_running())
        and ns.window_view ~= nil and ns.window_view() == 'deals' and ns.gear_list_on ~= nil and ns.gear_list_on() or false
end

-- Whether a piece was read as not listed, and that still stands: no reading of it since, under the
-- same data's offers, and no full scan since (one aging out is none new).
function ns.piece_gone(key)
    local g = gone[key]
    if not g then
        return false
    end
    local scan = ns.live_scan_at and ns.live_scan_at()
    if g.offers ~= (ns.offers and ns.offers()) or scan and scan ~= g.scan then
        gone[key] = nil
        return false
    end
    return true
end

-- How long ago a piece was read, for the rounds' order (Live.lua, age_of): HUGE without a reading; nil
-- when it is not to be asked for now (left alone, read as not listed, the chosen row the search reads,
-- a full scan's reading of the last LIVE_SECONDS).
function ns.piece_age(key, now)
    local rules = ns.LIVE_RULES
    if (rest[key] or 0) > now or (wait[key] or 0) > now or (failed[key] or 0) > now or ns.piece_gone(key) then
        return nil
    end
    local focused = ns.search_focused and ns.search_focused()
    if focused and focused.key == key then
        local own = ns.search_reading and ns.search_reading()
        if ns.search_busy and ns.search_busy() or not own or now - own.at < rules.refresh then
            return nil
        end
    end
    local reading = ns.live(key)
    if not reading then
        return HUGE
    end
    local age = now - reading.at
    if reading.scan and age < rules.live then
        return nil
    end
    return age
end

-- How a piece's read by the rounds stands: 'reading' while it is under way, 'failed' while it is left
-- alone after no answer; nil otherwise.
function ns.piece_state(key)
    local job = ns.live_piece_current and ns.live_piece_current()
    if job and job.piece and job.key == key then
        return 'reading'
    elseif (failed[key] or 0) > GetTime() then
        return 'failed'
    end
end

-- whether the rounds will read a piece soon: they read gear now, its row is in view, and nothing leaves
-- it alone (Gear.lua says so instead of "when you choose it")
function ns.piece_soon(key)
    if not (ns.pieces_on() and ns.window_items) then
        return false
    end
    local now = GetTime()
    if (rest[key] or 0) > now or (failed[key] or 0) > now or ns.piece_gone(key) then
        return false
    end
    local rows, in_view = ns.window_items()
    for i = 1, in_view or 0 do
        if rows[i] == key then
            return true
        end
    end
    return false
end

-- whether a browse of the rounds is out, its answer not come (the search sends none of its own
-- meanwhile; THROTTLE_PATIENCE at most, as nothing must hang for ever)
-- (also between a part of its list and the next asked for: another's browse then would make the rest
-- theirs; and after a read given up with its browse out, until that answer has come: tomb)
-- The answer of a browse of a read given up (Live.lua: the gear list not read any more, the window
-- hidden, an error) is nobody's: until it has come, or THROTTLE_PATIENCE has passed, no browse goes out
-- (the search's, the rounds' list of the house, a piece's), and when it comes it is thrown away
-- (ns.piece_tomb_take). tomb: since when one is awaited (GetTime; nil: none).
local tomb
local function tomb_open(now)
    if tomb and now - tomb >= ns.LIVE_RULES.patience then
        tomb = nil
    end
    return tomb ~= nil
end
function ns.piece_browse_out()
    local now = GetTime()
    local job = ns.live_piece_current and ns.live_piece_current()
    return tomb_open(now) or job ~= nil and job.piece == true and (job.sent == 'find' or job.sent == 'more' or job.unsent == 'more')
        and now - job.sent_at < ns.LIVE_RULES.patience
end
-- a piece's read given up by the rounds: an answer of its browse still out is nobody's. Nothing came of
-- it through the piece: its first try is still to come (tried)
function ns.piece_dropped(job)
    if job and under == job then
        under = nil
    end
    if ns.live_more_drop then
        ns.live_more_drop()
    end
    if job and job.tried and tried[job.key] == job.tried then
        tried[job.key] = nil
    end
    if job and (job.sent == 'find' or job.sent == 'more') then
        tomb = GetTime()
    end
end
-- An error in the rounds' step (Live.lua, tick) while a piece's read was under way, or as it began: the
-- piece is left alone as after a read without an answer (said so), not begun again at the next step
function ns.piece_error()
    if under then
        failed[under.key] = GetTime() + ns.LIVE_RULES.no_answer
        trace('piece', under.key, 'failed (error)')
        under = nil
        -- (an outcome as done's: the gear list's wanted worked out anew, Window\Rows.lua; a part of its
        -- browse another asked for nobody's to wait for, Live.lua)
        version = version + 1
        if ns.live_more_drop then
            ns.live_more_drop()
        end
    end
end
-- Whether a piece waits for the rounds' first try at it: none begun since its last reading (Live.lua's
-- piece_first; one tried, whatever came of it, is read as any row in view, after the round's list)
function ns.piece_untried(key)
    local at = tried[key]
    if at then
        local reading = ns.live(key)
        if reading and reading.at >= at then
            tried[key], at = nil, nil
        end
    end
    return at == nil
end
-- a browse's answer come (or refused) while one of a read given up is awaited: true, and it is thrown
-- away (Live.lua); false otherwise. Also called when the house closes: none comes then.
function ns.piece_tomb_take()
    if tomb_open(GetTime()) then
        tomb = nil
        return true
    end
    return false
end

-- the gear list's rows in view with bonus IDs, top down, then the pieces it wants read to fill them
-- (Window\Rows.lua; Live.lua reads them first)
-- (kept while the window was not drawn again and the pieces wanted are the same list: the rounds ask at
-- every step, and a step where nothing changed makes no table)
local in_view_of, in_view_wanted, in_view_list
local NONE = {}
function ns.pieces_in_view()
    local draws = ns.window_draws and ns.window_draws()
    local wanted = ns.window_gear_wanted and ns.window_gear_wanted() or NONE
    if draws and draws == in_view_of and wanted == in_view_wanted then
        return in_view_list
    end
    local list = {}
    if ns.window_items then
        local rows, in_view = ns.window_items()
        for i = 1, in_view or 0 do
            if type(rows[i]) == 'string' and strfind(rows[i], ':', 1, true) then
                list[#list + 1] = rows[i]
            end
        end
    end
    for _, key in ipairs(wanted) do
        list[#list + 1] = key
    end
    in_view_of, in_view_wanted, in_view_list = draws, wanted, list
    return list
end

-- Whether a piece has no outcome of the rounds yet: no reading, not read as not listed, not left alone
-- after a read that told nothing or none (rest), not failed (the list of pieces wanted, Window\Rows.lua).
-- Second value, where it is left alone or failed: until when.
function ns.piece_open(key, now)
    now = now or GetTime()
    if ns.live(key) or ns.piece_gone(key) then
        return false
    end
    local until_at = max(rest[key] or 0, failed[key] or 0)
    if until_at > now then
        return false, until_at
    end
    return true
end

-- whether a piece the gear list wants read has no outcome yet (the round's list of the house waits: Live.lua)
function ns.pieces_wanted_open()
    return ns.window_gear_wanted ~= nil and #ns.window_gear_wanted() > 0
end

-- whether a piece's game key is known: read with one query, no browse first
function ns.piece_known(key)
    return ns.gear_item_key(key, tonumber(strmatch(key, '^(%d+)'))) ~= nil
end

-- (how: what came of it, for the trace alone)
local function done(job, how)
    job.sent, job.unsent = nil, nil
    if under == job then
        under = nil
    end
    -- (a part of its browse another asked for is nobody's to wait for now: Live.lua)
    if ns.live_more_drop then
        ns.live_more_drop()
    end
    version = version + 1
    trace('piece', job.key, (how or 'over') .. (job.sent_any and '' or ' (nothing sent)'))
    return true
end

local function fail(job, now)
    failed[job.key] = now + ns.LIVE_RULES.no_answer
    return done(job, 'failed')
end

-- whether a browse's answer (its rows) still has a row the game does not name
local function unnamed(rows)
    for _, row in ipairs(rows or {}) do
        local said = row.itemKey and C_AuctionHouse.GetItemKeyInfo and C_AuctionHouse.GetItemKeyInfo(row.itemKey)
        if not (said and said.itemName) then
            return true
        end
    end
    return false
end

-- read as not listed: a reading of none, kept as such until new data or a full scan
local function none(job)
    ns.live_put(job.key, {}, 0)
    tried[job.key] = nil
    gone[job.key] = {offers = ns.offers and ns.offers(), scan = ns.live_scan_at and ns.live_scan_at()}
    if ns.live_piece_read then
        ns.live_piece_read(job.key)
    end
    return done(job, 'gone')
end

-- the answer of a piece's search: only the rows whose link is that very piece, and what a vendor pays for
-- it by that link (Search.lua reads a gear deal chosen the same way)
local function by_price(a, b)
    return a[1] < b[1]
end
-- held: what the client held without an answer of this query's (it may be an older answer of the key):
-- its listings are taken, as every read of the rounds takes them, but none of it says nothing (no answer)
local function read(job, held)
    local item_key = job.item_key
    local at_price, sellers, units, vendor = {}, {}, 0, nil
    local info = C_Item and C_Item.GetItemInfo or GetItemInfo
    for i = 1, C_AuctionHouse.GetNumItemSearchResults(item_key) or 0 do
        local row = C_AuctionHouse.GetItemSearchResultInfo(item_key, i)
        local link = row and type(row.itemLink) == 'string' and row.itemLink or nil
        if link and ns.link_key(link) == job.key then
            -- (its ending learned for good: read by the ending's own key from then on)
            local its = type(row.itemKey) == 'table' and row.itemKey or item_key
            if (its.itemSuffix or 0) ~= 0 then
                ns.ending_put(its.itemID .. '.' .. its.itemSuffix, job.key)
            end
            local price = row.buyoutAmount or 0
            if price > 0 and row.auctionID and not row.containsOwnerItem then
                local count = max(1, row.quantity or 1)
                at_price[price] = (at_price[price] or 0) + count
                sellers[price] = (sellers[price] or 0) + max(1, ns.sellers_of(row))
                units = units + count
                local sell = info and select(11, info(link))
                if type(sell) == 'number' and sell > 0 then
                    vendor = min(vendor or sell, sell)
                end
            end
        end
    end
    if units == 0 and held then
        return fail(job, GetTime())
    elseif units == 0 and job.sure then
        found[job.key] = {item_key, true}
        return none(job)
    elseif units == 0 then
        -- (its key one of several that fit and none of it among the rows: it cannot be told, as the search
        -- says of a deal chosen; the key is found anew next time)
        found[job.key] = nil
        rest[job.key] = GetTime() + ns.LIVE_RULES.empty
        return done(job, 'rest')
    end
    found[job.key] = {item_key, job.sure or false}
    local tiers = {}
    for price, count in pairs(at_price) do
        tiers[#tiers + 1] = {price, count, sellers[price]}
    end
    sort(tiers, by_price)
    ns.live_put(job.key, tiers, units, vendor)
    tried[job.key] = nil
    if ns.live_piece_read then
        ns.live_piece_read(job.key)
    end
    return done(job, 'read')
end

local READ_SORTS
local function send(job, now)
    local kind = job.unsent
    job.unsent, job.sent, job.sent_at, job.sent_any = nil, kind, now, true
    if kind == 'find' then
        -- (the list the client holds is the rounds' now, not the search's)
        if ns.search_lost then
            ns.search_lost()
        end
        ns.live_piece_send(C_AuctionHouse.SendBrowseQuery, job.query)
    elseif kind == 'more' then
        -- (asked for already by another, as the rounds' own: not asked again, Live.lua)
        if not (ns.live_more_asked and ns.live_more_asked()) then
            ns.live_piece_send(C_AuctionHouse.RequestMoreBrowseResults)
        end
    elseif kind == 'items' then
        ns.live_piece_send(C_AuctionHouse.RequestMoreItemSearchResults, job.item_key)
    else
        READ_SORTS = READ_SORTS or {{sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false}}
        ns.live_piece_send(C_AuctionHouse.SendSearchQuery, job.item_key, READ_SORTS, true)
    end
end

-- A step of a piece's read, called by the rounds' step while nothing holds them; ready: the game's
-- throttle. True when the read is over (whatever came of it).
function ns.piece_step(job, now, ready)
    local rules = ns.LIVE_RULES
    if job.lost then
        local own = job.lost == 'own'
        job.lost = nil
        -- (another's call while the rounds' browse was out, or between its parts: the list is theirs. The
        -- piece waits as after a read without an answer, so that a busy other addon does not draw a new
        -- browse every few seconds. After the addon's own search (the player's click) only TIMEOUT: the
        -- rounds hold still while it asks, Live.lua, so no browse is drawn meanwhile)
        if job.sent == 'find' or job.sent == 'more' or job.unsent == 'more' then
            wait[job.key] = now + (own and rules.timeout or rules.no_answer)
            return done(job, 'lost')
        end
    end
    if job.phase == 'pick' then
        local late = now - job.at >= rules.timeout
        local item_key, only, loading = ns.piece_pick(job.key, job.id, job.list, late)
        if item_key then
            job.item_key, job.sure, job.phase, job.unsent = item_key, only or false, nil, 'read'
        elseif item_key == nil then
            -- (names still loading: waited for, nothing sent)
            return false
        elseif job.browsed then
            -- (after the browse: no key of its item fits; unless names never came, then nothing is known.
            -- "Not listed" only from the whole list, every row of it told by name as the browse's, judged
            -- now, with the names as they are after a short wait for those of other items (CACHED_AFTER
            -- from the answer; its own item's, above, TIMEOUT): a list cut short, or one with rows of
            -- unknown names still, says nothing for sure; the piece is left alone as one that cannot be
            -- told, the deal stays as the data has it. So too a list without any row of its item: rows
            -- without a name cannot show it is this browse's answer)
            if loading then
                return fail(job, now)
            elseif not job.cut and now - job.at < rules.cached_after and unnamed(job.rows) then
                return false
            elseif job.cut or unnamed(job.rows) then
                rest[job.key] = now + rules.empty
                return done(job, 'rest')
            end
            return none(job)
        else
            local query = ns.piece_find_query(job.id)
            if not query then
                if late then
                    return fail(job, now)
                end
                return false
            end
            job.query, job.phase, job.unsent = query, nil, 'find'
        end
    end
    if job.unsent == 'more' and ns.live_more_asked and ns.live_more_asked() then
        -- (its next part asked for by another already, as the rounds' own: waited for, not asked again)
        job.unsent, job.sent, job.sent_at = nil, 'more', now
        return false
    elseif job.unsent then
        -- (a browse or its next part only through the browse's own gates, also when sent again after the
        -- server dropped it: no answer of another's may still come for the search, none of another's
        -- browse in the last HOLD seconds)
        if (job.unsent == 'find' or job.unsent == 'more')
            and (ns.search_find_stale and ns.search_find_stale() or not ns.live_browse_free(now) or tomb_open(now)) then
            wait[job.key] = now + rules.timeout
            -- (nothing sent yet: no first try, the wait alone keeps it from being chosen again at once)
            if not job.sent_any and job.tried and tried[job.key] == job.tried then
                tried[job.key] = nil
            end
            return done(job, 'refused')
        end
        -- (the game's throttle shut: waited for, THROTTLE_PATIENCE at most, as every read of the rounds)
        if not ready then
            job.blocked = job.blocked or now
            if now - job.blocked < rules.patience then
                return false
            end
        end
        job.blocked = nil
        send(job, now)
        return false
    end
    if not job.sent then
        return false
    elseif (job.sent == 'read' or job.sent == 'items') and now - job.sent_at >= rules.cached_after
        and C_AuctionHouse.HasSearchResults(job.item_key) and C_AuctionHouse.HasFullItemSearchResults(job.item_key) then
        -- (results the client holds without having said so)
        return read(job, not job.answered)
    elseif now - job.sent_at >= ((job.sent == 'find' or job.sent == 'more') and rules.browse_timeout or rules.timeout) then
        return fail(job, now)
    end
    return false
end

-- A piece's read begun (Live.lua, once the rounds' gate lets a read go): by its key where it is known,
-- else found first. The read, or nil when it is over at once.
function ns.piece_begin(key, now)
    local id = tonumber(strmatch(key, '^(%d+)'))
    local job = {key = key, id = id, piece = true, at = now}
    local item_key, sure = ns.gear_item_key(key, id)
    if item_key then
        job.item_key, job.sure, job.unsent = item_key, sure or false, 'read'
    else
        job.list, job.phase = ns.live_ending_keys and ns.live_ending_keys(id) or {}, 'pick'
    end
    failed[key] = nil
    -- (tried: not waited for first again before a reading; under: an error from here on leaves it alone)
    tried[key], job.tried, under = now, now, job
    if ns.piece_step(job, now, true) then
        return nil
    end
    return job
end

-- An event of the auction house while a piece is read. True when the read is over.
function ns.piece_event(job, event, a)
    if event == 'AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED' then
        -- (the server dropped it: sent again once it is ready, a slot again; a part another asked for
        -- is not waited for, Live.lua)
        if job.sent then
            job.unsent, job.sent = job.sent, nil
        end
        if ns.live_more_drop then
            ns.live_more_drop()
        end
        return false
    elseif job.unsent == 'more' and (event == 'AUCTION_HOUSE_BROWSE_RESULTS_UPDATED' or event == 'AUCTION_HOUSE_BROWSE_RESULTS_ADDED')
        and ns.live_more_asked and ns.live_more_asked() then
        -- (the next part another asked for, as the rounds' own: taken as the answer of the part due)
        job.unsent, job.sent, job.sent_at = nil, 'more', GetTime()
    end
    if not job.sent then
        return false
    elseif job.sent == 'find' or job.sent == 'more' then
        -- (another's call since it went out: the answer is theirs, the read ends at the next step)
        if job.lost then
            return false
        elseif event == 'AUCTION_HOUSE_BROWSE_RESULTS_UPDATED' or event == 'AUCTION_HOUSE_BROWSE_RESULTS_ADDED' then
            local all = C_AuctionHouse.GetBrowseResults() or {}
            -- (the list held before may still say it has changed, as its names load: a list whose rows the
            -- game names, none of them with the name browsed for, is not this browse's, and the answer is
            -- waited for still. One such row among others is the game's way of matching names, taken)
            local find, named, matched = strlower(job.query.searchString), false, false
            for _, row in ipairs(all) do
                local said = row.itemKey and C_AuctionHouse.GetItemKeyInfo and C_AuctionHouse.GetItemKeyInfo(row.itemKey)
                if said and said.itemName then
                    named = true
                    matched = matched or strfind(strlower(said.itemName), find, 1, true) ~= nil
                end
            end
            if named and not matched then
                return false
            end
            local full = C_AuctionHouse.HasFullBrowseResults()
            -- (a part of its browse come: another's request for the next one is one for a part due, Live.lua)
            job.parts = (job.parts or 0) + 1
            if not full and #all < MOST then
                job.unsent, job.sent = 'more', nil
                if ns.live_more_part then
                    ns.live_more_part()
                end
                return false
            end
            -- (the piece picked among them at the next step; names still loading are waited for. Not
            -- whole (cut), or rows not told by name when the pick decides: no key of its item among them
            -- is no proof it is not listed)
            job.list, job.browsed, job.phase, job.at, job.sent = ns.piece_keys_of(job.id, all), true, 'pick', GetTime(), nil
            job.rows, job.cut = all, not full
        elseif event == 'AUCTION_HOUSE_BROWSE_FAILURE' then
            return fail(job, GetTime())
        end
    elseif event == 'ITEM_SEARCH_RESULTS_UPDATED' or event == 'ITEM_SEARCH_RESULTS_ADDED' then
        -- (only the answer of its own key: ending and level)
        if type(a) == 'table' and ns.search_same_key(a, job.item_key) then
            if C_AuctionHouse.HasFullItemSearchResults(a) then
                return read(job)
            end
            job.unsent, job.sent, job.answered = 'items', nil, true
        end
    end
    return false
end
