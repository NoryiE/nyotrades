-- Snipes: a short list of items, each with a price to buy at or under. While listening is on, the
-- rounds at the auction house read these items alone, one after another as fast as the server lets
-- them (Live.lua: the same way of asking, the same holds; only which item is read changes), and an
-- item listed at or under its price is said at once: a sound, a line in the chat, the row lit, the
-- Snipes tab itself marked (Snipes (1), glowing). Nothing is ever bought here: the player buys with the Buy
-- button as on the Deals tab (Window\Trade.lua's buy panel, Search.lua's purchase).
--
-- Kept in NyoTradesDB.snipes[house][key] = {limit (copper for one), at (when added, the server's time),
-- source ('hand' or 'advisor'), basis (the price suggested when the target was set, by hand or by the
-- button; nil in snipes kept before it was: then the target stands for it)}; plain items only ("2770": gear with an ending is one piece, as
-- Hours.lua and Fleeting.lua take it); SNIPE_MOST at most, as every further item slows every item.
-- Listening is not kept: off at login and after a reload, and off when the auction house closes.
--
--   ns.snipe_add(key, limit, source)   on the list; false and why ('plain', 'full', 'there') when not
--   ns.snipe_remove(key)  ns.snipe_set(key, limit)  ns.snipe_list()  ns.snipe_keys()  ns.snipe_version()
--   ns.snipe_suggest(key) the price to buy at or under that still pays (see there); nil without a reference
--   ns.snipe_stale(key)   the suggestion where the target is stale (see below); ns.snipe_fell(key) a fallen
--                         market; ns.snipe_falls_on(key) by how much and in how long it falls further
--   ns.snipe_listen(on)   listening on or off; false and why ('empty', 'away') when it cannot be on
--   ns.snipe_listening()  whether it is on
--   ns.snipe_reading(key, reading)  a reading of an item read whole (Live.lua): a hit, or a hit gone
--   ns.snipe_hit(key)     the hit of an item: {price, units, total, first, gone (seconds it lasted)}
--   ns.snipe_deal(key)    the hit as the buy panel takes a deal (units as many as the gold pays for)
--   ns.snipe_status()     the window's top line while listening ("listening to 3 items, each about every 7 s")
-- The Snipes tab's rows and side: ns.snipe_rows(), ns.snipe_fill(row, key, chosen), ns.snipe_words(key, name).
-- Not fed into Fleeting.lua: a hit is units under a price the player chose, not a deal by Deals.lua's rule,
-- and Fleeting's samples are of deals; mixed, its sentences would no longer say what they say.
--
-- A hit or a fallen market (judge): units at or under the target are a hit only where they are an
-- outlier, a small cheap lot with a gap to the rest, by the rule the Deals tab splits a lot off the rest
-- of a reading with (Deals.lua): the units over the target MIN_REST at least, those at or under it no
-- more than LOT_SHARE of all, and as a lot a deal against the rest: what they leave sold at the rest's
-- market (the middle unit of its cheapest share, ns.rest_market; no higher than ns.check_price as the
-- reading moves it for the suggestion, judge), each unit that makes the margin after the cut (ns.deal_pays), MIN_PROFIT
-- at least (with fewer than MIN_REST over the target there is no rest: a hit as before, judge). Judged
-- on whole readings only. Otherwise, with the cheapest price at or under the target,
-- the market fell (fell, ns.snipe_fell): nothing said, no sound, the row not lit, the tab not counting
-- it, its price and state orange, "no profit" where a unit at the target would not make the margin
-- against the rest; the side says "careful" and why. The buy button stays: it is the player's choice.
-- What one unit makes, of a hit too, is reckoned against the rest of the listings so.
-- Falling further: of each snipe the last readings are kept in memory (KEEP_READS at most; one alike the
-- last kept only after KEEP_GAP seconds): where its cheapest price went down over FALLS_READS whole
-- readings and FALLS_SECONDS at least without rising between, by FALLS_SHARE percent or more, the
-- state of a fallen market adds "falling further (-5 % in 40 min)". No saved data, no extra query.
-- A target is stale (ns.snipe_stale) where the price suggested is STALE_SHARE percent and STALE_COPPER
-- or more off it and as far off the suggestion it was set by (basis: a target typed far under the
-- suggestion on purpose is stale only once the suggestion moved), whoever set it; it stays so until
-- the suggestion is under STALE_BACK percent off either (no toggling between readings): the row says so with the new suggestion, the side says why, its
-- button "Suggest" pulses (Reload.lua's glow) until it no longer is. A fallen market and a stale target
-- are one hint: the state says "market fell", its sentence names the new suggestion.
local _, ns = ...
local L = ns.L

local format, floor, min, max, ipairs, pairs, type, tostring, tonumber = format, floor, min, max, ipairs, pairs, type, tostring, tonumber
local abs = math.abs
local strmatch, gsub, sort, tremove, concat = strmatch, gsub, sort, tremove, table.concat

-- items on the list at most (an estimate: each item more is read that much less often)
local SNIPE_MOST = 10
ns.SNIPE_MOST = SNIPE_MOST
-- the reads the interval in the window's top is measured over (the last so many of the list's items)
local INTERVAL_READS = 20
-- a hit is said again only beyond the best seen of it since it began, and not sooner than this many
-- seconds after it was last said (an estimate: units that come and go do not ring every read)
local ANNOUNCE_GAP = 30
-- the highest price taken: copper under 2^31 (what the game's gold can hold)
local MOST_LIMIT = 2 ^ 31 - 1
-- falling further (see the top; estimates): the readings kept of a snipe, how long one alike the last
-- kept waits, and over how many readings, seconds and percent at least
local KEEP_READS, KEEP_GAP = 40, 60
local FALLS_READS, FALLS_SECONDS, FALLS_SHARE = 3, 300, 2
-- a stale target: percent and copper the suggestion is off it at least (see the top)
local STALE_SHARE, STALE_COPPER, STALE_BACK = 5, 5, 3
-- how young a whole reading must be (seconds) for the suggestion to go by it (ns.snipe_value; the
-- listening reads each item every few seconds; older, its market moves it as the last read: last_read)
local LIVE_FRESH = 120
-- how long after it was read a reading no longer fresh may still move the reference up (seconds; an
-- estimate: the companion's lists come about hourly, so by then the data's market is as new). Down it
-- moves the reference for as long as it is kept: that is the cautious side.
local KEPT_UP = 3600
local GREEN, GRAY, ORANGE, RED = '|cff40c040', '|cff9d9d9d', '|cffff9933', '|cffe05050'

local version = 0
function ns.snipe_version()
    return version
end

local function plain(key)
    return type(key) == 'string' and strmatch(key, '^%d+$') and key or nil
end

local function store(make)
    local house = ns.house_key and ns.house_key()
    if not house then
        return nil
    end
    if type(NyoTradesDB) ~= 'table' then
        if not make then
            return nil
        end
        NyoTradesDB = {}
    end
    local all = NyoTradesDB.snipes
    if type(all) ~= 'table' then
        if not make then
            return nil
        end
        all = {}
        NyoTradesDB.snipes = all
    end
    local h = all[house]
    if type(h) ~= 'table' then
        if not make then
            return nil
        end
        h = {}
        all[house] = h
    end
    return h
end

local function entry_ok(e)
    return type(e) == 'table' and type(e.limit) == 'number' and e.limit >= 0 and e.limit % 1 == 0
end

-- the list: {key, limit, at, source}, in the order added
function ns.snipe_list()
    local list = {}
    for key, e in pairs(store() or {}) do
        if plain(key) and entry_ok(e) then
            list[#list + 1] = {key = key, limit = e.limit, at = tonumber(e.at) or 0, source = e.source == 'advisor' and 'advisor' or 'hand'}
        end
    end
    sort(list, function(a, b)
        if a.at ~= b.at then
            return a.at < b.at
        end
        return a.key < b.key
    end)
    return list
end

function ns.snipe_keys()
    local keys = {}
    for i, s in ipairs(ns.snipe_list()) do
        keys[i] = s.key
    end
    return keys
end

-- an item's price to buy at or under; nil when it is not on the list
function ns.snipe_limit(key)
    local h = store()
    local e = h and plain(key) and h[key]
    return entry_ok(e) and e.limit or nil
end

-- the hits, of one house (hits_house): another house, and they are let go
local hits, hits_house = {}, nil
-- the fallen markets ({price, units, total, at, j (judge's)}) and the last readings ({at, price, units})
-- of each snipe, of the same house, by key
local fell, kept_reads = {}, {}
-- the targets found stale, by key (in memory: the hysteresis of ns.snipe_stale)
local stale_on = {}
-- the market of each item's last whole reading, by key ({market, at (GetTime), server (ns.now() then)}):
-- what moves its reference once the reading is no longer fresh, until data made after it (ns.snipe_value)
local last_read = {}
-- A hit is live while the reading that showed it is no older than LIVE_FRESH (not gone, the price and
-- units as read). Older, it is said with its age and without "now": no "Hit!", no buy panel, not
-- counted on the tab; the next reading judges anew.
local function hit_live(hit)
    return hit ~= nil and not hit.gone and GetTime() - hit.at <= LIVE_FRESH
end
-- what was last said of an item's hit, by key and apart from the hit ({at, units, price}): a hit that
-- goes and comes again is the same news within ANNOUNCE_GAP, and what counts as better is held against
-- what was said, not against what was seen while the gap held the word back
local said_of = {}
local listening = false
local button
local draw_button -- (below)

local function same_house()
    local house = ns.house_key and ns.house_key()
    if house ~= hits_house then
        hits, hits_house, said_of, fell, kept_reads, stale_on, last_read = {}, house, {}, {}, {}, {}, {}
    end
end

-- a price as one to keep: a whole number of copper from 0 under MOST_LIMIT; nil else (also what is no
-- number, or none that is finite)
local function price_of(limit)
    limit = tonumber(limit)
    if not limit or limit ~= limit or limit < 0 or limit >= MOST_LIMIT then
        return nil
    end
    return floor(limit)
end

-- what the list or a hit is moved forward; with redraw the window is drawn at once (a hit came,
-- changed or went: not at the rounds' next drawing)
local function changed(redraw)
    version = version + 1
    if draw_button then
        draw_button()
    end
    if redraw and ns.watch_refresh then
        ns.watch_refresh()
    end
end

function ns.snipe_add(key, limit, source)
    if not plain(key) then
        return false, 'plain'
    end
    local h = store(true)
    if not h then
        return false, 'plain'
    elseif entry_ok(h[key]) then
        return false, 'there'
    elseif #ns.snipe_list() >= SNIPE_MOST then
        return false, 'full'
    elseif limit ~= nil and not price_of(limit) then
        return false, 'limit'
    end
    h[key] = {limit = price_of(limit) or 0, at = ns.now(), source = source == 'advisor' and 'advisor' or 'hand', basis = ns.snipe_suggest(key)}
    changed()
    return true
end

function ns.snipe_remove(key)
    local h = store()
    if h and h[key] ~= nil then
        h[key] = nil
        hits[key], fell[key], kept_reads[key] = nil, nil, nil
        changed()
        -- (the last one gone: nothing to listen to)
        if listening and #ns.snipe_list() == 0 then
            ns.snipe_listen(false)
        end
        return true
    end
    return false
end

local under, judge -- (below)

-- A new price for an item: a hit it has is judged anew at once by the reading there is, without a word
-- (a price typed a figure at a time is no new hit); what was said of it stays said. Only by a reading no
-- older than LIVE_FRESH: an older one judges nothing (its hit and fallen market let go), as a hit is
-- judged on fresh readings only.
function ns.snipe_set(key, limit)
    local h = store()
    local e = h and h[key]
    limit = price_of(limit)
    if not (entry_ok(e) and limit) then
        return false
    end
    if e.limit ~= limit then
        e.limit = limit
        -- (what was suggested when it was set: a target typed apart from it on purpose stays so)
        e.basis = ns.snipe_suggest(key)
        same_house()
        local hit, reading = hits[key], ns.live(key)
        local units, total, cheapest, j = 0, 0, nil, nil
        if reading and not reading.partial and GetTime() - reading.at <= LIVE_FRESH then
            units, total, cheapest = under(reading, limit)
            j = units > 0 and judge(key, reading, limit) or nil
        end
        if hit and not hit.gone then
            if j and j.hit then
                hit.price, hit.units, hit.total, hit.j = cheapest, units, total, j
            else
                hits[key] = nil
            end
        end
        -- (a fallen market judged anew too; one that is an outlier now is a hit only at the next read)
        fell[key] = j and not j.hit and {price = cheapest, units = units, total = total, at = reading.at, j = j} or nil
        changed()
    end
    return true
end

-- What a whole reading says the item goes for: the rest's market where a lot splits off it as the
-- deals split one (Deals.lua), else the market of all its units (the middle unit of their cheapest
-- share); nil for a reading not whole or of nothing. read_market: only of one no older than LIVE_FRESH.
local function whole_market(reading)
    if not (reading and not reading.partial and reading.tiers and reading.tiers[1]) then
        return nil
    end
    return ns.deal_split(reading.tiers) or ns.rest_market(reading.tiers, 1)
end
local function read_market(reading)
    return reading and GetTime() - reading.at <= LIVE_FRESH and whole_market(reading) or nil
end
-- a whole reading's market kept as the item's last (market: worked out already, else here); the server's
-- time it was read at, for the data made after it
local function keep_market(key, reading, market)
    market = market or whole_market(reading)
    if market then
        last_read[key] = {market = market, at = reading.at, server = ns.now() - max(0, GetTime() - reading.at)}
    end
end
-- the kept market of an item and its age in seconds; nil without one, and once data made after it is
-- there (it is let go then: the newest wins)
local function kept_market(key)
    local e = last_read[key]
    local made = e and ns.prices_made and ns.prices_made()
    if made and made >= e.server then
        last_read[key], e = nil, nil
    end
    if e then
        return e.market, GetTime() - e.at
    end
end
-- What the companion's data says the item goes for: its market when the lists were made (ns.price's
-- market: the middle unit of the cheapest 5 % of the units listed, fetcher/market.py). Only of this
-- house's fresh data (ns.price answers nil for prices too old or of another house) and never of the
-- addon's own history (ns.prices_alone: the lowest price it saw, not that market); nil otherwise.
local function data_market(key)
    local e = not (ns.prices_alone and ns.prices_alone()) and ns.price(key)
    return e and e.market or nil
end
-- the levels whose recent level carries a suggestion up to a market read higher (Level.lua): not a
-- jump, a dip, swings, a level still falling or too little history
local CARRIES = {steady = true, lower = true, higher = true, rising = true}

-- The reference ref as a market moves it (see ns.snipe_value; kind: what the market is, 'live' a fresh
-- reading's, 'read' an older one's, 'market' the data's), and what the reference is then: kind where it
-- is that market, 'level' where it is the level's recent price under it, 'data' where it did not move.
local function moved(key, ref, market, kind)
    if market and market < ref then
        return market, kind
    elseif market and market > ref then
        local level = ns.level_of and ns.level_of(key)
        local up = level and CARRIES[level.kind] and min(market, max(ref, level.recent))
        if up and up > ref then
            return up, up < market and 'level' or kind
        end
    end
    return ref, 'data'
end

-- The reference a deal is checked against (Deals.lua, ns.check_price), what one unit brings after the
-- cut there, and the price to buy at or under suggested: the highest that still makes Deals' MARGIN
-- after the cut and its MIN_PROFIT on one unit. nil, nil, nil without a reference. Fourth value: what
-- the reference is, 'data' (ns.check_price, not moved), 'live' (the market of a fresh reading), 'read'
-- (that of an older one), 'market' (the data's market), 'level' (the level's recent price); fifth: the
-- age in seconds of the reading that moved it, nil where none did.
-- One rule, at the auction house and away from it, the newest wins: the market that moves the reference
-- is that of a whole reading of the item no older than LIVE_FRESH (read_market), else that of its last
-- whole reading (kept_market) while no data was made after it, else the data's (data_market); with
-- data_only (the snipe suggestions, SnipeTips.lua, go by the data alone, once per data) the data's
-- alone. A market under the reference takes it down at once; one over it takes it up only as far as the
-- item's level carries it (a steady level, one shifted and steady since, one still rising: CARRIES), and
-- no further than its recent level (moved). So the reference does not jump when a reading ages.
-- Whatever judges a target here (the row's profit, the side's sentences, a hit) stands on it.
function ns.snipe_value(key, data_only)
    local id = tonumber(plain(key) or '')
    local ref = id and ns.check_price(key, id)
    if not ref then
        return nil
    end
    same_house()
    local market, age
    if not data_only then
        local reading = ns.live(key)
        market = read_market(reading)
        if market then
            age = GetTime() - reading.at
            keep_market(key, reading, market)
        else
            market, age = kept_market(key)
            -- (up only within KEPT_UP of its reading; past it the data's market moves it, down still)
            if market and market > ref and age > KEPT_UP then
                market, age = nil, nil
            end
        end
    end
    local kind = age and (age <= LIVE_FRESH and 'live' or 'read') or 'market'
    if not market then
        market, kind = data_market(key), 'market'
    end
    local from
    ref, from = moved(key, ref, market, kind)
    local rules = ns.DEAL_RULES
    local net = floor(ref * (100 - rules.cut) / 100)
    local suggest = min(floor(net * 100 / (100 + rules.margin)), net - rules.min_profit)
    return ref, net, suggest > 0 and suggest or nil, from, from ~= 'data' and kind ~= 'market' and age or nil
end
-- (the window's side: whether the suggestion follows a reading read just now)
function ns.snipe_read_now(age)
    return age ~= nil and age <= LIVE_FRESH
end

-- A moved reference as a sentence names it, by what it is (ns.snipe_value's fourth and fifth): the market
-- read just now, the market read so long ago, the level of recent days, the data's market price
local REF_SAID = {live = 'SN_REF_LIVE', level = 'SN_REF_LEVEL', market = 'SN_REF_MARKET'}
local function ref_said(ref, from, age)
    if from == 'read' then
        return format(L.SN_REF_READ, ns.money(ref), ns.age_text(age))
    end
    return format(L[REF_SAID[from]], ns.money(ref))
end
-- where a suggestion comes from, after its figure: a reading's (just now, so long ago), the data's
-- market ('' not moved)
local function from_said(from, age)
    if from == 'data' then
        return ''
    elseif age then
        return age <= LIVE_FRESH and L.SN_FROM_LIVE or format(L.SN_FROM_READ, ns.age_text(age))
    end
    return L.SN_FROM_DATA
end

-- A stale target: the price suggested and what its reference is (ns.snipe_value's fourth), where it is
-- STALE_SHARE percent and STALE_COPPER or more off the target; nil otherwise (no target, no suggestion)
function ns.snipe_stale(key)
    same_house()
    local h = store()
    local e = h and h[key]
    local limit = ns.snipe_limit(key)
    local _, _, suggest, from = ns.snipe_value(key)
    if not (limit and limit > 0 and suggest) then
        stale_on[key] = nil
        return nil
    end
    local basis = type(e.basis) == 'number' and e.basis > 0 and e.basis or limit
    local away = min(abs(suggest - limit) / limit, abs(suggest - basis) / basis) * 100
    local on
    if stale_on[key] then
        on = away >= STALE_BACK
    else
        on = away >= STALE_SHARE and min(abs(suggest - limit), abs(suggest - basis)) >= STALE_COPPER
    end
    stale_on[key] = on or nil
    if on then
        return suggest, from
    end
end

function ns.snipe_suggest(key)
    return (select(3, ns.snipe_value(key)))
end

---------------------------------------------------------------------------------------------------
-- listening

-- the times of the last reads of the list's items while listening (for how often each comes round)
local reads = {}

function ns.snipe_listening()
    return listening
end

function ns.snipe_listen(on)
    if on and #ns.snipe_list() == 0 then
        return false, 'empty'
    elseif on and not (ns.at_house and ns.at_house()) then
        return false, 'away'
    elseif on and ns.scan_running and ns.scan_running() then
        -- (a full scan under way: its list is the game's one answer to wait for; Scan.lua)
        return false, 'scan'
    end
    on = on and true or false
    if on ~= listening then
        listening = on
        reads = {}
        -- (off: what was found is let go with it)
        if not on then
            hits, said_of, fell, kept_reads = {}, {}, {}, {}
        end
        -- (the rounds begin anew either way: Live.lua)
        if ns.live_listening_changed then
            ns.live_listening_changed()
        end
        changed()
        if ns.watch_refresh then
            ns.watch_refresh()
        end
    end
    return true
end

-- the auction house closed (Live.lua): listening ends with it
function ns.snipe_closed()
    if not (ns.at_house and ns.at_house()) then
        if listening then
            ns.snipe_listen(false)
        end
        hits, fell, kept_reads = {}, {}, {}
        changed()
    end
end

-- the window hidden with the auction house open (Live.lua): nothing is read, so listening ends, said so
function ns.snipe_hidden()
    if listening then
        ns.snipe_listen(false)
        ns.say(L.SN_OFF_HIDDEN)
    end
end

-- How often each item of the list is read, in seconds, by the last reads; nil before there are two.
function ns.snipe_interval()
    local n = #reads
    if n < 2 then
        return nil
    end
    return (reads[n] - reads[1]) / (n - 1) * max(1, #ns.snipe_list())
end

function ns.snipe_status()
    if not listening then
        return nil
    end
    local n = #ns.snipe_list()
    local every = ns.snipe_interval()
    local items = n == 1 and L.SN_STATUS_ONE or format(L.SN_STATUS, n)
    return every and items .. format(L.SN_STATUS_EVERY, max(1, floor(every + .5))) or items
end

---------------------------------------------------------------------------------------------------
-- hits

function ns.snipe_hit(key)
    same_house()
    return hits[key]
end

-- an item's hit no longer live (its reading older than LIVE_FRESH) and not seen gone: its age in
-- seconds; nil otherwise
function ns.snipe_hit_age(key)
    same_house()
    local hit = hits[key]
    if hit and not hit.gone and not hit_live(hit) then
        return GetTime() - hit.at
    end
end

-- the hit to name on the button: the newest that is not gone
local function newest_hit()
    local best
    for key, hit in pairs(hits) do
        if hit_live(hit) and (not best or hit.first > hits[best].first) then
            best = key
        end
    end
    return best
end

-- what of a reading lies at or under a price: units, what they cost, the cheapest price, and those tiers
function under(reading, limit)
    local units, total, cheapest, tiers = 0, 0, nil, {}
    for _, tier in ipairs(reading.tiers) do
        if tier[1] > limit then
            break
        end
        units, total, cheapest = units + tier[2], total + tier[1] * tier[2], cheapest or tier[1]
        tiers[#tiers + 1] = {tier[1], tier[2]}
    end
    return units, total, cheapest, tiers
end

-- Whether the units of a whole reading at or under limit are a hit (see the top): {hit, why (not:
-- 'share' too many at or under it, 'gap' as a lot no deal against the rest), sell (what a unit is
-- reckoned to sell at: the rest's market, no higher than the reference), net (one unit after the cut),
-- market (the rest's), units (at or under the target), all (listed)}. The reference: ns.check_price,
-- moved by the market of this reading as it moves the suggestion (moved, ns.snipe_value), so a target
-- suggested is judged on what it was suggested by, and a unit never on more than the suggestion reckons
-- with; only up where there is no rest (thin): a lone auction is no market to judge itself down by.
-- With fewer than MIN_REST units over the target there is no rest to hold
-- them against (a rare item's single auction): the share rule from 2 units listed on, and the profit at
-- the reference where it is known ('ref' where not made); with neither, a hit as before.
function judge(key, reading, limit)
    local rules, tiers = ns.DEAL_RULES, reading.tiers
    local units, all, from = 0, 0, nil
    for i, tier in ipairs(tiers) do
        all = all + tier[2]
        if tier[1] <= limit then
            units = units + tier[2]
        else
            from = from or i
        end
    end
    local thin = all - units < rules.min_rest
    local market = not thin and from and ns.rest_market(tiers, from)
    local check = ns.check_price(key, tonumber(key))
    if check then
        local to = moved(key, check, read_market(reading), 'live')
        check = thin and max(check, to) or to
    end
    local sell = market and (check and min(market, check) or market) or check
    local net = sell and floor(sell * (100 - rules.cut) / 100)
    local profit = 0
    for _, tier in ipairs(tiers) do
        if tier[1] > limit then
            break
        elseif net and ns.deal_pays(tier[1], net) then
            profit = profit + tier[2] * (net - tier[1])
        end
    end
    -- (thin: the share from 2 units on, and the profit at ns.check_price where it is known: 'ref')
    local why = all >= 2 and units > all * rules.lot_share and 'share' or net and profit < rules.min_profit and (thin and 'ref' or 'gap') or nil
    return {hit = why == nil, why = why, sell = sell, net = net, market = market, units = units, all = all}
end

-- a whole reading kept in the snipe's row of readings (one alike the last kept only after KEEP_GAP)
local function keep_read(key, reading, cheapest, units)
    local list = kept_reads[key]
    if not list then
        list = {}
        kept_reads[key] = list
    end
    local last = list[#list]
    if last and last.price == cheapest and last.units == units and reading.at - last.at < KEEP_GAP then
        return
    end
    list[#list + 1] = {at = reading.at, price = cheapest, units = units}
    while #list > KEEP_READS do
        tremove(list, 1)
    end
end

-- Falling further (see the top): by how many percent the cheapest price went down and in how many
-- seconds, over the last readings that did not rise; nil where they do not say so.
function ns.snipe_falls_on(key)
    local list = kept_reads[key]
    local n = list and #list or 0
    if n < FALLS_READS or not list[n].price then
        return nil
    end
    local first = n
    while first > 1 and list[first - 1].price and list[first - 1].price >= list[first].price do
        first = first - 1
    end
    local from, to = list[first], list[n]
    if n - first + 1 >= FALLS_READS and to.at - from.at >= FALLS_SECONDS and (from.price - to.price) * 100 >= FALLS_SHARE * from.price then
        return floor((1 - to.price / from.price) * 100 + .5), floor(to.at - from.at + .5)
    end
end

-- the fallen market of an item: {price, units, total, at, j}; nil where it has none
function ns.snipe_fell(key)
    same_house()
    return fell[key]
end

local function announce(key, hit, limit)
    local name, link = ns.item_info(key)
    -- (a target over the reference the suggestion stands on: said with the hit; "usual" only where it is
    -- the data's, else named by what it is)
    local ref, _, _, from, age = ns.snipe_value(key)
    local above = ref and limit > ref and (from ~= 'data' and format(L.SN_HIT_ABOVE_NOW, ref_said(ref, from, age)) or format(L.SN_HIT_ABOVE, ns.money(ref)))
    ns.say(format(L.SN_HIT_SAY, link or name or key, hit.units, ns.money(hit.price), ns.money(limit)) .. (above or ''))
    if PlaySound and not (type(NyoTradesDB) == 'table' and NyoTradesDB.snipe_sound == false) then
        PlaySound(SOUNDKIT and SOUNDKIT.TELL_MESSAGE or 3081, 'Master')
    end
end

-- A reading of an item read whole (Live.lua: a round's, the search's; not what the client still held).
-- Units at or under the item's price are a hit, said (while listening) when it is new or goes beyond what
-- was last said of the item (more units, or cheaper), and never sooner than ANNOUNCE_GAP after that was
-- said (said_of: kept apart from the hit, so a listing that goes and comes again does not ring at every
-- read). A better hit held back by the gap is said at the first read after it. A hit no longer there is gone: the row says after
-- how long, by the readings. A hit the player bought of says so when it goes (ns.snipe_bought), not
-- "gone after": others may have taken the rest, the player took some.
-- All units at or under the price count, also a few far under the usual price (Window\GoodsTab.lua's bait):
-- bait there means "not the market price", and those units can be bought like any.
-- They are a hit only as an outlier (judge, see the top); else the market fell: kept apart (fell), not
-- said, and a hit there was ends without "gone after". A reading not whole (a full scan's cut short) is
-- not judged.
function ns.snipe_reading(key, reading)
    same_house()
    local limit = plain(key) and ns.snipe_limit(key)
    if not (limit and reading and reading.tiers) or reading.partial then
        return
    end
    if listening then
        reads[#reads + 1] = reading.at
        while #reads > INTERVAL_READS do
            tremove(reads, 1)
        end
    end
    local units, total, cheapest = under(reading, limit)
    keep_read(key, reading, reading.tiers[1] and reading.tiers[1][1], units)
    -- (its market kept as the last read: what moves the reference once this reading is no longer fresh)
    keep_market(key, reading)
    local hit = hits[key]
    local j = units > 0 and judge(key, reading, limit) or nil
    if j and not j.hit then
        local was = fell[key]
        fell[key] = {price = cheapest, units = units, total = total, at = reading.at, j = j}
        if hit and not hit.gone then
            hits[key] = nil
        end
        if not was or was.price ~= cheapest or was.units ~= units or (hit and not hit.gone) then
            changed(true)
        end
        return
    elseif fell[key] then
        fell[key] = nil
        changed(true)
    end
    if units > 0 then
        local new = not hit or hit.gone ~= nil
        if new then
            hit = {first = reading.at}
            hits[key] = hit
        end
        local shifted = new or hit.price ~= cheapest or hit.units ~= units
        hit.price, hit.units, hit.total, hit.at, hit.j = cheapest, units, total, reading.at, j
        local said = said_of[key]
        local due = not said or reading.at - said.at >= ANNOUNCE_GAP
        local beyond = not said or units > said.units or cheapest < said.price
        if listening and due and (new or beyond) then
            said_of[key] = {at = reading.at, units = units, price = cheapest}
            announce(key, hit, limit)
        end
        if shifted then
            changed(true)
        end
    elseif hit and not hit.gone then
        hit.gone = max(0, floor(reading.at - hit.first + .5))
        changed(true)
    end
end

-- the player bought of an item (Live.lua's ns.live_take): its hit is not one others took
function ns.snipe_bought(key)
    if hits[key] then
        hits[key].bought = true
    end
end

-- The hit as the buy panel takes a deal (Window\Trade.lua's fill_buy): the units at or under the price as
-- listed now, as many as the player's gold pays for (cheapest first), each to sell at the rest's market
-- (judge's sell; net nil without any reference: no profit line). A fallen market too (fell = true): the
-- buy button stays, the player's choice.
-- Second value: true when the gold left units out. nil while there is neither.
function ns.snipe_deal(key)
    same_house()
    local hit, limit, reading = hits[key], ns.snipe_limit(key), ns.live(key)
    local live_hit = hit_live(hit)
    local f = not live_hit and fell[key] or nil
    if not ((live_hit or f) and limit and reading) then
        return nil
    end
    local _, _, _, tiers = under(reading, limit)
    local gold = GetMoney and GetMoney() or 0
    local units, cost, kept, dearest, short = 0, 0, {}, nil, false
    for _, tier in ipairs(tiers) do
        local n = min(tier[2], floor((gold - cost) / tier[1]))
        if n > 0 then
            units, cost, dearest = units + n, cost + n * tier[1], tier[1]
            kept[#kept + 1] = {tier[1], n}
        end
        if n < tier[2] then
            short = true
            break
        end
    end
    if units == 0 then
        return nil, short
    end
    local j = live_hit and hit.j or f and f.j
    local sell, net = j and j.sell, j and j.net
    if not net then
        sell, net = ns.snipe_value(key)
    end
    return {key = key, id = tonumber(key), units = units, limit = limit, cost = cost, sell = sell or 0, net = net,
        profit = net and units * net - cost, tiers = kept, live = true, snipe = true, dearest = dearest, fell = f and true or nil}, short
end

---------------------------------------------------------------------------------------------------
-- the Snipes tab

-- the rows' keys: the hits first (the newest first), then the list in the order added
function ns.snipe_rows()
    local list = ns.snipe_keys()
    local place = {}
    for i, key in ipairs(list) do
        place[key] = i
    end
    sort(list, function(a, b)
        local x, y = hit_live(hits[a]), hit_live(hits[b])
        if (x or false) ~= (y or false) then
            return x == true
        elseif x and hits[a].first ~= hits[b].first then
            return hits[a].first > hits[b].first
        end
        return place[a] < place[b]
    end)
    return list
end

-- what the age column of a row goes by (Fleeting.lua's ns.deal_age): the item's reading, else the data
local as_deal = {}
function ns.snipe_age_deal(key)
    local d = as_deal[key]
    if not d then
        d = {key = key, id = tonumber(key), live = true}
        as_deal[key] = d
    end
    return d
end

-- The units listed at exactly the cheapest price the row shows: the reading's cheapest tier; without a
-- reading the data's, where it knows them: an offer's cheapest tier (Prices.lua, ns.offers) at the very
-- price the row shows (the data's market), not the units listed in all, which are another figure. nil
-- where neither knows. Second value: true when it is a reading's that was whole.
local offer_first, offers_seen, offers_n = {}, nil, 0
local function cheapest_units(key, reading, e)
    if reading then
        -- (a full scan's reading of an item it could not read whole may be cut short: grey, as the data's)
        local first = reading.tiers[1]
        return first and first[2], first ~= nil and not reading.partial
    end
    local offers = ns.offers and ns.offers()
    if offers ~= offers_seen or #(offers or {}) ~= offers_n then
        offers_seen, offers_n, offer_first = offers, #(offers or {}), {}
        for _, offer in ipairs(offers or {}) do
            offer_first[offer.key] = offer_first[offer.key] or offer.tiers[1]
        end
    end
    local first = offer_first[key]
    if first and e and e.market and first[1] == e.market then
        return first[2], false
    end
end
ns.snipe_cheapest_units = cheapest_units

-- A row: its target, the cheapest listed now, (its age: ns.deal_age, before), the units at that cheapest
-- price, the units at or under the target, what one makes at the reference after the cut (red where
-- nothing; with a hit or a fallen market at the rest's market, judge's: "no profit" where a unit at the
-- target would not make the margin there), the sales a day, and where it stands: a hit, the market fell,
-- the target stale, or how long the last hit lasted. After the name, never cut (row.tag): that it falls
-- further, and the new suggestion of a stale target.
function ns.snipe_fill(row, key, chosen)
    local kit = ns.window_kit
    local name, link, quality, icon = ns.item_info(key)
    local limit = ns.snipe_limit(key) or 0
    local reading = ns.live(key)
    local cells = row.cells
    row.key, row.link = key, link
    row.icon:SetTexture(icon or [[Interface\Icons\INV_Misc_QuestionMark]])
    row.chosen:SetShown(chosen)
    row.plot:Hide()
    local hit = hits[key]
    local live_hit = hit_live(hit)
    row.grade:SetShown(live_hit and true or false)
    if live_hit then
        row.grade:SetColorTexture(.25, .75, .25, .9)
    end
    local f = not live_hit and fell[key] or nil
    local stale = ns.snipe_stale(key)
    cells[6]:SetText(limit > 0 and (stale and ORANGE or '') .. ns.money(limit) .. (stale and '|r' or '') or GRAY .. L.SN_NO_LIMIT .. '|r')
    local first = reading and reading.tiers[1]
    local e = ns.price(key)
    cells[7]:SetText(first and (f and ORANGE or '') .. ns.money(first[1]) .. (f and '|r' or '') or e and e.market and GRAY .. ns.money(e.market) .. '|r' or GRAY .. '-|r')
    -- (the units at that price: the data's grey, as its price is)
    local at_cheapest, read = cheapest_units(key, reading, e)
    cells[1]:SetText(at_cheapest and (read and '' or GRAY) .. ns.count_text(at_cheapest) .. (read and '' or '|r') or '')
    local units = reading and limit > 0 and under(reading, limit) or 0
    cells[2]:SetText(units > 0 and GREEN .. ns.count_text(units) .. '|r' or reading and GRAY .. '0|r' or '')
    local j = live_hit and hit.j or f and f.j
    -- (the reference the suggestion stands on: a target set to it is not shown as a loss)
    local _, net = ns.snipe_value(key)
    if j and j.net then
        net = j.net
    end
    if f then
        -- (a fallen market: no profit to expect, as its side says)
        cells[3]:SetText(RED .. L.SN_NO_PROFIT .. '|r')
    elseif net and limit > 0 then
        local each = net - limit
        cells[3]:SetText(each > 0 and GREEN .. '+' .. ns.money(each) .. '|r' or RED .. '-' .. ns.money(-each) .. '|r')
    else
        cells[3]:SetText(GRAY .. '?|r')
    end
    local sold = ns.sold_a_day and ns.sold_a_day(key)
    cells[4]:SetText(sold and ns.sold_text(sold) or '')
    -- (a stale target is the state where nothing else is: a hit, a fallen market, the last hit gone)
    local gone = hit and hit.gone and GRAY .. (hit.bought and L.SN_BOUGHT_ROW or format(L.SN_GONE_ROW, hit.gone)) .. '|r'
        -- (a hit read longer ago: grey, when it was seen)
        or hit and not live_hit and GRAY .. format(L.SN_SEEN_ROW, ns.age_text(GetTime() - hit.at)) .. '|r'
    cells[5]:SetText(live_hit and GREEN .. L.SN_HIT_ROW .. '|r' or f and ORANGE .. (f.j.why == 'ref' and L.SN_NO_PAY_ROW or L.SN_FELL_ROW) .. '|r' or gone or stale and ORANGE .. L.SN_STALE_ROW .. '|r' or '')
    -- (after the name: falling further, the new suggestion, and that the target is stale where the state
    -- says another thing; the name is cut before them, never they)
    local more = {}
    local down, seconds = ns.snipe_falls_on(key)
    if f and down then
        more[#more + 1] = format(L.SN_FALLS_ON, down, ns.age_text(seconds))
    end
    if stale and (live_hit or gone) then
        more[#more + 1] = L.SN_STALE_ROW
    end
    if stale then
        more[#more + 1] = format(L.SN_TAG_SUGGEST, ns.money(stale))
    end
    if row.tag then
        row.tag:SetText(#more > 0 and '  ' .. ORANGE .. concat(more, '  \194\183  ') .. '|r' or '')
    end
    row.name:SetText(kit.colored_name(name, quality, key))
    row:Show()
end

-- The same as the side's few sentences take it (ItemText.lua): what is said first (what is listened
-- for, what one leaves after the cut, a hit there is now), and the notes one of which is said there
-- (rank 1 a warning: no reference, a target over it or leaving nothing; 2 a chance: the last hit gone or
-- bought, Fleeting.lua's sentence). nil without the item on the list.
-- situation: the side's first sentence (Window\Detail.lua), where there is one: a figure it says already (the
-- usual price, the price now, in the same money) is not said again here.
function ns.snipe_parts(key, name, situation)
    local function told(copper)
        return situation ~= nil and strfind(situation, ns.money(copper), 1, true) ~= nil
    end
    local limit = ns.snipe_limit(key)
    if not (limit and name) then
        return nil
    end
    local lead, notes = {}, {}
    if limit == 0 then
        lead[1] = format(L.SN_W_NO_LIMIT, name)
    else
        lead[1] = format(listening and L.SN_W_LISTEN or L.SN_W_LIST, name, ns.money(limit))
    end
    -- (the reference the suggestion stands on, as a market moves it: what the target is judged by.
    -- "Usual" names it only where it is the data's; moved, it is named by what it is: ref_said)
    local ref, net, suggest, from, age = ns.snipe_value(key)
    local now = ref and from ~= 'data' and ref_said(ref, from, age) or nil
    local function leaves_of(each)
        return told(ref) and format(L.SN_W_LEAVES_SAID, ns.money(each)) or now and format(L.SN_W_LEAVES_NOW, now, ns.money(each))
            or format(L.SN_W_LEAVES, ns.money(ref), ns.money(each))
    end
    same_house()
    local hit = hits[key]
    local f = not (hit and not hit.gone) and fell[key] or nil
    local stale = ns.snipe_stale(key)
    -- (where a suggestion comes from, after its figure)
    local whence = ref and from_said(from, age)
    -- (what one leaves after the cut: after a hit, which matters more where the side has room for two)
    local leaves
    if not ref then
        notes[#notes + 1] = {rank = 1, text = format(L.SN_W_NO_REF, name)}
    elseif f then
        -- (a fallen market: what one leaves is said by its sentence, below)
        leaves = nil
    elseif stale then
        -- (a stale target: why, with the new suggestion and where it comes from; instead of the notes below)
        notes[#notes + 1] = {rank = 1, text = stale < limit and format(L.SN_W_STALE_DOWN, ns.money(stale), whence) or format(L.SN_W_STALE_UP, ns.money(stale), whence)}
        if limit > 0 and net - limit > 0 and stale > limit then
            leaves = leaves_of(net - limit)
        end
    elseif limit > ref and hit_live(hit) and suggest and hit.price > suggest then
        -- (a hit that pays with the target over the reference and its units over the suggestion: lowering
        -- the target to it would lose this hit, so no "at most"; only that the target is over the
        -- reference, as the chat says it. Not where the first sentence named that figure already)
        if not told(ref) then
            notes[#notes + 1] = {rank = 1, text = (gsub(now and format(L.SN_HIT_ABOVE_NOW, now) or format(L.SN_HIT_ABOVE, ns.money(ref)), '^%s+', ''))}
        end
    elseif limit > ref then
        -- (over the reference: "at most" a price under the target, never one the target is at or under
        -- already. Moved and its figure said first: what pays, by the suggestion. With a hit there too its
        -- units lie at or under the suggestion: they pay against this same reference (judge), so lowering
        -- the target to it keeps the hit and drops only units that would not pay)
        local to = suggest and ns.money(suggest) or ns.money(ref)
        notes[#notes + 1] = {rank = 1, text = told(ref) and (not now and format(L.SN_W_ABOVE_SAID, to) or suggest and format(L.SN_W_STALE_DOWN, to, whence) or L.SN_W_NOTHING_AT_ALL_SAID)
            or now and format(L.SN_W_ABOVE_NOW, now, to) or format(L.SN_W_ABOVE, ns.money(ref), to)}
    elseif limit > 0 and net - limit > 0 then
        leaves = leaves_of(net - limit)
    elseif limit > 0 then
        notes[#notes + 1] = {rank = 1, text = told(ref) and (suggest and format(L.SN_W_NOTHING_SAID, ns.money(suggest)) or L.SN_W_NOTHING_AT_ALL_SAID)
            or now and (suggest and format(L.SN_W_NOTHING_NOW, now, ns.money(suggest)) or format(L.SN_W_NOTHING_AT_ALL_NOW, now))
            or suggest and format(L.SN_W_NOTHING, ns.money(ref), ns.money(suggest)) or format(L.SN_W_NOTHING_AT_ALL, ns.money(ref))}
    end
    if hit_live(hit) and hit.j and hit.j.net and hit.j.sell ~= ref and limit > 0 then
        -- (a hit: what one leaves at the rest's market, as its row reckons it)
        local each = hit.j.net - limit
        leaves = each > 0 and format(L.SN_W_LEAVES_REST, ns.money(hit.j.sell), ns.money(each)) or nil
    end
    if f then
        -- (a fallen market: why it is no hit, with the item's own figures; the new suggestion where the
        -- target is stale too: one hint)
        local sold = ns.sold_a_day and ns.sold_a_day(key)
        local why = f.j.why
        local ending = stale and format(L.SN_W_FELL_NEW, ns.money(stale)) or '.'
        lead[#lead + 1] = why == 'ref' and format(L.SN_W_FELL_REF, f.units, ns.money(f.j.sell), ending)
            or sold and f.units > sold and format(L.SN_W_FELL_MANY, f.units, floor(sold + .5), ending)
            or (why == 'share' or not sold or not f.j.market) and format(L.SN_W_FELL_SHARE, f.units, max(1, floor(f.units * 100 / max(1, f.j.all) + .5)), ending)
            or format(L.SN_W_FELL_GAP, f.units, ns.money(f.j.market), ending)
    elseif hit and not hit.gone and not hit_live(hit) then
        -- (read longer ago: with its age, not as now)
        local ago = ns.age_text(GetTime() - hit.at)
        lead[#lead + 1] = told(hit.price) and format(L.SN_W_HIT_AGO_SAID, ago, hit.units) or format(L.SN_W_HIT_AGO, ago, hit.units, ns.money(hit.price))
    elseif hit and not hit.gone then
        if told(hit.price) then
            lead[#lead + 1] = hit.units == 1 and L.SN_W_HIT_ONE_SAID or format(L.SN_W_HIT_SAID, hit.units, ns.money(hit.total))
        else
            lead[#lead + 1] = format(hit.units == 1 and L.SN_W_HIT_ONE or L.SN_W_HIT, hit.units, ns.money(hit.price), ns.money(hit.total))
        end
    elseif hit and hit.gone and hit.bought then
        notes[#notes + 1] = {rank = 2, text = L.SN_W_BOUGHT}
    elseif hit and hit.gone then
        notes[#notes + 1] = {rank = 2, text = format(L.SN_W_GONE, hit.gone)}
    end
    lead[#lead + 1] = leaves
    local lasts = ns.fleeting_words and ns.fleeting_words(key, name)
    if lasts then
        notes[#notes + 1] = {rank = 2, text = lasts}
    end
    return lead, notes
end

-- all of it in sentences, what is said first first
function ns.snipe_words(key, name)
    local lead, notes = ns.snipe_parts(key, name)
    if not lead then
        return nil
    end
    local said = {}
    for _, sentence in ipairs(lead) do
        said[#said + 1] = sentence
    end
    for _, note in ipairs(notes) do
        said[#said + 1] = note.text
    end
    return concat(said, ' ')
end

-- /nyo snipe <item link, ID> [gold]: on the list, at the price given (gold, as "1.15" or "1g 15s 0c"),
-- else at the price suggested
function ns.snipe_add_text(text)
    local key = strmatch(text or '', 'item:(%d+)') or strmatch(text or '', '^%s*(%d+)')
    local rest = strmatch(text or '', '|r%s*(.*)$') or strmatch(text or '', '^%s*%d+%s+(.*)$') or ''
    -- (a decimal comma as the German keyboard has it: 1,15)
    rest = gsub(rest, ',', '.')
    local limit
    local g, s, c = strmatch(rest, '^(%d+)g%s*(%d*)s?%s*(%d*)c?')
    if g then
        limit = tonumber(g) * 10000 + (tonumber(s) or 0) * 100 + (tonumber(c) or 0)
    elseif tonumber(rest) then
        limit = floor(tonumber(rest) * 10000 + .5)
    end
    if not key or rest ~= '' and not price_of(limit) then
        ns.say(L.SN_ADD_USAGE)
        return false
    end
    return ns.snipe_add_said(key, limit)
end

-- on the list, with a line in the chat saying so (or why not); the price suggested where none is given
function ns.snipe_add_said(key, limit, source)
    limit = limit or ns.snipe_suggest(key) or 0
    local ok, why = ns.snipe_add(key, limit, source)
    local name, link = ns.item_info(key)
    if ok then
        ns.say(limit > 0 and format(L.SN_ADDED, link or name or key, ns.money(limit)) or format(L.SN_ADDED_NO_LIMIT, link or name or key))
    else
        ns.say(why == 'full' and format(L.SN_FULL, SNIPE_MOST) or why == 'there' and format(L.SN_THERE, link or name or key) or L.SN_PLAIN)
    end
    if ns.watch_refresh then
        ns.watch_refresh()
    end
    return ok, why
end

-- The quiet button at the side of the Deals, Search and goods tabs: the item chosen on the snipe list.
-- Small, at the top of the side directly under the item's name, at the left (it is no setting of the
-- curve, where it was); on those tabs its row is kept whether it is shown or not (ns.snipe_row), so the
-- buy line and all below stay where they are between items with and without it. Never on the Snipes tab.
local SNIPE_TABS = {deals = true, search = true, watch = true}
local SNIPE_ROW, SNIPE_TOP = 16, 30
function ns.snipe_row(view)
    return SNIPE_TABS[view] and SNIPE_ROW or 0
end
function ns.snipe_detail_button(d)
    local b = CreateFrame('Button', nil, d)
    b:SetSize(52, 14)
    b:SetPoint('TOPLEFT', 8, -SNIPE_TOP)
    b.label = b:CreateFontString(nil, 'OVERLAY', 'GameFontHighlightSmall')
    b.label:SetAllPoints()
    b.label:SetJustifyH('LEFT')
    b.label:SetText(GRAY .. L.SN_DETAIL .. '|r')
    b:SetScript('OnClick', function(self)
        if self.key then
            ns.snipe_add_said(self.key, nil, 'hand')
        end
    end)
    b:SetScript('OnEnter', function(self)
        GameTooltip:SetOwner(self, 'ANCHOR_TOPRIGHT')
        GameTooltip:SetText(L.SN_DETAIL_TIP, 1, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    b:SetScript('OnLeave', function()
        GameTooltip:Hide()
    end)
    b:Hide()
    d.snipe = b
    return b
end

function ns.snipe_detail_draw(d, view, key)
    local b = d.snipe
    if not b then
        return
    end
    local can = SNIPE_TABS[view] and plain(key) and not ns.snipe_limit(key) and #ns.snipe_list() < SNIPE_MOST
    b.key = can and key or nil
    b:SetShown(can and true or false)
end

---------------------------------------------------------------------------------------------------
-- the toggle on the Snipes tab, and the mark on the tab itself
--
-- "Listen: on / off" sits in the foot of the Snipes tab, where the Deals tab has "Rounds" (Header.lua's
-- footer_layout), shown there only, at the auction house. Listening goes on on every other tab and holds
-- their fresh readings: the window's status line says so everywhere (Window\Frame.lua's dash.status), and a
-- hit shows on the Snipes tab itself, from any tab: "Snipes (1)" and the tab glowing, pulsing; a click
-- on the tab goes to the hit. Sound and chat line as before (announce).

local function tip(self)
    GameTooltip:SetOwner(self, 'ANCHOR_TOPRIGHT')
    GameTooltip:SetText(listening and L.SN_LISTEN_ON or L.SN_LISTEN_OFF, 1, .82, 0)
    GameTooltip:AddLine(L.SN_LISTEN_TIP, 1, 1, 1, 1, true)
    if #ns.snipe_list() == 0 then
        GameTooltip:AddLine(L.SN_LISTEN_EMPTY, 1, .6, .2, true)
    elseif not listening and ns.scan_running and ns.scan_running() then
        GameTooltip:AddLine(L.SN_LISTEN_SCAN, 1, .6, .2, true)
    end
    GameTooltip:Show()
end

-- a click: listening on or off
local function click()
    local ok, why = ns.snipe_listen(not listening)
    if not ok then
        ns.say(why == 'empty' and L.SN_LISTEN_EMPTY or why == 'scan' and L.SN_LISTEN_SCAN or L.SN_LISTEN_AWAY)
    end
end

-- the hit the Snipes tab goes to (the newest not gone, while listening); nil without
function ns.snipe_newest_hit()
    same_house()
    return listening and newest_hit() or nil
end

-- what the Snipes tab adds to its name: " (n)" with n hits there now while listening, else ''
function ns.snipe_tab_mark()
    if not listening then
        return ''
    end
    same_house()
    local n = 0
    for _, hit in pairs(hits) do
        n = n + (hit_live(hit) and 1 or 0)
    end
    return n > 0 and format(L.SN_TAB_HITS, n) or ''
end

-- the Snipes tab drawn: glowing and pulsing while there is a hit (made the first time it is asked)
function ns.snipe_tab_draw(tab)
    if not tab then
        return
    end
    local hit = ns.snipe_newest_hit()
    if hit and not tab.snipe_glow then
        local glow = tab:CreateTexture(nil, 'ARTWORK')
        glow:SetColorTexture(1, .82, 0, .45)
        glow:SetAllPoints()
        if glow.SetBlendMode then
            glow:SetBlendMode('ADD')
        end
        tab.snipe_glow = glow
        local pulse = glow.CreateAnimationGroup and glow:CreateAnimationGroup()
        if pulse then
            pulse:SetLooping('BOUNCE')
            local fade = pulse:CreateAnimation('Alpha')
            if fade then
                fade:SetFromAlpha(.2)
                fade:SetToAlpha(1)
                fade:SetDuration(.6)
            end
            tab.snipe_pulse = pulse
        end
    end
    if tab.snipe_glow then
        tab.snipe_glow:SetShown(hit ~= nil)
        local pulse = tab.snipe_pulse
        if pulse then
            if hit and not pulse:IsPlaying() then
                pulse:Play()
            elseif not hit and pulse:IsPlaying() then
                pulse:Stop()
            end
        end
    end
    tab.snipe_hit = hit
end

function draw_button()
    local b = button
    if not b then
        return
    end
    b.label:SetText(listening and L.SN_LISTEN_ON or L.SN_LISTEN_OFF)
    b.lit = listening
end

-- the toggle, built with the window (Window\Frame.lua), in its foot
function ns.snipe_header(parent)
    local b = CreateFrame('Button', nil, parent)
    b:SetSize(110, 18)
    local back = b:CreateTexture(nil, 'BACKGROUND')
    back:SetColorTexture(1, 1, 1, .08)
    back:SetAllPoints()
    local lit = b:CreateTexture(nil, 'HIGHLIGHT')
    lit:SetColorTexture(1, 1, 1, .08)
    lit:SetAllPoints()
    b.label = b:CreateFontString(nil, 'OVERLAY', 'GameFontHighlightSmall')
    b.label:SetJustifyH('CENTER')
    b.label:SetAllPoints()
    b:RegisterForClicks('LeftButtonUp', 'RightButtonUp')
    b:SetScript('OnClick', click)
    b:SetScript('OnEnter', tip)
    b:SetScript('OnLeave', function()
        GameTooltip:Hide()
    end)
    button = b
    draw_button()
    return b
end

-- the toggle as the window is drawn: on the Snipes tab at the auction house only
function ns.snipe_header_draw(here, view)
    if button then
        button:SetShown(here and view == 'snipes' and true or false)
        draw_button()
    end
end
