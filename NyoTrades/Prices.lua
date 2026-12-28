-- The price data (Data.lua, written by the fetcher; its layout is described in fetcher/export.py) as the
-- rest of the addon asks for it. Data.lua is text per item: an item's text is taken apart the first
-- time it is asked for and kept, so login costs nothing but reading the file.
local _, ns = ...
local L = ns.L

local floor, min, max, tonumber, type, pairs, next, pcall = floor, min, max, tonumber, type, pairs, next, pcall
local strmatch, strfind, gmatch, gsub, strrep, concat = strmatch, strfind, gmatch, gsub, string.rep, table.concat

local DAY = 86400
local SCHEMA = 1
-- whether this game's gear is judged (Game.lua, gear): where it is not (Retail), gear has no price
local GEAR = ns.game.gear
-- (a key's item ID: the number it starts with)
local function key_id(key)
    return tonumber(strmatch(tostring(key), '^(%d+)'))
end
-- prices older than this are not shown: the fetcher has stopped, and they may have moved
local STALE_SECONDS = 3 * DAY
-- the usual price: the mean of the daily markets of the USUAL_DAYS days before today, said only when
-- at least MIN_DAYS of them have one
local USUAL_DAYS = 7
local MIN_DAYS = 3
ns.USUAL_DAYS = USUAL_DAYS

-- the character's own house and its mode's Blackwater house (either nil: not in the data), their keys,
-- and why there is none at all ('missing', 'schema')
local own, neutral, own_key, neutral_key, why

-- the name of the character's own auction house in the data, as "Normal-Alliance" (nil before login)
function ns.house_key()
    return own_key
end

local function fresh(house)
    return house ~= nil and type(house.at) == 'number' and ns.now() - house.at < STALE_SECONDS
end

-- The addon's own history, for when there is no data of the fetcher (or it is too old): what the rounds
-- at the auction house saw (Live.lua leafs through the whole house: each item's lowest price and how
-- many are listed), kept with the saved settings, NyoTradesDB.seen[house key] = {first (the day number
-- of the first look), at (when the last was, Unix seconds), items[item ID as text] =
-- "day;looks;units;p1,p2,..."}: the day of the last value, how many looks that day's value is the mean
-- of, the units listed at the last look, and the lowest price of each day up to that day (empty: not
-- seen), KEEP_DAYS of them at most. A look is kept every SAMPLE_SECONDS at most; an item not seen for
-- FORGET_DAYS goes. The idea is Trade Prince's (core/history.lua: a line per item from its scans; MIT
-- licence); it reads all listings, we only have the lowest price, so ours is a lower, rougher figure.
-- It is shown as a house like the fetcher's (seen_as_house): its text per item made when asked for.
local KEEP_DAYS, SAMPLE_SECONDS, FORGET_DAYS, MOST_LOOKS = 14, 1800, 30, 99
local data_own, last_sample

local function seen_store(make)
    if type(NyoTradesDB) ~= 'table' then
        if not make then
            return
        end
        NyoTradesDB = {}
    end
    local all = NyoTradesDB.seen
    if type(all) ~= 'table' then
        if not make then
            return
        end
        all = {}
        NyoTradesDB.seen = all
    end
    local store = all[own_key]
    if (type(store) ~= 'table' or type(store.items) ~= 'table') and make then
        store = {items = {}}
        all[own_key] = store
    end
    return type(store) == 'table' and type(store.items) == 'table' and store or nil
end

