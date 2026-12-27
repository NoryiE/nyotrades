-- The jump log's figures in the game: what the companion program wrote of them (fetcher/companion.py,
-- flips_found; their rule fetcher/jumps.py's house_findings, the same the app's Flips view shows). Nothing
-- here counts anything again: the game says the companion's counts and typical figures as they are, and
-- only checks a candidate again against what it knows now (Jumps.lua, Buyup.lua).
--
-- Companion.lua's NyoTradesCompanion.flips = {at, clock = "local", utc_offset, houses = {[house key] = {done
-- = true (the log is built), items = {[item ID] = "…"}}}}: an item's text is whole numbers by commas
-- (jumps.beat_text): its counted jumps in 30 and in 90 days, their middle factor x 10 and length in
-- minutes, the newest's start (Unix seconds), factor, minutes, whether it runs (1) and is coarse (1, whole
-- days), the weekdays its jumps mostly start on as digits (1 Monday ... 7 Sunday; empty: none), the first
-- hour of the six they mostly start in (by this computer's clock, as the game's date() reads it, as
-- Hours.lua's hours; empty: none), whether it is a candidate to stock (1), its base (copper; empty: none).
-- Only the character's house, only while the program's figures are fresh (STALE_DAYS, as Hours.lua's and
-- Prices.lua's) and its log is built. An item's text is taken apart when first asked and kept until the
-- companion's table or the house changes; one that does not read as above is none (no figure of it said).
--
--   ns.flips_of(key)      nil, or {j30, j90, factor, minutes, last = {start, factor, minutes, running,
--                         coarse}, days = {weekdays}, from (an hour, nil without), cand, base (nil without)}
--   ns.flip_candidates()  the companion page's list "Flipped often, cheap now" (Advisor.lua): {{key, units,
--                         cost, score, said}}, the highest flip potential first, MOST_ROWS at most. A
--                         candidate of the companion's that the game finds now not running (ns.jump_now),
--                         under BACK_NEAR times its base (ns.jump_cheap), of a flip potential of
--                         POTENTIAL_LEAST or more, and of which units fit (ns.stock_units: Buyup.lua's rule,
--                         this character's gold); worked out once per version of what it reads, never a frame
local _, ns = ...
local L = ns.L

local type, tonumber, tostring, floor, max, format, ipairs, pairs, sort = type, tonumber, tostring, floor, max, format, ipairs, pairs, sort
local strmatch, gmatch, gsub = strmatch, gmatch, gsub

local DAY = 86400
-- the program's figures older than so many days are not used (as Hours.lua's STALE_DAYS, Prices.lua's
-- STALE_SECONDS)
local STALE_DAYS = 3
-- the fields of an item's text, and the digits of a figure at most (more: the text does not read)
local FIELDS, MOST_DIGITS = 13, 12
-- the flip potential a candidate needs to be listed (an estimate: under it the market's part alone could
-- carry an item that seldom jumps)
local POTENTIAL_LEAST = 50
-- rows of the list at most (as Advisor.lua's MOST_ROWS)
local MOST_ROWS = 5
-- the days the counts are of (the companion's WINDOW and CANDIDATE_DAYS); a count of the shorter under
-- SHORT_LEAST is said of the longer
local SHORT_DAYS, LONG_DAYS, SHORT_LEAST = 30, 90, 2
-- minutes under which jumps that held are said to have held under an hour
local SHORT_MINUTES = 45
-- the latest start that reads (Unix seconds, some 2096): a figure past it is none, date() reads every other
local LATEST_START = 4000000000

-- the companion's table and house key the kept items are of, the house's items, what was taken apart of
-- them ([item ID] = figures or false), and the list with what it was worked out from
local kept_flips, kept_key, items, parsed = nil, nil, nil, {}
local listed, listed_sign

-- the house's items while the program's figures are fresh and its log is built; nil otherwise
local function house_items()
    local c = type(NyoTradesCompanion) == 'table' and NyoTradesCompanion or nil
    local flips = c and type(c.flips) == 'table' and c.flips or nil
    if not (flips and type(flips.at) == 'number' and ns.now() - flips.at <= STALE_DAYS * DAY) then
        return nil
    end
    local key = ns.house_key and ns.house_key()
    local house = key and type(flips.houses) == 'table' and flips.houses[key]
    if not (type(house) == 'table' and house.done == true and type(house.items) == 'table') then
        return nil
    end
    if kept_flips ~= flips or kept_key ~= key then
        kept_flips, kept_key, items, parsed = flips, key, house.items, {}
    end
    return items
end

-- an item's text taken apart (see the top); false when it does not read
local function parse(text)
    if type(text) ~= 'string' or #text > FIELDS * (MOST_DIGITS + 1) then
        return false
    end
    local fields, n = {}, {}
    for field in gmatch(text .. ',', '([^,]*),') do
        fields[#fields + 1] = field
    end
    if #fields ~= FIELDS then
        return false
    end
    for i, field in ipairs(fields) do
        if field ~= '' then
            if #field > MOST_DIGITS or not strmatch(field, '^%d+$') then
                return false
            end
            n[i] = tonumber(field)
        end
    end
    for _, i in ipairs({1, 2, 3, 4, 5, 6, 7, 8, 9, 12}) do
        if not n[i] then
            return false
        end
    end
    local days, named = {}, {}
    for digit in gmatch(fields[10], '%d') do
        local weekday = tonumber(digit)
        if weekday < 1 or weekday > 7 or named[weekday] then
            return false
        end
        days[#days + 1], named[weekday] = weekday, true
    end
    if n[5] > LATEST_START or n[11] and n[11] > 23 or n[8] > 1 or n[9] > 1 or n[12] > 1 then
        return false
    end
    return {j30 = n[1], j90 = n[2], factor = n[3] / 10, minutes = n[4],
        last = {start = n[5], factor = n[6], minutes = n[7], running = n[8] == 1, coarse = n[9] == 1},
        days = days, from = n[11], cand = n[12] == 1, base = n[13] and n[13] > 0 and n[13] or nil}
end

function ns.flips_of(key)
    local id = tonumber(strmatch(tostring(key or ''), '^(%d+)$'))
    local list = id and house_items()
    if not list then
        return nil
    end
    local f = parsed[id]
    if f == nil then
        f = parse(list[id] or list[tostring(id)])
        parsed[id] = f
    end
    return f or nil
end

-- a factor as said: whole, else to a tenth in the language's way ("3,5")
local function factor_text(factor)
    if factor == floor(factor) then
        return format('%d', factor)
    end
    return (gsub(format('%.1f', factor), '%.', L.GEAR_DECIMAL))
end

-- how long the jumps held, as a sentence says it: in hours (one at least), from two days on in days
local function length_text(minutes)
    if minutes >= 2 * 1440 then
        return format(L.D_FJ_DAYS, floor(minutes / 1440 + .5))
    end
    local hours = max(1, floor(minutes / 60 + .5))
    return hours == 1 and L.ADV_FLIP_HOUR or format(L.ADV_FLIP_HOURS, hours)
end

-- a candidate's words: how often and how it jumped (the counts of 30 days, of 90 where those are under
-- SHORT_LEAST), then the rule of the units
local function said(f)
    local count, days = f.j30, SHORT_DAYS
    if f.j30 < SHORT_LEAST then
        count, days = f.j90, LONG_DAYS
    end
    local share, sale_days = ns.stock_rule()
    -- (under SHORT_MINUTES they held "under an hour", not "about an hour")
    local first = f.minutes < SHORT_MINUTES and format(L.ADV_FLIP_SAID_SHORT, count, days, factor_text(f.factor))
        or format(L.ADV_FLIP_SAID, count, days, factor_text(f.factor), length_text(f.minutes))
    return first .. '\n' .. format(L.ADV_FLIP_BUY, share, sale_days)
end

function ns.flip_candidates()
    local list = house_items()
    if not list then
        return {}
    end
    local gold = GetMoney and GetMoney() or 0
    local sign = tostring(kept_flips) .. ':' .. kept_key .. ':' .. tostring(ns.live_version and ns.live_version() or '') .. ':' .. gold .. ':' .. ns.vendor_version()
    if listed_sign == sign then
        return listed
    end
    local found = {}
    for id in pairs(list) do
        local key = tostring(id)
        local f = ns.flips_of(key)
        if f and f.cand and not (ns.jump_now and ns.jump_now(key)) then
            local price = ns.jump_cheap and ns.jump_cheap(key, f.base)
            local score = price and ns.flip_potential and ns.flip_potential(key)
            -- (none a vendor sells for as little: Vendors.lua)
            if score and score >= POTENTIAL_LEAST and not ns.vendor_beats(key, price) then
                local _, held = ns.held_of(key, tonumber(key))
                local units = ns.stock_units(price, ns.sold_a_day and ns.sold_a_day(key), held, gold)
                if units > 0 then
                    found[#found + 1] = {key = key, units = units, cost = units * price, score = score, said = said(f)}
                end
            end
        end
    end
    sort(found, function(a, b)
        if a.score ~= b.score then
            return a.score > b.score
        end
        return a.key < b.key
    end)
    for i = #found, MOST_ROWS + 1, -1 do
        found[i] = nil
    end
    listed, listed_sign = found, sign
    return found
end
