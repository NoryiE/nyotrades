-- Live readings at the auction house. The fetcher's data is up to an hour old; while the auction house
-- and the window are open, the items that matter are asked for one by one and what is listed right now
-- is kept (ns.live), in rounds, a pause between them.
--
-- The tab the player has open comes first. Its items (its set: the deals, the bags, the player's
-- auctions, the watch list, the recipes in view, the start page's tips) are read in the order its rows
-- are shown, those in view first; an item only once its reading is older than its set's REFRESH age.
-- The item chosen on a tab whose side the search does not read (Search.lua reads it on the deals, the
-- bags, the auctions and the search) is read at once, unless its reading is younger than SELECT_FRESH.
-- Every BACK_EVERY-th read goes to the item of another tab whose reading is oldest (the player's
-- auctions first among equals, then the watch list, the deals, the bags); once the tab's set is all
-- fresh, every read does. What another tab shows meanwhile is the data's, marked so, as before.
--
-- With the deals shown, a round first leafs through the whole auction house (a browse without a name:
-- each item with its lowest price and how many are listed, nothing more). An item whose lowest price is
-- clearly under what the data knows of it is a candidate, and its listings are read first: a bargain
-- listed a minute ago is found without waiting for the fetcher's next data. The same list says of
-- every item read before whether anything has changed: with the same lowest price and as many listed
-- as the reading has, the reading stands as of now and the item is not asked for again this round;
-- with another, or gone from the list, it is read first. So the deals shown stay what is listed now
-- at the cost of the list alone, and a round is short. Before the list is asked for, the deals at
-- the top that have no reading are read (MOST_FIRST of them): the list takes its time, and those are
-- what the player is looking at; not so with the gear list shown, whose rows in view come before the
-- list instead (below). The way of it is Trade
-- Prince's (tabs/deals/core.lua, its Sniper's rounds; MIT licence). The player can turn it off
-- (NyoTradesDB.rounds): then the house is not leafed through; the items of the tabs are read as ever.
--
-- How the game is asked follows Trade Prince (core/scan.lua; MIT licence): a search by item key, sorted
-- by price; the results come with an event, for trade goods (commodities) and for other items by
-- functions of their own; a request the server drops is sent again; the client does not always fire the
-- event for results it already holds, so those are looked for after a moment.
-- Plain items are asked for by their ID. Gear with a random ending (a key with bonus IDs) has a key only
-- a browse of the auction house gives: it is asked for only while the gear list is shown and the rounds
-- are on, and then only its rows in view, those without a reading first, top down, then the one read
-- longest ago once older than REFRESH.pieces (Pieces.lua finds the piece and reads it; each of its
-- queries, a browse by the item's name where its key is not known yet and the search, is a slot of the
-- rounds' like any read, through the same gate). Everywhere else, with the rounds off, while the snipes
-- are listened to and during a full scan, never; a piece's read under way then ends at once. While the
-- gear list's rows are read, a row in view without a reading goes first, in the very next slot (also in
-- the pause between rounds), whatever is known of its key: by its key where known, else by a browse by
-- its name first; the round's list of the house goes out only once no row in view waits for the rounds'
-- first try at it (rows due only to be read again, and those tried since their last reading whatever
-- came of it, do not hold it back: they are read after it; it is taken only as the answer of the
-- rounds' own browse of it; while the answer of a piece's browse given up may still come, none goes
-- out). A row that comes into view while the list comes waits for it. The mass deals are not read
-- before the list then (no MOST_FIRST), they come after the rows in view in the tab's set; a row in
-- view is read whatever the round's size, so the gear list chosen in a round waits for nothing.
-- At the auction house the gear list shows only pieces read (Window\Rows.lua): the pieces of the data
-- it wants read to fill its rows in view (ns.window_gear_wanted) count as rows in view here, after
-- those; and the round's list of the house waits while one of them has no outcome yet (read, gone,
-- left alone, failed), LIST_WAIT seconds at the longest from when that waiting began (list_waits).
-- Another's request for the next part of a browse while the newest browse anyone sent is the rounds'
-- own (Blizzard's parked window asks for more of what it shows by itself): those parts are the rounds'
-- own, nothing is held or dropped, and the rounds do not ask for that part again (more_asked).
--
-- The game holds one set of search results, the player's and ours alike. So a round holds still while
-- the player uses the auction house themselves: for HOLD seconds after another (Blizzard's window or
-- another addon) buys, bids, posts or takes an auction down; after another only asks (a search, a
-- browse, the player's auctions) until the game's throttle is ready again and QUERY_GAP seconds more,
-- so that two addons take turns (the house is not leafed through for HOLD seconds after another's
-- browse: that list may be the player's); and as long as one of Blizzard's buy or sell pages is open.
-- What this addon itself does elsewhere (Search.lua, Sell.lua, Auctions.lua call through
-- ns.live_ours) holds nothing but while its search asks (ns.search_busy), and OWN_ACTION_HOLD seconds
-- after a purchase, a post or an auction taken down, so that the player's next click is not held up by
-- a reading. A hold lets the round's list of the house go (asked for anew afterwards), except where the
-- search alone holds it with no part of the list out, for LIST_KEPT seconds since it began at most: a
-- query of an item's key leaves it, its next part asked for afterwards (a browse or a purchase of the
-- search's takes it all the same). The window's foot says when and why it waits.
local _, ns = ...
-- whether this game's gear is judged (Game.lua): where it is not, a gear row is left (Prices.lua, ns.unpriced_gear)
local GEAR = ns.game.gear

local floor, ceil, min, max, sort, ipairs, pairs, tonumber, type = floor, ceil, min, max, sort, ipairs, pairs, tonumber, type
local strmatch = strmatch

local LIVE_SECONDS = 300 -- how long a reading counts as what is listed now
-- how long a full scan's reading counts (Scan.lua). An estimate: the game allows a scan about every 15
-- minutes, the program's data comes hourly; half an hour lies between, and the rounds look again at
-- what the house's list says has changed meanwhile.
local SCAN_SECONDS = 1800
local TICK = .2
-- seconds after which results the client holds are taken without an event (not sooner: what it holds
-- until the answer comes is the reading before)
local CACHED_AFTER = 3
local EMPTY_SECONDS = 600 -- how long an item that came without a row is not asked for again
-- While listening to the snipes (Snipes.lua): an item of theirs that came without a row is asked for
-- again after SNIPE_EMPTY seconds (an estimate: a listing may come any moment), and none is asked for
-- again sooner than SNIPE_GAP seconds after it was asked (an estimate: a list of one item is not sent
-- back to back)
local SNIPE_EMPTY, SNIPE_GAP = 20, 3

-- A reading of an item read whole, for the snipes (Snipes.lua); an error there is shown, the reading
-- stays (not in what the client still held: a result taken without its event may be the last answer)
-- (true while what the client still holds is read: read_held, below)
local held, read_held_now = false, nil
-- When an answer of each item was last taken (GetTime), however it came. What the client still holds is
-- taken for a snipe only when the item was asked for after that: then it can only be this request's
-- answer or a newer one, never the one before it again. (An item whose answers only ever come without
-- their event, the client holding them, is judged so too; before, it never was.)
local answered = {}
local function snipe_reading(key, reading)
    if ns.snipe_reading then
        local ok, err = pcall(ns.snipe_reading, key, reading)
        if not ok and geterrorhandler then
            geterrorhandler()(err)
        end
    end
end
local TIMEOUT = 8
local TRIES = 2
local THROTTLE_PATIENCE = 10 -- (Trade Prince, 2026-11-20: Forever's throttle can stay shut; sent anyway after this)
local ROUND_PAUSE = 5
local BROWSE_TIMEOUT = 20 -- seconds a part of the list is waited for
local CHUNK = 400 -- items of the list looked at in a step: thousands at once would be felt
local CHEAP = 85 -- percent of an item's known price its lowest must be under to be looked into
local MOST_OPEN = 40 -- candidates read in a round, the cheapest against their known price first
-- A full scan's readings are judged by the rounds' rule too (cheap_ratio), SCAN_SLICE a step, a step a
-- frame: the same work a step of the round's list does (CHUNK), so as little felt. Of what is cheap, the
-- cheapest SCAN_OPEN against their known price go to the deals: an estimate, as many as a round takes,
-- since every candidate is fitted anew whenever the deals are (Deals.lua).
local SCAN_SLICE = CHUNK
local SCAN_OPEN = 40
local MOST_FIRST = 25 -- deals without a reading read before the house is leafed through
local HOLD = 15 -- after another's purchase, bid, post or auction taken down (and the longest a hold for another's query lasts)
local REDRAW_EVERY = 4
-- What is read first. All estimates, to be tuned by use:
-- the item chosen on a tab the search does not read is read when its reading is older than this (as
-- the Sell tab's FRESH, Window\SellTab.lua)
local SELECT_FRESH = 60
-- every so many reads one goes to the oldest reading of an item another tab shows
local BACK_EVERY = 8
-- how old a reading of a set may get before it is read again: the deals and the player's auctions
-- soonest (a bargain goes, an undercut costs), the bags last (posting reads its item itself).
-- pieces: the gear list's rows in view with bonus IDs (Pieces.lua). An estimate: about 15 rows in view
-- at one query each once their keys are known (two the first time) take some 15 to 30 slots of a second
-- or so; at 120 s a row is read again well before its reading of LIVE_SECONDS ages out (it would fall
-- back to "unchecked"), and most slots of the two minutes are left to the rest.
local REFRESH = {deals = 30, auctions = 60, watch = 120, today = 120, crafts = 180, bags = 180, pieces = 120}
-- after another's query: held until the throttle is ready again and this long more. Trade Prince looks
-- for results the client held without an event after a second (core/scan.lua): it has them by then.
local QUERY_GAP = 2
-- after this addon's own purchase, post or auction taken down: no reading in the way of the next click
local OWN_ACTION_HOLD = 3
-- the Sell tab's post button waits at most this long for a reading of an item with none fresh (Window\SellTab.lua)
local POST_WAIT = 4
ns.POST_WAIT, ns.LIVE_SECONDS = POST_WAIT, LIVE_SECONDS

local live, version = {}, 0
-- (a reading that ages out is drawn anew without it: one timer waits for the earliest to age, below)
local expire_later
local open, shown = false, false

-- whether the auction house is open
function ns.at_house()
    return open
end
-- current: the item asked for ({key, id, again}); slots: reads sent this visit (every BACK_EVERY-th
-- goes to another tab's); a round's reads so far and how many it may have at most (the items of all
-- sets when it began, as many as a round had before the tab came first); rest_until: the pause after
-- a round
local current, slots, round_sent, round_size, rest_until = nil, 0, 0, nil, 0
-- (whether what was read may go to the snipes: see answered, above)
local function held_ok(key)
    return not held or current ~= nil and current.asked ~= nil and current.asked > (answered[key] or -math.huge)
end
-- the deals followed for the session (followed, below) let go past this many, where nothing holds them
-- (an estimate: several rounds' worth of deals)
local FOLLOW_MOST = 200
-- when an item asked for had no answer, TRIES times: not asked for again before NO_ANSWER seconds
-- (an estimate; the item chosen too: it would be asked for again and again)
local NO_ANSWER = 60
local unanswered = {}
-- (the rules a gear piece's read goes by: the rounds' own, Pieces.lua)
ns.LIVE_RULES = {timeout = TIMEOUT, browse_timeout = BROWSE_TIMEOUT, cached_after = CACHED_AFTER, patience = THROTTLE_PATIENCE,
    no_answer = NO_ANSWER, empty = EMPTY_SECONDS, live = LIVE_SECONDS, refresh = REFRESH.pieces}
-- a slot that fell to another tab's item went to a gear piece's second query: the next choice is that
-- tab's (choose)
local owed = false
-- the tab's set as last worked out, for the window's foot ("live n/m"), and of which tab
local active_list, active_view
-- the deals at the top read before the house is leafed through, and how far
local priming, prime_at
-- the round's leafing through the house: browsing ({unsent, asked, sent_at, more}) while the list comes,
-- judging ({rows, at, list}) while it is looked through; scanned: done for this round; candidates: what
-- it found this round; found: every candidate of the session, for the deals (ns.live_found)
local browsing, judging, scanned, candidates = nil, nil, false, {}
local found, found_list = {}, {}
-- moves forward when a candidate is added to found_list or let go (the deals are worked out again)
local found_version = 0
-- by the round's list: the items whose reading it bore out (not asked for again this round), and those
-- it spoke against (asked for first)
local confirmed, changed = {}, {}
-- primed: the round has looked for deals to read before its list (priming, above)
local primed = false
local sent_at, tries, hold_until, blocked_since, armed = 0, 0, 0, nil, false
-- how long the hold is another's doing (the window's foot says so); since when another's query is
-- waited for (until the throttle is ready again); no leafing through the house before browse_until
local foreign_until, query_wait, browse_until = 0, nil, 0
-- whether the foot says it waits, and when it was last drawn (it counts the seconds down)
local wait_said, wait_drawn = false, 0
local ours = false -- true while a call to the auction house is this file's own
local mine = 0 -- above 0 while one of the addon's other files calls (ns.live_ours)
-- whose the newest browse anyone sent is ('rounds', 'addon', 'other'; nil: none seen), and when another
-- asked for the next part of it while it was the rounds' (that part is the rounds', not asked again)
local newest_browse, more_asked
-- (such a request heard while a part of the rounds' browse was out and none had come yet: taken as one
-- for the next part only when that part came the same moment, more_early; Blizzard's window takes the
-- part before this file does, and asks for the next one at once)
local more_early
local SAME_MOMENT = .05
-- (what the rounds do, a line in the chat each, while traced: ReadTrace.lua, for development; it only prints)
local function trace(...)
    if ns.read_trace then
        ns.read_trace(...)
    end
end

-- A call to the auction house by another file of the addon: no other's, so it holds no round (only
-- its own way: ns.search_busy, OWN_ACTION_HOLD). Returns what the call does.
function ns.live_ours(f, ...)
    mine = mine + 1
    local ok, a, b = pcall(f, ...)
    mine = mine - 1
    if not ok then
        error(a, 0)
    end
    return a, b
end
-- the deals ever read this session (one the reading spoke against is read again, or it would come back
-- as a deal when its reading has aged), and until when an item is left alone
local followed, empty_until = {}, {}
local frame
-- The last full scan whose readings are in `live` (Scan.lua): when its reading began (GetTime), whether
-- it was whole (every listing read, and as many as the data makes plausible), the item IDs it could
-- not read whole, the items it saw listed without a price to read (bid only, or the player's own), the
-- items the house's list has shown since that it did not see (by key, and by item ID where the list
-- does not tell which key: gear with an ending), and the readings made for those it did not see
-- (absent below).
local scan_at, scan_whole, scan_partial, scan_listed, relisted, relisted_ids, absent = nil, false, {}, {}, {}, {}, {}
-- the keys the last full scan read, in a list (Buyup.lua walks them a part at a time)
local scan_keys = {}

-- What is listed of an item right now, or nil when it was not read in the last LIVE_SECONDS (a full
-- scan's reading: SCAN_SECONDS): {at (GetTime), tiers ({unit price, units, sellers}, cheapest first,
-- the player's own auctions left out), units, scan (true: by a full scan)}.
-- An item the data says was listed that a whole full scan did not see is not listed now: a reading of
-- none ({at, tiers = {}, units = 0, scan = true, absent = true}) until the scan's readings age, or the
-- house's list shows it again.
function ns.live(key)
    local reading, now = live[key], GetTime()
    if reading then
        if now - reading.at < (reading.scan and SCAN_SECONDS or LIVE_SECONDS) then
            return reading
        end
        return
    end
    local id = type(key) == 'string' and tonumber(strmatch(key, '^%d+'))
    if scan_whole and id and now - scan_at < SCAN_SECONDS and not relisted[key] and not relisted_ids[id]
        and not scan_partial[id] and not scan_listed[key] then
        local e = ns.price(key)
        if e and (e.units or 0) > 0 then
            absent[key] = absent[key] or {at = scan_at, tiers = {}, units = 0, scan = true, absent = true}
            return absent[key]
        end
    end
end

-- The rounds' rule for a candidate: an item whose lowest price now is at most CHEAP percent of the price
-- a deal is checked against (Deals.lua, ns.check_price; an item with none could never be one), and what
-- is listed under what a vendor gives for it whatever it goes for. Its lowest price against that price
-- (the cheapest so first); nil when it is no candidate. (The round's list is judged by it, judge_step,
-- and so are a full scan's readings, scan_step: one rule.)
local function cheap_ratio(key, id, price, level)
    local known = ns.check_price(key, id, not level)
    local hint = ns.known(id)
    if hint and hint.vendor > price and (not known or hint.vendor > known) then
        known = hint.vendor / CHEAP * 100
    end
    if known and price * 100 <= known * CHEAP then
        -- (the item's price level only takes that price down, Deals.lua: worked out for an item that
        -- is a candidate without it, not for every item of the house's list; Level.lua)
        return level and price / known or cheap_ratio(key, id, price, true)
    end
end

-- candidates in the order they go to the deals: the cheapest against their known price first
local function by_ratio(a, b)
    if a.ratio ~= b.ratio then
        return a.ratio < b.ratio
    end
    return a.key < b.key
end

-- What a full scan's candidates hold is let go once nothing holds it: a candidate whose reading has aged
-- (or says the item is not listed), or one of an earlier scan whose item a newer scan read and did not
-- find cheap (w: that newer scan's walk, with cheap[key] for every item it found cheap); and what a full
-- scan's deals added to `followed` once that scan is not the last one any more or its readings have
-- aged, so that the rounds do not grow longer with every scan. A key let go is new again: should it be
-- cheap later, the scan that finds it adds it once more, and its deal counts as that scan's new deal
-- (Deals.lua, ns.scan_new_deals). The rounds' own candidates stay as they always have. In place: no
-- garbage, though it runs at the end of every round.
local function forget_scans(w)
    local at, n, let_go = ns.live_scan_at(), 0, false
    for i = 1, #found_list do
        local candidate = found_list[i]
        local key = candidate.key
        local reading = candidate.scan and ns.live(key)
        if candidate.scan and (not reading or reading.absent or w and candidate.scan ~= w.scan and reading.scan
            and reading.at == w.scan and not w.cheap[key]) then
            found[key], let_go = nil, true
        else
            n = n + 1
            found_list[n] = candidate
        end
    end
    for i = #found_list, n + 1, -1 do
        found_list[i] = nil
    end
    if let_go then
        found_version = found_version + 1
    end
    for key, from in pairs(followed) do
        if from ~= true and from ~= at then
            followed[key] = nil
        end
    end
    return let_go
end

-- A deal followed by the rounds (wanted): one of the data's or a round's for the session, one of a full
-- scan's (deal.scan: that scan's at) while that scan is the last one (forget_scans).
local function follow(deal)
    if followed[deal.key] ~= true then
        followed[deal.key] = deal.scan or true
    end
end

-- The walk through a full scan's readings for candidates: {keys, at (judged so far), list (the cheap
-- ones), cheap ([key] = true for each of them), scan (the scan's at), done, paused (the window was
-- hidden: on when it is shown again)}. Started when a scan is stored; a new scan's takes its place. At
-- its end the cheapest SCAN_OPEN keys not found before go to the deals the way a round's do
-- (found_list), each marked with the scan it came of; a key found already (by a round or an earlier
-- scan) takes no place and is there once.
local walk
local scan_step
local function scan_next(w)
    C_Timer.After(0, function()
        scan_step(w)
    end)
end
function scan_step(w)
    if w ~= walk then
        return
    end
    if not shown then
        w.paused = true
        return
    end
    local keys = w.keys
    local last = min(#keys, w.at + SCAN_SLICE)
    for i = w.at + 1, last do
        local key = keys[i]
        -- (plain items only, as the round's list takes them; the player's own auctions are in no reading)
        local id = tonumber(strmatch(key, '^%d+$'))
        local reading = id and ns.live(key)
        local first = reading and reading.tiers[1]
        if first and first[1] > 0 and first[2] > 0 then
            local ratio = cheap_ratio(key, id, first[1])
            if ratio then
                w.list[#w.list + 1] = {key = key, id = id, ratio = ratio, scan = w.scan}
                w.cheap[key] = true
            end
        end
    end
    w.at = last
    if last < #keys then
        return scan_next(w)
    end
    forget_scans(w)
    sort(w.list, by_ratio)
    local added = 0
    for _, candidate in ipairs(w.list) do
        if added >= SCAN_OPEN then
            break
        end
        if not found[candidate.key] then
            found[candidate.key] = true
            found_list[#found_list + 1] = candidate
            added = added + 1
        end
    end
    if added > 0 then
        found_version = found_version + 1
    end
    w.list, w.cheap, w.done = nil, nil, true
    if ns.watch_refresh then
        ns.watch_refresh()
    end
end
scan_step = ns.timed('list', scan_step)

-- how far the walk through the last full scan's readings is: items judged, of how many, whether it is through
function ns.scan_walk()
    if not walk then
        return 0, 0, true
    end
    return walk.at, #walk.keys, walk.done == true
end

-- when the last full scan's reading began (GetTime), while its readings count; nil otherwise
function ns.live_scan_at()
    return ns.scan_age() and scan_at or nil
end

-- A full scan's readings (Scan.lua): readings[key] = {tiers, units}, as of `at` (GetTime when its
-- reading began). They take the place of older readings; one made since stays. whole: every listing
-- was read but those of the item IDs in partial ([ID] = true), and the scan saw as much as the data
-- makes plausible: then an older reading of an item the scan did not see goes (the item is not listed
-- now). listed ([key] = true): items it saw without a price to read, never taken as gone.
function ns.live_scan(readings, at, partial, whole, listed)
    partial, listed = partial or {}, listed or {}
    if whole then
        for key, reading in pairs(live) do
            if not readings[key] and reading.at <= at and not partial[tonumber(strmatch(key, '^%d+')) or false] then
                live[key] = nil
            end
        end
    end
    scan_keys = {}
    for key, r in pairs(readings) do
        local old = live[key]
        if not old or old.at <= at then
            -- (partial: of an item the scan could not read whole; its tiers may be cut short, and say
            -- nothing of what went: Fleeting.lua)
            live[key] = {at = at, tiers = r.tiers, units = r.units, scan = true, partial = partial[tonumber(strmatch(key, '^%d+')) or false] or nil}
        end
        scan_keys[#scan_keys + 1] = key
    end
    scan_at, scan_whole, scan_partial, scan_listed = at, whole and true or false, partial, listed
    relisted, relisted_ids, absent = {}, {}, {}
    version = version + 1
    -- (what the scan before held is let go where nothing holds it now, and again when this one's readings age)
    forget_scans()
    C_Timer.After(SCAN_SECONDS, function()
        if forget_scans() and ns.watch_refresh then
            ns.watch_refresh()
        end
    end)
    -- (its cheap items looked for, a part a frame; a scan not whole adds as well: a cheap listing seen is one)
    walk = {keys = scan_keys, at = 0, list = {}, cheap = {}, scan = at}
    scan_next(walk)
    if ns.watch_refresh then
        ns.watch_refresh()
    end
end

-- the keys of the last full scan's readings, as a list (not to be changed); whether a key's reading
-- still counts is ns.live's to say
function ns.live_scan_keys()
    return scan_keys
end

-- the seconds since the last full scan's reading began, while its readings count; nil otherwise
function ns.scan_age()
    local age = scan_at and GetTime() - scan_at
    if age and age < SCAN_SECONDS then
        return age
    end
end

-- a reading made elsewhere (the search's, of an item chosen there or of a deal: Search.lua); vendor:
-- what a vendor pays for the very piece listed, by its link (gear with an ending), where it was read
function ns.live_put(key, tiers, units, vendor)
    live[key] = {at = GetTime(), tiers = tiers, units = units, vendor = vendor}
    version = version + 1
    expire_later(live[key].at)
    -- (an item of the snipe list read whole: a hit, or one gone; Snipes.lua)
    snipe_reading(key, live[key])
end

-- Units of an item were bought just now (Search.lua): they are no longer listed, whatever the reading
-- says until the item is read again. The cheapest go: those are what a purchase takes.
function ns.live_take(key, n)
    -- (a deal the player bought of is not one gone to others: Fleeting.lua; nor a snipe's hit: Snipes.lua)
    if ns.fleeting_bought then
        ns.fleeting_bought(key)
    end
    if ns.snipe_bought then
        ns.snipe_bought(key)
    end
    local reading = live[key]
    if not reading then
        return
    end
    local tiers = reading.tiers
    while n > 0 and tiers[1] do
        local gone = min(n, tiers[1][2])
        tiers[1][2], n, reading.units = tiers[1][2] - gone, n - gone, reading.units - gone
        if tiers[1][2] <= 0 then
            tremove(tiers, 1)
        end
    end
    version = version + 1
end

-- moves forward with every reading: what was worked out from them is worked out again
function ns.live_version()
    return version
end

-- the items a round or a full scan found cheap, each {key, id, scan (a full scan's: its at)}: offers for
-- the deals beside the data's (Deals.lua); second value a number that moves forward when they change
function ns.live_found()
    return found_list, found_version
end

-- how many items the rounds follow (the deals read before), and how many of them for a full scan's deals
function ns.live_followed()
    local all, by_scan = 0, 0
    for _, from in pairs(followed) do
        all, by_scan = all + 1, by_scan + (from ~= true and 1 or 0)
    end
    return all, by_scan
end

local function redraw()
    if ns.watch_refresh then
        ns.watch_refresh()
    end
end

-- A reading of LIVE_SECONDS ages out unseen: what was drawn of it (the price now on a curve, a price
-- in the list) would stay. One timer waits for the earliest reading to age; then the window is drawn
-- anew (the version moves: what was worked out of the readings is worked out again) and the timer waits
-- for the next. A full scan's readings have their own (live_scan). No work a frame.
local expiry_due
function expire_later(at)
    local due = at + LIVE_SECONDS + .5
    if expiry_due and expiry_due <= due then
        return
    end
    expiry_due = due
    C_Timer.After(max(.1, due - GetTime()), function()
        if expiry_due ~= due then
            return
        end
        expiry_due = nil
        local now, next_at = GetTime(), nil
        for _, reading in pairs(live) do
            if not reading.scan and now - reading.at < LIVE_SECONDS then
                next_at = min(next_at or reading.at, reading.at)
            end
        end
        if next_at then
            expire_later(next_at)
        end
        version = version + 1
        redraw()
    end)
end

---------------------------------------------------------------------------------------------------
-- the bags

-- Whether an item of the bags is a quest item: the game's quest information of its slot
-- (C_Container.GetContainerItemQuestInfo: isQuestItem, or a quest it starts), else the item's class
-- (GetItemInfoInstant's sixth value, Enum.ItemClass.Questitem: 12). The class is kept by item ID once
-- the game has said it. Not every such item is kept from the auction house (a crystal of quest class
-- is traded like any good): it is left out only where nothing says it is traded, ns.quest_unsold.
local quest_class = {}
local function quest_item(bag, slot, id)
    local quest = C_Container.GetContainerItemQuestInfo and C_Container.GetContainerItemQuestInfo(bag, slot)
    -- (a questID of 0 is no quest: the game gives one for every slot)
    if type(quest) == 'table' and (quest.isQuestItem or (tonumber(quest.questID) or 0) > 0) then
        return true
    end
    local known = quest_class[id]
    if known == nil then
        local instant = C_Item and C_Item.GetItemInfoInstant
        local class = instant and select(6, instant(id))
        if class == nil then
            return false
        end
        known = class == (Enum and Enum.ItemClass and Enum.ItemClass.Questitem or 12)
        quest_class[id] = known
    end
    return known
end
-- (the bank's slots are taken alike, and its goods priced alike: Bank.lua)
ns.quest_item = quest_item
function ns.bag_priced(key)
    return (ns.price(key) or live[key]) and true or false
end
-- Whether an item of a slot is left out as a quest item: one (quest_item) that neither the data nor a
-- reading has a price for, by its key (key) or its ID; one with a price is traded, and listed as any
-- other item (the bags here, the bank: Bank.lua)
function ns.quest_unsold(bag, slot, id, key)
    return quest_item(bag, slot, id) and not (ns.bag_priced(key or tostring(id)) or ns.bag_priced(tostring(id)))
end

-- The items in the bags the auction house knows, each once: {key, id, count}. Bound items are left out,
-- and quest items nothing says are traded (ns.quest_unsold; a quest item with a price is listed); items
-- neither the data nor a reading has anything of are the second value, each with unpriced = true (the
-- Sell tab lists them last, without a price). Read anew at each asking (the window asks when it is
-- drawn: on a change of the bags, a reading, a click; never a frame).
function ns.bag_items()
    local items, by_key, unpriced, unpriced_by = {}, {}, {}, {}
    if not (C_Container and C_Container.GetContainerNumSlots) then
        return items, unpriced
    end
    for bag = 0, 5 do
        for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            local key = info and info.itemID and not info.isBound and type(info.hyperlink) == 'string' and ns.link_key(info.hyperlink) or nil
            if info and info.itemID and (not key or (ns.prices_made() and not ns.price(key))) then
                key = tostring(info.itemID)
            end
            if info and info.itemID and not info.isBound and not ns.quest_unsold(bag, slot, info.itemID, key) then
                local item = by_key[key] or unpriced_by[key]
                if item then
                    item.count = item.count + (info.stackCount or 1)
                else
                    -- (bag, slot: where its first stack lies, to post it from)
                    item = {key = key, id = info.itemID, count = info.stackCount or 1, bag = bag, slot = slot}
                    if ns.price(key) or live[key] then
                        by_key[key], items[#items + 1] = item, item
                    else
                        item.unpriced = true
                        unpriced_by[key], unpriced[#unpriced + 1] = item, item
                    end
                end
            end
        end
    end
    return items, unpriced
end

---------------------------------------------------------------------------------------------------
-- a round

-- the plain item a key is (only those are asked for), or nil
local function plain_id(key)
    return type(key) == 'string' and tonumber(strmatch(key, '^%d+$')) or nil
end

-- How long ago an item was read, for the order: HUGE without a reading (or when the round's list of
-- the house spoke against it); nil when it is not to be asked for now: no plain item, left alone after
-- an answer without a row, borne out by the round's list, without an answer in the last NO_ANSWER seconds, a full scan's
-- reading of the last LIVE_SECONDS (unless the list spoke against it), or asked for right now.
-- A gear piece (a key with bonus IDs) by its own rules, and only while they are read (Pieces.lua).
local HUGE = math.huge
local function age_of(key, now)
    if current and current.key == key then
        return nil
    elseif not plain_id(key) then
        return ns.pieces_on and ns.pieces_on() and ns.piece_age(key, now) or nil
    elseif (empty_until[key] or 0) > now or confirmed[key] or now - (unanswered[key] or -HUGE) < NO_ANSWER then
        return nil
    elseif changed[key] then
        return HUGE
    end
    local reading = ns.live(key)
    if not reading then
        return HUGE
    end
    local age = now - reading.at
    if reading.scan and age < LIVE_SECONDS then
        return nil
    end
    return age
end

-- the items of the bags while a choice is made (each set that has them asks: read once), nil between
local bags_now
-- the goods only in the bank among the bags' set at most (an estimate: a few hundred there would keep
-- the rounds from the rest), the most worth first, and after everything else that is due (oldest_off)
local MOST_BANK = 20

-- (an empty list kept, never written to: active_set without pieces makes no table)
local NO_KEYS = {}
-- (any: a gear piece too, the gear list's rows in view: active_set)
local function put(list, seen, key, any)
    if key and not seen[key] and (any or plain_id(key)) then
        seen[key] = true
        list[#list + 1] = key
    end
end

-- The items of a set, in its order, added to list (each once: seen):
--   deals     those whose listings the round's list spoke against (shown wrongly), the round's
--             candidates, the deals, the deals followed (read before, or a full scan's)
--   bags      the items of the bags, then MOST_BANK of the goods only in the bank (Bank.lua)
--   auctions  the player's auctions that are up (whether another undercuts one: Auctions.lua)
--   watch     the watch list
-- (the recipes in view and the start page's tips are the window's rows alone: ns.window_items)
local function set_of(name, list, seen)
    if name == 'deals' then
        local deals = ns.deals(ns.budget())
        for _, deal in ipairs(deals) do
            if changed[deal.key] then
                put(list, seen, deal.key)
            end
        end
        for _, candidate in ipairs(candidates) do
            put(list, seen, candidate.key)
        end
        for _, deal in ipairs(deals) do
            follow(deal)
            put(list, seen, deal.key)
        end
        -- (the gear list's deals of plain items too, in the same set: they take the same slots; its keys
        -- with bonus IDs only as rows in view, active_set: put leaves them out here)
        for _, deal in ipairs(ns.gear_deals and (ns.gear_deals(ns.budget())) or {}) do
            put(list, seen, deal.key)
        end
        for key in pairs(followed) do
            put(list, seen, key)
        end
    elseif name == 'bags' then
        -- (the bags read once a choice: bags_now; the bank's goods remembered after them, as the Sell
        -- tab lists them (Bank.lua): MOST_BANK of those only in the bank at most, the most worth first
        -- (their units at the price known of them), marked in bags_now.bank: they weigh less, oldest_off)
        if not bags_now then
            local banked = {}
            bags_now = {bank = {}}
            for _, item in ipairs((ns.held_items())) do
                if item.count > 0 then
                    bags_now[#bags_now + 1] = item.key
                else
                    local reading, e = ns.live(item.key), ns.price(item.key)
                    local price = reading and reading.tiers[1] and reading.tiers[1][1] or e and e.market or 0
                    banked[#banked + 1] = {key = item.key, worth = item.bank * price}
                end
            end
            sort(banked, function(a, b)
                if a.worth ~= b.worth then
                    return a.worth > b.worth
                end
                return a.key < b.key
            end)
            for i = 1, min(#banked, MOST_BANK) do
                bags_now[#bags_now + 1], bags_now.bank[banked[i].key] = banked[i].key, true
            end
        end
        for _, key in ipairs(bags_now) do
            put(list, seen, key)
        end
    elseif name == 'auctions' then
        for _, key in ipairs(ns.auction_keys and ns.auction_keys() or {}) do
            put(list, seen, key)
        end
    elseif name == 'watch' then
        for _, key in ipairs(type(NyoTradesDB) == 'table' and type(NyoTradesDB.watch) == 'table' and NyoTradesDB.watch or {}) do
            put(list, seen, key)
        end
    end
    return list
end

local function tab()
    return ns.window_view and ns.window_view() or 'deals'
end

-- The set of the tab shown: its rows' items as shown, those in view first (Window\Frame.lua), then the
-- rest of its set; the search, the results and the companion's tab have none (the search reads what
-- is chosen itself, the others show no listings). Second value: [key] = true of them; third: how many
-- of the first are the rows in view. The gear list's rows in view with bonus IDs are among them while
-- the rounds read those (Pieces.lua, ns.pieces_on); its rows out of view never are. The pieces the list
-- wants read to fill its rows in view (ns.window_gear_wanted) count as rows in view, after them.
local function active_set(view)
    local list, seen = {}, {}
    local rows, in_view = {}, 0
    if ns.window_items then
        rows, in_view = ns.window_items()
    end
    local pieces = ns.pieces_on and ns.pieces_on()
    for i = 1, min(in_view or 0, #rows) do
        put(list, seen, rows[i], pieces)
    end
    for _, key in ipairs(pieces and ns.window_gear_wanted and ns.window_gear_wanted() or NO_KEYS) do
        put(list, seen, key, true)
    end
    local visible = #list
    for i = (in_view or 0) + 1, #rows do
        put(list, seen, rows[i])
    end
    set_of(view, list, seen)
    active_list, active_view = list, view
    return list, seen, visible
end

-- the sets of the other tabs, in this order among readings of the same age
local BACKGROUND = {'auctions', 'watch', 'deals', 'bags'}

-- Of the items the other tabs show (not in the tab's set: seen), the one most overdue: whose reading
-- is the oldest against its set's REFRESH age (twice it: two REFRESH ages old), and at least that old;
-- one never read (or spoken against by the round's list) counts as NEVER times it, so that it does not
-- keep the others waiting for ever; the player's auctions past their REFRESH age before all others (an
-- undercut is said in time). nil when none is due. Second value: how many items they have.
local NEVER = 2
local function oldest_off(now, seen)
    local best, best_score, all = nil, nil, 0
    local list, had = {}, {}
    for _, name in ipairs(BACKGROUND) do
        local from = #list
        set_of(name, list, had)
        local refresh = REFRESH[name]
        for i = from + 1, #list do
            local key = list[i]
            if not seen[key] then
                all = all + 1
                local age = age_of(key, now)
                if age and age >= refresh then
                    -- (a good only in the bank after every other that is due: Bank.lua)
                    local score = (age == HUGE and NEVER or age / refresh) + (name == 'auctions' and 1000 or 0)
                        - (name == 'bags' and bags_now and bags_now.bank[key] and 1000 or 0)
                    -- (the first of the most overdue: the sets' order decides among equals)
                    if not best or score > best_score then
                        best, best_score = key, score
                    end
                end
            end
        end
    end
    return best, all
end

-- The item chosen on a tab whose side the search does not read, when it is to be read now: its
-- reading older than SELECT_FRESH, and the search neither asking for it nor having read it since.
local function selected_due(now)
    local key = ns.window_selected and ns.window_selected()
    if not key then
        return
    end
    local focused, reading = ns.search_focused and ns.search_focused(), ns.search_reading and ns.search_reading()
    if focused and focused.key == key and (ns.search_busy and ns.search_busy() or reading and now - reading.at < SELECT_FRESH) then
        return
    end
    local age = age_of(key, now)
    if age and age >= SELECT_FRESH then
        return key
    end
end

-- The next item to read of the round, or nil when it is through: every BACK_EVERY-th read the most
-- overdue of the other tabs' (oldest_off), else of the tab's set that is due the first of the rows in
-- view, else the one whose reading is the oldest that is still live (closest to losing it: a set
-- larger than the reads can keep live keeps as many of its rows live as they can, not each in turn
-- for a while), else the first without a reading, in the order shown; else the most overdue of the
-- other tabs'. A round reads no more items than all sets had when it began: sized, the second value
-- is how many that is. Of the gear pieces in view (Pieces.lua) the first without a reading, top down,
-- as a row in view; else, after the rows in view, the one read longest ago, once older than
-- REFRESH.pieces.
local function choose(now, sized)
    local view = tab()
    bags_now = nil
    local list, seen, visible = active_set(view)
    local refresh = REFRESH[view] or REFRESH.deals
    local beat = owed or slots % BACK_EVERY == BACK_EVERY - 1
    owed = false
    local off, all
    if beat or sized then
        off, all = oldest_off(now, seen)
    end
    local size = all and #list + all
    if beat and off then
        return off, size
    end
    local live_one, live_age, unread, piece, piece_age
    for i, key in ipairs(list) do
        if piece and i > visible then
            return piece, size
        end
        local age = age_of(key, now)
        local plain = plain_id(key)
        if age and age >= (plain and refresh or REFRESH.pieces) then
            if i <= visible and (plain or age == HUGE) then
                return key, size
            elseif not plain then
                if not piece or age > piece_age then
                    piece, piece_age = key, age
                end
            elseif age == HUGE then
                unread = unread or key
            elseif not live_one or age > live_age then
                live_one, live_age = key, age
            end
        end
    end
    if piece or live_one or unread then
        return piece or live_one or unread, size
    end
    if not all then
        off, all = oldest_off(now, seen)
    end
    return off, #list + all
end

-- the deals at the top of the list that have no reading, as they are shown
local function unread_deals()
    local list, now = {}, GetTime()
    for _, deal in ipairs(ns.deals(ns.budget())) do
        local id = tonumber(strmatch(deal.key, '^%d+$'))
        if id and not ns.live(deal.key) and (empty_until[deal.key] or 0) <= now then
            follow(deal)
            list[#list + 1] = {key = deal.key, id = id}
            if #list >= MOST_FIRST then
                break
            end
        end
    end
    return list
end

-- a call of this file's own to the auction house (ours: the hooks pass it over), and ours false again
-- whatever comes of it (an error is raised after)
local function as_ours(f, ...)
    ours = true
    local ok, err = pcall(f, ...)
    ours = false
    if not ok then
        error(err, 0)
    end
end

local SORTS
local function send()
    SORTS = SORTS or {{sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false}}
    sent_at = GetTime()
    current.again = nil
    as_ours(C_AuctionHouse.SendSearchQuery, C_AuctionHouse.MakeItemKey(current.id), SORTS, true)
end

local function more(request, of)
    as_ours(request, of)
end

-- A gear piece's query (Pieces.lua), sent once the rounds' gate lets it: a slot of the rounds' like any
-- read. Where it takes the slot that was another tab's, the next choice is theirs (owed).
function ns.live_piece_send(f, ...)
    owed = owed or slots % BACK_EVERY == BACK_EVERY - 1
    slots, round_sent = slots + 1, round_sent + 1
    as_ours(f, ...)
    if round_sent == 1 then
        redraw() -- (the window says a round is under way)
    end
end
-- a piece read: the window drawn anew as after any read of the rounds (keep); at once where the gear list
-- waits for it to fill a row (Window\Rows.lua)
function ns.live_piece_read(key)
    if slots % REDRAW_EVERY == 0 or key and ns.window_gear_waits and ns.window_gear_waits(key) then
        redraw()
    end
end
-- Whether another has asked for the next part of the rounds' own browse (heard): true once, and that part
-- is then not asked for again (Pieces.lua's next part of a piece's browse, browse_step's of the list)
function ns.live_more_asked()
    local asked = more_asked ~= nil and GetTime() - more_asked < BROWSE_TIMEOUT
    more_asked = nil
    if asked then
        trace('call', 'more-adopted')
    end
    return asked
end
-- the next part another asked for is no longer the rounds' to wait for: their browse is over, given up or
-- its request dropped (Pieces.lua, and below)
function ns.live_more_drop()
    more_asked, more_early = nil, nil
end
-- A part of the rounds' browse has come and more of it is due (below, Pieces.lua): another's request
-- heard the same moment, before this file took the part, is one for the next part.
function ns.live_more_part()
    more_asked = nil
    if more_early and GetTime() - more_early < SAME_MOMENT then
        more_asked = more_early
        trace('call', 'more-by-other')
    end
    more_early = nil
end
-- whether the rounds may browse now: not within HOLD seconds of another's browse (that list may be the player's)
function ns.live_browse_free(now)
    return now >= browse_until
end
-- the item the rounds read right now ({key, piece = true, ...} for a gear piece), nil when none
function ns.live_piece_current()
    return current
end

-- whether one of Blizzard's pages that live on the search results is open
local PAGES = {'CommoditiesBuyFrame', 'ItemBuyFrame', 'CommoditiesSellFrame', 'ItemSellFrame'}
local function page_open()
    local house = AuctionHouseFrame
    if type(house) ~= 'table' then
        return false
    end
    for _, name in ipairs(PAGES) do
        local page = house[name]
        if type(page) == 'table' and page.IsVisible and page:IsVisible() then
            return true
        end
    end
    return false
end
-- (a post of the addon's own under way, the game's question about it among it, or an auction being
-- taken down: Sell.lua, Auctions.lua. Held HOLD seconds at most for it: the game's question waits for
-- the player, and nothing must hang for ever)
local own_since
local function own_pending(now)
    if ns.posting and ns.posting() or ns.post_held and ns.post_held() or ns.auction_cancels and ns.auction_cancels() then
        own_since = own_since or now
        return now - own_since < HOLD
    end
    own_since = nil
    return false
end
local function player_busy()
    -- (our own search and its buying too: Search.lua)
    return ns.search_busy and ns.search_busy() or page_open() or own_pending(GetTime())
end

-- how many others sell a row's units (0 when the game does not say), as Trade Prince counts them (util/info.lua)
local function sellers_of(row, mine)
    local n = row.totalNumberOfOwners or type(row.owners) == 'table' and #row.owners or 0
    return max(0, n - (mine and 1 or 0))
end
ns.sellers_of = sellers_of

-- a reading kept: units by their unit price, and how many sell at each ({price, units, sellers})
local function keep(at_price, sellers)
    local tiers, units = {}, 0
    for price, count in pairs(at_price) do
        tiers[#tiers + 1] = {price, count, sellers and sellers[price] or 0}
        units = units + count
    end
    sort(tiers, function(a, b) return a[1] < b[1] end)
    live[current.key] = {at = GetTime(), tiers = tiers, units = units}
    version = version + 1
    expire_later(live[current.key].at)
    -- (an item of the snipe list read whole: a hit, or one gone; Snipes.lua. What the client held, only
    -- when asked for after the last answer was taken: held_ok)
    if held_ok(current.key) then
        snipe_reading(current.key, live[current.key])
    end
    answered[current.key] = GetTime()
    -- (what the round's list spoke against is read now)
    changed[current.key] = nil
    current = nil
    if slots % REDRAW_EVERY == 0 then
        redraw()
    end
end

local function read_commodity(id)
    local at_price, sellers = {}, {}
    for i = 1, C_AuctionHouse.GetNumCommoditySearchResults(id) or 0 do
        local row = C_AuctionHouse.GetCommoditySearchResultInfo(id, i)
        local price = row and row.unitPrice
        local count = row and (row.quantity or 0) - (row.numOwnerItems or 0)
        if price and price > 0 and count > 0 then
            at_price[price] = (at_price[price] or 0) + count
            sellers[price] = (sellers[price] or 0) + sellers_of(row, (row.numOwnerItems or 0) > 0)
        end
    end
    keep(at_price, sellers)
end

-- Other items come an auction a row. A row counts when its link is the item asked for: gear of the
-- same ID with an ending the data has prices under is another item. No row at all says nothing (the
-- key may not be one the game lists the item under): then nothing is kept, and the data stands.
local function read_item(item_key)
    local at_price, sellers, rows = {}, {}, C_AuctionHouse.GetNumItemSearchResults(item_key) or 0
    for i = 1, rows do
        local row = C_AuctionHouse.GetItemSearchResultInfo(item_key, i)
        if row and (row.buyoutAmount or 0) > 0 and not row.containsOwnerItem then
            local row_key = type(row.itemLink) == 'string' and ns.link_key(row.itemLink) or nil
            if not row_key or row_key == current.key or not ns.price(row_key) then
                -- (a row is a bucket of `quantity` like auctions; its buyout is of one: Trade Prince, util/info.lua)
                local price = row.buyoutAmount
                at_price[price] = (at_price[price] or 0) + max(1, row.quantity or 1)
                sellers[price] = (sellers[price] or 0) + max(1, sellers_of(row))
            end
        end
    end
    if rows == 0 then
        -- (a snipe's item while listening: asked again soon, and its hit, if any, is gone: Snipes.lua)
        local snipe = ns.snipe_listening and ns.snipe_listening() and ns.snipe_limit and ns.snipe_limit(current.key)
        empty_until[current.key], changed[current.key] = GetTime() + (snipe and SNIPE_EMPTY or EMPTY_SECONDS), nil
        if snipe and held_ok(current.key) then
            snipe_reading(current.key, {at = GetTime(), tiers = {}, units = 0})
        end
        answered[current.key] = GetTime()
        current = nil
    else
        keep(at_price, sellers)
    end
end

-- results the client holds without having said so; true when there were any
local function read_held()
    held = true
    local ok, read = pcall(function()
        return read_held_now()
    end)
    held = false
    if not ok then
        error(read, 0)
    end
    return read
end
function read_held_now()
    local id = current.id
    if (C_AuctionHouse.GetNumCommoditySearchResults(id) or 0) > 0 and C_AuctionHouse.HasFullCommoditySearchResults(id) then
        read_commodity(id)
        return true
    end
    local item_key = C_AuctionHouse.MakeItemKey(id)
    if C_AuctionHouse.HasSearchResults(item_key) and C_AuctionHouse.HasFullItemSearchResults(item_key) then
        read_item(item_key)
        return true
    end
    return false
end

-- whether a round leafs through the house: the deals are shown, there is something to hold prices
-- against or to learn prices from (without the fetcher's data and TradeSkillMaster the addon keeps
-- what it sees, Prices.lua, ns.history_sample), and the player has not turned it off
local function scan_wanted()
    -- (not while listening to the snipes: their items alone are read, Snipes.lua)
    return C_AuctionHouse.SendBrowseQuery ~= nil and C_AuctionHouse.GetBrowseResults ~= nil
        and not (ns.snipe_listening and ns.snipe_listening())
        and not (type(NyoTradesDB) == 'table' and NyoTradesDB.rounds == false)
        and ns.window_view ~= nil and ns.window_view() == 'deals'
end

local BROWSE
local function browse_step(now, ready)
    local b = browsing
    if b.unsent and b.more and ns.live_more_asked() then
        -- (another has asked for this next part already: it comes as the list's own, not asked again)
        b.unsent, b.sent_at = false, now
    elseif b.unsent then
        -- (not while the answer of a gear piece's browse may still come, a read under way or given up:
        -- it would be taken for this list, Pieces.lua)
        if (ready or now - b.asked >= THROTTLE_PATIENCE) and not ns.piece_browse_out() then
            b.unsent, b.sent_at = false, now
            trace('list', b.more and 'ask-more' or 'ask', b.parts or 0)
            if b.more then
                as_ours(C_AuctionHouse.RequestMoreBrowseResults)
            else
                local order = Enum.AuctionHouseSortOrder
                BROWSE = BROWSE or {searchString = '', sorts = {{sortOrder = order.Price, reverseSort = false}, {sortOrder = order.Name, reverseSort = false}},
                    filters = {}, itemClassFilters = {}, minLevel = 0, maxLevel = 0}
                -- (the list the client holds is the round's now, not the search's: Search.lua)
                if ns.search_lost then
                    ns.search_lost()
                end
                as_ours(C_AuctionHouse.SendBrowseQuery, BROWSE)
            end
        end
    elseif now - b.sent_at >= BROWSE_TIMEOUT then
        -- (no list this round: the data's deals are read as ever)
        browsing, scanned, candidates, more_asked = nil, true, {}, nil
        trace('list', 'timeout')
    end
end

-- the game's item keys of gear with an ending, by "id.ending", as the round's list of the house gave
-- them: a list each, one key per item level (an ending may be listed on several levels)
local ending_keys = {}
local function learn(ending, item_key)
    local list = ending_keys[ending]
    if not list then
        list = {}
        ending_keys[ending] = list
    end
    for i, known in ipairs(list) do
        if (known.itemLevel or 0) == (item_key.itemLevel or 0) then
            list[i] = item_key
            return
        end
    end
    list[#list + 1] = item_key
end
-- the game's key of an ending where only one is known (one level); second value: how many are known
function ns.live_ending_key(ending)
    local list = ending_keys[ending]
    return list and #list == 1 and list[1] or nil, list and #list or 0
end

-- the game's keys of the endings of an item ID the list gave, as a list (a gear deal is found among
-- them by its name or its ending: Search.lua); and one learned by a browse of the search
function ns.live_ending_keys(id)
    local list = {}
    for _, keys in pairs(ending_keys) do
        for _, item_key in ipairs(keys) do
            if item_key.itemID == id then
                list[#list + 1] = item_key
            end
        end
    end
    return list
end
ns.live_ending_learn = learn

-- A part of the list looked through: plain items whose lowest price is clearly under their usual
-- price (the data's market while there are too few days for one). At its end the cheapest against
-- that price are the round's candidates.
local function judge_step()
    local j = judging
    local rows = j.rows
    for i = j.at, min(#rows, j.at + CHUNK - 1) do
        local row = rows[i]
        local item_key, price = row.itemKey, row.minPrice
        if item_key and item_key.itemID and (item_key.itemSuffix or 0) ~= 0 and (row.totalQuantity or 0) > 0 then
            -- (gear with an ending listed now: not gone, under the key its prices are under where that
            -- is known (Search.lua learns them), its own name (Auctions.lua) and its plain item's; where
            -- the key is not known, no key of its item is taken as gone)
            local ending = item_key.itemID .. '.' .. item_key.itemSuffix
            local known = type(NyoTradesDB) == 'table' and type(NyoTradesDB.endings) == 'table' and NyoTradesDB.endings[ending]
            -- (the game's key of that ending as the list gives it: a gear deal chosen is read by it, Gear.lua)
            learn(ending, item_key)
            if scan_at then
                relisted[ending], relisted[tostring(item_key.itemID)] = true, true
                if type(known) == 'string' then
                    relisted[known] = true
                else
                    relisted_ids[item_key.itemID] = true
                end
            end
        end
        -- (gear without a price in this game: left as a pet is; Prices.lua, ns.unpriced_gear)
        if item_key and item_key.itemID and (item_key.itemSuffix or 0) == 0 and (item_key.battlePetSpeciesID or 0) == 0
            and price and price > 0 and (row.totalQuantity or 0) > 0 and (GEAR or not ns.unpriced_gear(item_key.itemID)) then
            local key = tostring(item_key.itemID)
            -- (of the items read before: the lowest price and how many are listed, over all their rows)
            if live[key] then
                local now_listed = j.listed[key]
                if now_listed then
                    now_listed[1], now_listed[2] = min(now_listed[1], price), now_listed[2] + row.totalQuantity
                else
                    j.listed[key] = {price, row.totalQuantity}
                end
            elseif scan_at then
                -- (listed now, which the last full scan did not see: no longer read as gone, ns.live)
                relisted[key] = true
            end
            -- (when a look is due to be kept: the item's lowest price and how many are listed)
            if j.seen then
                local look = j.seen[key]
                if look then
                    look[1], look[2] = min(look[1], price), look[2] + row.totalQuantity
                else
                    j.seen[key] = {price, row.totalQuantity}
                end
            end
            -- (cheap by the rounds' rule: cheap_ratio)
            local ratio = cheap_ratio(key, item_key.itemID, price)
            if ratio then
                -- (an item may come in several rows, by its level: once, by its cheapest)
                local had = j.by_key[key]
                if not had then
                    had = {key = key, id = item_key.itemID, ratio = ratio}
                    j.by_key[key], j.list[#j.list + 1] = had, had
                elseif ratio < had.ratio then
                    had.ratio = ratio
                end
            end
        end
    end
    j.at = j.at + CHUNK
    if j.at > #rows then
        if j.seen then
            ns.history_sample(j.seen)
        end
        sort(j.list, by_ratio)
        candidates = {}
        for i = 1, min(#j.list, MOST_OPEN) do
            local candidate = j.list[i]
            candidates[i] = candidate
            if not found[candidate.key] then
                found[candidate.key] = true
                found_list[#found_list + 1] = candidate
                found_version = found_version + 1
            end
        end
        -- the readings held against the list: borne out, or to be read again
        confirmed, changed = {}, {}
        local now = GetTime()
        for key, reading in pairs(live) do
            local now_listed, first = j.listed[key], reading.tiers[1]
            if now_listed and first and first[1] == now_listed[1] and reading.units == now_listed[2] then
                confirmed[key] = true
                -- (a full scan's reading keeps its own time, as long as that is longer)
                if not reading.scan or now + LIVE_SECONDS > reading.at + SCAN_SECONDS then
                    reading.at, reading.scan, reading.partial = now, nil, nil
                end
            else
                changed[key] = true
            end
        end
        version = version + 1
        judging, scanned = nil, true
        trace('list', 'done', #rows)
        redraw()
    end
end

judge_step = ns.timed('list', judge_step)

local tick
local function arm(seconds)
    if not armed then
        armed = true
        C_Timer.After(seconds or TICK, tick)
    end
end

-- the round is over: the next one after a pause
local function round_over(now)
    scanned, primed, priming = false, false, nil
    round_sent, round_size = 0, nil
    -- (what the round's list said of the readings was said of this round)
    confirmed, changed = {}, {}
    -- (and what a full scan held that nothing holds now is let go: forget_scans)
    forget_scans()
    -- (the deals followed for the session grow with every deal read: past FOLLOW_MOST, those that are
    -- no deal now and have no reading any more are let go; one that is a deal again is followed again)
    local n = 0
    for _ in pairs(followed) do
        n = n + 1
    end
    if n > FOLLOW_MOST then
        local dealt = {}
        for _, deal in ipairs((ns.deals(nil))) do
            dealt[deal.key] = true
        end
        for key, from in pairs(followed) do
            if from == true and not dealt[key] and not ns.live(key) then
                followed[key] = nil
            end
        end
    end
    rest_until = now + ROUND_PAUSE
    redraw()
end

-- the item chosen to be read while the throttle was shut (THROTTLE_PATIENCE): not chosen anew a step
local pending
-- the throttle said as what the reads wait for once it has been shut this long for a read chosen: its
-- usual gap after each query (half a second or so) is no waiting worth a word
local SERVER_SAID = 2

-- Why the rounds wait, for the window's foot: 'other' (another uses the auction house: an addon, or
-- the player in the game's own window) with the seconds left (none while the throttle is waited for:
-- nobody knows how long), or 'page' (one of Blizzard's buy or sell pages is open); while the gear list's
-- pieces are read (Pieces.lua) also 'search' (the addon's own search asks) and 'server' (the game's
-- throttle is waited for, a read chosen); nil when nothing of that holds them.
local function waits(now)
    if query_wait then
        return 'other'
    elseif now < foreign_until then
        return 'other', foreign_until - now
    elseif page_open() then
        return 'page'
    elseif not (ns.pieces_on and ns.pieces_on()) then
        return
    elseif ns.search_busy and ns.search_busy() then
        return 'search'
    elseif pending and blocked_since and now - blocked_since >= SERVER_SAID
        or current and current.piece and current.blocked and now - current.blocked >= SERVER_SAID then
        return 'server'
    end
end

-- The foot told why the rounds wait (waits), drawn anew once a second while they do (it counts the
-- seconds down) and once when they wait no more; held: the step holds now (traced, ReadTrace.lua)
local function say_wait(now, held)
    local why = waits(now)
    if why and now - wait_drawn >= 1 then
        wait_said, wait_drawn = true, now
        if ns.window_status then
            ns.window_status()
        end
    elseif not why and wait_said then
        wait_said = false
        if ns.window_status then
            ns.window_status()
        end
    end
    if ns.read_trace then
        trace('hold', held and (query_wait and 'other-query' or now < foreign_until and 'other' or now < hold_until and 'own-action'
            or ns.search_busy and ns.search_busy() and 'search' or page_open() and 'page' or 'own-post')
            or why == 'server' and 'throttle' or 'free')
    end
end

-- While listening to the snipes (Snipes.lua): the next of their items, the one read longest ago (one
-- never read first); as age_of leaves out what is not to be asked now (left alone after no answer or
-- no row, asked right now), but a full scan's reading does not hold it back: a snipe wants what is
-- listed this moment. nil when none is to be asked now.
local snipe_asked = {}
local function snipe_next(now)
    local best, best_age
    for _, key in ipairs(ns.snipe_keys and ns.snipe_keys() or {}) do
        if plain_id(key) and (empty_until[key] or 0) <= now and now - (unanswered[key] or -HUGE) >= NO_ANSWER
            and not (current and current.key == key) and now - (snipe_asked[key] or -HUGE) >= SNIPE_GAP then
            local reading = live[key]
            local age = reading and not reading.scan and now - reading.at or HUGE
            if not best or age > best_age then
                best, best_age = key, age
            end
        end
    end
    if best then
        snipe_asked[best] = now
    end
    return best
end

-- Listening was turned on or off (Snipes.lua): the round begins anew, what its list of the house said
-- of the readings forgotten (an item borne out by it would be passed over), nothing of it waited for.
function ns.live_listening_changed()
    browsing, judging, scanned, candidates = nil, nil, false, {}
    ns.live_more_drop()
    confirmed, changed = {}, {}
    primed, priming, round_sent, round_size, rest_until = false, nil, 0, nil, 0
    -- (a gear piece under way ends: nothing more of it is sent; an answer of its browse still to come is
    -- nobody's, Pieces.lua)
    if current and current.piece then
        ns.piece_dropped(current)
        current = nil
    end
    redraw()
end

-- While the gear list's rows are read (Pieces.lua, ns.pieces_on): the first row in view that waits for
-- its first reading, top down, to be read in the very next slot, whatever is known of its key (by it,
-- one query; else a browse by its name first: Pieces.lua); nil when none waits (left alone, read as not
-- listed and the chosen row the search reads do not: age_of). The round's list of the house waits for it.
-- (a row the rounds have tried since its last reading, whatever came of it, waits no more: it is read
-- as any row in view, after the round's list, choose; so a house that does not answer does not keep the
-- list back for ever: Pieces.lua, ns.piece_untried)
local function piece_first(now)
    for _, key in ipairs(ns.pieces_in_view()) do
        if age_of(key, now) == HUGE and ns.piece_untried(key) then
            trace('first', 'waiting')
            return key
        end
    end
    trace('first', 'none')
end

-- Whether the round's list of the house waits for the gear list's pieces (Window\Rows.lua): while one
-- the list wants read to fill its rows in view has no outcome yet (Pieces.lua, ns.pieces_wanted_open),
-- LIST_WAIT seconds at the longest from when that waiting began, counted by the clock (another's call
-- holding the rounds meanwhile stretches nothing), then the list goes out with pieces still open. An
-- estimate: a piece takes a browse and a read of a second or so each, some fifteen of them fill a view;
-- the list is what finds the bargains of the mass goods and teaches the pieces' keys.
local LIST_WAIT = 90
local list_wait_since
local function list_waits(now, pieces)
    if not (pieces and ns.pieces_wanted_open and ns.pieces_wanted_open()) then
        list_wait_since = nil
        return false
    end
    list_wait_since = list_wait_since or now
    if now - list_wait_since < LIST_WAIT then
        trace('list', 'waits')
        return true
    end
    list_wait_since = nil
    trace('list', 'wait-over')
    return false
end

-- Whether the round's list of the house stays the rounds' through a hold (step): only where the addon's
-- own search alone holds the round (no other's call, no action, none of Blizzard's pages, no post of
-- ours), no part of the list is out (a dropped request or an answer could be the search's or ours), and
-- not longer than LIST_KEPT seconds since the list began (an estimate: the house a minute or two later
-- is another; the list is then asked for anew). A list being judged works on what it took: kept too.
local LIST_KEPT = 120
local function list_kept(now)
    return not (query_wait or now < hold_until or page_open() or own_pending(now))
        and not (browsing and (not browsing.unsent or now - browsing.began >= LIST_KEPT))
end

-- one step of a round; returns the seconds until the next (nil: TICK)
local function step()
    local now = GetTime()
    if query_wait then
        -- (another's query: held until the throttle is ready again and QUERY_GAP more; HOLD at the longest)
        if C_AuctionHouse.IsThrottledMessageSystemReady() then
            hold_until, foreign_until, query_wait = max(hold_until, now + QUERY_GAP), max(foreign_until, now + QUERY_GAP), nil
        elseif now - query_wait >= HOLD then
            query_wait = nil
        end
    end
    if query_wait or now < hold_until or player_busy() then
        -- (what was asked for stays asked for: its answer is taken when it comes, as it is of its item
        -- alone; when it went to another's search instead, it is asked for again after TIMEOUT, as any
        -- read without an answer)
        -- (a list on its way, or being judged, is the player's now: asked for anew afterwards. Not where
        -- the addon's own search alone holds the round, no part of the list out, list_kept: a query of an
        -- item's key leaves the list of the house as it is (as Blizzard's own list stays beside an item's
        -- page), its next part asked for afterwards, one being judged judged on; a browse or purchase of
        -- the search's takes it all the same, heard)
        if not list_kept(now) then
            if browsing or judging then
                trace('list', 'dropped-hold')
                ns.live_more_drop()
            end
            browsing, judging = nil, nil
        elseif browsing then
            -- (the throttle's patience for its next part counted from the hold's end)
            browsing.asked = now
        end
        -- (the window's foot says why, the seconds counted down)
        say_wait(now, true)
        return
    end
    say_wait(now, false)
    local ready = C_AuctionHouse.IsThrottledMessageSystemReady()
    if (browsing or judging) and not scan_wanted() then
        -- (turned off, or another tab shown, while the list came)
        browsing, judging, scanned, candidates = nil, nil, true, {}
        ns.live_more_drop()
    end
    if browsing then
        return browse_step(now, ready)
    elseif judging then
        return judge_step()
    end
    local pieces = ns.pieces_on and ns.pieces_on()
    if current and current.piece and not pieces then
        -- (the gear list's rows no longer read: another tab or list, the rounds off, the snipes listened
        -- to, a full scan: the piece's read ends at once, nothing more of it sent, not said as failed;
        -- an answer of its browse still to come is nobody's: Pieces.lua)
        ns.piece_dropped(current)
        current = nil
    elseif current and current.piece then
        -- (a gear piece: its read goes on, each query it sends a slot: Pieces.lua)
        if ns.piece_step(current, now, ready) then
            current = nil
        end
    elseif current then
        if now - sent_at >= CACHED_AFTER and read_held() then
            -- (read)
        elseif current.again or now - sent_at >= TIMEOUT then
            if tries >= TRIES then
                -- (no answer: left until the next round)
                unanswered[current.key], current = now, nil
            elseif ready then
                tries = tries + 1
                send()
            end
        end
    end
    if current then
        return
    end
    -- (chosen while the throttle was shut: still to be read unless read meanwhile)
    local key = pending and age_of(pending, now) and pending or nil
    pending = nil
    -- the item chosen on a tab the search does not read first, even in the pause between rounds
    key = key or selected_due(now)
    -- (listening to the snipes: then their items in turn, nothing else; no pause, no list of the house,
    -- no other tab's items: Snipes.lua)
    if not key and ns.snipe_listening and ns.snipe_listening() then
        key = snipe_next(now)
        if not key then
            return
        end
    end
    -- (the gear list's rows read: a row in view without a reading first, whatever is known of its key,
    -- before the list of the house and even in the pause between rounds. The slot that is another tab's
    -- goes to its most overdue item where there is one: choose; else to such a row as well. A piece whose
    -- key is not known only so while it waits for the rounds' first try at it (piece_first): one due only
    -- to be read again, or tried already, holds nothing back. With the throttle shut it is chosen all the
    -- same and waited for as every read is, pending: the list of the house does not go out before it)
    if not key and pieces then
        if owed or slots % BACK_EVERY == BACK_EVERY - 1 then
            key = choose(now)
            if key and not plain_id(key) and not ns.piece_known(key) and not (age_of(key, now) == HUGE and ns.piece_untried(key)) then
                key = nil
            end
        end
        key = key or piece_first(now)
    end
    if not key then
        if now < rest_until then
            return
        end
        if not scanned and scan_wanted() then
            -- (before the list of the house: the deals at the top that have no reading. Not while the
            -- gear list's rows are read: then the rows in view without a reading before the list (above),
            -- and the mass deals after those rows, in the tab's set: choose)
            if not primed and not pieces then
                priming, prime_at, primed = unread_deals(), 0, true
            end
            while priming and not key and prime_at < #priming do
                prime_at = prime_at + 1
                local deal = priming[prime_at].key
                key = age_of(deal, now) == HUGE and deal or nil
            end
            if not key then
                priming = nil
                if now < browse_until then
                    -- (another has leafed through the house just now: that list may be the player's)
                    scanned, candidates = true, {}
                elseif not list_waits(now, pieces) then
                    -- (not while a piece the gear list wants read has no outcome yet, LIST_WAIT at most:
                    -- then the round goes on without it for now, choose)
                    browsing = {unsent = true, asked = now, began = now}
                    trace('list', 'start')
                    redraw() -- (the window says the house is being read)
                    return
                end
            end
        elseif not scanned then
            candidates = {} -- (no leafing through the house: nothing of an earlier round's either)
        end
    end
    if not key then
        local size
        key, size = choose(now, round_size == nil)
        round_size = round_size or size + round_sent
        -- (a gear piece in view is read whatever the round's size: the gear list chosen in a round does
        -- not wait for its end)
        if not key or round_sent >= round_size and plain_id(key) then
            round_over(now)
            return
        end
    end
    if not ready then
        blocked_since = blocked_since or now
        if now - blocked_since < THROTTLE_PATIENCE then
            pending = key
            return
        end
    end
    blocked_since = nil
    if not plain_id(key) then
        -- (a gear piece: Pieces.lua finds it where its key is not known, and counts each query it sends)
        current = ns.piece_begin(key, now)
        return
    end
    slots, round_sent = slots + 1, round_sent + 1
    current, tries = {key = key, id = plain_id(key), asked = GetTime()}, 1
    send()
    if round_sent == 1 then
        redraw() -- (the window says a round is under way)
    end
end

-- How far the readings of the tab shown are: how many of its set's items have a reading now (the
-- live mark), of how many; third value true while the whole house is leafed through; then why the
-- rounds wait ('other', 'page', and while the gear list's pieces are read 'search', 'server': waits)
-- and the seconds left. Nothing while none are read (the auction house or the window closed).
function ns.live_round()
    if not (open and shown) then
        return
    end
    local now = GetTime()
    local why, left = waits(now)
    if browsing or judging then
        return 0, 0, true, why, left
    end
    local view = tab()
    if active_view ~= view or not active_list then
        bags_now = nil
        active_set(view)
    end
    local n = 0
    for _, key in ipairs(active_list) do
        if ns.live(key) then
            n = n + 1
        end
    end
    return n, #active_list, nil, why, left
end

step = ns.timed('round', step)

-- (an error in a step must not end the rounds: it is shown as any error is, and the next step comes)
function tick()
    armed = false
    if not (open and shown) then
        current = nil
        return
    end
    local ok, result = pcall(step)
    if not ok then
        -- (a gear piece under way, or begun in that step, is left alone as after a read without an
        -- answer: not begun again at the next step, Pieces.lua)
        ns.piece_error()
        if current and current.piece then
            ns.piece_dropped(current)
        end
        current, browsing, judging, scanned = nil, nil, nil, true
        ns.live_more_drop()
        if geterrorhandler then
            geterrorhandler()(result)
        end
    end
    arm(ok and result or nil)
end

local EVENTS = {'COMMODITY_SEARCH_RESULTS_UPDATED', 'COMMODITY_SEARCH_RESULTS_ADDED', 'ITEM_SEARCH_RESULTS_UPDATED',
    'ITEM_SEARCH_RESULTS_ADDED', 'AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED', 'AUCTION_HOUSE_BROWSE_RESULTS_UPDATED',
    'AUCTION_HOUSE_BROWSE_RESULTS_ADDED', 'AUCTION_HOUSE_BROWSE_FAILURE'}

local function wake()
    if open and shown then
        for _, event in ipairs(EVENTS) do
            frame:RegisterEvent(event)
        end
        arm()
    else
        for _, event in ipairs(EVENTS) do
            frame:UnregisterEvent(event)
        end
        -- (a gear piece's read given up; with the house closed no answer of it comes: Pieces.lua)
        if current and current.piece then
            ns.piece_dropped(current)
        end
        if not open then
            ns.piece_tomb_take()
        end
        current, pending, blocked_since, slots, round_sent, round_size, rest_until = nil, nil, nil, 0, 0, nil, 0
        browsing, judging, scanned = nil, nil, false
        newest_browse, more_asked, list_wait_since = nil, nil, nil
        primed, priming, active_list = false, nil, nil
        -- (the deals followed for how long they last are let go without a sample: Fleeting.lua)
        if ns.fleeting_drop then
            ns.fleeting_drop()
        end
        -- (and listening to the snipes ends with the auction house: Snipes.lua)
        if ns.snipe_closed then
            ns.snipe_closed()
        end
    end
end

-- the window says when it is shown and hidden: rounds run only while it is shown
function ns.live_window(is_shown)
    shown = is_shown
    if frame then
        wake()
    end
    -- (the deals' ages tick only while the window is shown: Fleeting.lua)
    if ns.fleeting_window then
        ns.fleeting_window(is_shown)
    end
    -- (hidden, nothing is read: listening to the snipes ends, Snipes.lua)
    if not is_shown and ns.snipe_hidden then
        ns.snipe_hidden()
    end
    -- (the walk through a full scan's readings goes on where it was: scan_step)
    if shown and walk and walk.paused then
        walk.paused = nil
        scan_next(walk)
    end
end

local function on_event(_, event, a)
    if event == 'AUCTION_HOUSE_SHOW' then
        open = true
        trace('open')
        wake()
        -- (the window comes up in the place of the game's own, unless the player has chosen that: House.lua)
        if ns.show_window and not (ns.blizzard_house and ns.blizzard_house()) then
            ns.show_window(true)
        end
    elseif event == 'AUCTION_HOUSE_CLOSED' then
        open = false
        wake()
        redraw()
        if ns.house_closed then
            ns.house_closed()
        end
        -- The rounds leave much behind that nothing uses any more (the list of the whole house is the
        -- game's own, some 13 MB a round): cleared away now, a moment after the house closed, where a
        -- short halt is not felt. Not in a fight, and not when the house was opened again meanwhile.
        C_Timer.After(1, function()
            if not open and not (InCombatLockdown and InCombatLockdown()) then
                collectgarbage('collect')
            end
        end)
    elseif (event == 'AUCTION_HOUSE_BROWSE_RESULTS_UPDATED' or event == 'AUCTION_HOUSE_BROWSE_RESULTS_ADDED'
        or event == 'AUCTION_HOUSE_BROWSE_FAILURE') and ns.piece_tomb_take and ns.piece_tomb_take() then
        -- (the answer of a gear piece's browse whose read was given up: nobody's, thrown away, Pieces.lua)
        return
    elseif browsing then
        -- the list of the whole house, a part at a time (only as the answer of the rounds' own browse:
        -- one still unsent takes none, unless another has asked for that next part: more_asked)
        local part = event == 'AUCTION_HOUSE_BROWSE_RESULTS_UPDATED' or event == 'AUCTION_HOUSE_BROWSE_RESULTS_ADDED'
        if browsing.unsent and not (part and browsing.more and ns.live_more_asked()) then
            return
        elseif part then
            browsing.unsent, browsing.parts = false, (browsing.parts or 0) + 1
            if C_AuctionHouse.HasFullBrowseResults() then
                browsing, judging = nil, {rows = C_AuctionHouse.GetBrowseResults() or {}, at = 1, list = {}, by_key = {}, listed = {},
                    seen = ns.history_due() and {} or nil}
                more_asked = nil
                trace('list', 'whole', judging and #judging.rows or 0)
            else
                browsing.more, browsing.unsent, browsing.asked = true, true, GetTime()
                ns.live_more_part()
                trace('list', 'part', browsing.parts)
            end
        elseif event == 'AUCTION_HOUSE_BROWSE_FAILURE' then
            browsing, scanned, candidates, more_asked = nil, true, {}, nil
            trace('list', 'failed')
        elseif event == 'AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED' then
            browsing.unsent, browsing.asked, more_asked = true, GetTime(), nil
        end
    elseif not current then
        return
    elseif current.piece then
        -- (a gear piece's answer: Pieces.lua)
        if ns.piece_event(current, event, a) then
            current = nil
        end
    elseif event == 'AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED' then
        -- (sent again by the next step, once the server is ready)
        current.again = true
    elseif event == 'COMMODITY_SEARCH_RESULTS_UPDATED' or event == 'COMMODITY_SEARCH_RESULTS_ADDED' then
        if a == current.id then
            if C_AuctionHouse.HasFullCommoditySearchResults(a) then
                read_commodity(a)
            else
                more(C_AuctionHouse.RequestMoreCommoditySearchResults, a)
            end
        end
    elseif type(a) == 'table' and a.itemID == current.id then
        if C_AuctionHouse.HasFullItemSearchResults(a) then
            read_item(a)
        else
            more(C_AuctionHouse.RequestMoreItemSearchResults, a)
        end
    end
end

-- The calls to the auction house that say another uses it, by what they are: a query (an item's
-- listings, the player's auctions), a browse (a list of the house: the player's own, maybe) or an
-- action (a purchase, a bid, a post, an auction taken down).
local CALLS = {SendSearchQuery = 'query', SendSellSearchQuery = 'query', RequestMoreCommoditySearchResults = 'query',
    RequestMoreItemSearchResults = 'query', QueryOwnedAuctions = 'owned', SendBrowseQuery = 'browse', SearchForFavorites = 'browse',
    RequestMoreBrowseResults = 'browse', StartCommoditiesPurchase = 'action', ConfirmCommoditiesPurchase = 'action', PlaceBid = 'action',
    PostItem = 'action', PostCommodity = 'action', ConfirmPostItem = 'action', ConfirmPostCommodity = 'action', CancelAuction = 'action'}

-- A call to the auction house that is not this file's.
--   the addon's own (ns.live_ours): a query holds nothing (the rounds wait while the search asks:
--     ns.search_busy), an action OWN_ACTION_HOLD seconds
--   another's query: until the throttle is ready again and QUERY_GAP more (step), so that the other's
--     answer is theirs and the two take turns; after a browse the house is not leafed through for HOLD
--     seconds (that list may be the one the player looks at)
--   another's action: HOLD seconds
-- A list on its way is another's from then on, unless the call was the addon's own query or anyone's
-- query of the player's auctions: its answer must not be taken for ours.
-- Except another's request for the next part of a browse (it has no arguments: it goes on with the
-- newest browse anyone sent) while that newest browse is the rounds' own, the list of the house or a
-- piece's browse by its name: the parts that come are the rounds', so nothing is dropped or held, and
-- the rounds do not ask for that part again (more_asked, ns.live_more_asked); only the throttle is
-- used. The request counts as the one for the next part only while that part is due and the rounds'
-- own request for it is not out yet (part_due): one part of that browse has come, it is not whole, and
-- the rounds are about to ask for the next. While their own request is out (or none has come yet), it
-- counts only for the part after that one, and only when the part out comes the same moment (more_early,
-- ns.live_more_part: Blizzard's window takes a part before this file does and asks at once); else the
-- client may let it fall, and the rounds ask themselves. One request, one part. Every browse sent
-- through C_AuctionHouse passes here, whoever sends it (name: the call's).
local function part_due()
    if C_AuctionHouse.HasFullBrowseResults and C_AuctionHouse.HasFullBrowseResults() then
        return false
    elseif browsing then
        return browsing.unsent == true and browsing.more == true and (browsing.parts or 0) >= 1
    end
    return current ~= nil and current.piece == true and (current.parts or 0) >= 1 and current.unsent == 'more'
end
local function heard(kind, name)
    local now = GetTime()
    if name == 'SendBrowseQuery' or name == 'SearchForFavorites' then
        newest_browse, more_asked, more_early = ours and 'rounds' or mine > 0 and 'addon' or 'other', nil, nil
    end
    if ours then
        return
    elseif name == 'RequestMoreBrowseResults' and mine == 0 and newest_browse == 'rounds' then
        more_asked = part_due() and now or nil
        -- (a part out, none come yet: the next part only if that one comes this same moment)
        more_early = not more_asked and (browsing and not browsing.unsent or not browsing and current and current.piece and (current.sent == 'find' or current.sent == 'more')) and now or nil
        trace('call', more_asked and 'more-by-other' or 'more-by-other-early')
        return
    end
    trace('call', name or kind, mine > 0 and 'addon' or 'other')
    if kind ~= 'owned' and (mine == 0 or kind ~= 'query') then
        if browsing or judging then
            trace('list', 'dropped-call')
            more_asked = nil
        end
        browsing, judging = nil, nil
        -- (and a gear piece's browse out: Pieces.lua; 'own' when the call was the addon's own search)
        if current and current.piece then
            -- (another's once is another's: a later call of the addon's own does not shorten its wait)
            current.lost = current.lost == true or mine == 0 or 'own'
        end
    end
    if mine > 0 then
        if kind == 'action' then
            hold_until = max(hold_until, now + OWN_ACTION_HOLD)
        end
    elseif kind == 'action' then
        hold_until, foreign_until, browse_until = max(hold_until, now + HOLD), max(foreign_until, now + HOLD), max(browse_until, now + HOLD)
        -- (another's purchase may be of any deal open: none of them counts as gone to others; Fleeting.lua)
        if ns.fleeting_bought then
            ns.fleeting_bought(nil)
        end
    else
        query_wait = query_wait or now
        if kind == 'browse' then
            browse_until = max(browse_until, now + HOLD)
        end
    end
end

ns.on_login(function()
    if not (C_AuctionHouse and C_AuctionHouse.SendSearchQuery and C_AuctionHouse.MakeItemKey) then
        return
    end
    frame = CreateFrame('Frame')
    frame:RegisterEvent('AUCTION_HOUSE_SHOW')
    frame:RegisterEvent('AUCTION_HOUSE_CLOSED')
    frame:SetScript('OnEvent', on_event)
    for name, kind in pairs(CALLS) do
        if C_AuctionHouse[name] then
            hooksecurefunc(C_AuctionHouse, name, function()
                heard(kind, name)
                -- (and the purchases' timeline told of it, whose it was: BuyTrace.lua, for development;
                -- protected, nothing in it can stop a call's way)
                if ns.buy_trace then
                    pcall(ns.buy_trace, 'call', name, ours and 'rounds' or mine > 0 and 'addon' or 'other')
                end
            end)
        end
    end
end)

ns.bag_items = ns.timed('bags', ns.bag_items)
