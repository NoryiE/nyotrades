-- The chance to sell: how likely all the units posted at a price sell within an auction's hours, by
-- what is listed under that price and what goes of the item a day. No window here (Window\SellTab.lua
-- shows it under the price). Nothing here asks the auction house: it reads what was read already.
--
-- A queue. What is listed at the price or under it goes first (ties count as ahead: the game does not
-- say who sells first at one price), the player's own listings too, then the units posted. While the
-- auction waits, others list anew, and a share of that (the rule chance_under) comes in ahead as well.
-- Against it stands what buyers take in the hours: the units gone a day on this house, of which the
-- rule chance_sold counts as sold ("gone" holds sold, run out and taken down alike), else TSM's own
-- sold-a-day figure of the region. With s the auction's share of a day's sales (day_share below), A
-- the units ahead, n the units posted, f the price factor:
--   Q = A + n + chance_under/100 x posted a day x s       (what must go first, the player's own last)
--   D = sold a day x s x f                                   (what buyers take meanwhile)
--   l = 100 / (1 + e^(-1.702 x ln(D / Q) / spread))          (a normal curve on the log, as a logistic)
--   g = 100 x P(Q, D)                                        (the counting chance: the Q-th sale has
--                                                             come when D are expected; P the regularized
--                                                             lower incomplete gamma function)
--   chance = the middle one of l, g and 50 where Q <= 100, else l; 0 where D <= 0
-- at most the rule chance_most. The logistic alone says next to nothing of rare sales (a sale in five
-- days, nobody ahead, reads under 1 %); counting them says what they are, and the middle one of the two
-- and 50 leaves the logistic where it is surer than the count. f falls from 1 at the rule lone_over over
-- the item's price level to 0 at the rule lone_far over it, as Window\GoodsTab.lua calls such prices
-- only asked; and a price from lone_over on reads the rule chance_mid at most, never "high". In a price
-- jump now (Jumps.lua) the level is the jump's price: buyers pay it now. The spread: how the days'
-- figures stray (the log of each day's units gone), the rule chance_spread at the least; without days
-- chance_spread, for TSM's region figure chance_spread_tsm. The chance never rises with the price.
--
-- Single items and gear with an ending (Lives.lua: the auctions the companion followed): a key with an
-- ending goes by them only; a plain key by the house's days, its week, then them, then TSM. Their own
-- finding where its trust is medium or firm (LIVES_TRUST), else the item ID's variants pooled where
-- theirs is, over LIVES_DAYS days of findings at least; else nothing ("too little data"). Sold a day:
-- the auctions probably bought over the days the findings cover (no chance_sold: they are counted as
-- bought already), held against the hours the item lists were really measured on those days
-- (Daily.lua's ns.daily_measured: a third of the day measured at the least, so 3 times at most; as
-- they are without those hours); the pooled ones a variant's share (divided by the variants with a sale).
-- Posted a day: the auctions seen posted (else those bought) over those days, the pooled ones so
-- divided too. f by the quartiles of the prices paid: 1 at 2 x low' - mid and under, 3/4 at low', 1/2 at
-- mid, 1/4 at high', 0 at 2 x high' - mid and over, straight between (low' at most 95 % of mid, high'
-- at least 105 %); spread chance_spread_tsm; a price at or over the one from which auctions repeatedly
-- ran out unsold (its own finding, trust medium or firm) reads chance_mid at most.
--
-- The time of day (day_share): s = the weight over the auction's hours / the weight over the next 24
-- hours, so 24 hours are always a whole day. The weight of an hour by the companion's curve of the
-- house (Hours.lua's ns.hours_curve, each hour by the kind of its own day), else by its weekly busy
-- slots (Prices.lua's ns.outlook().busy, six hours each, held within BUSY_LEAST to BUSY_MOST of the
-- mean), each only where it has every hour the next 24 touch; else even (s = hours / 24). So a data
-- file with busy slots (an old one too) moves the numbers by the hour; only without both are they those
-- of an even day.
--
-- A longer auction is up through the shorter one's hours: the chance said for a duration is never under
-- a shorter one's (8 hours at least the 2 hours', 24 at least the 8 hours'), before the step, the price
-- up to which it stays high, the suggestion and the journal. The formula alone can fall with the hours
-- where many are posted (the undercut term grows the queue faster than buyers come); there the journal's
-- k may stand a little over what its line's own figures give.
--
--   ns.sell_chance(key, price, n, tiers, hours, own)   pct (not rounded), ahead (units), figure (the
--                  measured units a day said: the house's gone, TSM's sold, or the auctions bought a
--                  day), basis ('d' the house's days, 'f' its week, 'l' the key's own lives, 'p' its item
--                  ID's pooled, 't' TSM); nil without listings read (tiers: {price, units}, cheapest
--                  first), and where nothing says (above)
--   ns.sell_chance_upto(key, n, tiers, hours, own)     the dearest price whose chance is still high,
--                  where a listing (a wall) sets it: a copper under the first price at which the units
--                  listed there take the chance under high; nil where only the price level would, where
--                  nothing does, or where it is not high even with nothing ahead
--   ns.sell_chances(key, price, n, tiers, own, chosen)   the Sell tab's one call: the item made ready
--                  once; the pct for each of the durations (2, 8, 24 hours), ahead, figure, basis, the
--                  price up to which it stays high for the duration chosen (its number, 1 to 3), and
--                  whether the price is held down for being far over the level; nil as ns.sell_chance
--                  (chosen nil: the one suggested); the duration suggested (ns.chance_preset); last the
--                  figures it went by: {gd (units a day before chance_sold), pd (posted a day), pf (the
--                  price factor), tw ({3}: each duration's s against an even day, s / (hours / 24)), sp
--                  (the house's days' own spread, basis d only, before the rule's least), and
--                  of the lives bought, days, mid, pooled, finding (Lives.lua's table), ranout (the price
--                  from which they ran out, where it holds the chance down)}
--   ns.chance_preset(two, eight, day)   the duration to suggest: the shortest whose chance is high, else
--                  the longest; nil without the chances
--   ns.sell_hours(key, price, n)   the hours suggested so for units not at hand (NyoTrades Professions'
--                  advice): by what was read just now; without a reading by the data, which knows how many
--                  units are listed but not at what prices: only where the suggestion is the same with all of
--                  them ahead and with none. nil: none can be made
--   ns.chance_step(pct)  'high', 'mid' or 'low', and the percent as said (rounded to tens, at most 90;
--                  nil under 10)
--   ns.chance_odds(gone, posted, factor, s, ahead, n[, spread, share, capped])   the formula alone:
--                  units gone a day, posted a day, the price factor, the day share, units ahead and
--                  posted; spread a fraction (nil: chance_spread / 100), share what of gone counts as
--                  sold (nil: chance_sold / 100), capped whether chance_mid holds it (nil: factor < 1)
--   ns.chance_gamma_p(a, x), ns.chance_lgamma(x)   the counting chance's two functions
--   ns.chance_day_share(hours, at)     s for an auction of so many hours posted at the time at
-- own: the player's own listings of the item ({price, units}; nil: none), Auctions.lua's ns.own_listed.
local _, ns = ...

local floor, min, max, exp, log, sqrt, ipairs, select, strfind, strmatch, sort, tonumber = floor, min, max, math.exp, math.log, math.sqrt, ipairs, select, strfind, strmatch, sort, tonumber

local DAY, HOUR = 86400, 3600
-- the days a rate is taken from: the newest RATE_DAYS past days of the house's own (Daily.lua), of
-- which RATE_LEAST at least with a figure; the data's own day is measured only in part and left out
local RATE_DAYS, RATE_LEAST = 7, 3
-- the logistic that stands for the normal curve
local LOGISTIC = 1.702
-- the counting chance is weighed up to a queue this long (over it the logistic alone)
local QUEUE_COUNTED = 100
-- the lives: days of findings at least, the trust a finding needs (Lives.lua's MAYBE), the least share
-- of a day the item lists count as measured (so a rate is lifted 3 times at most)
local LIVES_DAYS, LIVES_TRUST, LIVES_MEASURED = 7, 40, 1 / 3
-- the quartiles of the prices paid at least this far from their middle (5 %: as a repost's margin)
local QUARTILE_LOW, QUARTILE_HIGH = .95, 1.05
-- a busy slot's weight held within these (of the mean slot)
local BUSY_LEAST, BUSY_MOST = .2, 5

---------------------------------------------------------------------------------------------------
-- the counting chance

-- ln of the gamma function, x > 0 (Lanczos, g = 7, nine terms: some 1e-15 relative)
local LANCZOS = {0.99999999999980993, 676.5203681218851, -1259.1392167224028, 771.32342877765313, -176.61502916214059,
    12.507343278686905, -0.13857109526572012, 9.9843695780195716e-6, 1.5056327351493116e-7}
local HALF_LOG_2PI = .5 * log(2 * math.pi)
local function lgamma(x)
    if x < .5 then
        return lgamma(x + 1) - log(x)
    end
    x = x - 1
    local a, t = LANCZOS[1], x + 7.5
    for i = 1, 8 do
        a = a + LANCZOS[i + 1] / (x + i)
    end
    return HALF_LOG_2PI + (x + .5) * log(t) - t + log(a)
end

-- The regularized lower incomplete gamma function P(a, x), as the companion has it: its series to a
-- term under 1e-10 of the sum (SERIES_MOST terms at most), 1 from a + 12 sqrt(a) + 12 on. What is no
-- finite number over 0 (nothing, NaN, inf: absurd data) gives 0 at once: never an endless series.
local SERIES_MOST = 5000
local HUGE = math.huge
local function finite(v)
    return type(v) == 'number' and v == v and v ~= HUGE and v ~= -HUGE
end
local function gamma_p(a, x)
    if not (finite(a) and finite(x) and a > 0 and x > 0) then
        return 0
    elseif x >= a + 12 * sqrt(a) + 12 then
        return 1
    end
    local term = 1 / a
    local sum = term
    for k = 1, SERIES_MOST do
        term = term * x / (a + k)
        sum = sum + term
        if term < sum * 1e-10 then
            break
        end
    end
    local p = sum * exp(a * log(x) - x - lgamma(a))
    return p == p and min(1, p) or 0
end
ns.chance_lgamma, ns.chance_gamma_p = lgamma, gamma_p

-- The formula (see the top), for every basis
function ns.chance_odds(gone, posted, factor, s, ahead, n, spread, share, capped)
    local rule = ns.rule
    share = share or rule.chance_sold / 100
    spread = spread or rule.chance_spread / 100
    -- (absurd figures, NaN or inf among them, give 0, never an error nor an endless series)
    if not (finite(gone) and finite(posted) and finite(factor) and finite(s) and finite(ahead) and finite(n) and finite(spread)
        and finite(share) and spread > 0) then
        return 0
    end
    if capped == nil then
        capped = factor < 1
    end
    local wanted = gone * share * s * factor
    local queue = ahead + n + rule.chance_under / 100 * posted * s
    if not (wanted > 0 and queue > 0 and finite(wanted) and finite(queue)) then
        return 0
    end
    local pct = 100 / (1 + exp(-LOGISTIC * log(wanted / queue) / spread))
    if pct ~= pct then
        return 0
    end
    if queue <= QUEUE_COUNTED then
        local counted = 100 * gamma_p(queue, wanted)
        -- (the middle one of the two and 50)
        pct = max(min(pct, counted), min(max(pct, counted), 50))
    end
    pct = min(rule.chance_most, pct)
    -- (a price only asked is no high chance, whatever the queue: in a jump the jump's price is the level)
    if capped then
        pct = min(pct, rule.chance_mid)
    end
    return pct
end

---------------------------------------------------------------------------------------------------
-- the time of day

-- The weights of the 25 hours from start (the start of an hour; place 1 that one), by the first source
-- (the curve, the busy slots; false: none) that has every one of them; false: none (an even day)
local function hour_weights(start, curve, busy)
    local by_curve, by_busy = curve and {} or nil, busy and (busy.n or 0) >= 28 and {} or nil
    for k = 1, 25 do
        if not (by_curve or by_busy) then
            break
        end
        local that = date('*t', start + (k - 1) * HOUR)
        if by_curve then
            local kind = curve[(that.wday == 1 or that.wday == 7) and 'weekend' or 'weekday']
            local weight = kind and kind[that.hour + 1]
            if weight then
                by_curve[k] = weight
            else
                by_curve = nil
            end
        end
        if by_busy then
            local value = busy[((that.wday + 5) % 7) * 4 + floor(that.hour / 6) + 1]
            if value then
                by_busy[k] = min(BUSY_MOST, max(BUSY_LEAST, value / 100))
            else
                by_busy = nil
            end
        end
    end
    return by_curve or by_busy or false
end

local function weight_over(weights, start, at, hours)
    local till, sum = at + hours * HOUR, 0
    for k = 1, 25 do
        local from, to = max(at, start + (k - 1) * HOUR), min(till, start + k * HOUR)
        if to > from then
            sum = sum + weights[k] * (to - from)
        end
    end
    return sum
end

-- the weights in use (set by ready), when, and the shares worked out of them by the hours
local weights, weights_start, weights_at, shares = false, 0, 0, {}

local function share_of(hours)
    if hours >= 24 or not weights then
        return hours / 24
    end
    local s = shares[hours]
    if not s then
        local whole = weight_over(weights, weights_start, weights_at, 24)
        s = whole > 0 and weight_over(weights, weights_start, weights_at, hours) / whole or hours / 24
        shares[hours] = s
    end
    return s
end

-- (the weights kept for the hour they start in and their sources: worked out anew in another hour, or
-- for another curve or busy slots (the data read anew); the shares anew whenever the moment moves)
local weights_curve, weights_busy
local function weigh(at)
    local curve = ns.hours_curve and ns.hours_curve() or false
    local look = ns.outlook and ns.outlook()
    local busy = look and look.busy or false
    local here = date('*t', at)
    local start = at - here.min * 60 - here.sec
    if start ~= weights_start or curve ~= weights_curve or busy ~= weights_busy then
        weights = hour_weights(start, curve, busy)
        weights_start, weights_curve, weights_busy, weights_at, shares = start, curve, busy, at, {}
    elseif at ~= weights_at then
        weights_at, shares = at, {}
    end
end

function ns.chance_day_share(hours, at)
    weigh(at or ns.now())
    return share_of(hours)
end

---------------------------------------------------------------------------------------------------
-- what a chance rests on

-- [a key's days (Daily.lua's table)] = {gone, posted, spread} or false: kept as long as the days are
local of_days = setmetatable({}, {__mode = 'k'})
local scratch = {}

-- the middle of the first n values of scratch (sorted in place)
local function middle(n)
    for i = #scratch, n + 1, -1 do
        scratch[i] = nil
    end
    sort(scratch)
    return n % 2 == 1 and scratch[(n + 1) / 2] or (scratch[n / 2] + scratch[n / 2 + 1]) / 2
end

local function days_rate(d)
    local kept = of_days[d]
    if kept ~= nil then
        return kept
    end
    kept = false
    local n, sum, squares = 0, 0, 0
    for place = d.n - 1, max(1, d.n - RATE_DAYS), -1 do
        local gone = d.gone[place]
        if gone then
            n = n + 1
            scratch[n] = gone
            local l = log(gone + 1)
            sum, squares = sum + l, squares + l * l
        end
    end
    if n >= RATE_LEAST then
        local gone = middle(n)
        local m = 0
        for place = d.n - 1, max(1, d.n - RATE_DAYS), -1 do
            if d.gone[place] and d.posted[place] then
                m = m + 1
                scratch[m] = d.posted[place]
            end
        end
        local mean = sum / n
        kept = {gone = gone, posted = m > 0 and middle(m) or gone, spread = sqrt(max(0, squares / n - mean * mean))}
    end
    of_days[d] = kept
    return kept
end

-- what the chance of an item rests on, for the calls that follow (set by ready): units gone a day, the
-- share of them counted as sold, posted a day, the spread, the basis, the figure said, the price level
-- and whether it is a jump's (the house's days, week and TSM), the lives (nil otherwise)
-- and of the house's days their own spread (nil for any other basis)
local gone, sold_share, posted, spread, basis, figure, level, jumping, lives, days_spread

-- (a finding of prices: 2 bought at least, as the companion's own least, a middle price over 0, trust)
local function enough(found)
    return found and (found.bought or 0) >= 2 and (found.mid or 0) > 0 and (found.trust or 0) >= LIVES_TRUST and found or nil
end

-- the lives of a key (see the top): sets the figures above; false where they say too little
local function lives_ready(key)
    local state = ns.lives_state and ns.lives_state()
    if not (state and state.days >= LIVES_DAYS) then
        return false
    end
    local own = ns.lives(key)
    local found, pooled = enough(own), false
    if not found then
        found, pooled = enough(ns.lives_base(strmatch(key, '^%d+'))), true
    end
    if not found then
        return false
    end
    local days = state.days
    local measured = 1
    local hours, counted
    -- (the companion follows single auctions on the item list only, never commodities: fetcher/lives.py)
    if ns.daily_measured then
        hours, counted = ns.daily_measured('i', days)
    end
    if hours and counted and counted > 0 then
        measured = max(LIVES_MEASURED, min(1, hours / (24 * counted)))
    end
    local keys = pooled and max(1, found.keys or 1) or 1
    gone = found.bought / days / measured / keys
    posted = (found.seen or found.bought) / days / keys
    sold_share, spread = 1, ns.rule.chance_spread_tsm / 100
    figure, basis, level, jumping = gone, pooled and 'p' or 'l', nil, false
    local mid = found.mid
    local low, high = min(found.low or mid, QUARTILE_LOW * mid), max(found.high or mid, QUARTILE_HIGH * mid)
    lives = {mid = mid, low = low, high = high, first = 2 * low - mid, last = 2 * high - mid, finding = found, pooled = pooled,
        bought = found.bought, days = days,
        ranout = own and own.ranout_low and own.ranout_low >= 2 and (own.ranout_trust or 0) >= LIVES_TRUST and own.ranout_low or nil}
    return true
end

-- Whether a chance can be said of an item: sets the figures above, and the weights of the hours
local function ready(key, tiers)
    if not (key and tiers) then
        return false
    end
    local rule = ns.rule
    lives, days_spread = nil, nil
    local ok = false
    local plain = not strfind(key, ':', 1, true)
    if plain then
        local jump = ns.jump_now and ns.jump_now(key)
        level = jump and jump.price or ns.level_price and ns.level_price(key)
        level = level and level > 0 and level or nil
        jumping = jump ~= nil
    end
    if plain and level then
        local d = ns.daily and ns.daily(key)
        local days = d and days_rate(d)
        local flow = not days and ns.flow and ns.flow(key)
        if days then
            gone, posted, figure, basis = days.gone, days.posted, days.gone, 'd'
            spread, days_spread = max(days.spread, rule.chance_spread / 100), days.spread
            ok = true
        elseif flow then
            gone, posted, figure, basis = flow.gone, flow.posted, flow.gone, 'f'
            spread = rule.chance_spread / 100
            ok = true
        end
        sold_share = rule.chance_sold / 100
    end
    if not ok then
        ok = lives_ready(key)
    end
    if not ok and plain and level then
        local tsm = ns.tsm and ns.tsm(tonumber(key), key)
        if tsm and tsm.sold then
            gone, posted, figure, basis, sold_share = tsm.sold, tsm.sold, tsm.sold, 't', 1
            spread = rule.chance_spread_tsm / 100
            ok = true
        end
    end
    if ok then
        weigh(ns.now())
    end
    return ok
end

-- (no listings of the player's own: one empty list for all, no table a call)
local NONE = {}

-- the units listed at a price or under it, the player's own too
local function ahead_of(price, tiers, own)
    local ahead = 0
    for _, tier in ipairs(tiers) do
        if tier[1] > price then
            break
        end
        ahead = ahead + (tier[2] or 0)
    end
    for _, at in ipairs(own) do
        ahead = ahead + (at[1] <= price and at[2] or 0)
    end
    return ahead
end

-- whether a price is held down to chance_mid (see the top): far over the level, or where the lives'
-- auctions ran out unsold
local function over(price)
    if lives then
        return lives.ranout ~= nil and price >= lives.ranout
    end
    return price >= level * (1 + ns.rule.lone_over / 100) and not jumping
end

-- the price factor (see the top)
local function factor_at(price)
    if lives then
        local q = lives
        return price <= q.first and 1 or price < q.low and 1 - .25 * (price - q.first) / (q.low - q.first)
            or price < q.mid and .75 - .25 * (price - q.low) / (q.mid - q.low) or price < q.high and .5 - .25 * (price - q.mid) / (q.high - q.mid)
            or price < q.last and .25 - .25 * (price - q.high) / (q.last - q.high) or 0
    end
    local rule = ns.rule
    -- (the two rules' bounds overlap: nothing is damped before lone_over, whatever lone_far says)
    local far = level * (1 + rule.lone_over / 100)
    local none = max(far, level * (1 + rule.lone_far / 100))
    return price <= far and 1 or price >= none and 0 or (none - price) / (none - far)
end

-- The chance of units with so many ahead, at a price, for so many hours: the formula's, and never under
-- that of a shorter one of the game's durations (see the top)
local function formula(ahead, n, price, hours)
    return ns.chance_odds(gone, posted, factor_at(price), share_of(hours), ahead, n, spread, sold_share, over(price))
end
local function odds(ahead, n, price, hours)
    local pct = formula(ahead, n, price, hours)
    for _, shorter in ipairs(ns.DURATION_HOURS or NONE) do
        if shorter < hours then
            pct = max(pct, formula(ahead, n, price, shorter))
        end
    end
    return pct
end

-- the step of a percent, and the percent as said: rounded to tens, nil under 10, never over 90
local MOST_SAID = 90
function ns.chance_step(pct)
    local said = pct >= 10 and min(MOST_SAID, floor(pct / 10 + .5) * 10) or nil
    local shown = said or pct
    return shown >= ns.rule.chance_high and 'high' or shown >= ns.rule.chance_mid and 'mid' or 'low', said
end

local function high(pct)
    return (ns.chance_step(pct)) == 'high'
end

-- The dearest price whose chance is still high, where a wall of listings sets it (see the top). One walk
-- up the listings with a running sum of what stands under the wall; the player's own (few) looked
-- through at each wall.
local function upto(n, hours, tiers, own)
    local before, i, last = 0, 1, nil
    while true do
        -- (the next wall: the cheaper of the next tier and the cheapest own listing over the last wall)
        local wall = tiers[i] and tiers[i][1]
        for _, at in ipairs(own) do
            if (not last or at[1] > last) and (not wall or at[1] < wall) then
                wall = at[1]
            end
        end
        if not wall then
            return nil
        end
        local here = 0
        while tiers[i] and tiers[i][1] <= wall do
            here = here + (tiers[i][2] or 0)
            i = i + 1
        end
        for _, at in ipairs(own) do
            here = here + (at[1] == wall and at[2] or 0)
        end
        if wall > 1 then
            local under = wall - 1
            if not high(odds(before, n, under, hours)) then
                -- (not high a copper under this wall: an earlier wall would have been found, so the price
                -- level did it, or nothing ahead was high either)
                return nil
            end
            if not high(odds(before + here, n, wall, hours)) then
                -- (the wall's units, at the same price as under it: they did it, and not the price)
                return not high(odds(before + here, n, under, hours)) and under or nil
            end
        end
        before, last = before + here, wall
    end
end

function ns.sell_chance(key, price, n, tiers, hours, own)
    if not (price and price > 0 and n and n > 0 and hours and ready(key, tiers)) then
        return nil
    end
    own = own or NONE
    local ahead = ahead_of(price, tiers, own)
    return odds(ahead, n, price, hours), ahead, figure, basis
end

function ns.sell_chance_upto(key, n, tiers, hours, own)
    if not (n and n > 0 and hours and ready(key, tiers)) then
        return nil
    end
    return upto(n, hours, tiers, own or NONE)
end

-- The duration to suggest by the chances for the three (their numbers 1 to 3): the shortest whose chance
-- is high (a shorter listing costs less deposit); none high, the longest (the chance is greatest there);
-- nil without a chance
function ns.chance_preset(two, eight, day)
    if not (two and eight and day) then
        return nil
    end
    return high(two) and 1 or high(eight) and 2 or high(day) and 3 or 3
end

-- The Sell tab's one call a drawing: the item made ready once, the chance for each of the game's
-- durations (ns.DURATION_HOURS, Sell.lua), and for the one chosen (its number; nil: the one suggested,
-- ns.chance_preset) how far the price may go; the number suggested; last, the figures it went by
function ns.sell_chances(key, price, n, tiers, own, chosen)
    local hours = ns.DURATION_HOURS
    if not (price and price > 0 and n and n > 0 and hours and (chosen == nil or hours[chosen]) and ready(key, tiers)) then
        return nil
    end
    own = own or NONE
    local ahead = ahead_of(price, tiers, own)
    local two, eight, day = odds(ahead, n, price, hours[1]), odds(ahead, n, price, hours[2]), odds(ahead, n, price, hours[3])
    local suggested = ns.chance_preset(two, eight, day)
    local tw = {}
    for i = 1, 3 do
        tw[i] = share_of(hours[i]) / (hours[i] / 24)
    end
    local capped = over(price)
    local facts = {gd = gone, pd = posted, pf = factor_at(price), tw = tw, sp = days_spread}
    if lives then
        facts.bought, facts.days, facts.mid, facts.pooled, facts.finding = lives.bought, lives.days, lives.mid, lives.pooled, lives.finding
        facts.ranout = capped and lives.ranout or nil
    end
    return two, eight, day, ahead, figure, basis, upto(n, hours[chosen or suggested], tiers, own), not lives and capped, suggested, facts
end

-- The hours suggested away from the Sell tab (see the top)
function ns.sell_hours(key, price, n)
    local own = ns.own_listed and ns.own_listed(key) or nil
    local function suggested(tiers)
        return (select(9, ns.sell_chances(key, price, n, tiers, own)))
    end
    local reading = ns.live(key)
    local number
    if reading then
        number = suggested(reading.tiers)
    else
        local e = ns.price(key)
        local units = e and e.units or 0
        -- (all of them under the price, or none: what is so either way is so)
        local first = units > 0 and suggested({}) or nil
        number = first and first == suggested({{1, units}}) and first or nil
    end
    return number and ns.DURATION_HOURS[number] or nil
end