-- an item's line as the fetcher's text for it, "market,low,units,listings|d1,d2,...", the days from..today
local function seen_text(store, key, from, today)
    local last, units, values = strmatch(store.items[key] or '', '^(%d+);%d+;(%d+);(.*)$')
    last = tonumber(last)
    if not last then
        return
    end
    local list, n = {}, 0
    for value in gmatch(values .. ',', '(%d*),') do
        n = n + 1
        list[n] = value
    end
    local days = {}
    for day = from, today do
        local i = n - (last - day)
        days[#days + 1] = i >= 1 and i <= n and list[i] or ''
    end
    local now = last == today and list[n] ~= '' and list[n] or nil
    return (now and now .. ',' .. now .. ',' .. units .. ',1' or ',,,') .. '|' .. concat(days, ',')
end

local function seen_as_house()
    local store = own_key and seen_store()
    if not (store and type(store.at) == 'number' and type(store.first) == 'number') then
        return
    end
    local today = floor(store.at / DAY)
    local from = max(today - KEEP_DAYS + 1, store.first)
    return {at = store.at, histFrom = from, alone = true, deals = {}, items = setmetatable({}, {__index = function(_, key)
        return seen_text(store, key, from, today)
    end})}
end

-- the house the prices are of: the fetcher's while it is fresh, else what the addon saw itself
local function choose()
    own = fresh(data_own) and data_own or seen_as_house() or data_own
end

-- whether the prices are the addon's own, not the fetcher's
function ns.prices_alone()
    return own ~= nil and own.alone == true and fresh(own)
end

-- whether a look at the house is due to be kept
function ns.history_due()
    return own_key ~= nil and ns.now() - (last_sample or 0) >= SAMPLE_SECONDS
end

-- a look at the whole house kept: seen[item ID as text] = {lowest price, units listed}
function ns.history_sample(seen)
    if not own_key then
        return
    end
    local store = seen_store(true)
    local items, now = store.items, ns.now()
    local today = floor(now / DAY)
    store.first = store.first or today
    for key, look in pairs(seen) do
        local price, units = look[1], look[2]
        local last, looks, head, tail = strmatch(items[key] or '', '^(%d+);(%d+);%d+;(.-)([^,]*)$')
        last, looks = tonumber(last), tonumber(looks)
        if not GEAR and ns.unpriced_gear(key_id(key)) then
            -- (gear without a price in this game gets no line: ns.unpriced_gear, below)
        elseif last == today then
            local mean = floor(((tonumber(tail) or price) * looks + price) / (looks + 1) + .5)
            items[key] = today .. ';' .. min(looks + 1, MOST_LOOKS) .. ';' .. units .. ';' .. head .. mean
        elseif last and last < today and today - last < KEEP_DAYS then
            local values = head .. tail .. strrep(',', today - last) .. price
            local _, commas = gsub(values, ',', ',')
            for _ = 1, commas + 1 - KEEP_DAYS do
                values = strmatch(values, '^[^,]*,(.*)$')
            end
            items[key] = today .. ';1;' .. units .. ';' .. values
        else
            items[key] = today .. ';1;' .. units .. ';' .. price
        end
    end
    if store.pruned ~= today then
        store.pruned = today
        for key, line in pairs(items) do
            local last = tonumber(strmatch(line, '^(%d+);'))
            if not last or today - last > FORGET_DAYS then
                items[key] = nil
            end
        end
    end
    store.at, last_sample = now, now
    choose()
end

-- Whether an item (by its ID) is gear that has no price in this game: where the game's gear is not
-- judged (Game.lua, gear: Retail), a piece's price hangs on its item level and bonus IDs, which a plain
-- item key does not tell apart. Neither the data's figures (gear_out, below), nor the addon's own history,
-- nor a reading at the auction house, nor TradeSkillMaster's are taken for it (Scan.lua, Live.lua,
-- Search.lua, Tsm.lua, Window\GoodsTab.lua). Callers ask it only where their own GEAR is false, so that
-- Forever pays nothing for it.
function ns.unpriced_gear(id)
    return not GEAR and type(id) == 'number' and ns.deal_kind ~= nil and ns.deal_kind(nil, id) == 'gear'
end

