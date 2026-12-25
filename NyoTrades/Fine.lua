-- The fine history in the game: what the companion program wrote of an item's last 24 hours by clock hour
-- and last 7 days by block of six hours (fetcher/companion.py, fine_found; Store.fine), for the side's
-- curve (Window\Detail.lua: "24h" and, for an item with blocks, "7d"). Nothing here is counted again.
--
-- Companion.lua's NyoTradesCompanion.fine = {at, clock = "local", utc_offset, houses = {[house key] = {at (the
-- house's newest list), hours (the first hour's start: the 24 hours each 3600 seconds after the one before),
-- blocks ("s0,…,s28": the 28 blocks' starts and the end of the last, by this computer's clock, as the game's
-- date() reads it), items = {["key"] = "H|B"}}}}: H the hours, B the blocks, entries by ";", each empty (no
-- list then) or "m,l,h,u" (the usual market of its lists; copper below it to the lowest market and above it
-- to the highest, empty for 0; the mean units listed), the empty ones at the end left off. Only the
-- character's house, only while the part is fresh (STALE_DAYS, as Flips.lua's); an item's text is taken
-- apart when first asked and kept until the companion's table or the house changes; one that does not read
-- as above is none.
--
--   ns.fine_of(key)       nil, or {at, hours = part, blocks = part}: part = {n, starts (n + 1: each place's
--                         start and the end of the last), mid, lo, hi, units ([place] or nil), count (places
--                         with a list)}
--   ns.fine_points(part, width, height, mark, more, now, above)   as ns.chart_points for a part: points
--                         ({place, value, x, y, lo, hi, lo_y, hi_y, units}), the scale's lowest and highest
--                         (the band's too), and the heights of mark and more; a price now one more point
--   ns.fine_label(part, hourly, place)   "14:00", or a block "Mon 06–12" (its start to the next one's)
--   ns.fine_time(at)      "21:47", with the day where it is not today's
--   ns.fine_stand(at)     "As of 21:47" (fine_time's)
local _, ns = ...
local L = ns.L

local type, tonumber, tostring, min, max, format = type, tonumber, tostring, min, max, format
local strmatch, gmatch, date = strmatch, gmatch, date

local DAY = 86400
-- the part older than so many days is not used (as Flips.lua's STALE_DAYS)
local STALE_DAYS = 3
-- the hours and blocks of a part (the companion's store.FINE_HOURS, FINE_BLOCKS); a block's length at least
-- and at most, seconds (6 hours; 5 to 7 where the clock changes, by an hour or half of one)
local HOURS, BLOCKS = 24, 28
local BLOCK_LEAST, BLOCK_MOST = 4 * 3600, 8 * 3600
-- digits of a figure at most; characters of an item's text at most (every entry full)
local MOST_DIGITS = 12
local MOST_TEXT = (HOURS + BLOCKS) * 4 * (MOST_DIGITS + 1)

-- the companion's part and house key the kept items are of, the house, and what was taken apart of them
-- ([key] = parsed or false)
local kept_fine, kept_key, house, parsed = nil, nil, nil, {}

-- the blocks' bounds of a house's text: BLOCKS + 1 times, each later than the one before by a block's length;
-- nil when they do not read
local function bounds_of(text)
    if type(text) ~= 'string' or #text > (BLOCKS + 1) * (MOST_DIGITS + 1) then
        return nil
    end
    local found = {}
    for field in gmatch(text .. ',', '([^,]*),') do
        local at = #field <= MOST_DIGITS and strmatch(field, '^%d+$') and tonumber(field)
        local before = found[#found]
        if not at or before and (at - before < BLOCK_LEAST or at - before > BLOCK_MOST) then
            return nil
        end
        found[#found + 1] = at
    end
    return #found == BLOCKS + 1 and found or nil
end

-- the character's house in the part while it is fresh and whole; nil otherwise
local function house_part()
    local c = type(NyoTradesCompanion) == 'table' and NyoTradesCompanion or nil
    local fine = c and type(c.fine) == 'table' and c.fine or nil
    if not (fine and type(fine.at) == 'number' and ns.now() - fine.at <= STALE_DAYS * DAY) then
        return nil
    end
    local key = ns.house_key and ns.house_key()
    if kept_fine ~= fine or kept_key ~= key then
        kept_fine, kept_key, parsed, house = fine, key, {}, nil
        local h = key and type(fine.houses) == 'table' and fine.houses[key]
        if type(h) == 'table' and type(h.at) == 'number' and type(h.hours) == 'number' and type(h.items) == 'table' then
            local bounds = bounds_of(h.blocks)
            if bounds then
                local starts = {}
                for i = 1, HOURS + 1 do
                    starts[i] = h.hours + (i - 1) * 3600
                end
                house = {at = h.at, items = h.items, hour_starts = starts, block_starts = bounds}
            end
        end
    end
    return house
end

-- a part of an item's text (H or B) taken apart over n places; nil when it does not read
local function part_of(text, n, starts)
    local part = {n = n, starts = starts, mid = {}, lo = {}, hi = {}, units = {}, count = 0}
    local place = 0
    for entry in gmatch(text .. ';', '([^;]*);') do
        place = place + 1
        if place > n then
            return nil
        end
        if entry ~= '' then
            local m, below, above, units = strmatch(entry, '^(%d+),(%d*),(%d*),(%d+)$')
            if not m or #m > MOST_DIGITS or #below > MOST_DIGITS or #above > MOST_DIGITS or #units > MOST_DIGITS then
                return nil
            end
            m, below, above = tonumber(m), tonumber(below) or 0, tonumber(above) or 0
            if m <= 0 or below > m then
                return nil
            end
            part.mid[place], part.lo[place], part.hi[place], part.units[place] = m, m - below, m + above, tonumber(units)
            part.count = part.count + 1
        end
    end
    return part
end

-- an item's text taken apart (see the top); false when it does not read or holds nothing
local function parse(text, h)
    if type(text) ~= 'string' or #text > MOST_TEXT then
        return false
    end
    local hours, blocks = strmatch(text, '^([^|]*)|([^|]*)$')
    if not hours then
        return false
    end
    -- (an empty part is one place without a list: the gmatch above reads "" as one empty entry)
    local h_part, b_part = part_of(hours, HOURS, h.hour_starts), part_of(blocks, BLOCKS, h.block_starts)
    if not h_part or not b_part or h_part.count + b_part.count == 0 then
        return false
    end
    return {at = h.at, hours = h_part, blocks = b_part}
end

function ns.fine_of(key)
    local h = key and house_part()
    if not h then
        return nil
    end
    key = tostring(key)
    local f = parsed[key]
    if f == nil then
        f = parse(h.items[key], h)
        parsed[key] = f
    end
    return f or nil
end

function ns.fine_points(part, width, height, mark, more, now, above)
    local low, high
    for i = 1, part.n do
        if part.mid[i] then
            low, high = min(low or part.lo[i], part.lo[i]), max(high or part.hi[i], part.hi[i])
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
    local steps, span = max(1, part.n - 1 + (now and 1 or 0)), high - low
    local function y(value)
        return span > 0 and (value - low) / span * height or height / 2
    end
    for i = 1, part.n do
        local value = part.mid[i]
        if value then
            points[#points + 1] = {place = i, value = value, x = (i - 1) / steps * width, y = y(value), lo = part.lo[i], hi = part.hi[i],
                lo_y = y(part.lo[i]), hi_y = y(part.hi[i]), units = part.units[i]}
        end
    end
    if now then
        points[#points + 1] = {place = part.n + 1, value = now, x = width, now = true, above = above or nil, y = above and height or y(now)}
    end
    return points, low, high, mark and y(mark), more and y(more)
end

function ns.fine_label(part, hourly, place)
    local start = part.starts[place]
    if hourly then
        return date('%H:%M', start)
    end
    local wday, to = date('*t', start).wday, tonumber(date('%H', part.starts[place + 1])) or 0
    return format(L.FINE_BLOCK, L['WEEKDAY_' .. ((wday + 5) % 7 + 1)], date('%H', start), format('%02d', to == 0 and 24 or to))
end

function ns.fine_time(at)
    local same_day = date('%Y%m%d', at) == date('%Y%m%d', ns.now())
    return date(same_day and '%H:%M' or L.DATE_TIME, at)
end

function ns.fine_stand(at)
    return format(L.FINE_STAND, ns.fine_time(at))
end
