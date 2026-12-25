-- An item's days: what was listed of it, listed anew and gone on each day, from the house's own lists
-- (fetcher/export.py, h.dailyFrom, h.dailyHours and h.daily). Days are UTC days; the part has its own
-- first day (dailyFrom), not the price history's (histFrom). What is listed anew and gone is counted
-- only in the hours the program measured that kind of list on a day: here each day is scaled to a full
-- day (its count x 24 / the hours measured), so that days can be held against each other. The last day
-- (the data's day: today while the data is of today) is measured only in part: its figures are an
-- estimate. "Gone" holds what was sold, but also what ran out or was taken down: the lists cannot tell
-- them apart. Only data fresh enough for the prices (ns.own_house) is read.
--
--   ns.daily(key)   nil without the part, for a key it has not (no measurement), for a malformed
--                   entry, and for one without a single day measured; else {kind ('i' items, 'c'
--                   commodities), from (the day number of place 1), n (the last day's place), today
--                   (the last day's number: the data's day), units, posted, gone ([place]: the units
--                   listed, the day's mean; the units listed anew and gone a full day; nil where not
--                   measured, or measured too few hours: PAST_HOURS, LAST_HOURS), hours ([place]: the
--                   hours measured), estimate (n, where the last day was measured at all; its hours are
--                   hours[n], its figures nil under LAST_HOURS)}.
--                   The units listed where the part has none are those of ns.more (its 30 days, today
--                   the last).
-- Taken apart when first asked and kept until the data changes (another house, h.daily, h.dailyHours,
-- h.dailyFrom or h.at).
local _, ns = ...

local floor, type, tonumber, pairs = floor, type, tonumber, pairs
local strmatch, gmatch = strmatch, gmatch

local DAY = 86400
-- The fewest hours a day's count is scaled up from. The program leaves a day empty only under an hour,
-- and a few units in an hour or two scale to a full day far too high: a past day needs as many hours as
-- the flow figures elsewhere ask for (6), the last day, still being measured, half of that (3).
local PAST_HOURS, LAST_HOURS = 6, 3

-- what was taken apart of which house and part: hours[kind][place], today's place, the entries by key
local seen_house, seen_daily, seen_hours, seen_from, seen_at
local hours_of, last, parsed

-- a part's text as values by place, 1..at most n (by: what a value is divided by); false where it
-- does not read as the companion writes it
local function list(text, n, by)
    local values, place = {}, 0
    for piece in gmatch(text .. ',', '([^,]*),') do
        place = place + 1
        if place > n or not strmatch(piece, '^%d*$') then
            return false
        end
        values[place] = tonumber(piece) and tonumber(piece) / by or nil
    end
    return values
end

local function part()
    local house = ns.own_house()
    local daily = house and house.daily
    if type(daily) ~= 'table' or type(house.dailyFrom) ~= 'number' or type(house.at) ~= 'number' then
        return nil
    end
    if seen_house ~= house or seen_daily ~= daily or seen_hours ~= house.dailyHours or seen_from ~= house.dailyFrom
        or seen_at ~= house.at then
        seen_house, seen_daily, seen_hours, seen_from, seen_at = house, daily, house.dailyHours, house.dailyFrom, house.at
        parsed, hours_of = {}, {}
        last = floor(house.at / DAY) - house.dailyFrom + 1
        local hours = type(house.dailyHours) == 'table' and house.dailyHours or {}
        -- (a kind whose hours do not read has none measured: its days stay empty)
        for kind, name in pairs({i = 'items', c = 'commodities'}) do
            hours_of[kind] = type(hours[name]) == 'string' and list(hours[name], last, 10) or {}
        end
    end
    return last >= 1 and daily or nil
end

-- an entry's text taken apart (see the top); false where it does not read, or has no day measured
local function parse(key, text)
    local kind, u, p, g = strmatch(type(text) == 'string' and text or '', '^([ic])|([^|]*)|([^|]*)|([^|]*)$')
    if not kind then
        return false
    end
    local units, posted, gone = list(u, last, 1), list(p, last, 1), list(g, last, 1)
    if not (units and posted and gone) then
        return false
    end
    local hours, today = hours_of[kind], seen_from + last - 1
    local more = ns.more(key)
    more = more and more.units
    local d = {kind = kind, from = seen_from, n = last, today = today, units = {}, posted = {}, gone = {}, hours = {}}
    local any = false
    for place = 1, last do
        local measured = hours[place]
        -- (the units listed: the part's, else ns.more's day of the same date)
        local listed = units[place]
        if listed == nil and more then
            listed = more[more.n - (last - place)]
        end
        d.units[place] = listed
        if measured and measured > 0 then
            d.hours[place] = measured
            if measured >= (place == last and LAST_HOURS or PAST_HOURS) then
                d.posted[place] = posted[place] and posted[place] * 24 / measured or nil
                d.gone[place] = gone[place] and gone[place] * 24 / measured or nil
                any = any or d.posted[place] ~= nil or d.gone[place] ~= nil
            end
        end
    end
    if not any then
        return false
    end
    d.estimate = d.hours[last] and last or nil
    return d
end

-- The hours a kind of list ('i' items, 'c' commodities) was measured on the past days of the last
-- `days` (the data's own day, measured only in part, left out), and on how many such days the part
-- has: their sum and that count; nil without the part or without that kind's hours (dailyHours)
function ns.daily_measured(kind, days)
    if not (part() and type(seen_hours) == 'table' and type(seen_hours[kind == 'c' and 'commodities' or 'items']) == 'string') then
        return nil
    end
    local hours, sum, counted = hours_of[kind == 'c' and 'c' or 'i'], 0, 0
    for place = math.max(1, last - days + 1), last - 1 do
        sum, counted = sum + (hours[place] or 0), counted + 1
    end
    return sum, counted
end

function ns.daily(key)
    local daily = key and part()
    if not daily then
        return nil
    end
    local d = parsed[key]
    if d == nil then
        d = parse(key, daily[key])
        parsed[key] = d
    end
    return d or nil
end