-- The figures of gear without a price in this game taken out of the own house, once at login (the
-- companion does not know item classes, and plain auctions of armor and weapons may be in its data):
-- what is under an item's key (items, more, flow, known, tsm, daily, lives' items and bases, weekly's
-- items) and the lists whose entries start with one (deals, the outlook's up, down, picks, trade). Every
-- reader then finds nothing of it: prices, levels, usual prices, sales, the market's lists.
local function gear_out(house)
    local lives, weekly, outlook = type(house.lives) == 'table' and house.lives or {}, type(house.weekly) == 'table' and house.weekly or {},
        type(house.outlook) == 'table' and house.outlook or {}
    for _, t in ipairs({house.items, house.more, house.flow, house.known, house.tsm, house.daily, lives.items, lives.bases, weekly.items}) do
        if type(t) == 'table' then
            for key in pairs(t) do
                if ns.unpriced_gear(key_id(key)) then
                    t[key] = nil
                end
            end
        end
    end
    for _, list in ipairs({house.deals, outlook.up, outlook.down, outlook.picks, outlook.trade}) do
        if type(list) == 'table' then
            for i = #list, 1, -1 do
                if ns.unpriced_gear(key_id(list[i])) then
                    tremove(list, i)
                end
            end
        end
    end
end

-- The own history kept under the realm's own key (Game.lua, house_keys: "Realm-<own realm number>",
-- while the data had no house of the realm) moved to the house's key once the data has one, merged:
-- an item's line kept from the store whose line is of the later day (the house's on the same day), the
-- first day the earlier, the last look the later. Journal and stock lines keep the key they were written
-- with: the companion places it by its lists of realms.
local function seen_move(from, to)
    local all = type(NyoTradesDB) == 'table' and type(NyoTradesDB.seen) == 'table' and NyoTradesDB.seen
    local old = all and all[from]
    if not (from and to and from ~= to and type(old) == 'table' and type(old.items) == 'table') then
        return
    end
    local new = all[to]
    if type(new) ~= 'table' or type(new.items) ~= 'table' then
        all[to], all[from] = old, nil
        return
    end
    for key, line in pairs(old.items) do
        local there = new.items[key]
        local mine = type(line) == 'string' and tonumber(strmatch(line, '^(%d+);'))
        local theirs = type(there) == 'string' and tonumber(strmatch(there, '^(%d+);'))
        if mine and (not theirs or mine > theirs) then
            new.items[key] = line
        end
    end
    local first = min(tonumber(new.first) or math.huge, tonumber(old.first) or math.huge)
    new.first = first < math.huge and first or nil
    new.at = max(tonumber(new.at) or 0, tonumber(old.at) or 0)
    all[from] = nil
end

