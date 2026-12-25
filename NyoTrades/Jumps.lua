-- Price jumps: days on which an item's price stood at several times its level, in the last WINDOW days
-- of its day history (Prices.lua, ns.series), and a jump now. Who bought a market up, or whether several
-- did, is not asked: that it happened, how long it held, and that it can happen again is what the player
-- sells into. Nothing here is a forecast, and nothing is advice to buy a market up.
--
-- A day's level (its base) is the middle of the newest BASE_DAYS days with a price before it that are no
-- jump days (BASE_LEAST of them at least; days before the WINDOW count too): the days of a jump never
-- enter a base. A jump day: its price JUMP_TIMES its base or more, and JUMP_LEAST copper over it (a few
-- copper are no jump, however many times). Jump days one after the other are one jump, also over days
-- without a price between them, against the base of its first day: its factor (the highest price against
-- that base, whole), how many days it held (its first to its last), the price of the day after against
-- the base. One that holds the data's day is going on (now). The rule for a long one: a run that would
-- hold more than JUMP_CAP days is no jump any more but a new level; from then on its days count as
-- ordinary days (they make the base), it is no jump of the list, and no jump now.
-- Its supply: what was listed that day (Daily.lua's units, else ns.more's) against the middle of the
-- SUPPLY_DAYS days with a figure before it (SUPPLY_LEAST of them at least, else nothing is said of it):
-- under SUPPLY_SHORT "short" (the price rose because little was there), from SUPPLY_MORE on "more",
-- between "similar"; more or similar with the price that high looks bought up.
-- A jump now: the price now (the cheapest listing read live that is no bait, else the data's market) at
-- JUMP_TIMES the base or more and JUMP_LEAST over it. The base: the jump's going on, where one holds the
-- data's day, else the data's day's; with a history too short (few) or none, the usual price. Only of an
-- item with a usual price (nothing is advised without one: Window\GoodsTab.lua), that more than a stray
-- listing asks so much for (over the rule lone_units units, and more than the rule lone_sellers sellers
-- where the reading counts them), and that sells fast (the rule sells_fast a day or more: of an item sold
-- a few times a day buyers wait out a dear house, as of the Fishing Pole at 8 a day, only asked; of one
-- sold 50 times a day somebody pays while the cheap supply is gone). What buyers paid over the region,
-- TSM's slow mean, does not deny a jump on this realm now, the words name it: Window\GoodsTab.lua. Bait
-- is left out as the goods leave it out (against the price level, Level.lua), so the price judged is the
-- one the side names. The data's price alone makes no jump where the player has an auction of the item
-- at it or under it (the data counts the player's own auctions, a live reading does not). The price to
-- post at then: the cheapest less the undercut step (Selling.lua, ns.undercut_by).
-- Every figure here is an estimate, named as one; set on the checks of tests\run.lua (a fish whose price
-- stood a day at seven times its level while more was listed, one listed at 80c with 958 units over a
-- usual 9c).
--
--   ns.jumps(key)       nil without a history; else {known (days with a price in the WINDOW), few (true
--                       under LEAST_KNOWN of them: no runs, no base), base (the data's day's, nil under
--                       BASE_LEAST days), now (the run that holds the data's day, nil without), runs ({day
--                       (number), place, till, days, factor, base, next (the day after against the base,
--                       nil without that day), now, supply, inflow (listed against before)}, oldest
--                       first)}. Worked out once per item per data (kept with the series).
--   ns.jump_now(key)    nil, or {price, base, factor, units, post}
--   ns.jump_words(key)  the sentence of the newest jump that is over, and how often there were jumps
--   ns.jump_lines(key, ware, buyup)   the side's block "Flip data": {label, value} each; a line without
--                       a label goes on with the one over it. Where the companion's jump log has fresh
--                       figures of the item (Flips.lua, ns.flips_of: it sees jumps of hours too), its
--                       lines "last jump" and "jumps in 30 days" are the log's, one line says when its
--                       jumps mostly start (where the log knows that), and the potential's reasons leave
--                       out the count of the days' runs; the potential itself is always the days' rule
--   ns.flip_potential(key)   that potential, 0-100, nil where the block says "too little data"
--   ns.jump_cheap(key[, base])   the price now and the base, where the price is under BACK_NEAR times the
--                       base (the item's own, else the one given); nil otherwise (Flips.lua)
--   ns.jump_held(minutes[, coarse])   how long a jump of the log held, in words ("6 h", "2 days")
local _, ns = ...
local L = ns.L

local floor, min, max, sort, format, ipairs, date, tostring, concat, gsub = floor, min, max, sort, format, ipairs, date, tostring, table.concat, gsub
local tremove = table.remove

local DAY = 86400
local GRAY = '|cff9d9d9d'
local WINDOW = 30
-- (as Level.lua: fewer days with a price say nothing; its RECENT, the days its 'jump' looks at)
local LEAST_KNOWN, LEVEL_RECENT = 10, 3
local BASE_DAYS, BASE_LEAST = 7, 4
-- (estimates: a jump is three times the level and 10 copper over it; one that holds more than a week
-- is a new level)
local JUMP_TIMES, JUMP_LEAST, JUMP_CAP = 3, 10, 7
local SUPPLY_DAYS, SUPPLY_LEAST, SUPPLY_SHORT, SUPPLY_MORE = 3, 2, .75, 1.25
-- (the day after: back down under BACK_NEAR times the base; "still clearly over" under twice)
local BACK_NEAR = 1.5
-- (what buying the market empty costs: every listing up to SPEND_TIMES the usual price; the words say
-- "twice")
local SPEND_TIMES = 2
-- The flip potential, 0 to 100: estimates, no figure of their own. The jumps in the WINDOW (REPEAT_FULL
-- of them the whole weight) and how long they held (HELD_FULL days the whole); how thin the market is
-- (what is listed lasts 1 day of sales: the whole weight, THIN_DAYS days or more: none); how well it
-- sells (the rule sells_fast: the whole); less INFLOW_CUT where the last jump's supply was INFLOW times
-- what was listed before or more (INFLOW_MUCH_CUT from INFLOW_MUCH). Without a jump in the WINDOW: the
-- market's part alone, times QUIET_SHARE.
local W_REPEAT, W_HELD, W_THIN, W_SELLS = 35, 10, 25, 30
local REPEAT_FULL, HELD_FULL, THIN_DAYS = 3, 2, 7
local INFLOW, INFLOW_MUCH, INFLOW_CUT, INFLOW_MUCH_CUT = 1.5, 2.5, 15, 30
local QUIET_SHARE = .5
-- (a line of the block holds a name and its value side by side: words longer than fit there stand under
-- it on lines of their own, without a name, WIDE letters each at most; the side holds about 54)
local WIDE = 46

-- the middle of a list of numbers (sorted in place); nil when empty
local function median(list)
    local n = #list
    if n == 0 then
        return nil
    end
    sort(list)
    return n % 2 == 1 and list[(n + 1) / 2] or (list[n / 2] + list[n / 2 + 1]) / 2
end

-- where what was listed of an item a day comes from: Daily.lua's days, else ns.more's; false without
local function source(key)
    local d = ns.daily(key)
    if d then
        return d
    end
    local more = ns.more(key)
    return more and more.units and more or false
end

local function find(s, by)
    local last = s.last
    local j = {known = 0, runs = {}}
    local runs, run, prev = j.runs, nil, nil
    -- (the prices of the days that are no jump days, oldest first: a base is the middle of the newest)
    local plain = {}
    local function base()
        local list = {}
        for k = #plain, max(1, #plain - BASE_DAYS + 1), -1 do
            list[#list + 1] = plain[k]
        end
        return #list >= BASE_LEAST and median(list) or nil
    end
    for place = max(1, last - WINDOW - BASE_DAYS + 1), last do
        local price = s.values[place]
        if price and price > 0 then
            j.known = j.known + (place > last - WINDOW and 1 or 0)
            -- (a run goes on over days without a price: the day before with a price was its last)
            local going = run and run.till == prev
            local b = going and run.base or base()
            local up = b and price >= JUMP_TIMES * b and price >= b + JUMP_LEAST
            if up and going and place - run.place + 1 > JUMP_CAP then
                -- (held over JUMP_CAP days: a new level, no jump; its days ordinary days)
                for _, was in ipairs(run.prices) do
                    plain[#plain + 1] = was
                end
                plain[#plain + 1] = price
                runs[#runs], run = nil, nil
            elseif up and going then
                run.till, run.peak = place, max(run.peak, price)
                run.prices[#run.prices + 1] = price
            elseif up then
                run = {place = place, till = place, peak = price, base = b, prices = {price}}
                runs[#runs + 1] = run
            else
                if going and place == run.till + 1 then
                    run.next = price / run.base
                end
                run = nil
                plain[#plain + 1] = price
            end
            prev = place
        end
    end
    -- (the data's day's base: of the ordinary days before it; a run cut at the cap counts as such days)
    local today = s.values[last]
    if today and today > 0 and not (run and run.till == last) then
        plain[#plain] = nil
    end
    j.base = base()
    if j.known < LEAST_KNOWN then
        j.few, j.base, j.runs = true, nil, {}
        return j
    end
    -- (what was listed on a day: by the daily part's own first day, or ns.more's days back from the data's)
    local units_of
    if by and by.from then
        units_of = function(day) return by.units[day - by.from + 1] end
    elseif by then
        local units, today = by.units, s.from + s.last - 1
        units_of = function(day) return units[units.n - (today - day)] end
    else
        units_of = function() return nil end
    end
    -- (only the runs that reach into the WINDOW)
    local kept = {}
    for _, r in ipairs(runs) do
        if r.till > last - WINDOW then
            kept[#kept + 1] = r
            r.days, r.factor, r.now, r.day, r.prices = r.till - r.place + 1, floor(r.peak / r.base), r.till == last or nil, s.from + r.place - 1, nil
            j.now = r.now and r or j.now
            local listed, before = units_of(r.day), {}
            for back = 1, BASE_DAYS do
                local was = #before < SUPPLY_DAYS and units_of(r.day - back)
                if was then
                    before[#before + 1] = was
                end
            end
            local was = #before >= SUPPLY_LEAST and median(before)
            if listed and was and was > 0 then
                r.inflow = listed / was
                r.supply = r.inflow < SUPPLY_SHORT and 'short' or r.inflow >= SUPPLY_MORE and 'more' or 'same'
            end
        end
    end
    j.runs = kept
    return j
end

function ns.jumps(key)
    local s = key and ns.series(key)
    if not s then
        return nil
    end
    -- (kept with the series; again when the days' supply was taken apart anew)
    local by = source(key)
    if s.jumps == nil or s.jumps_by ~= by then
        s.jumps, s.jumps_by = find(s, by), by
    end
    return s.jumps
end

function ns.jump_now(key)
    -- (nothing is advised without a usual price; bait as the goods leave it out, against the price level)
    local level = ns.level_price and ns.level_price(key)
    if not (level and level > 0) then
        return nil
    end
    local j = ns.jumps(key)
    local base = j and not j.few and (j.now and j.now.base or j.base) or ns.usual_price and ns.usual_price(key)
    if not (base and base > 0) then
        return nil
    end
    local reading = ns.live(key)
    local price, units, sellers = nil, nil, 0
    if reading and not reading.absent and reading.tiers[1] then
        local bait = 0
        for _, tier in ipairs(reading.tiers) do
            sellers = sellers + (tier[3] or 0)
            if not price and tier[1] < level * ns.rule.bait_share / 100 and bait + tier[2] <= ns.rule.bait_units then
                bait = bait + tier[2]
            else
                price = price or tier[1]
            end
        end
        units = reading.units
    elseif not reading then
        local e = ns.price(key)
        price, units = e and e.market, e and e.units
        -- (the data counts the player's own auctions: one at that price or under it may be the jump itself)
        for _, auction in ipairs(price and ns.own_auctions and (ns.own_auctions()) or {}) do
            if auction.key == key and not auction.sold and auction.price and auction.price <= price then
                return nil
            end
        end
    end
    if not (price and units) or units <= ns.rule.lone_units or sellers > 0 and sellers <= ns.rule.lone_sellers
        or price < JUMP_TIMES * base or price < base + JUMP_LEAST then
        return nil
    end
    -- (and only of an item that sells fast: the goods' figure a day (Window\GoodsTab.lua, ns.sold_a_day) at
    -- the rule sells_fast or more; without one, or under it, a price so far over is only asked, as before)
    local sold = ns.sold_a_day and ns.sold_a_day(key)
    if not (sold and sold >= ns.rule.sells_fast) then
        return nil
    end
    return {price = price, base = base, factor = floor(price / base), units = units, post = max(1, price - ns.undercut_by(price))}
end

-- The price now as jump_now judges it (the cheapest listing read live that is no bait against the price
-- level, else the data's market; nil for a reading that finds none), and the base (the item's own, as
-- jump_now's, else the one given), where the price is under BACK_NEAR times the base: back down
function ns.jump_cheap(key, given)
    local j = ns.jumps(key)
    local base = j and not j.few and (j.now and j.now.base or j.base) or given
    if not (base and base > 0) then
        return nil
    end
    local level = ns.level_price and ns.level_price(key) or base
    local reading, price = ns.live(key), nil
    if reading and not reading.absent and reading.tiers[1] then
        local bait = 0
        for _, tier in ipairs(reading.tiers) do
            if tier[1] < level * ns.rule.bait_share / 100 and bait + tier[2] <= ns.rule.bait_units then
                bait = bait + tier[2]
            else
                price = tier[1]
                break
            end
        end
    elseif not reading then
        local e = ns.price(key)
        price = e and e.market
    end
    if price and price < BACK_NEAR * base then
        return price, base
    end
end

-- a day number as the side says it: "29.11."
local function day_text(day)
    return date('!' .. L.FJ_DATE, day * DAY + DAY / 2)
end

-- the newest jump that is over (not one Level.lua's 'jump' names already: its last days)
local function last_over(key, j)
    local s, lv = ns.series(key), ns.level_of(key)
    for i = #j.runs, 1, -1 do
        local r = j.runs[i]
        if not r.now and not (lv and lv.kind == 'jump' and r.till > s.last - LEVEL_RECENT) then
            return r
        end
    end
end

function ns.jump_words(key)
    local j = ns.jumps(key)
    local r = j and not j.few and last_over(key, j)
    if not r then
        return nil
    end
    local said = (r.days == 1 and format(L.I_JUMP_ONE, day_text(r.day), r.factor) or format(L.I_JUMP_DAYS, day_text(r.day), r.days, r.factor))
        .. (r.supply == 'more' and L.I_JUMP_MORE or r.supply == 'same' and L.I_JUMP_SAME or r.supply == 'short' and L.I_JUMP_SHORT or '.')
    if r.next then
        said = said .. ' ' .. (r.next < BACK_NEAR and L.I_JUMP_BACK or r.next < 2 and L.I_JUMP_ABOVE or format(L.I_JUMP_STILL, floor(r.next)))
    end
    if #j.runs >= 2 then
        said = said .. ' ' .. format(L.I_JUMP_TIMES, WINDOW, #j.runs)
    end
    return said
end

-- copper rounded as "about" says it: to the gold from a gold on, to the silver from a silver on
local function rough(copper)
    return copper >= 10000 and floor(copper / 10000 + .5) * 10000 or copper >= 100 and floor(copper / 100 + .5) * 100 or floor(copper + .5)
end

-- parts said one after the other with a comma between them, on lines of their own under a line of the
-- block: as many on each as fit in WIDE letters (a letter of several bytes counts once)
local function under(lines, parts)
    local row, wide
    for i, part in ipairs(parts) do
        local said = part .. (parts[i + 1] and ',' or '')
        local letters = #gsub(said, '[\128-\191]', '')
        if row and wide + 1 + letters <= WIDE then
            row, wide = row .. ' ' .. said, wide + 1 + letters
        else
            lines[#lines + 1] = row and {'', row} or nil
            row, wide = said, letters
        end
    end
    lines[#lines + 1] = row and {'', row} or nil
end

-- The flip potential of an item's history j (ns.jumps', not few) with a reading (or none): the score,
-- 0-100, and what it rests on (the count of the days' runs first); nil without what sells a day or what
-- is listed (too little to say)
local function potential(key, j, reading)
    local sold = ns.sold_a_day and ns.sold_a_day(key)
    local e = ns.price(key)
    local listed = reading and not reading.absent and reading.units or e and e.units
    if not (sold and listed) then
        return nil
    end
    local runs = j.runs
    local last = runs[#runs]
    local thin = sold > 0 and max(0, min(1, (THIN_DAYS - listed / sold) / (THIN_DAYS - 1))) or 0
    local sells = min(1, sold / ns.rule.sells_fast)
    local score, why = W_THIN * thin + W_SELLS * sells, {}
    if last then
        local held = 0
        for _, r in ipairs(runs) do
            held = held + r.days
        end
        score = score + W_REPEAT * min(#runs, REPEAT_FULL) / REPEAT_FULL + W_HELD * min(held / #runs, HELD_FULL) / HELD_FULL
            - (last.inflow and (last.inflow >= INFLOW_MUCH and INFLOW_MUCH_CUT or last.inflow >= INFLOW and INFLOW_CUT) or 0)
        why[1] = #runs == 1 and L.D_FJ_R_JUMP or format(L.D_FJ_R_JUMPS, #runs)
    else
        score = score * QUIET_SHARE
        why[1] = format(L.D_FJ_R_NONE, WINDOW)
    end
    why[#why + 1] = thin >= .5 and L.D_FJ_R_THIN or nil
    why[#why + 1] = sells >= .5 and L.D_FJ_R_SELLS or sells < .2 and L.D_FJ_R_SLOW or nil
    why[#why + 1] = last and last.inflow and last.inflow >= INFLOW and L.D_FJ_R_INFLOW or nil
    return max(0, min(100, floor(score + .5))), why
end

function ns.flip_potential(key)
    local j = ns.jumps(key)
    if not j or j.few then
        return nil
    end
    return (potential(key, j, ns.live(key)))
end

-- how long a jump of the log held, from its minutes: a coarse one (whole days) and one of two days or
-- more in days, one under an hour as such, else in hours
function ns.jump_held(minutes, coarse)
    if coarse or minutes >= 2 * 1440 then
        local days = max(1, floor(minutes / 1440 + .5))
        return days == 1 and L.D_FJ_ONE_DAY or format(L.D_FJ_DAYS, days)
    elseif minutes < 60 then
        return L.D_FJ_UNDER_HOUR
    end
    return format(L.D_FJ_HOURS, floor(minutes / 60 + .5))
end

-- the log's lines of the block: its newest counted jump (its day, a coarse one's the UTC day it was
-- counted on; one still on says so), its count in the WINDOW, and when its jumps mostly start where it
-- knows that (weekdays, and the six hours from its window's first)
local function logged(lines, f)
    local last = f.last
    local day = last.coarse and day_text(floor(last.start / DAY)) or date(L.FJ_DATE, last.start)
    lines[#lines + 1] = {L.D_FJ_LAST, last.running and format(L.D_FJ_LAST_NOW, day, last.factor)
        or format(L.D_FJ_LAST_AT, day, last.factor, ns.jump_held(last.minutes, last.coarse))}
    lines[#lines + 1] = {format(L.D_FJ_COUNT, WINDOW), tostring(f.j30)}
    local parts, days = {}, {}
    for _, weekday in ipairs(f.days) do
        days[#days + 1] = L['FJ_WD_' .. weekday]
    end
    parts[#parts + 1] = #days > 0 and concat(days, L.D_FJ_AND) or nil
    -- (a window that ends at midnight ends at 24, one over it at the next day's hour: "18-24", "22-4")
    local till = f.from and f.from + 6
    parts[#parts + 1] = f.from and format(L.D_FJ_WHEN_AT, f.from, till > 24 and till - 24 or till) or nil
    if #parts > 0 then
        lines[#lines + 1] = {L.D_FJ_WHEN, concat(parts, ', ')}
    end
end

function ns.jump_lines(key, ware, buyup)
    local j = ns.jumps(key)
    -- (the jump log's figures, where the companion has fresh ones of the item: Flips.lua)
    local f = ns.flips_of and ns.flips_of(key)
    if not (j or f) then
        return {}
    end
    local lines, runs = {}, j and not j.few and j.runs or {}
    local last = runs[#runs]
    if f then
        logged(lines, f)
    elseif last then
        local held = last.days == 1 and L.D_FJ_ONE_DAY or format(L.D_FJ_DAYS, last.days)
        lines[#lines + 1] = {L.D_FJ_LAST, format(last.now and L.D_FJ_LAST_NOW or L.D_FJ_LAST_AT, day_text(last.day), last.factor, held)}
        lines[#lines + 1] = {format(L.D_FJ_COUNT, WINDOW), tostring(#runs)}
    end
    if not j or j.few then
        lines[#lines + 1] = {L.D_FJ_SCORE, GRAY .. L.D_FJ_FEW .. '|r'}
        return lines
    end
    -- (buying it empty up to twice the usual price, by a reading now, where the days or the log saw a
    -- jump; not where the group "Buying up" has the same figure)
    local reading = ns.live(key)
    local usual = ware and ware.usual or j.base
    if (last or f) and usual and reading and not reading.absent and reading.tiers[1] then
        local cost = 0
        for _, tier in ipairs(reading.tiers) do
            cost = cost + (tier[1] <= SPEND_TIMES * usual and tier[1] * tier[2] or 0)
        end
        local up, reset = buyup and buyup.up, buyup and buyup.reset
        if cost > 0 and not (up and rough(up.cost) == rough(cost) or reset and rough(reset.cost) == rough(cost)) then
            lines[#lines + 1] = {L.D_FJ_EMPTY, format(L.D_FJ_EMPTY_AT, ns.money(rough(cost)))}
            lines[#lines + 1] = {'', L.D_FJ_EMPTY_TO}
        end
    end
    -- the potential: without what sells a day, too little to say
    local score, why = potential(key, j, reading)
    if not score then
        lines[#lines + 1] = {L.D_FJ_SCORE, GRAY .. L.D_FJ_FEW .. '|r'}
        return lines
    end
    -- (with the log's count over it the days' count would say another figure: left out of the reasons)
    if f then
        tremove(why, 1)
    end
    -- (the potential, and under it what it rests on; without a jump it is the block's only line)
    lines[#lines + 1] = {L.D_FJ_SCORE, format(L.D_FJ_SCORE_AT, score)}
    under(lines, why)
    return lines
end
