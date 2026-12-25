-- The hours of the day: when an item sells best and when it is cheapest, as the companion program
-- counted them (fetcher/hours.py; Companion.lua's NyoTradesCompanion.hours, its shape in
-- fetcher/companion.py). Nothing here counts anything: it reads the program's spans against the
-- clock and says them. No window here: Window\Detail.lua and Advisor.lua show the sentences.
--
--   ns.hours_of(item[, t])        an item's spans for today's kind of day and the other, whether now lies
--                                 in a selling or buying span, when the next one starts, and the basis;
--                                 nil when nothing is known of it
--   ns.hours_house([t])           the same of the house as a whole (its rough shape), with its progress
--   ns.hours_words(item, mode, name[, duration, t])   an item's hours in sentences; nil without any
--   ns.hours_house_words(claim_only[, t])              the house's in a sentence (or its progress)
--   ns.hours_advice(named, here[, t])                  the companion page's paragraph and list rows
--   ns.hours_version([t])         what the sentences turn on (the data's time, the clock's hour)
--   ns.hours_curve()              the house's share of a day's sales by the hour, for the chance to sell
--                                 (Chance.lua): {weekday = {24 weights}, weekend = {...}}, each kind only
--                                 where the program wrote it (house.curve, "s0,…,s23": thousandths of
--                                 the day, hour 0 first), a weight = share x 24 / 1000; nil without any.
--                                 The hours by the same clock as the spans, each by the kind of its own day
--
-- The clock: the program counted the hours by this computer's local clock, and the game's date() on
-- the same computer reads the same one, so "now" and "today" are taken from time() and date(). Each
-- hour is judged by the kind of its own day: Friday 23:00 is a weekday hour, Saturday 0:00 a weekend
-- hour, as the program counted each list by its own local day. A weekday span {23, 1} so is Monday to
-- Friday 23:00-23:59 and Monday to Friday 0:00-1:59; on Saturday at 0:30 the weekend's spans hold.
-- A span {first, last} covers first:00 to last:59 and is said "between first and last + 1".
local _, ns = ...
local L = ns.L

local format, floor, ipairs, type, tonumber, tostring, sort = format, floor, ipairs, type, tonumber, tostring, sort
local strmatch, concat = strmatch, table.concat

local DAY, HOUR = 86400, 3600
-- a selling span that starts within so many hours makes an item one that matters now on the
-- companion's page (an estimate: an evening's planning ahead)
local SOON_HOURS = 3
-- the program's hours older than so many days are said with their age: it has not been running (as
-- Prices.lua's STALE_SECONDS for the prices)
local STALE_DAYS = 3
-- older than so many days they are not said at all, only that they are too old (an estimate: a month
-- on, a game's habits may have moved)
local DROP_DAYS = 30
-- item lines on the companion's page at most; rows of its list at most (as Advisor.lua's MOST_ROWS)
local MOST_ITEMS, MOST_ROWS = 3, 5
-- how far ahead the next span is looked for: two days, so that a Saturday evening finds Monday's
-- evening when the weekend has no span
local AHEAD_HOURS = 48
-- what the program needs, where Companion.lua does not say (hours.py: LEAST_DAYS, ITEM_DAYS)
local NEED = {days = 14, weekday = 10, weekend = 4}
local KINDS = {'weekday', 'weekend'}
local OTHER = {weekday = 'weekend', weekend = 'weekday'}

-- the computer's clock now (the game's time(); plain Lua's os.time outside the game)
local function clock()
    return time and time() or os.time()
end

local function hours_table()
    local h = type(NyoTradesCompanion) == 'table' and NyoTradesCompanion.hours
    return type(h) == 'table' and h or nil
end

-- how old the program's hours are, in seconds (nil when it does not say)
local function age_of(h)
    return type(h.at) == 'number' and h.at > 0 and ns.now() - h.at or nil
end

-- the house the character trades at, in the program's hours (nil when it counts none for it)
local function house_of(h)
    local key = ns.house_key and ns.house_key()
    local house = key and type(h.houses) == 'table' and h.houses[key]
    return type(house) == 'table' and house or nil
end

local function need_of(h)
    local need = type(h.need) == 'table' and h.need or {}
    local function number(name)
        return type(need[name]) == 'number' and need[name] or NEED[name]
    end
    return {days = number('days'), weekday = number('weekday'), weekend = number('weekend')}
end