ns.on_login(function()
    local data = NyoTradesData
    -- (data of another game is not read: its houses go before a key is looked for among them; a file
    -- without a game is Forever's, as written before there was another)
    local game = type(data) == 'table' and (data.game == nil and 'forever' or data.game)
    local other = type(data) == 'table' and type(data.houses) == 'table' and data.schema == SCHEMA and game ~= ns.game.id
    if other then
        data.houses = {}
    end
    -- (the keys as the game's profile names them: Game.lua, house_keys; Retail's by the realm, among
    -- the data's houses, with the key its own history had while the data had none of the realm)
    local provisional
    own_key, neutral_key, provisional = ns.game.house_keys(type(data) == 'table' and type(data.houses) == 'table' and data.houses or nil)
    if provisional then
        seen_move(provisional, own_key)
    end
    local kept = seen_store()
    last_sample = kept and kept.at or nil
    if type(data) ~= 'table' or type(data.houses) ~= 'table' then
        why = 'missing'
        choose()
        return
    elseif data.schema ~= SCHEMA then
        why = 'schema'
        data.houses = {}
        choose()
        return
    elseif other then
        why = 'game'
        choose()
        return
    end
    -- the houses of other modes and the other faction are of no use to this character, and a house that
    -- lacks a part (a file cut short) cannot be read: their memory is given back
    for key, house in pairs(data.houses) do
        local whole = type(house) == 'table' and type(house.items) == 'table' and type(house.histFrom) == 'number' and type(house.at) == 'number'
        if not whole or (key ~= own_key and key ~= neutral_key) then
            data.houses[key] = nil
        end
    end
    data_own, neutral = data.houses[own_key], data.houses[neutral_key]
    if not GEAR and data_own then
        gear_out(data_own)
    end
    choose()
end)

-- Why the fetcher's prices of the own house are not there, where the data says it: 'game' (the data is
-- of another game), 'nohouse' (the data has no house of this character); nil otherwise (no data at all
-- or of another format: ns.status_lines says those)
function ns.prices_why()
    if why == 'game' then
        return 'game'
    elseif why == nil and type(NyoTradesData) == 'table' and not data_own then
        return 'nohouse'
    end
end

-- An item's entry in a house, or nil: {market, low, units, listings (as listed when the data was made;
-- nil: not listed then), usual (the usual price, nil while too few days have one), days (how many it
-- rests on), lo and hi (the lowest and highest market of those days)}
local function entry(house, key)
    local parsed = house.parsed
    if not parsed then
        parsed = {}
        house.parsed = parsed
    end
    local e = parsed[key]
    if e == nil then
        e = false
        -- (gear without a price in this game: none, whatever the own history holds; the data's: gear_out)
        local text = (GEAR or not ns.unpriced_gear(key_id(key))) and house.items[key] or nil
        local listed, history = strmatch(text or '', '^([^|]*)|(.*)$')
        if listed then
            local market, low, units, listings = strmatch(listed, '^(%d*),(%d*),(%d*),(%d*)$')
            e = {days = 0, history = history}
            market, low, units, listings = tonumber(market), tonumber(low), tonumber(units), tonumber(listings)
            if market and low and units and listings then
                e.market, e.low, e.units, e.listings = market, low, units, listings
            end
            -- the place in the history (1: the day histFrom) of the day the prices were made: "now" is
            -- that day's, so the usual price is of the days before it, not of the days before today
            local today = floor(house.at / DAY) - house.histFrom + 1
            local place, sum, days = 0, 0, 0
            local lo, hi
            for value in gmatch(history .. ',', '(%d*),') do
                place = place + 1
                local price = tonumber(value)
                if price and place < today and place >= today - USUAL_DAYS then
                    sum, days = sum + price, days + 1
                    if price > 0 then
                        lo, hi = min(lo or price, price), max(hi or price, price)
                    end
                end
            end
            e.days, e.lo, e.hi = days, lo, hi
            e.usual = days >= MIN_DAYS and sum / days or nil
        end
        parsed[key] = e
    end
    return e or nil
end

-- An item's entry in the character's own house (neutral: in its mode's Blackwater house), by its key;
-- nil when the house is not in the data, its prices are too old, or it has nothing of the item.
function ns.price(key, neutral_house)
    local house = neutral_house and neutral or own
    if key and fresh(house) then
        return entry(house, key)
    end
end

-- The offers of the character's own house (fetcher/deals.py), the most profitable first; nil without
-- a house whose prices can be shown. Each {key, id, rest (the market of the listings above the lot,
-- copper), tiers ({unit price, units} of the lot, cheapest first), sat (the hours the item has been
-- listed at the lot's mean unit price or under it, nil when it has not), mean (that price), took and
-- judged (of the item's earlier offers that could be judged, for how many the price held: fetcher/
-- store.py, judge_offers; nil when none were)}. Taken apart at the first asking.
function ns.offers()
    if not fresh(own) then
        return
    elseif type(own.deals) ~= 'table' then
        -- (data without offers: the rounds at the auction house may still find some, Live.lua)
        own.deals = {}
    end
    if not own.offers then
        local list = {}
        for _, text in ipairs(own.deals) do
            local key, rest, lot = strmatch(type(text) == 'string' and text or '', '^(%d[%d:]*)|(%d+)|(.+)$')
            local tiers, cost, count = {}, 0, 0
            for price, units in gmatch(lot or '', '(%d+),(%d+)') do
                tiers[#tiers + 1] = {tonumber(price), tonumber(units)}
                cost, count = cost + price * units, count + units
            end
            if key and #tiers > 0 and count > 0 then
                -- (after the tiers: "|sat", or "|sat|took/judged")
                local took, judged = strmatch(lot, '|%d+|(%d+)/(%d+)$')
                local sat = tonumber(strmatch(lot, '^[^|]*|(%d+)'))
                list[#list + 1] = {key = key, id = tonumber(strmatch(key, '^%d+')), rest = tonumber(rest), tiers = tiers,
                    sat = sat and sat > 0 and sat or nil, mean = floor(cost / count),
                    took = tonumber(took), judged = tonumber(judged)}
            end
        end
        own.offers = list
    end
    return own.offers
end

-- An item's daily markets in the character's own house, for a curve; nil as ns.price. A table kept with
-- the entry: values[place] the market of a day or false, place 1 the day `from` (a day number: Unix
-- time / 86400, whole), place `last` the day the prices were made.
function ns.series(key)
    local e = ns.price(key)
    if not e then
        return
    end
    if not e.series then
        local values, place = {}, 0
        for value in gmatch(e.history .. ',', '(%d*),') do
            place = place + 1
            values[place] = tonumber(value) or false
        end
        -- (the days at the end without a market are left off the text: fetcher/export.py)
        local last = max(place, floor(own.at / DAY) - own.histFrom + 1)
        for i = place + 1, last do
            values[i] = false
        end
        e.series = {values = values, last = last, from = own.histFrom}
    end
    return e.series
end

-- A stretch of a series as points to draw in a box width by height, the first place at the left edge
-- and the last at the right, the lowest value at the bottom and the highest at the top (a flat stretch
-- in the middle). Returns the points ({place, value, x, y}, only days with a market) and the lowest and
-- highest value (nil without any). A value to hold the curve against (mark: TSM's mean) is given room
-- too, and its height is the fourth value returned; so is another (more), its height the fifth.
-- A price now (now) is one more point after the last day, at place last + 1 and the right edge, the days
-- a step to the left for it, and on the scale; with above, it is off the scale (the scale the days'), at
-- the top edge. That point has now = true.
function ns.chart_points(values, first, last, width, height, mark, more, now, above)
    local low, high
    for i = first, last do
        local value = values[i]
        if value then
            low, high = min(low or value, value), max(high or value, value)
        end
    end
    local points = {}
    if not low then
        return points
    end
    if mark then
        low, high = min(low, mark), max(high, mark)
    end
    if more then
        low, high = min(low, more), max(high, more)
    end
    if now and not above then
        low, high = min(low, now), max(high, now)
    end
    local steps, span = max(1, last - first + (now and 1 or 0)), high - low
    for i = first, last do
        local value = values[i]
        if value then
            points[#points + 1] = {place = i, value = value, x = (i - first) / steps * width,
                y = span > 0 and (value - low) / span * height or height / 2}
        end
    end
    if now then
        points[#points + 1] = {place = last + 1, value = now, x = width, now = true, above = above or nil,
            y = above and height or span > 0 and (now - low) / span * height or height / 2}
    end
    return points, low, high, mark and (span > 0 and (mark - low) / span * height or height / 2),
        more and (span > 0 and (more - low) / span * height or height / 2)
end

-- More of an item that turns over much, for its supply and demand over time (fetcher/export.py,
-- more): {units (what was listed of it on each of the last days, today the last at [units.n]; nil for
-- a day without), before ({posted, gone} a day in the week before the last, nil where not measured),
-- times, busy (per slot of the week its price against its own mean and what leaves the lists against
-- its mean slot, in percent; nil while too few lists were read)}; nil for an item without.
local more_of = {}
function ns.more(key)
    if not (key and fresh(own) and type(own.more) == 'table') then
        return
    end
    local m = more_of[key]
    if m == nil then
        local units, before, times, busy = strmatch(own.more[key] or '', '^([^|]*)|([^|]*)|([^|]*)|([^|]*)$')
        if units then
            local function list(text, by)
                local values, n = {}, 0
                for value in gmatch(text .. ',', '([^,]*),') do
                    n = n + 1
                    values[n] = tonumber(value) and tonumber(value) / by or nil
                end
                values.n = n
                return text ~= '' and values or nil
            end
            local posted, gone = strmatch(before, '^(%d+),(%d+)$')
            m = {units = list(units, 1), before = posted and {posted = tonumber(posted) / 10, gone = tonumber(gone) / 10} or nil,
                times = list(times, 10), busy = list(busy, 10)}
        else
            m = false
        end
        more_of[key] = m
    end
    return m or nil
end

-- how many more days of our own history the usual prices need (MIN_DAYS before today); 0 when it has
-- them, nil without a house whose prices can be shown
function ns.history_missing()
    if fresh(own) and type(own.known) == 'table' then
        -- (Forever AH's figures are of weeks)
        return 0
    elseif fresh(own) then
        return max(0, MIN_DAYS - (floor(own.at / DAY) - own.histFrom))
    end
end

-- The fetcher's own house while its prices are the ones shown (nil otherwise), for what else the fetcher
-- wrote into it (Tsm.lua: TradeSkillMaster's figures)
function ns.own_house()
    if fresh(own) and not own.alone then
        return own
    end
end

-- The keys with bonus IDs (gear with an ending, "4575:12726") the own house holds of an item, by its ID (a
-- number): a list, not to be changed, empty where there are none; nil while that is not known yet.
-- It rests on an index over the house's items, made at the first asking and kept with the house
-- (house.ending_keys = {of ([item ID] = {keys}), done}). A house has some 85000 keys and one walk over them
-- takes about 50 ms, which is seen as a hitch, so it is made in parts, ENDINGS_STEP keys at most in a frame,
-- the first in the frame after the asking (who asks is drawing the window); once it is done the window is
-- drawn again, once. A part goes on from the last key of the one before (next), which needs a table no key
-- is added to: nothing writes into the fetcher's items after login (gear_out, at login and on Retail only,
-- takes keys out before anyone asks). The addon's own history as a house (seen_as_house) is written to while
-- playing and has plain IDs only: never walked, nor is anything where gear is not judged or the house is
-- too old, all of which have an empty list at once. A part that fails ends the index as an empty one for the
-- session, without another try.
local ENDINGS_STEP = 5000
local NO_KEYS = {}
local function endings_part(items, of, last)
    for _ = 1, ENDINGS_STEP do
        local key = next(items, last)
        if key == nil then
            return nil
        end
        last = key
        if type(key) == 'string' and strfind(key, ':', 1, true) then
            local id = key_id(key)
            if id then
                local list = of[id]
                if not list then
                    list = {}
                    of[id] = list
                end
                list[#list + 1] = key
            end
        end
    end
    return last
end
local function endings_after(house, index, last)
    C_Timer.After(0, function()
        local ok, at = pcall(endings_part, house.items, index.of, last)
        if ok and at ~= nil then
            endings_after(house, index, at)
            return
        elseif not ok then
            index.of = {}
        end
        index.done = true
        -- (the window's files come after this one)
        if ns.watch_refresh then
            ns.watch_refresh()
        end
    end)
end
function ns.ending_keys(id)
    local house = GEAR and ns.own_house()
    if not house then
        return NO_KEYS
    end
    local index = house.ending_keys
    if not index then
        index = {of = {}, done = false}
        house.ending_keys = index
        endings_after(house, index)
    end
    return index.done and (index.of[id] or NO_KEYS) or nil
end

-- What Forever AH knows of an item in the own house (fetcher/known.py; source: Forever AH,
-- https://forever-ah.com, from Blizzard's API), or nil: {market (a 14-day mean of each day's
-- 10th-percentile price, copper), historical (the same over 60 days, 0 when not known), sold (the
-- auctions of it that leave the lists a day, cancelled ones too: it runs high), days (on how many
-- it was listed), vendor (what a vendor gives for it by Blizzard's item data, 0 when not known: a hint,
-- the game is asked before anything rests on it)}. By the item ID: gear with a random ending is one
-- item there, so nothing for it.
local known_of = {}
function ns.known(id)
    if not (id and fresh(own) and type(own.known) == 'table') then
        return
    end
    local k = known_of[id]
    if k == nil then
        local market, historical, sold, days, vendor = strmatch(own.known[tostring(id)] or '', '^(%d+),(%d+),(%d+),(%d+),?(%d*)$')
        k = market and tonumber(market) > 0 and {market = tonumber(market), historical = tonumber(historical),
            sold = tonumber(sold) / 10, days = tonumber(days), vendor = tonumber(vendor) or 0} or false
        known_of[id] = k
    end
    return k or nil
end

-- What comes and goes of an item on the character's own house, by the fetcher's lists of the last days
-- (fetcher/store.py, add_flow): {posted (the units listed anew a day), gone (the units that left the
-- lists a day: sold, cancelled or run out)}; nil where nothing was measured. Both run a little low:
-- what is listed and bought between two lists is never seen.
local flow_of = {}
function ns.flow(key)
    if not (key and fresh(own) and type(own.flow) == 'table') then
        return
    end
    local f = flow_of[key]
    if f == nil then
        local posted, gone = strmatch(own.flow[key] or '', '^(%d+),(%d+)$')
        f = posted and {posted = tonumber(posted) / 10, gone = tonumber(gone) / 10} or false
        flow_of[key] = f
    end
    return f or nil
end

-- The market of the character's own house as a whole, as the fetcher worked it out (fetcher/outlook.py;
-- what it says is what is, held against the days before: no forecast): {items, auctions, index7, index1
-- (percent up or down against the week before and against yesterday; nil without enough to say),
-- posted, gone (units a day over everything; nil where not measured), rose, judged (of the picks of
-- earlier days, how many rose after), up, down ({key, change (percent), market}), picks ({key, change,
-- market, past (its usual price), sold (a day)}), trade ({key, change (nil where there is none yet),
-- market, sold}: what turns over most a day, the most first), level (how prices stood on each of the
-- last days against their usual, in percent, today the last at [level.n]; nil for a day without),
-- supply (the units listed over all items on each of those days, as level), rising, falling, compared
-- (of the traded items with a price yesterday, how many rose and fell since), posted_days, gone_days
-- (the units listed anew and gone on each of those days, as level), times, busy (per slot of the week,
-- [1] Monday's night and four a day: prices and what leaves the lists, in percent of the week's mean;
-- nil for a slot without enough)}; nil without the fetcher's data.
local outlook_of
function ns.outlook()
    local from = fresh(own) and own.outlook
    if type(from) ~= 'table' then
        return
    end
    if not outlook_of or outlook_of.from ~= from then
        local function number(name)
            return type(from[name]) == 'number' and from[name] or nil
        end
        local function list(name, pattern)
            local lines = {}
            for _, line in ipairs(type(from[name]) == 'table' and from[name] or {}) do
                local key, change, market, past, sold = strmatch(tostring(line), pattern)
                if key then
                    lines[#lines + 1] = {key = key, change = tonumber(change) / 10, market = tonumber(market),
                        past = tonumber(past), sold = sold and tonumber(sold) / 10}
                end
            end
            return lines
        end
        local moved = '^([^,]+),(-?%d+),(%d+)$'
        local function days(name, by)
            local values = {n = 0}
            for piece in gmatch(type(from[name]) == 'string' and from[name] .. ',' or '', '([^,]*),') do
                values.n = values.n + 1
                values[values.n] = tonumber(piece) and tonumber(piece) / by
            end
            return values
        end
        local level, supply = days('level', 10), days('supply', 1)
        local trade = {}
        for _, line in ipairs(type(from.trade) == 'table' and from.trade or {}) do
            local key, change, market, sold = strmatch(tostring(line), '^([^,]+),(-?%d*),(%d+),(%d+)$')
            if key then
                trade[#trade + 1] = {key = key, change = tonumber(change) and tonumber(change) / 10, market = tonumber(market), sold = tonumber(sold) / 10}
            end
        end
        outlook_of = {from = from, items = number('items') or 0, auctions = number('auctions') or 0,
            index7 = number('index7') and from.index7 / 10, index1 = number('index1') and from.index1 / 10,
            posted = number('posted'), gone = number('gone'), rose = number('rose') or 0, judged = number('judged') or 0,
            up = list('up', moved), down = list('down', moved), picks = list('picks', '^([^,]+),(-?%d+),(%d+),(%d+),(%d+)$'), trade = trade, level = level, supply = supply,
            posted_days = days('postedDays', 1), gone_days = days('goneDays', 1), times = days('times', 10), busy = days('busy', 10),
            rising = number('rising') or 0, falling = number('falling') or 0, compared = number('compared') or 0}
    end
    return outlook_of
end

-- when the own house's prices were made (Unix seconds), nil without one that can be shown
function ns.prices_made()
    return fresh(own) and own.at or nil
end

-- when the fetcher's data of the own house was made, also when it is too old to be shown (the
-- companion's page says how old it is); nil without such data
function ns.prices_data_at()
    return data_own and type(data_own.at) == 'number' and data_own.at or nil
end

-- An item link as the key its prices are under: the item ID, and for gear with a random ending the
-- ending's bonus IDs after it ("4575:12726"; fetcher/forever.py, item_key). A link's fields after
-- "item:" are the ID, twelve others, then how many bonus IDs follow and the IDs themselves (Seen in
-- Trade Prince's notes, 2026-10-20: Medicine Staff of the Wolf is item:4575::::::::24:1487::1:1:12726:…).
-- Second value: the item ID. Where the game's gear is not judged (Game.lua, gear: Retail, whose data has
-- plain item IDs only) the key is the plain ID, whatever bonus IDs the link carries (a trade good's link
-- may carry some), and none for gear (ns.unpriced_gear), the ID still second.
function ns.link_key(link)
    local fields = strmatch(link, 'item:([%-%d:]+)')
    if not fields then
        return
    end
    local parts, count = {}, 0
    for field in gmatch(fields .. ':', '([^:]*):') do
        count = count + 1
        parts[count] = field
    end
    local id = tonumber(parts[1])
    if not id then
        return
    elseif not GEAR then
        if ns.unpriced_gear(id) then
            return nil, id
        end
        return tostring(id), id
    end
    local bonus_count = tonumber(parts[13]) or 0
    if bonus_count == 0 then
        return tostring(id), id
    end
    local bonus = {}
    for i = 1, bonus_count do
        bonus[i] = tonumber(parts[13 + i])
        if not bonus[i] then
            return tostring(id), id
        end
    end
    sort(bonus)
    return id .. ':' .. table.concat(bonus, ':'), id
end

-- "5 min", "3 h", "2 d"
function ns.age_text(seconds)
    if seconds < 3600 then
        return format(L.AGE_MINUTES, floor(seconds / 60))
    elseif seconds < 2 * DAY then
        return format(L.AGE_HOURS, floor(seconds / 3600))
    end
    return format(L.AGE_DAYS, floor(seconds / DAY))
end

-- /nyo: what is loaded, in words
function ns.status_lines()
    if why == 'missing' then
        return {L.STATUS_NO_DATA}
    elseif why == 'schema' then
        return {L.STATUS_SCHEMA}
    elseif why == 'game' then
        -- (where houses go by realm, which realm to choose in the companion: its second sentence)
        return {ns.game.realms and L.STATUS_GAME .. ' ' .. L.STATUS_REALM_HINT or L.STATUS_GAME}
    end
    local lines = {}
    for i, pair in ipairs({{own_key, own}, {neutral_key, neutral}}) do
        local key, house = pair[1], pair[2]
        if house then
            local count = 0
            for _ in pairs(house.items) do
                count = count + 1
            end
            lines[#lines + 1] = format(L.STATUS_HOUSE, key, count, ns.age_text(ns.now() - house.at))
            if not fresh(house) then
                lines[#lines + 1] = L.STATUS_STALE
            end
        elseif i == 1 then
            -- (a Blackwater house not in the data is a choice of config.json's, not said; where houses go
            -- by realm, the realm is chosen in the companion)
            lines[#lines + 1] = ns.game.realms and L.STATUS_NO_REALM or format(L.STATUS_NO_HOUSE, key)
        end
    end
    if ns.tsm_here() then
        lines[#lines + 1] = L.STATUS_TSM
    end
    return lines
end
