-- The price level of an item: what its day history in the data (Prices.lua, ns.series: one market a
-- day, the data's day the last) shows of where its price stands. The usual price is the mean of the
-- week before the data's day: of a price that keeps falling it lags behind, and a price under it is no
-- bargain then. The server is young, its prices are not settled: whether a level shifts for good or a
-- price only dips for some days is the question here. Nothing here says what will come; it names what
-- the days show, by fixed rules over the figures.
--
-- The days looked at: the last WINDOW of the history, the data's day the last; a day without a price
-- (or with a price of 0) is left out. The recent level is the middle of the last RECENT days with a
-- price. The kinds, the first that holds:
--   unknown   the newest day with a price is more than STALE_DAYS before the data's day ('old': no
--             recent level), or the days' middle is under LEAST_COPPER ('cheap': a copper is a step of
--             10 % or more there, rounding makes the moves)
--   short     fewer than LEAST_KNOWN days with a price: too little history to say anything
--   dip/jump  the BAND_DAYS days before the last RECENT lie in a narrow band (BAND_SHARE of their days
--             with a price, BAND_KNOWN at least, within BAND_WIDTH of their middle, the middles of
--             their first and their last EDGE days less than DRIFT apart: a slow fall is no band), the
--             recent level is DIP or more under (over) the band's middle, and the days off the band
--             (back from the newest one off it) are DIP_DAYS at most: a dip (a jump), since the first
--             of them. One more such day is a level held, below. For a dip, how the earlier dips of the
--             history ended: a day DIP or more under the middle of the EARLIER_BAND days with a price
--             before it, those in a narrow band; it came back when within BACK_DAYS days a price stood
--             in that band again. Told from DIPS_TOLD on.
--   lower/higher  the last STEADY_DAYS (DIP_DAYS + 1) days with a price lie within STEADY_WIDTH of
--             their middle; the steady run goes back as far as the days stay so, shortened from its
--             start until its straight line moves less than DRIFT over its own days; it does not still
--             go the move's way (ON_SLIDE of the pace of a slide, below, or MOVING_ON of its middle a
--             day and ON_FRESH of the pace of the last 3 times RECENT days: a fresh fall is no level);
--             its middle lies SHIFT
--             or more under (over) the middle of the days before it (SHIFT_BEFORE of them at least):
--             the level shifted and has been steady since
--   falling/rising  not where the last STEADY_DAYS lie within STOPPED of their middle (a move that has
--             stopped is not "still moving"). The middles of the oldest third of the days, of the
--             middle third and of the last RECENT days step down (up), each step STEP at least, and
--             the recent level lies TOTAL or more under (over) the middle of the first RECENT days; or
--             a slide: those steps SLIDE_STEP at least, the straight line over all the days moving
--             SLIDE_TOTAL of their middle and explaining SLIDE_FIT of their spread (a slide of 1 % a
--             day); or a fresh move: the recent level FRESH_MOVE off the middle of the days older than
--             FRESH_OLDER, and the middles of the last three times RECENT days stepping FRESH_STEP each
--             the same way (a crash that began in the newest days). Since the last day the price was
--             still within START_NEAR of the level the move began at. Every step and move of these at
--             least ROUGH_STEP (a step) and ROUGH_MOVE (the whole move) times how rough the days are
--             (roughness): a move must stand out from the item's own day-to-day spread, so that noise
--             of +-30 % is not named one (under 1 % of 2000 seeded series, tests\run.lua).
--   steady    the days of the last BAND_DAYS lie in a narrow band (as above, STEADY_DAYS at least)
--   swings    none of these (wide where the last BAND_DAYS spread over SWING_WIDE of their middle:
--             "swings much"; else only "no steady level")
-- Set on synthetic series in tests\run.lua (a steady fall with noise, a one-day crash, a step down ten
-- days ago and steady since, a fall that flattened, days missing, prices of 0, a short history, an
-- item that fell from 87s to 7s in 24 days, a slide of 1 % a day, a fresh crash, prices of a copper or
-- two, an old newest day): each named as a careful person would.
--
--   ns.level_of(key)     {kind, recent, old (the level before: the band's middle, the middle of the
--                        days before a steady run, the level a move began at), since (days), known,
--                        needed (short), why (unknown), band (a dip's or jump's band: its days with a
--                        price), back and dips (a dip's earlier dips: how many came back, of how many;
--                        nil under DIPS_TOLD), price (steady: the band's middle)}; nil where the data
--                        has no history of the item. Worked out once per item per data, when first
--                        asked (kept with the series, Prices.lua).
--   ns.level_price(key)  the price an item is judged against: the usual one (Window\GoodsTab.lua's
--                        ns.usual_price), but the recent level where the level is still falling or
--                        rising, or shifted so lately that the USUAL_DAYS the usual price is the mean
--                        of still hold a day from before (the mean of a week is no usual price there).
--                        Second value: true when it is the recent level.
--   ns.level_moving(key) 'falling', 'rising' or nil
--   ns.level_sentence(lv), ns.level_short(lv), ns.level_dips(lv)   in words
--   ns.level_span(days)  "10 days", "about 3 weeks": how long, as the sentences say it (Crafts.lua's notes)
local _, ns = ...
local L = ns.L

local floor, min, max, sort, format, abs = floor, min, max, table.sort, format, math.abs

local WINDOW = 30
local LEAST_KNOWN = 10
local RECENT = 3
local STEP, TOTAL = .10, .30
local DIP, DIP_DAYS = .15, 3
local BAND_DAYS, BAND_KNOWN, BAND_WIDTH, BAND_SHARE = 14, 8, .12, .8
local STEADY_DAYS, STEADY_WIDTH, DRIFT, EDGE = 4, .10, .08, 4
local SHIFT, SHIFT_BEFORE = .15, 5
local EARLIER_BAND, BACK_DAYS, DIPS_TOLD = 7, 3, 3
local SWING_WIDE = .4
local FRESH_OLDER, FRESH_MOVE, FRESH_STEP = 10, .20, .03
local SLIDE_TOTAL, SLIDE_STEP = .20, .05
local START_NEAR, STOPPED, ON_SLIDE, SLIDE_FIT = .05, .01, .45, .5
local STALE_DAYS, LEAST_COPPER = 3, 10
local USUAL_DAYS = 7
local ROUGH_STEP, ROUGH_MOVE = 1.5, 5
local MOVING_ON, ON_FRESH = .01, .3
ns.LEVEL_RULES = {least_known = LEAST_KNOWN, back_days = BACK_DAYS}

-- the middle of the prices of points from..to (two in the middle: their mean); one table for all
-- (thousands of items are worked out in a list)
local values = {}
local function middle(points, from, to)
    local n = 0
    for i = from, to do
        n = n + 1
        values[n] = points[i][2]
    end
    for i = #values, n + 1, -1 do
        values[i] = nil
    end
    if n == 0 then
        return nil
    end
    sort(values)
    return n % 2 == 1 and values[(n + 1) / 2] or (values[n / 2] + values[n / 2 + 1]) / 2
end

-- whether a price lies within width of mid
local function near(price, mid, width)
    return abs(price - mid) <= mid * width
end

-- whether BAND_SHARE of the points from..to lie within BAND_WIDTH of mid, and they do not drift: the
-- middle of their first EDGE and of their last EDGE less than DRIFT apart (a slow fall is no band)
local function narrow(points, from, to, mid)
    local inside = 0
    for i = from, to do
        inside = inside + (near(points[i][2], mid, BAND_WIDTH) and 1 or 0)
    end
    return inside >= BAND_SHARE * (to - from + 1)
        and abs(middle(points, to - EDGE + 1, to) - middle(points, from, from + EDGE - 1)) < mid * DRIFT
end

-- the straight line through the points from..to (least squares over the days): its slope (a day),
-- and the share of the prices' spread it explains (r squared)
local function fit(points, from, to)
    local n, sx, sy = to - from + 1, 0, 0
    for i = from, to do
        sx, sy = sx + points[i][1], sy + points[i][2]
    end
    local mx, my, sxy, sxx, syy = sx / n, sy / n, 0, 0, 0
    for i = from, to do
        local dx, dy = points[i][1] - mx, points[i][2] - my
        sxy, sxx, syy = sxy + dx * dy, sxx + dx * dx, syy + dy * dy
    end
    return sxx > 0 and sxy / sxx or 0, sxx > 0 and syy > 0 and sxy * sxy / (sxx * syy) or 0
end
-- by how much that line moves from the first of their days to the last
local function moves(points, from, to)
    return fit(points, from, to) * (points[to][1] - points[from][1])
end

-- the earlier dips before the point first (an index): how many came back, of how many
local function earlier_dips(points, first)
    local back, dips, i = 0, 0, EARLIER_BAND + 1
    while i < first do
        local mid = middle(points, i - EARLIER_BAND, i - 1)
        local place = points[i][1]
        if points[i][2] <= mid * (1 - DIP) and narrow(points, i - EARLIER_BAND, i - 1, mid) and place + BACK_DAYS < points[first][1] then
            dips = dips + 1
            local j = i + 1
            local came = false
            while points[j] and points[j][1] <= place + BACK_DAYS do
                came = came or points[j][2] >= mid * (1 - BAND_WIDTH)
                j = j + 1
            end
            back = back + (came and 1 or 0)
            -- (the dip's days are one dip: on from the first day back in its band)
            while points[i + 1] and i + 1 < first and points[i + 1][2] < mid * (1 - BAND_WIDTH) do
                i = i + 1
            end
        end
        i = i + 1
    end
    return back, dips
end

-- How rough the days are: the mean of how far each day lies from the middle of it and its two
-- neighbours, against that middle (a smooth move, however steep, has next to none; day-to-day noise
-- has as much as it is wide). A move must stand out from it (ROUGH_STEP, ROUGH_MOVE, classify).
local function roughness(points)
    local sum, n = 0, #points
    for i = 2, n - 1 do
        local a, b, c = points[i - 1][2], points[i][2], points[i + 1][2]
        if a > b then
            a, b = b, a
        end
        if b > c then
            b = c
        end
        local m = a > b and a or b
        sum = sum + abs(points[i][2] - m) / m
    end
    return n > 2 and sum / (n - 2) or 0
end

-- a move as the level: since the last day the price was still within START_NEAR of the level it
-- began at (from: that level)
local function moved(kind, points, last, recent, from, known)
    local start = 1
    for i = 1, #points do
        if (kind == 'falling' and points[i][2] >= from * (1 - START_NEAR)) or (kind == 'rising' and points[i][2] <= from * (1 + START_NEAR)) then
            start = i
        end
    end
    return {kind = kind, recent = recent, old = from, since = last - points[start][1], known = known}
end

-- the kind of a history: points {place, price} with a price, oldest first; last: the data's day's place
local function classify(points, last)
    local n = #points
    if n > 0 and points[n][1] < last - STALE_DAYS then
        return {kind = 'unknown', why = 'old', known = n}
    elseif n > 0 and middle(points, 1, n) < LEAST_COPPER then
        return {kind = 'unknown', why = 'cheap', known = n}
    elseif n < LEAST_KNOWN then
        return {kind = 'short', known = n, needed = LEAST_KNOWN}
    end
    local recent = middle(points, n - RECENT + 1, n)
    -- (the steps and moves below at least so large: no fixed percent alone, noise passes those too)
    local rough = roughness(points)
    local step, slide_step = max(STEP, ROUGH_STEP * rough), max(SLIDE_STEP, ROUGH_STEP * rough)
    local total, slide_total = max(TOTAL, ROUGH_MOVE * rough), max(SLIDE_TOTAL, ROUGH_MOVE * rough)
    local fresh_step, fresh_move = max(FRESH_STEP, ROUGH_STEP * rough), max(FRESH_MOVE, ROUGH_MOVE * rough)
    -- a dip or a jump: the band before the last RECENT days, the recent level clearly off it, and the
    -- days off it DIP_DAYS at most (longer it is a shifted level or a move, below)
    local b_from, b_to
    for i = 1, n do
        local place = points[i][1]
        if place > last - RECENT - BAND_DAYS and place <= last - RECENT then
            b_from, b_to = b_from or i, i
        end
    end
    if b_from and b_to - b_from + 1 >= BAND_KNOWN then
        local mid = middle(points, b_from, b_to)
        if narrow(points, b_from, b_to, mid) and (recent <= mid * (1 - DIP) or recent >= mid * (1 + DIP)) then
            local down = recent < mid
            local function off(i)
                return (down and points[i][2] <= mid * (1 - DIP)) or (not down and points[i][2] >= mid * (1 + DIP))
            end
            -- (from the first day off the band of the run that holds the newest day off it)
            local first = n
            while first > n - RECENT + 1 and not off(first) do
                first = first - 1
            end
            while first > 1 and off(first - 1) do
                first = first - 1
            end
            if n - first + 1 <= DIP_DAYS then
                local lv = {kind = down and 'dip' or 'jump', recent = recent, old = mid, since = last - points[first][1], known = n, band = b_to - b_from + 1}
                if down then
                    local back, dips = earlier_dips(points, first)
                    if dips >= DIPS_TOLD then
                        lv.back, lv.dips = back, dips
                    end
                end
                return lv
            end
        end
    end
    -- a slow slide: the middles of the thirds step SLIDE_STEP the same way, and the straight line over
    -- the days moves SLIDE_TOTAL of their middle and explains SLIDE_FIT of their spread (-1 down, 1
    -- up, nil neither)
    local third = floor(n / 3)
    local a, b = middle(points, 1, third), middle(points, third + 1, 2 * third)
    local slope, explains = fit(points, 1, n)
    local line = slope * (points[n][1] - points[1][1]) / middle(points, 1, n)
    local slide = explains >= SLIDE_FIT and (b <= a * (1 - slide_step) and recent <= b * (1 - slide_step) and line <= -slide_total and -1
        or b >= a * (1 + slide_step) and recent >= b * (1 + slide_step) and line >= slide_total and 1) or nil
    -- shifted, and steady since: STEADY_DAYS at least within STEADY_WIDTH, the run (shortened from its
    -- start until it is so) not moving DRIFT over its own days; not where it still goes the slide's way
    -- at ON_SLIDE of its pace or more (a slide is no level, however near its last days lie)
    if n >= STEADY_DAYS + SHIFT_BEFORE then
        local s = n - STEADY_DAYS + 1
        local mid = middle(points, s, n)
        local steady = true
        for i = s, n do
            steady = steady and near(points[i][2], mid, STEADY_WIDTH)
        end
        if steady then
            while s > 1 and near(points[s - 1][2], mid, STEADY_WIDTH) do
                s = s - 1
            end
            while s < n - STEADY_DAYS + 1 and abs(moves(points, s, n)) >= mid * DRIFT do
                s = s + 1
            end
            mid = middle(points, s, n)
            local before = s - 1 >= SHIFT_BEFORE and abs(moves(points, s, n)) < mid * DRIFT and middle(points, 1, s - 1)
            -- (the run still going the move's way: at ON_SLIDE of the pace of the window's slide; or, the
            -- run and its last STEADY_DAYS both, at ON_FRESH of the pace of the last 3 times RECENT days
            -- and MOVING_ON of its middle a day)
            local way = before and (mid < before and -1 or 1)
            local pace = way and fit(points, s, n) * way
            local tail = way and min(pace, fit(points, n - STEADY_DAYS + 1, n) * way)
            local on_line = pace and (slide == way and pace >= ON_SLIDE * abs(slope)
                or tail >= MOVING_ON * mid and tail >= ON_FRESH * abs(fit(points, max(1, n - 3 * RECENT + 1), n)))
            if before and not on_line and (mid <= before * (1 - SHIFT) or mid >= before * (1 + SHIFT)) then
                return {kind = mid < before and 'lower' or 'higher', recent = recent, old = before, since = last - points[s][1] + 1, known = n}
            end
        end
    end
    -- (a move that has stopped: its last STEADY_DAYS within STOPPED of their middle; not "still moving")
    local stop_mid = middle(points, n - STEADY_DAYS + 1, n)
    local stopped = true
    for i = n - STEADY_DAYS + 1, n do
        stopped = stopped and near(points[i][2], stop_mid, STOPPED)
    end
    if not stopped then
        -- still moving: three middles step the same way (STEP each, TOTAL from the start), or the slide
        local start_level = middle(points, 1, RECENT)
        if (b <= a * (1 - step) and recent <= b * (1 - step) and recent <= start_level * (1 - total)) or slide == -1 then
            return moved('falling', points, last, recent, start_level, n)
        elseif (b >= a * (1 + step) and recent >= b * (1 + step) and recent >= start_level * (1 + total)) or slide == 1 then
            return moved('rising', points, last, recent, start_level, n)
        end
        -- a fresh move: the recent level FRESH_MOVE off the middle of the days older than FRESH_OLDER, and
        -- the middles of the last three times RECENT days step the same way, FRESH_STEP each
        local o_to = 0
        for i = 1, n do
            o_to = points[i][1] <= last - FRESH_OLDER and i or o_to
        end
        if o_to >= SHIFT_BEFORE and n >= o_to + 3 * RECENT then
            local ref = middle(points, 1, o_to)
            local m1, m2 = middle(points, n - 3 * RECENT + 1, n - 2 * RECENT), middle(points, n - 2 * RECENT + 1, n - RECENT)
            if recent <= ref * (1 - fresh_move) and m2 <= m1 * (1 - fresh_step) and recent <= m2 * (1 - fresh_step) then
                return moved('falling', points, last, recent, ref, n)
            elseif recent >= ref * (1 + fresh_move) and m2 >= m1 * (1 + fresh_step) and recent >= m2 * (1 + fresh_step) then
                return moved('rising', points, last, recent, ref, n)
            end
        end
    end
    -- steady: the last BAND_DAYS in a narrow band
    local s_from
    for i = 1, n do
        if points[i][1] > last - BAND_DAYS then
            s_from = s_from or i
        end
    end
    if s_from and n - s_from + 1 >= STEADY_DAYS then
        local mid = middle(points, s_from, n)
        if narrow(points, s_from, n, mid) then
            return {kind = 'steady', recent = recent, price = mid, known = n}
        end
    end
    -- (wide: the last BAND_DAYS spread over SWING_WIDE of their middle; else it only has no level)
    local low, high = recent, recent
    for i = s_from or 1, n do
        low, high = min(low, points[i][2]), max(high, points[i][2])
    end
    return {kind = 'swings', recent = recent, known = n, wide = high - low >= SWING_WIDE * middle(points, s_from or 1, n) or nil}
end
ns.level_classify = classify

function ns.level_of(key)
    local s = key and ns.series(key)
    if not s then
        return nil
    end
    local lv = s.level
    if lv == nil then
        local points = {}
        for place = max(1, s.last - WINDOW + 1), s.last do
            local price = s.values[place]
            if price and price > 0 then
                points[#points + 1] = {place, price}
            end
        end
        lv = classify(points, s.last)
        s.level = lv
    end
    return lv
end

function ns.level_moving(key)
    local lv = ns.level_of(key)
    return lv and (lv.kind == 'falling' or lv.kind == 'rising') and lv.kind or nil
end

function ns.level_price(key)
    local lv = ns.level_of(key)
    if lv and (lv.kind == 'falling' or lv.kind == 'rising'
        or (lv.kind == 'lower' or lv.kind == 'higher') and lv.since <= USUAL_DAYS) then
        return lv.recent, true
    end
    return ns.usual_price and ns.usual_price(key) or nil
end

---------------------------------------------------------------------------------------------------
-- in words

-- "for 10 days", "for about 3 weeks"
local function span(days, short)
    if days < 14 then
        -- (one day its own form: "for 1 day", "seit 1 Tag")
        return days <= 1 and L.LV_ONE_DAY or format(short and L.LV_DAYS_SHORT or L.LV_DAYS, days)
    end
    return format(short and L.LV_WEEKS_SHORT or L.LV_WEEKS, floor(days / 7 + .5))
end
ns.level_span = span
-- "today", "yesterday", "2 days ago"
local function ago(days)
    return days <= 0 and L.LV_TODAY or days == 1 and L.LV_YESTERDAY or format(L.LV_AGO, days)
end

-- One sentence of what the level says, for the item's text (ItemText.lua's situation); nil where it
-- says nothing of its own (steady: the usual price says it; short: nothing to say).
function ns.level_sentence(lv)
    local kind, money = lv and lv.kind, ns.money
    if kind == 'falling' or kind == 'rising' then
        return format(kind == 'falling' and L.LV_S_FALLING or L.LV_S_RISING, span(lv.since), money(lv.old), money(lv.recent))
    elseif kind == 'lower' or kind == 'higher' then
        return format(kind == 'lower' and L.LV_S_LOWER or L.LV_S_HIGHER, span(lv.since), money(lv.recent))
    elseif kind == 'dip' or kind == 'jump' then
        -- (where most of the earlier dips did not come back, no "looks passing": the note says what they did)
        local unsure = lv.dips and lv.back * 2 < lv.dips
        return format(kind == 'jump' and L.LV_S_JUMP or unsure and L.LV_S_DIP_PLAIN or L.LV_S_DIP, ago(lv.since), lv.band, money(lv.old))
    elseif kind == 'swings' then
        return lv.wide and L.LV_S_SWINGS or L.LV_S_NO_LEVEL
    end
end

-- what the earlier dips did, a sentence; nil under DIPS_TOLD of them
function ns.level_dips(lv)
    if lv and lv.dips then
        return format(L.LV_DIPS, lv.back, lv.dips, BACK_DAYS)
    end
end

-- the side's row "Price level": a short value
function ns.level_short(lv)
    local kind = lv and lv.kind
    if kind == 'falling' or kind == 'rising' then
        return format(kind == 'falling' and L.LV_FALLING or L.LV_RISING, span(lv.since, true))
    elseif kind == 'lower' or kind == 'higher' then
        return format(kind == 'lower' and L.LV_LOWER or L.LV_HIGHER, lv.since)
    elseif kind == 'dip' or kind == 'jump' then
        return format(kind == 'dip' and L.LV_DIP or L.LV_JUMP, ago(lv.since))
    elseif kind == 'steady' then
        return L.LV_STEADY
    elseif kind == 'swings' then
        return lv.wide and L.LV_SWINGS or L.LV_NO_LEVEL
    elseif kind == 'short' then
        return format(L.LV_SHORT, lv.known, lv.needed)
    elseif kind == 'unknown' then
        return lv.why == 'old' and L.LV_UNKNOWN_OLD or L.LV_UNKNOWN_CHEAP
    end
end
