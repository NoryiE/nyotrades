-- How long deals last, and how old the reading is that a deal stands on.
--
-- The age: each row of the Deals tab says how old the reading of its deal is (a live reading's age,
-- Live.lua; a deal by the data alone: the data's age), and the older it is, the paler the row. The ages
-- tick once a second without the list being worked out again: only the rows in view are drawn anew,
-- and only while the Deals tab is shown (Window\Rows.lua's rows call ns.deal_age when they are filled).
--
-- How long deals last: mass goods are polled by other traders every few seconds, and a deal read 40
-- seconds ago may be gone. So the addon notes, by itself (no program needed), what becomes of the deals
-- read live: a deal a live reading shows for the first time is opened (first seen); a later reading
-- that still shows it moves "last seen" on; a later reading that shows it gone closes it as a sample:
-- least = last seen - first seen (it stood at least that long), most = first gone - first seen (it was
-- gone within that). Gone means: the cheap units are no longer there (fewer of them at the deal's
-- dearest price or under it than the deal had), by a reading of the whole item (a round's, the
-- search's, or a full scan's of an item it read whole; not "not listed" by what a scan did not see).
-- Not counted as gone to others (kept as a sample whose end was not seen, "time,least,", where it stood
-- a minute or more: it says the deal lasted at least that long, and leaves the counts where that is
-- not enough to say either way):
--   - a deal the player bought of (Live.lua's ns.live_take: the addon's purchases; another's action at
--     the auction house, a purchase in the game's own window among them, counts as one for every open deal)
--   - a deal that stopped being one with its cheap units still listed (the price it is checked against,
--     the bags, the player's own listings changed)
--   - a gap of more than MAX_GAP seconds between the last reading that showed it and the one without it
--   - deals still open when the auction house closes or the window hides (let go without a sample)
--   - deals by the data alone (never read live) are never opened
-- Only plain items ("2770"): gear with an ending ("4575:12726") is one piece, no market of deals
-- (as Hours.lua takes no bonus IDs).
--
-- Kept in NyoTradesDB.fleeting[house][key] = "time,least,most;time,least," (time: the server's,
-- ns.now(); least and most in whole seconds), the last KEEP_SAMPLES of an item, none older than
-- KEEP_DAYS, MOST_ITEMS items a house at most (the one longest without a sample goes first).
--
--   ns.deal_age(row, deal, bought, chosen)  a row of the Deals tab filled: its age and paleness (no deal: none)
--   ns.deal_age_of(deal)          seconds since its reading, and true when that reading was live
--   ns.deal_fade(age, live)       the alpha a row of that age is drawn at
--   ns.fleeting_saw(deals)        the deals worked out anew (Deals.lua): samples opened, moved on, closed
--   ns.fleeting_bought(key)       the player bought of an item (nil: of anything, another's action)
--   ns.fleeting_drop()            the auction house closed or the window hid: open deals let go
--   ns.fleeting_window(shown)     the window shown or hidden (Live.lua): the ages tick only while shown
--   ns.fleeting_of(key)           what the samples of an item say: {kind ('fast', 'stay'), k, n, seconds}; nil
--   ns.fleeting_words(key, name)  that in a sentence; nil when thin or in between
--   ns.fleeting_advice(named)     the companion page's paragraph; nil without anything to say
--   ns.fleeting_version()         moves forward when a sample is added
local _, ns = ...
local L = ns.L

local format, floor, ceil, min, max, ipairs, pairs, type, tonumber, tostring = format, floor, ceil, min, max, ipairs, pairs, type, tonumber, tostring
local strmatch, gmatch, sort, tremove, concat = strmatch, gmatch, sort, tremove, table.concat

-- All estimates, to be tuned by use:
-- a row is drawn whole while its reading is up to FULL_SECONDS old, then paler evenly down to FLOOR at
-- Live.lua's LIVE_SECONDS (a deal by the data alone: FLOOR). FLOOR: the grey of a poor item's name stays
-- about 3:1 against the window's dark ground there (at .55 it would be under that). The row chosen is no
-- paler than CHOSEN_FLOOR: it is the one being read.
local FULL_SECONDS, FLOOR, CHOSEN_FLOOR = 10, .6, .85
-- a deal bought this session (Window\Rows.lua's dim row, as before)
local BOUGHT_ALPHA = .45
-- how wide the age is (Window\Rows.lua: a narrow column before the units)
local AGE_WIDTH = 40
ns.AGE_WIDTH = AGE_WIDTH
-- the ages drawn anew every so many seconds
local TICK = 1
-- seconds between the last reading that showed a deal and the first without it, past which the sample
-- says nothing (it may have gone any time between)
local MAX_GAP = 120
-- how long a deal open when the window hid or the house closed is kept, to be followed on at the next
-- reading that still shows it (an estimate: a short errand away from the house); past that, or at
-- logout, it is given up and kept as a sample whose end was not seen. So one deal gives one sample,
-- however often the window is shown and hidden.
local KEEP_OPEN = 600
-- samples kept of an item, how long, and items kept of a house
local KEEP_SAMPLES, KEEP_DAYS, MOST_ITEMS = 12, 30, 300
-- what the samples must hold before anything is said: so many of an item, and of them this share within
-- a bound. The bounds are whole minutes: the deals are read about every 30 seconds (Live.lua's
-- REFRESH.deals), so no finer time is claimed. Gone within FAST_STEPS (by `most`), there after
-- STAY_STEPS (by `least`).
local MIN_SAMPLES, SHARE = 5, .75
local FAST_STEPS = {60, 120}
local STAY_STEPS = {300, 600, 900, 1800}
-- items said on the companion's page at most, of each kind
local MOST_ITEMS_SAID = 3
local DAY = 86400
local GRAY, ORANGE = '|cff9d9d9d', '|cffff9933'

local version = 0
function ns.fleeting_version()
    return version
end

-- an item's key as a plain item ("2770"), nil for one with bonus IDs or none
local function plain(key)
    return type(key) == 'string' and strmatch(key, '^%d+$') and key or nil
end

---------------------------------------------------------------------------------------------------
-- the age of a deal's reading

local function age_text(age)
    age = max(0, floor(age))
    return age < 60 and format(L.AGE_SECONDS, age) or ns.age_text(age)
end

function ns.deal_age_of(deal)
    local reading = deal.live and ns.live(deal.key)
    if reading then
        return max(0, GetTime() - reading.at), true
    end
    local made = ns.prices_made()
    if made then
        return max(0, ns.now() - made), false
    end
end

function ns.deal_fade(age, live)
    if not (live and age) then
        return FLOOR
    end
    local till = ns.LIVE_SECONDS or 300
    if age <= FULL_SECONDS then
        return 1
    elseif age >= till then
        return FLOOR
    end
    -- (to two places: a row is not drawn anew for a change no eye sees)
    return floor((1 - (1 - FLOOR) * (age - FULL_SECONDS) / (till - FULL_SECONDS)) * 100 + .5) / 100
end

-- the rows that show a deal's age now ([row] = true), whether the window is shown, whether a tick waits
local aged, shown, armed = {}, false, false
local kind_of -- (below)

local function draw(row)
    local deal = row.age_deal
    local age, live = ns.deal_age_of(deal)
    -- (an item whose deals go fast: its age in a warning colour; the row's tooltip says why, Window\Rows.lua)
    local said = age and (kind_of(deal.key) == 'fast' and ORANGE or GRAY) .. age_text(age) .. '|r' or ''
    if row.age_said ~= said then
        row.age_said = said
        row.age:SetText(said)
    end
    local alpha = row.age_bought and BOUGHT_ALPHA or ns.deal_fade(age, live)
    if row.age_chosen and not row.age_bought then
        alpha = max(alpha, CHOSEN_FLOOR)
    end
    if row.age_alpha ~= alpha then
        row.age_alpha = alpha
        row:SetAlpha(alpha)
    end
end

local tick
local function arm()
    if not armed then
        armed = true
        C_Timer.After(TICK, tick)
    end
end

-- once a second: the rows in view drawn anew, nothing else; while the Deals tab is shown only
function tick()
    armed = false
    local view = ns.window_view and ns.window_view()
    if not (shown and (view == 'deals' or view == 'snipes')) then
        return
    end
    local any = false
    for row in pairs(aged) do
        if row.age_deal and row:IsShown() then
            draw(row)
            any = true
        else
            aged[row] = nil
        end
    end
    if any then
        arm()
    end
end
tick = ns.timed('ages', tick)

-- A row of the table filled (Window\Rows.lua): with a deal, its age before the units and the row as pale as
-- the reading is old (bought: dim; chosen: no paler than CHOSEN_FLOOR); else no age, the row whole. The
-- name ends before the age where there is one (and so does the tag after it, where the row has one:
-- Window\Rows.lua).
function ns.deal_age(row, deal, bought, chosen)
    local to = deal and row.age or row.cells[6]
    if row.name_to ~= to then
        row.name_to = to
        local ends = row.tag or row.name
        ends:SetPoint('RIGHT', to, 'LEFT', deal and -6 or -8, 0)
    end
    row.age_deal, row.age_bought, row.age_chosen, row.age_said, row.age_alpha = deal, bought and true or nil, chosen and true or nil, nil, nil
    if not deal then
        aged[row] = nil
        row.age:SetText('')
        row.age:Hide()
        row:SetAlpha(1)
        return
    end
    row.age:Show()
    aged[row] = true
    draw(row)
    arm()
end

function ns.fleeting_window(is_shown)
    shown = is_shown and true or false
    if shown and next(aged) then
        arm()
    end
end

---------------------------------------------------------------------------------------------------
-- the samples kept

-- the house's table of samples ([key] = text); made when asked to
local function store(make)
    local house = ns.house_key and ns.house_key()
    if not house or type(NyoTradesDB) ~= 'table' and not make then
        return nil
    end
    if type(NyoTradesDB) ~= 'table' then
        NyoTradesDB = {}
    end
    local all = NyoTradesDB.fleeting
    if type(all) ~= 'table' then
        if not make then
            return nil
        end
        all = {}
        NyoTradesDB.fleeting = all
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

-- an item's samples, oldest first: {time, least, most}; most nil for a deal whose end was not seen
-- ("time,least," in the text: it stood at least that long). Those older than KEEP_DAYS, those with a
-- time still to come (a clock set wrong, a file edited by hand) and what does not read as one left out.
local function parse(text, since)
    local list = {}
    if type(text) ~= 'string' then
        return list
    end
    local now = ns.now()
    for piece in gmatch(text, '[^;]+') do
        local t, least, most = strmatch(piece, '^(%d+),(%d+),(%d*)$')
        t, least, most = tonumber(t), tonumber(least), tonumber(most)
        if t and t >= since and t <= now and (not most or least <= most) then
            list[#list + 1] = {t, least, most}
        end
    end
    return list
end

local function write(list)
    local said = {}
    for i, s in ipairs(list) do
        said[i] = s[1] .. ',' .. s[2] .. ',' .. (s[3] or '')
    end
    return concat(said, ';')
end

-- an item's samples as kept now, at most KEEP_SAMPLES; nil when none
local function cleaned(text, since)
    local list = parse(text, since)
    while #list > KEEP_SAMPLES do
        tremove(list, 1)
    end
    return #list > 0 and list or nil
end

-- the items of a house past MOST_ITEMS let go, those longest without a sample first
local function cap(h)
    local items = {}
    for key, text in pairs(h) do
        items[#items + 1] = {key, tonumber(strmatch(tostring(text), '(%d+),%d+,%d*$')) or 0}
    end
    if #items <= MOST_ITEMS then
        return
    end
    sort(items, function(a, b)
        if a[2] ~= b[2] then
            return a[2] < b[2]
        end
        return a[1] < b[1]
    end)
    for i = 1, #items - MOST_ITEMS do
        h[items[i][1]] = nil
    end
end

-- every house's samples cleaned: too old, too many, what does not read as one; at login
local function prune()
    local all = type(NyoTradesDB) == 'table' and NyoTradesDB.fleeting
    if all == nil then
        return
    elseif type(all) ~= 'table' then
        NyoTradesDB.fleeting = nil
        return
    end
    local since = ns.now() - KEEP_DAYS * DAY
    for house, h in pairs(all) do
        if type(house) ~= 'string' or type(h) ~= 'table' then
            all[house] = nil
        else
            for key, text in pairs(h) do
                local list = plain(key) and cleaned(text, since)
                h[key] = list and write(list) or nil
            end
            cap(h)
            if next(h) == nil then
                all[house] = nil
            end
        end
    end
    version = version + 1
end
ns.fleeting_prune = prune

-- a sample added (most nil: its end not seen)
local function add(key, least, most)
    local h = store(true)
    if not h then
        return
    end
    local now = ns.now()
    local list = parse(h[key], now - KEEP_DAYS * DAY)
    list[#list + 1] = {now, least, most}
    while #list > KEEP_SAMPLES do
        tremove(list, 1)
    end
    h[key] = write(list)
    cap(h)
    version = version + 1
end

-- an item's samples as kept, oldest first ({time, least, most}); {} without any
function ns.fleeting_samples(key)
    local h = store()
    return parse(h and h[key], ns.now() - KEEP_DAYS * DAY)
end

---------------------------------------------------------------------------------------------------
-- recording

-- the deals read live that are open: [key] = {first, last (GetTime of the readings), units, limit (of the
-- deal as last seen), bought}
local open = {}

-- A deal let go without its end seen (the player bought of it, the auction house closed or the window
-- hid, its cheap units still listed when it stopped being one, a gap too long): kept with what is known,
-- that it stood at least so long, where that says anything (a least under the shortest bound says
-- neither "fast" nor "stays")
local function censored(key, o)
    local least = floor(o.last - o.first)
    if least >= FAST_STEPS[1] then
        add(key, least, nil)
    end
end

-- whether a reading is of the whole item: a round's or the search's, or a full scan's that read the item
-- whole (not one of its partial items, not "not listed" by what a scan did not see). Only such a reading
-- says a deal is gone.
local function whole(reading)
    return not (reading.partial or reading.absent)
end

-- whether the cheap units of a deal are still in a reading: as many at its dearest price or under it
local function still_there(reading, o)
    local units = 0
    for _, tier in ipairs(reading.tiers) do
        if tier[1] > o.limit then
            break
        end
        units = units + tier[2]
    end
    return units >= o.units
end

local logout_frame

-- the open deals kept past KEEP_OPEN since the window hid or the house closed: given up
local function expire(now)
    for key, o in pairs(open) do
        if o.held and now - o.held > KEEP_OPEN then
            open[key] = nil
            censored(key, o)
        end
    end
end

function ns.fleeting_saw(deals)
    if not (ns.at_house and ns.at_house()) then
        return
    end
    expire(GetTime())
    local seen = {}
    for _, deal in ipairs(deals) do
        local key = deal.live and plain(deal.key)
        local reading = key and ns.live(key)
        if reading and not reading.absent and deal.limit then
            seen[key] = true
            local o = open[key]
            if not o then
                open[key] = {first = reading.at, last = reading.at, units = deal.units, limit = deal.limit}
                -- (the logout is heard from the first deal followed on: nothing is made before it is needed)
                if not logout_frame then
                    logout_frame = CreateFrame('Frame')
                    logout_frame:RegisterEvent('PLAYER_LOGOUT')
                    logout_frame:SetScript('OnEvent', ns.fleeting_logout)
                end
            elseif reading.at > o.last then
                -- (one kept while the window was hidden or the house closed is followed on)
                o.last, o.units, o.limit, o.held = reading.at, deal.units, deal.limit, nil
            end
        end
    end
    for key, o in pairs(open) do
        if not seen[key] then
            local reading = ns.live(key)
            -- (a reading newer than the last that showed the deal, and without it)
            if reading and reading.at > o.last and whole(reading) then
                open[key] = nil
                if not o.bought and reading.at - o.last <= MAX_GAP and not still_there(reading, o) then
                    add(key, floor(o.last - o.first), ceil(reading.at - o.first))
                else
                    censored(key, o)
                end
            end
        end
    end
end

function ns.fleeting_bought(key)
    if key == nil then
        for _, o in pairs(open) do
            o.bought = true
        end
    elseif open[key] then
        open[key].bought = true
    end
end

-- the window hid or the house closed: the open deals are kept for KEEP_OPEN, to be followed on
function ns.fleeting_drop()
    local now = GetTime()
    for _, o in pairs(open) do
        o.held = o.held or now
    end
    expire(now)
end

-- at logout (the saved settings are written after it): what is open is given up as it stands
local function logout()
    for key, o in pairs(open) do
        censored(key, o)
    end
    open = {}
end
ns.fleeting_logout = logout

-- the deals open now, for the tests: [key] = {first, last, units, limit, bought}
function ns.fleeting_open()
    return open
end

---------------------------------------------------------------------------------------------------
-- what the samples say

-- Of a bound: how many samples say yes and of how many the answer is known. A sample whose end was
-- not seen (most nil) is known only where it stood at least the bound (then: not gone within it, and
-- still there after it); under that it leaves the count. A sample seen to go counts always: within the
-- bound by the most it stood (the one figure that can be said honestly), still there after it by the
-- least.
local function counted(list, bound, fast)
    local k, n = 0, 0
    for _, s in ipairs(list) do
        if s[3] or s[2] >= bound then
            n = n + 1
            if fast then
                k = k + (s[3] and s[3] < bound and 1 or 0)
            else
                k = k + (s[2] >= bound and 1 or 0)
            end
        end
    end
    return k, n
end

local function fast_of(list)
    for _, bound in ipairs(FAST_STEPS) do
        local k, n = counted(list, bound, true)
        if n >= MIN_SAMPLES and k >= n * SHARE then
            return {kind = 'fast', k = k, n = n, seconds = bound}
        end
    end
end

-- (still there after a bound: the longest bound that holds)
local function stay_of(list)
    for i = #STAY_STEPS, 1, -1 do
        local bound = STAY_STEPS[i]
        local k, n = counted(list, bound, false)
        if n >= MIN_SAMPLES and k >= n * SHARE then
            return {kind = 'stay', k = k, n = n, seconds = bound}
        end
    end
end

-- (both can never hold at once: a sample gone within two minutes was not there after five, and the
-- samples known for five minutes are no more than those known for one. Fast is asked first all the same.)
local function judge(list)
    return fast_of(list) or stay_of(list)
end

-- what a list of samples ({time, least, most}) says each way, for the tests
function ns.fleeting_judge(list)
    return fast_of(list), stay_of(list)
end

-- (what the samples say of each item, worked out once a version)
local judged, judged_at = {}, nil
function ns.fleeting_of(key)
    key = plain(key)
    if not key then
        return nil
    end
    if judged_at ~= version then
        judged, judged_at = {}, version
    end
    local said = judged[key]
    if said == nil then
        said = judge(ns.fleeting_samples(key)) or false
        judged[key] = said
    end
    return said or nil
end

function kind_of(key)
    local said = ns.fleeting_of(key)
    return said and said.kind
end

local function within(seconds)
    return seconds <= 60 and L.FL_UNDER_ONE or format(L.FL_UNDER, seconds / 60)
end

function ns.fleeting_words(key, name)
    local said = name and ns.fleeting_of(key)
    if not said then
        return nil
    elseif said.kind == 'fast' then
        return format(L.FL_FAST, name, said.k, said.n, within(said.seconds))
    end
    return format(L.FL_STAY, name, said.k, said.n, said.seconds / 60)
end

-- "a, b and c"
local function joined(list)
    if #list <= 1 then
        return list[1] or ''
    end
    return concat(list, ', ', 1, #list - 1) .. L.HR_AND .. list[#list]
end

-- The companion page's paragraph: the items whose deals go fastest (MOST_ITEMS_SAID at most), then those
-- whose deals mostly stay. named(key): the item's name as the page says it, nil while it loads
-- (Advisor.lua). nil when no item's samples say either.
function ns.fleeting_advice(named)
    local h = store()
    if not h then
        return nil
    end
    local fast, stay = {}, {}
    for key in pairs(h) do
        local said = ns.fleeting_of(key)
        if said then
            local into = said.kind == 'fast' and fast or stay
            into[#into + 1] = {key = key, said = said}
        end
    end
    local function by(sooner)
        return function(a, b)
            local x, y = a.said, b.said
            if x.seconds ~= y.seconds then
                return sooner and x.seconds < y.seconds or not sooner and x.seconds > y.seconds
            elseif x.k * y.n ~= y.k * x.n then
                return x.k * y.n > y.k * x.n
            elseif x.n ~= y.n then
                return x.n > y.n
            end
            return a.key < b.key
        end
    end
    sort(fast, by(true))
    sort(stay, by(false))
    local said = {}
    local items = {}
    for _, its in ipairs(fast) do
        local name = #items < MOST_ITEMS_SAID and named(its.key)
        if name then
            items[#items + 1] = format(L.FL_ADV_FAST_ITEM, name, its.said.k, its.said.n, within(its.said.seconds))
        end
    end
    if #items > 0 then
        said[#said + 1] = format(L.FL_ADV_FAST, joined(items))
    end
    items = {}
    for _, its in ipairs(stay) do
        local name = #items < MOST_ITEMS_SAID and named(its.key)
        if name then
            items[#items + 1] = format(L.FL_ADV_STAY_ITEM, name, its.said.k, its.said.n, its.said.seconds / 60)
        end
    end
    if #items > 0 then
        said[#said + 1] = format(L.FL_ADV_STAY, joined(items))
    end
    return #said > 0 and concat(said, ' ') or nil
end

ns.on_login(prune)
