-- The weekly plans: on which weekday an item has been clearly cheap or dear against its own weekly
-- level, as the companion worked it out from the house's own lists (fetcher/export.py, h.weekly;
-- the rules in fetcher/outlook.py, week_plan). Days are UTC days, Monday the first. It describes past
-- weeks: nothing here says what the next week will do.
--
--   ns.weekly_state()   nil without the part (data of an older companion has none); else {weeks,
--                       least, enough (weeks >= least), since (a day number, nil without), days
--                       ([1..7] the market's middle change on that weekday, percent; nil where empty),
--                       count (the items with a plan)}
--   ns.weekly(key)      nil without an entry, with a malformed one, or while weeks < least; else {buy,
--                       sell (weekdays, either nil where that side does not stand), cycles, made, gain
--                       (both sides only), cheap, dear (percent), cheap_weeks, cheap_of, dear_weeks,
--                       dear_of}. A missing key says nothing of the item: only the best 300 are written.
--   ns.weekly_keys()    the keys with an entry, sorted
--   ns.weekday_now()    1..7, Monday first: the UTC day of ns.now()
--   ns.weekly_words(ware), ns.weekly_craft_words(key, side, name)   an item's, a recipe's sentence
--                       on its weekdays where they bear on today (below)
-- Taken apart when first asked and kept until the data changes (another h.weekly table).
local _, ns = ...
local L = ns.L

local floor, abs, type, tonumber, pairs, sort = floor, abs, type, tonumber, pairs, sort
local strmatch, gmatch, gsub, format = strmatch, gmatch, gsub, format

local DAY = 86400
local GRAY = '|cff9d9d9d'
-- (the minus sign as print sets it: "−9,5 %")
local MINUS = '\226\136\146'
-- the weekdays ahead the words look: today, tomorrow and the day after
local AHEAD = 2

-- what was taken apart of which h.weekly
local from, state, parsed, keys

local function part()
    local house = ns.own_house()
    local weekly = house and house.weekly
    if type(weekly) ~= 'table' or type(weekly.weeks) ~= 'number' or type(weekly.least) ~= 'number' then
        return nil
    end
    if from ~= weekly then
        from, parsed, keys = weekly, {}, nil
        local days = {}
        local place = 0
        for piece in gmatch(type(weekly.days) == 'string' and weekly.days .. ',' or '', '([^,]*),') do
            place = place + 1
            days[place] = place <= 7 and strmatch(piece, '^%-?%d+$') and tonumber(piece) / 10 or nil
        end
        local count = 0
        for _ in pairs(type(weekly.items) == 'table' and weekly.items or {}) do
            count = count + 1
        end
        state = {weeks = weekly.weeks, least = weekly.least, enough = weekly.weeks >= weekly.least,
            since = type(weekly.since) == 'number' and weekly.since or nil, days = days, count = count}
    end
    return weekly
end

function ns.weekly_state()
    return part() and state or nil
end

-- an entry's text taken apart (see the top); false where it does not read as the companion writes it
local function parse(text)
    if type(text) ~= 'string' then
        return false
    end
    local f, n = {}, 0
    for piece in gmatch(text .. ',', '([^,]*),') do
        n = n + 1
        -- (fields after the 11th are a newer companion's: left unread)
        if n > 11 then
            break
        elseif piece ~= '' and not strmatch(piece, '^%-?%d+$') then
            return false
        end
        f[n] = tonumber(piece)
    end
    local buy, sell = f[1], f[2]
    local function weekday(d)
        return d == nil or (d >= 1 and d <= 7)
    end
    -- (a side is whole or not there: its day, its change, in how many weeks of how many)
    local function side(day, change, weeks, of, sign)
        if day == nil then
            return change == nil and weeks == nil and of == nil
        end
        return change ~= nil and change * sign > 0 and weeks ~= nil and of ~= nil and weeks >= 0 and of > 0 and weeks <= of
    end
    if not (buy or sell) or not weekday(buy) or not weekday(sell) or buy == sell
        or not side(buy, f[6], f[8], f[10], -1) or not side(sell, f[7], f[9], f[11], 1) then
        return false
    end
    local cycles, made, gain = f[3], f[4], f[5]
    if buy and sell then
        if not (cycles and made and made >= 0 and made <= cycles) or (gain ~= nil and cycles == 0) then
            return false
        end
    elseif cycles or made or gain then
        return false
    end
    return {buy = buy, sell = sell, cycles = cycles, made = made, gain = gain and gain / 10,
        cheap = f[6] and f[6] / 10, dear = f[7] and f[7] / 10,
        cheap_weeks = f[8], dear_weeks = f[9], cheap_of = f[10], dear_of = f[11]}
end
ns.weekly_parse = parse

function ns.weekly(key)
    local weekly = key and part()
    if not (weekly and state.enough and type(weekly.items) == 'table') then
        return nil
    end
    local w = parsed[key]
    if w == nil then
        w = parse(weekly.items[key])
        parsed[key] = w
    end
    return w or nil
end

function ns.weekly_keys()
    local weekly = part()
    if not weekly then
        return {}
    end
    if not keys then
        keys = {}
        for key in pairs(type(weekly.items) == 'table' and weekly.items or {}) do
            if type(key) == 'string' then
                keys[#keys + 1] = key
            end
        end
        sort(keys)
    end
    return keys
end

-- (1 January 1970, day 0, was a Thursday)
function ns.weekday_now()
    return (floor(ns.now() / DAY) + 3) % 7 + 1
end

-- how many days from today to a weekday (0 today, 6 at most)
function ns.weekly_until(day)
    return (day - ns.weekday_now()) % 7
end

-- How far the game's clock is ahead of UTC, in seconds (behind: under 0), summer time included: the
-- local and the UTC date of this moment held against each other. (Asked through ns, so that the tests
-- can set it.)
function ns.clock_offset()
    local now = ns.now()
    local here, utc = date('*t', now), date('!*t', now)
    local days = here.yday - utc.yday
    days = days > 1 and -1 or days < -1 and 1 or days
    return ((days * 24 + here.hour - utc.hour) * 60 + here.min - utc.min) * 60
end

-- The UTC day as the player sees it: {same (the local weekday is the UTC one now: "today" may be
-- said), ends (the local time the UTC day ends at, "01:00"), far (the clock more than FAR_OFF from
-- UTC: a weekday named is said to be UTC's)}
local FAR_OFF = 3 * 3600
function ns.weekly_clock()
    local offset, now = ns.clock_offset(), ns.now()
    local here = (floor((now + offset) / DAY) + 3) % 7 + 1
    local at = offset % DAY
    return {same = here == ns.weekday_now(), ends = format('%02d:%02d', floor(at / 3600), floor(at % 3600 / 60)),
        far = abs(offset) > FAR_OFF}
end

-- the local time the UTC day changes at ("01:00")
function ns.weekly_day_change()
    return ns.weekly_clock().ends
end

-- a weekday in a sentence: 'long' (Monday), 'adv' (on Mondays), 'in' (within brackets); UTC's said so
-- where the clock is far from it
local function day_name(day, kind, clock)
    local name = L[(kind == 'adv' and 'WEEKDAY_ADV_' or 'WEEKDAY_LONG_') .. day]
    return clock.far and format(kind == 'in' and L.WK_UTC_IN or L.WK_UTC, name) or name
end

-- a change in percent with one decimal and its sign: "−9,5 %", "+6.1%"
function ns.weekly_percent(value)
    local said = gsub(format('%.1f', abs(value)), '%.', L.GEAR_DECIMAL)
    return format(L.WK_PCT, (value < 0 and MINUS or value > 0 and '+' or '') .. said)
end
local percent = ns.weekly_percent

-- a weekday and its change, "Di −9,5 %"
local function day_change(day, change)
    return L['WEEKDAY_' .. day] .. ' ' .. percent(change)
end
ns.weekly_day_text = day_change

-- The side's row "Weekly rhythm": the sides that stand ("Di −9,5 % · Mi +6,1 %"); grey "too little
-- data" while the weeks are too few; nil without the part, and for an item without an entry (that
-- says nothing of it).
function ns.weekly_row(key)
    local s = ns.weekly_state()
    if not s then
        return nil
    elseif not s.enough then
        return GRAY .. format(L.WK_ROW_FEW, s.weeks, s.least) .. '|r'
    end
    local w = ns.weekly(key)
    if not w then
        return nil
    end
    local said = {}
    if w.buy then
        said[#said + 1] = day_change(w.buy, w.cheap)
    end
    if w.sell then
        said[#said + 1] = day_change(w.sell, w.dear)
    end
    return table.concat(said, ' \194\183 ')
end

-- The item's one sentence on its week, where it bears on what to do today (ware: Window\GoodsTab.lua's
-- ware_of, held filled in): today its cheap weekday (to buy or a fair price), its cheap weekday in a day
-- or two (to buy: waiting may pay), today its dear weekday or that in a day or two (units held, to sell
-- or a fair price). In how many weeks the day was clearly off, no figure: the row has the figures. None
-- while the level falls or rises (the move outweighs the week's rhythm), for a price only asked (lone,
-- unsold), and for a side whose middle change is under LEAST_CHANGE percent. "Today" is the UTC day:
-- where the local weekday is another now, the UTC day's end in local time instead. nil where none fits.
local LEAST_CHANGE = 1
function ns.weekly_words(ware)
    local w = ware and ware.key and ns.weekly(ware.key)
    if not w or ware.moving or ware.lone or ware.unsold then
        return nil
    end
    local held = (ware.held or 0) > 0
    local cheap = w.buy and abs(w.cheap) >= LEAST_CHANGE
    local dear = w.sell and abs(w.dear) >= LEAST_CHANGE
    local buy_in, sell_in = cheap and ns.weekly_until(w.buy), dear and ns.weekly_until(w.sell)
    local to_buy, to_sell = ware.verdict == 'buy', held and (ware.verdict == 'sell' or ware.verdict == 'fair')
    local clock = ns.weekly_clock()
    -- (today first: what can be done now; then what is near)
    if buy_in == 0 and (to_buy or ware.verdict == 'fair') then
        return clock.same and format(L.WK_S_BUY_TODAY, w.cheap_weeks, w.cheap_of, day_name(w.buy, 'adv', clock))
            or format(L.WK_S_BUY_UNTIL, clock.ends, day_name(w.buy, 'in', clock), w.cheap_weeks, w.cheap_of)
    elseif to_sell and sell_in == 0 then
        return clock.same and format(L.WK_S_SELL_TODAY, w.dear_weeks, w.dear_of)
            or format(L.WK_S_SELL_UNTIL, clock.ends, day_name(w.sell, 'in', clock), w.dear_weeks, w.dear_of)
    elseif to_buy and buy_in and buy_in >= 1 and buy_in <= AHEAD then
        return format(L.WK_S_BUY_SOON, day_name(w.buy, 'long', clock), w.cheap_weeks, w.cheap_of)
    elseif to_sell and sell_in and sell_in >= 1 and sell_in <= AHEAD then
        return format(L.WK_S_SELL_SOON, day_name(w.sell, 'long', clock), w.dear_weeks, w.dear_of)
    end
end

-- A recipe's weekday sentence (Crafts.lua's ns.craft_notes), by the rules of weekly_words: side 'sell'
-- for its product (its dear weekday: post it then), 'buy' for a material (its cheap weekday: buy it
-- then), the item named by name. Today, or within AHEAD days; none while the item's level falls or rises
-- (Level.lua), none for a side whose middle change is under LEAST_CHANGE; "today" the UTC day as there.
-- nil where none fits.
function ns.weekly_craft_words(key, side, name)
    local w = key and ns.weekly(key)
    local sell = side == 'sell'
    local day = w and (sell and w.sell or not sell and w.buy)
    if not day or abs(sell and w.dear or w.cheap) < LEAST_CHANGE or (ns.level_moving and ns.level_moving(key)) then
        return nil
    end
    local days, clock = ns.weekly_until(day), ns.weekly_clock()
    local weeks, of = sell and w.dear_weeks or w.cheap_weeks, sell and w.dear_of or w.cheap_of
    if days == 0 and clock.same then
        return sell and format(L.WK_C_SELL_TODAY, name, weeks, of) or format(L.WK_C_BUY_TODAY, name, weeks, of, day_name(day, 'adv', clock))
    elseif days == 0 then
        return format(sell and L.WK_C_SELL_UNTIL or L.WK_C_BUY_UNTIL, clock.ends, name, day_name(day, 'in', clock), weeks, of)
    elseif days <= AHEAD then
        return format(sell and L.WK_C_SELL_SOON or L.WK_C_BUY_SOON, day_name(day, 'long', clock), name, weeks, of)
    end
end

-- what today is for an item of the plan, in a word of the list ('buy', 'sell' or the days until its buy
-- day; nil: nothing), "today" or until when the UTC day runs in local time
function ns.weekly_state_word(state)
    local clock = ns.weekly_clock()
    if state == 'buy' or state == 'sell' then
        return clock.same and L[state == 'buy' and 'WK_STATE_BUY' or 'WK_STATE_SELL']
            or format(L[state == 'buy' and 'WK_STATE_BUY_UNTIL' or 'WK_STATE_SELL_UNTIL'], clock.ends)
    end
    return state and format(L.WK_STATE_IN, state) or ''
end

-- The start page's line of the market's weekdays (state.days): the cheapest and the dearest with their
-- figures; nil unless the cheapest is under 0, the dearest over 0, and they lie DAYS_APART points apart.
local DAYS_APART = 2
function ns.weekly_market()
    local s = ns.weekly_state()
    local low, high
    for day = 1, 7 do
        local value = s and s.days[day]
        if value then
            low = (not low or value < s.days[low]) and day or low
            high = (not high or value > s.days[high]) and day or high
        end
    end
    if not low or s.days[low] >= 0 or s.days[high] <= 0 or s.days[high] - s.days[low] < DAYS_APART then
        return nil
    end
    return format(L.WK_M_DAYS_VALUE, day_change(low, s.days[low]), day_change(high, s.days[high]))
end

-- the Deals tab's third list shown (kept with the settings, NyoTradesDB.deal_list; Gear.lua's switch)
function ns.week_list_on()
    return type(NyoTradesDB) == 'table' and NyoTradesDB.deal_list == 'week'
end