-- An hour 0-23, else nil
local function hour_of(value)
    return type(value) == 'number' and value == floor(value) and value >= 0 and value <= 23 and value or nil
end

-- spans as given: a list of {first, last}; nil when not given (too little data) or none reads as a span;
-- {} as given (no hour stands out)
local function spans_of(list)
    if type(list) ~= 'table' then
        return nil
    end
    local spans = {}
    for _, span in ipairs(list) do
        local first, last = type(span) == 'table' and hour_of(span[1]), type(span) == 'table' and hour_of(span[2])
        if first and last then
            spans[#spans + 1] = {first, last}
        end
    end
    if #spans == 0 and #list > 0 then
        return nil
    end
    return spans
end

local function covers(spans, hour)
    for _, span in ipairs(spans) do
        local first, last = span[1], span[2]
        if first <= last and hour >= first and hour <= last or first > last and (hour >= first or hour <= last) then
            return true
        end
    end
    return false
end

-- a kind of day as given: its basis and its spans; nil when not given
local function side_of(raw)
    if type(raw) ~= 'table' then
        return nil
    end
    local function number(name)
        return type(raw[name]) == 'number' and floor(raw[name]) or nil
    end
    return {days = number('days'), gone_days = number('gone_days'), looks = number('looks'), gone = number('gone'),
        sell = spans_of(raw.sell), buy = spans_of(raw.buy), posted = spans_of(raw.posted), unknown = spans_of(raw.unknown)}
end

-- The hours ahead, from the start of this one: {hour, kind, days (0 today, 1 tomorrow...), t}, the
-- first of them this hour; worked out once an hour (the hour's own seconds in its key: at the autumn
-- clock change the same hour of the clock comes twice)
local line, line_of
local function timeline(t)
    local stamp = date('%Y%m%d%H', t) .. ':' .. (t - t % HOUR)
    if line_of == stamp then
        return line
    end
    local here = date('*t', t)
    local start = t - here.min * 60 - here.sec
    line, line_of = {}, stamp
    local days, day = 0, here.day
    for k = 0, AHEAD_HOURS do
        local at = start + k * HOUR
        local that = date('*t', at)
        if that.day ~= day then
            days, day = days + 1, that.day
        end
        line[k + 1] = {hour = that.hour, kind = (that.wday == 1 or that.wday == 7) and 'weekend' or 'weekday', days = days, t = at}
    end
    return line
end

-- Reads an item's or the house's entry ({weekday, weekend}) against the clock: nil when neither kind
-- of day is given. sides by kind; now_<side> (now in such a span), next_<side> {hour, kind, days, ahead
-- (seconds from now)} (nil: none within AHEAD_HOURS), for sell, buy and posted.
local function reading(entry, h, t)
    if type(entry) ~= 'table' then
        return nil
    end
    local sides = {weekday = side_of(entry.weekday), weekend = side_of(entry.weekend)}
    if not (sides.weekday or sides.weekend) then
        return nil
    end
    t = t or clock()
    local ahead = timeline(t)
    local kind = ahead[1].kind
    local age = age_of(h)
    local r = {kind = kind, other_kind = OTHER[kind], hour = ahead[1].hour, sides = sides, today = sides[kind], other = sides[OTHER[kind]],
        need = need_of(h), at = h.at, age = age, stale = age ~= nil and age > STALE_DAYS * DAY or nil}
    for _, which in ipairs({'sell', 'buy', 'posted'}) do
        local before
        for k, slot in ipairs(ahead) do
            local side = sides[slot.kind]
            local inside = side and side[which] and covers(side[which], slot.hour) or false
            if k == 1 then
                r['now_' .. which] = inside
            elseif inside and not before then
                r['next_' .. which] = {hour = slot.hour, kind = slot.kind, days = slot.days, ahead = slot.t - t}
                break
            end
            before = inside
        end
    end
    return r
end

-- the program's hours while they are not too old to be said; with them the house
local function usable()
    local h = hours_table()
    if not h then
        return nil
    end
    local age = age_of(h)
    if age and age > DROP_DAYS * DAY then
        return nil, nil, true
    end
    return h, house_of(h)
end

-- an item's number, of an ID or a plain key ("2770"); nil for a key with bonus IDs ("4575:12726"): the
-- program counts no gear by its bonus IDs, and the plain item's hours are not that piece's
local function id_of(item)
    return type(item) == 'number' and item or tonumber(strmatch(tostring(item or ''), '^(%d+)$'))
end

function ns.hours_of(item, t)
    local h, house = usable()
    local id = id_of(item)
    local items = house and id and type(house.items) == 'table' and house.items
    local entry = items and (items[id] or items[tostring(id)])
    return entry and reading(entry, h, t) or nil
end

-- The house as a whole: nil without the program's hours for it. Its rough shape where there is one
-- (reading's fields; rough: the program's flag), and always measured (days it was measured on), need.
function ns.hours_house(t)
    local h, house = usable()
    if not (h and house) then
        return nil
    end
    local r = reading(house.all, h, t) or {age = age_of(h)}
    r.rough = type(house.all) == 'table' and house.all.rough == true or nil
    r.measured = type(house.measured_days) == 'number' and floor(house.measured_days) or type(house.days) == 'number' and floor(house.days) or 0
    r.need = r.need or need_of(h)
    r.stale = r.age ~= nil and r.age > STALE_DAYS * DAY or nil
    return r
end

-- The house's curve (see the top): taken apart once a string, kept by it; a kind whose string is not 24
-- whole numbers of at least 0, or sums to 0, is not there
local curve_of = {}
-- (the two kinds as last given out, apart from the strings' cache: the same table while they stay)
local curve_both
local function curve_kind(text)
    if type(text) ~= 'string' then
        return nil
    end
    local kept = curve_of[text]
    if kept == nil then
        kept = false
        local weights, sum = {}, 0
        for piece in gmatch(text .. ',', '([^,]*),') do
            local share = strmatch(piece, '^%s*(%d+)%s*$') and tonumber(piece)
            if not share or #weights >= 24 then
                weights = nil
                break
            end
            weights[#weights + 1] = share * 24 / 1000
            sum = sum + share
        end
        if weights and #weights == 24 and sum > 0 then
            kept = weights
        end
        curve_of[text] = kept
    end
    return kept or nil
end

function ns.hours_curve()
    local _, house = usable()
    local curve = house and type(house.curve) == 'table' and house.curve
    if not curve then
        return nil
    end
    local weekday, weekend = curve_kind(curve.weekday), curve_kind(curve.weekend)
    if not (weekday or weekend) then
        return nil
    end
    if not (curve_both and curve_both.weekday == weekday and curve_both.weekend == weekend) then
        curve_both = {weekday = weekday, weekend = weekend}
    end
    return curve_both
end

-- what the sentences turn on: the data's time, the clock's hour (and so the day)
function ns.hours_version(t)
    local h = hours_table()
    return h and tostring(h.at) .. ':' .. date('%Y%m%d%H', t or clock()) or ''
end

-- "between 19 and 23" (of {19, 22}), several joined
local function spans_text(spans)
    local said = {}
    for i, span in ipairs(spans) do
        said[i] = format(L.HR_SPAN, span[1], span[2] + 1)
    end
    if #said <= 1 then
        return said[1] or ''
    end
    return concat(said, ', ', 1, #said - 1) .. L.HR_AND .. said[#said]
end

local function day_word(kind)
    return kind == 'weekend' and L.HR_WEEKEND or L.HR_WEEKDAY
end

-- "at 19", "tomorrow at 19", "the day after tomorrow at 19"
local function when_text(next)
    return format(next.days == 0 and L.HR_AT or next.days == 1 and L.HR_AT_TOMORROW or L.HR_AT_LATER, next.hour)
end

-- a count said in a sentence: the text's "_ONE" form for one
local function counted(key, n)
    return n == 1 and L[key .. '_ONE'] or format(L[key], n)
end

-- what a side's claim rests on: of selling the days and the units gone, of buying the days and the looks
local function basis_words(side, which)
    if which == 'sell' and side.days and side.gone then
        return format(L.HR_BASIS_SELL, counted('HR_N_DAYS', side.days), counted('HR_N_SOLD', side.gone))
    elseif which == 'buy' and side.days and side.looks then
        return format(L.HR_BASIS_BUY, counted('HR_N_DAYS', side.days), counted('HR_N_LOOKS', side.looks))
    end
end

local function stale_words(r)
    return r.stale and format(L.HR_STALE, ns.age_text(r.age)) or nil
end

-- whether a kind of day names anything of an item yet (sell or buy, a span or none standing out)
local function claims(side)
    return side ~= nil and (side.sell ~= nil or side.buy ~= nil)
end

local function progress_words(r, kinds)
    local function days(kind)
        return r.sides[kind] and r.sides[kind].days or 0
    end
    if #kinds == 2 then
        return format(L.HR_PROGRESS_BOTH, days('weekday'), r.need.weekday, days('weekend'), r.need.weekend)
    elseif #kinds == 1 then
        return format(kinds[1] == 'weekend' and L.HR_PROGRESS_WEEKEND or L.HR_PROGRESS_WEEKDAY, days(kinds[1]), r.need[kinds[1]])
    end
end

-- An item's hours in sentences, for where it is looked at:
--   'sell'  posting it (the Sell tab): when most is bought, whether now is such a time, else when the
--           next begins, and with duration (hours) whether an auction posted now is still up then
--   'up'    an auction of it is up (My auctions): the same, "now" said as such a time
--   'buy'   buying it (deals, the search): when it is cheapest; a deal is never held back for it
--   'item'  looked at otherwise: both, without now
-- Then what it rests on, the hours it cannot judge, and its age. Where a kind of day names nothing yet,
-- how far the program is. nil when nothing is known of the item.
function ns.hours_words(item, mode, name, duration, t)
    local r = name and ns.hours_of(item, t)
    if not r then
        return nil
    end
    local said, basis = {}, nil
    local wants = mode == 'buy' and {'buy'} or mode == 'item' and {'sell', 'buy'} or {'sell'}
    for _, which in ipairs(wants) do
        -- (today's kind of day where it names this side, else the other's)
        local kind = r.today and r.today[which] and r.kind or r.other_kind
        local side = r.sides[kind]
        local spans = side and side[which]
        if spans then
            local upper = which == 'sell' and 'HR_SELL' or 'HR_BUY'
            said[#said + 1] = #spans > 0 and format(L[upper], name, day_word(kind), spans_text(spans)) or format(L[upper .. '_FLAT'], name, day_word(kind))
            basis = basis or side
            if #spans > 0 and which == 'sell' and mode ~= 'item' then
                if r.now_sell then
                    said[#said + 1] = mode == 'sell' and L.HR_NOW_SELL or L.HR_NOW_SUCH
                elseif r.next_sell then
                    local when = when_text(r.next_sell)
                    -- (posted now, it is up an hour of the window at least; else it ends within the window's
                    -- first hour, only just reaching it; else before it)
                    local ahead, up = r.next_sell.ahead, type(duration) == 'number' and duration * HOUR or 0
                    if mode == 'sell' and up > 0 then
                        said[#said + 1] = format(ahead + HOUR <= up and L.HR_NEXT_COVERS or ahead < up and L.HR_NEXT_EDGE or L.HR_NEXT_SHORT, when, duration)
                    else
                        said[#said + 1] = format(L.HR_NEXT, when)
                    end
                end
            elseif #spans > 0 and which == 'buy' and r.now_buy then
                said[#said + 1] = L.HR_NOW_SUCH
            end
            said[#said + 1] = basis_words(side, which)
        end
    end
    if basis and basis.unknown and #basis.unknown > 0 then
        said[#said + 1] = format(L.HR_UNKNOWN, spans_text(basis.unknown))
    end
    -- (how far it is: of both kinds of day while nothing is said, else of today's where it lacks)
    local lacking = {}
    for _, kind in ipairs(KINDS) do
        if not claims(r.sides[kind]) and (not basis or kind == r.kind) then
            lacking[#lacking + 1] = kind
        end
    end
    said[#said + 1] = progress_words(r, lacking)
    if #said == 0 then
        return nil
    end
    said[#said + 1] = stale_words(r)
    return concat(said, ' ')
end

-- The house in a sentence: when most is bought and posted (today's kind of day where it names it).
-- claim_only: that sentence or nil; else also how far the program is, that it counts no hours for this
-- house, or that they are too old.
function ns.hours_house_words(claim_only, t)
    local h, house, dropped = usable()
    if not h then
        return not claim_only and dropped and L.HR_DROPPED or nil
    elseif not house then
        return not claim_only and L.HR_HOUSE_NONE or nil
    end
    local r = ns.hours_house(t)
    local said
    if r.sides then
        local function names(side)
            return side and (side.sell or side.posted) and true or false
        end
        local kind = names(r.today) and r.kind or names(r.other) and r.other_kind or nil
        local side = kind and r.sides[kind]
        if side then
            local rough = r.rough and L.HR_ROUGH or ''
            local sell = side.sell and #side.sell > 0 and spans_text(side.sell)
            local posted = side.posted and #side.posted > 0 and spans_text(side.posted)
            said = sell and posted and format(L.HR_HOUSE_BOTH, day_word(kind), sell, posted, rough) or sell and format(L.HR_HOUSE_SELL, day_word(kind), sell, rough)
                or posted and format(L.HR_HOUSE_POSTED, day_word(kind), posted, rough) or format(L.HR_HOUSE_FLAT, day_word(kind), rough)
        end
    end
    if not said then
        if claim_only then
            return nil
        end
        said = r.measured >= r.need.days and L.HR_HOUSE_NOTHING or r.measured == 0 and format(L.HR_HOUSE_START, r.need.days)
            or r.measured == 1 and format(L.HR_HOUSE_PROGRESS_ONE, r.need.days) or format(L.HR_HOUSE_PROGRESS, r.measured, r.need.days)
    end
    local old = stale_words(r)
    return old and said .. ' ' .. old or said
end

-- The companion page's paragraph "Time of day" and its list: the house's sentence, then at most
-- MOST_ITEMS of the items the player holds or has up whose selling span is now or begins within
-- SOON_HOURS (now first, then the soonest), the rest in the list (MOST_ROWS rows). named(key): the
-- item's name as the page says it, nil while it loads (Advisor.lua). nil without the program's hours.
function ns.hours_advice(named, here, t)
    if not hours_table() then
        return nil, {}
    end
    local said = {ns.hours_house_words(false, t)}
    local h, house = usable()
    if not (h and house) then
        return said[1], {}
    end
    -- (what the player holds and has up, an item once: the bags first)
    local mine, order = {}, {}
    local function add(key, units, auction)
        local id = id_of(key)
        if not id then
            return
        end
        local its = mine[id]
        if not its then
            its = {key = key, id = id, units = 0}
            mine[id], order[#order + 1] = its, its
        end
        its.units = its.units + (units or 0)
        its.auction = its.auction or not its.bags and auction or nil
        its.bags = its.bags or not auction
    end
    -- (what the player holds to sell: the bank's goods as remembered too, Bank.lua; a good time to sell
    -- is one to fetch them for. Its row opens the Sell tab, which lists them)
    for _, item in ipairs(ns.held_items and (ns.held_items()) or {}) do
        add(item.key, item.count + (item.bank or 0))
    end
    for _, auction in ipairs(ns.own_auctions and (ns.own_auctions()) or {}) do
        if not auction.sold and auction.key then
            add(auction.key, auction.count, auction.id)
        end
    end
    local soon, known = {}, false
    for _, its in ipairs(order) do
        local r = ns.hours_of(its.key, t)
        if r and (r.now_sell or r.next_sell) then
            known = true
            if r.now_sell or r.next_sell.ahead <= SOON_HOURS * HOUR then
                its.r, its.ahead = r, r.now_sell and -1 or r.next_sell.ahead
                soon[#soon + 1] = its
            end
        end
    end
    sort(soon, function(a, b)
        if a.ahead ~= b.ahead then
            return a.ahead < b.ahead
        end
        return a.id < b.id
    end)
    local rows, lines = {}, 0
    for _, its in ipairs(soon) do
        local r = its.r
        local name = named(its.key)
        if name and lines < MOST_ITEMS then
            local kind = r.now_sell and r.kind or r.next_sell.kind
            local spans = spans_text(r.sides[kind].sell)
            said[#said + 1] = r.now_sell and format(L.HR_ITEM_NOW, name, day_word(kind), spans)
                or format(L.HR_ITEM_SOON, name, when_text(r.next_sell), day_word(kind), spans)
            lines = lines + 1
        end
        if #rows < MOST_ROWS then
            local plain = ns.item_info and ns.item_info(its.key)
            rows[#rows + 1] = {key = its.key, units = its.units, value = r.now_sell and L.HR_L_NOW or format(L.HR_L_AT, r.next_sell.hour),
                view = its.auction and 'auctions' or 'bags', select = its.auction and 'a' .. its.auction or its.key,
                away = its.auction and not here or nil, tip = plain and ns.hours_words(its.key, 'sell', plain, nil, t) or nil}
        end
    end
    if #soon > lines and lines > 0 then
        said[#said + 1] = #soon - lines == 1 and L.HR_ITEMS_MORE_ONE or format(L.HR_ITEMS_MORE, #soon - lines)
    elseif #soon == 0 and known then
        said[#said + 1] = format(L.HR_ITEMS_NONE, SOON_HOURS)
    end
    return concat(said, ' '), rows
end
