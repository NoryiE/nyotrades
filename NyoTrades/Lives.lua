-- What the lives of single auctions say (fetcher/export.py, h.lives; fetcher/lives.py has the rules and
-- what each figure stands on): the program follows every auction of the house's item list (single items,
-- gear above all; no commodities) from list to list, and over weeks tells which were probably bought, at
-- what prices and after how long, which probably ran out unsold, and which others probably flipped. It
-- cannot see a sale: an auction that vanishes with time left is "probably bought". Only data fresh
-- enough for the prices (ns.own_house) is read.
--
--   ns.lives_state()   nil without the part; else {days (the whole UTC days the findings cover, today
--                      the last), since (when the program began to follow, Unix seconds; nil where
--                      not given)}
--   ns.lives(key)      a key's findings by name (FIELDS below; a field without a finding nil), nil
--                      without an entry or with one that does not read as the companion writes it
--                      (fields after the known ones, a newer companion's, are left unread)
--   ns.lives_base(id)  the same of an item ID's variants pooled (BASE_FIELDS), only where their prices
--                      agree
--   ns.lives_sales(key)   the probable sales the key's words go by: its own (with a middle price, of
--                      any trust), else its item ID's pooled ones (second value true); nil without either
--   ns.lives_row(key)  the side's row "Probable sales" (Window\Detail.lua): its text and the trust word;
--                      nil while the findings cover fewer than MIN_DAYS days
--   ns.gear_learned(key)  the gear list's fourth resale candidate and ceiling (Gear.lua): {price (the
--                      middle of the probable sales where their trust is medium or firm; pooled true
--                      where it is the item ID's), ceiling (the lowest unit price from which auctions
--                      repeatedly ran out unsold, where that trust is medium or firm: the resale stays
--                      under it; one under 2 copper is none), sales (true where the words carry the
--                      sales), words (the lines under "More")}; nil where nothing is known of the
--                      key nor of its item ID. While the findings cover fewer than MIN_DAYS days only
--                      words that say so, no price and no ceiling.
-- Trust (0-100, of each finding): FIRM and over firm, MAYBE and over medium, else low (lives.py's
-- steps, the same as the deals' trust_good and trust_maybe). Only the keys that stand on most are
-- exported: a key missing says nothing about the item.
-- Taken apart when first asked and kept until the data changes (another house, h.lives or its parts).
local _, ns = ...
local L = ns.L

local floor, type, tonumber, tostring, format = floor, type, tonumber, tostring, format
local strmatch, gmatch, concat = strmatch, gmatch, table.concat

local FIRM, MAYBE = 70, 40
-- days of findings before the gear list uses any of them (a finding needs sales on 2 days at least)
local MIN_DAYS = 3

-- an entry's figures by position (lives.FIELDS, lives.BASE_FIELDS)
local FIELDS = {'seen', 'seen_gap_h', 'bought', 'bought_days', 'mid', 'low', 'high', 'trust', 'wait_h', 'ranout', 'ranout_low',
    'ranout_trust', 'flips_done', 'flip_similar', 'flip_buy', 'flip_sell', 'flip_wait_h', 'flip_trust'}
local BASE_FIELDS = {'keys', 'seen', 'seen_gap_h', 'bought', 'bought_days', 'mid', 'low', 'high', 'trust'}

-- what was taken apart of which house and part
local seen_house, seen_lives, seen_items, seen_bases, seen_days, seen_since, seen_at
local state, items_of, bases_of, learned_of

local function part()
    local house = ns.own_house()
    local lives = house and house.lives
    if type(lives) ~= 'table' or type(lives.days) ~= 'number' or lives.days < 1 then
        return nil
    end
    if seen_house ~= house or seen_lives ~= lives or seen_items ~= lives.items or seen_bases ~= lives.bases or seen_days ~= lives.days
        or seen_since ~= lives.since or seen_at ~= house.at then
        seen_house, seen_lives, seen_items, seen_bases, seen_days, seen_since, seen_at = house, lives, lives.items, lives.bases, lives.days,
            lives.since, house.at
        state = {days = floor(lives.days), since = type(lives.since) == 'number' and lives.since or nil}
        items_of, bases_of, learned_of = {}, {}, {}
    end
    return lives
end

-- an entry's text by name; false where it does not read, or holds no figure
local function parse(text, fields)
    if type(text) ~= 'string' then
        return false
    end
    local f, place, any = {}, 0, false
    for piece in gmatch(text .. ',', '([^,]*),') do
        place = place + 1
        -- (fields after the known ones are a newer companion's: left unread)
        if place > #fields then
            break
        elseif not strmatch(piece, '^%d*$') then
            return false
        end
        if piece ~= '' then
            f[fields[place]] = tonumber(piece)
            any = true
        end
    end
    return any and f or false
end

function ns.lives_state()
    return part() and state or nil
end

function ns.lives(key)
    local lives = key and part()
    if not lives then
        return nil
    end
    local f = items_of[key]
    if f == nil then
        f = parse(type(lives.items) == 'table' and lives.items[key], FIELDS)
        items_of[key] = f
    end
    return f or nil
end

function ns.lives_base(id)
    local lives = id and part()
    if not lives then
        return nil
    end
    id = tostring(id)
    local f = bases_of[id]
    if f == nil then
        local bases = type(lives.bases) == 'table' and lives.bases or {}
        f = parse(bases[id] or bases[tonumber(id)], BASE_FIELDS)
        bases_of[id] = f
    end
    return f or nil
end

-- a trust as its step
local function step(trust)
    return (trust or 0) >= FIRM and 'firm' or (trust or 0) >= MAYBE and 'medium' or 'low'
end

function ns.lives_sales(key)
    local own = ns.lives(key)
    if own and own.mid then
        return own, false
    end
    local base = key and ns.lives_base(strmatch(key, '^%d+'))
    if base and base.mid then
        return base, true
    end
end

---------------------------------------------------------------------------------------------------
-- in words

local function count(n, one, many)
    return n == 1 and one or format(many, n)
end

-- ", after about 9 hours on the list"
local function after(hours)
    if not hours then
        return ''
    end
    return hours < 1 and L.LIVES_AFTER_UNDER or hours == 1 and L.LIVES_AFTER_ONE or format(L.LIVES_AFTER, hours)
end

-- "12 auctions on 5 days"
local function auctions_on(n, days)
    local said = count(n, L.LIVES_AUCTION_ONE, L.LIVES_AUCTIONS)
    if days then
        said = said .. ' ' .. count(days, L.LIVES_ON_DAY_ONE, L.LIVES_ON_DAYS)
    end
    return said
end

function ns.lives_row(key)
    local sales, pooled = ns.lives_sales(key)
    -- (none while the findings cover too few days: the gear list says they are too short then)
    if not (sales and sales.bought) or state.days < MIN_DAYS then
        return nil
    end
    return format(L.LIVES_ROW, auctions_on(sales.bought, sales.bought_days), ns.money(sales.mid)) .. (pooled and L.LIVES_POOLED or ''),
        L['LIVES_TRUST_' .. step(sales.trust):upper()]
end

-- the lines of probable sales: the candidate (counted or not) and how they went
local function sales_lines(lines, sales, pooled, counted)
    local money = ns.money
    lines[#lines + 1] = format(pooled and L.LIVES_M_PRICE_POOLED or L.LIVES_M_PRICE, money(sales.mid)) .. (counted and '' or L.LIVES_M_UNCOUNTED)
    if sales.bought then
        local range = ''
        if sales.low and sales.high then
            range = sales.low == sales.high and format(L.LIVES_AT, money(sales.low)) or format(L.LIVES_RANGE, money(sales.low), money(sales.high))
        end
        lines[#lines + 1] = format(L.LIVES_M_SOLD, auctions_on(sales.bought, sales.bought_days)) .. range
            .. after(sales.wait_h)
    end
end

local function learn(key)
    if state.days < MIN_DAYS then
        return {short = true, words = format(state.days == 1 and L.LIVES_M_SHORT_ONE or L.LIVES_M_SHORT, state.days)}
    end
    local own = ns.lives(key)
    local sales, pooled = ns.lives_sales(key)
    local learned, lines = {}, {}
    if sales then
        local counted = (sales.trust or 0) >= MAYBE
        if counted then
            learned.price, learned.pooled, learned.trust = sales.mid, pooled or nil, sales.trust
        end
        sales_lines(lines, sales, pooled, counted)
        -- (its words carry the sales: the side leaves its row out beside them, Window\Detail.lua)
        learned.sales = true
    end
    if own and own.ranout then
        local said = format(L.LIVES_M_RANOUT, count(own.ranout, L.LIVES_AUCTION_ONE, L.LIVES_AUCTIONS))
        -- (a price under 2 copper is no finding: nothing to stay under)
        if own.ranout_low and own.ranout_low >= 2 then
            said = said .. format(L.LIVES_FROM, ns.money(own.ranout_low))
            if (own.ranout_trust or 0) >= MAYBE then
                learned.ceiling = own.ranout_low
            else
                said = said .. L.LIVES_UNSURE
            end
        end
        lines[#lines + 1] = said
    end
    if own and own.flips_done then
        local said = count(own.flips_done, L.LIVES_M_FLIPS_ONE, L.LIVES_M_FLIPS)
            .. (own.flip_buy and format(L.LIVES_BOUGHT_AT, ns.money(own.flip_buy)) or '')
            .. (own.flip_sell and format(L.LIVES_SOLD_AT, ns.money(own.flip_sell)) or '') .. after(own.flip_wait_h)
        lines[#lines + 1] = said .. ((own.flip_trust or 0) < MAYBE and L.LIVES_UNSURE or '')
    end
    if #lines == 0 then
        return nil
    end
    learned.words = concat(lines, '\n')
    return learned
end

function ns.gear_learned(key)
    if not (key and part()) then
        return nil
    end
    local learned = learned_of[key]
    if learned == nil then
        learned = learn(key) or false
        learned_of[key] = learned
    end
    return learned or nil
end
