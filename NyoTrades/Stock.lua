-- The stock: what this character holds and its gold, written down at every logout and /reload for the
-- companion (fetcher/learn.py reads it, its page shows it on the Items view, mcp_server.py's my_stock and
-- my_item give it to an AI the player asks). No window here, and nothing in the game reads it.
--
-- NyoTradesDB.stock["name-realm"] = {no, house, at, gold, class, level, bank_at, left, items, items_at}:
--   no       a small number of the character's own, given at its first writing and never given again
--            (one more than the highest of NyoTradesDB.stock_next and every number an entry holds): the
--            companion names the character by it only, never by its name
--   house    its auction house as the data names it ("Normal-Alliance", Prices.lua's ns.house_key); nil
--            before the data has it
--   at       the server's time of the writing; gold: GetMoney then, in copper
--   class    the character's class as the game names it (in the player's language), level its level;
--            either nil where the game did not say (the companion shows them on its page only)
--   bank_at  when the bank was read (Bank.lua's ns.bank_at); nil: never read
--   left     keys not written for the bound (MOST_LINES); nil: none
--   items    a line a price key, "key;bags;bank;auctions;posted;verdict;price;usual;off;sold;by;sell_at;
--            paid;trend;craft":
--              bags, bank   the units held (ns.held_items: as the Sell tab counts them, the bank as last read)
--              auctions     the units of this character's own auctions up (Journal.lua's journal_open, those
--                           not seen sold and not past their end), posted the lowest price one of them asks
--              craft        (the 15th) the craft verdict where the key is a product of this character's
--                           recipes (Crafts.lua's ns.craft_verdict: pays, unsold, sell_mats, loses, noprice;
--                           the best of several recipes); the line made up to its 14 fields before it
--              verdict      the addon's advice on the item in a word, as ns.advice_of says it (sell, fair,
--                           hold, buy, lone, jump; empty: none), and the figures it rests on (Window\
--                           GoodsTab.lua's ware_of): price the price judged, usual its usual price, off
--                           percent over it, sold the units sold a day in tenths and by whose figure
--                           (f Forever AH, t TradeSkillMaster), sell_at the price to sell at, paid what the
--                           ledger says the player paid, trend up, flat or down
--            Every figure a whole number, copper for prices; an empty field is one not known. The fields
--            keep their places: a later addon adds new ones only at the end (the next: a recipe's verdict),
--            and a reader takes those it knows and passes over the rest, so neither side breaks the other.
--            The order: what is held, the most worth first; what is held without a price; what has only
--            auctions up; then the watched items held nowhere (their verdict is why they are there).
--   items_at when the lines were written, only where that is not `at`: a writing whose lines could not be
--            made keeps the lines of the one before (and their time), its gold, time, class and level new
-- What is held counts the bags, the bank as last read and the auctions up. Not mail, not the account's
-- (warband) bank. The verdicts are worked out within BUDGET milliseconds from the start of the writing
-- (the bags read and sorted count too): lines after it carry the counts only. Everything inside pcall:
-- nothing here may keep the game from saving. The entry is put in place once, whole, at the end.
-- Bounds: MOST_LINES lines of about 90 bytes, some 27 KB a character. Another character's entry not
-- written for KEEP_DAYS days (deleted, renamed, moved) goes at the next writing.
local _, ns = ...

local type, pairs, ipairs, tostring, tonumber, floor, sort, concat, pcall = type, pairs, ipairs, tostring, tonumber, floor, sort, table.concat, pcall
local strmatch, gsub, strrep = strmatch, gsub, string.rep

local MOST_LINES = 300
-- milliseconds the verdicts may take at one writing (an estimate: a logout is not to wait on them)
local BUDGET = 40
-- the characters of a class's name kept at most (the companion cuts it to 40 letters again)
local CLASS_MOST = 80
-- days after which another character's entry, not written since, goes (an estimate: a character not
-- played for a season; one without a time that can be read counts as old)
local KEEP_DAYS = 90
-- the craft verdict's field (the 15th) and the verdicts by how much they say for making it, the best of
-- several recipes of one product kept (Crafts.lua's ns.craft_verdict)
local CRAFT_FIELD = 15
local CRAFT_RANK = {pays = 5, unsold = 4, sell_mats = 3, loses = 2, noprice = 1}

-- a number that is one: no NaN, no infinity
local function finite(value)
    return type(value) == 'number' and value == value and value > -math.huge and value < math.huge
end

local function me()
    return (UnitName and UnitName('player') or '?') .. '-' .. (GetRealmName and GetRealmName() or '?')
end

local function whole(value)
    return type(value) == 'number' and value == value and value > -1e15 and value < 1e15 and tostring(floor(value + .5)) or ''
end

-- the advice's figures of one key as the line's fields from "verdict" on ('' each without)
local function judged(key)
    local ware = ns.ware_of and ns.ware_of(key)
    if not ware then
        return ''
    end
    -- (the word as ns.advice_of says it, Window\GoodsTab.lua)
    local word = ware.jump and 'jump' or ware.lone and 'lone' or ware.verdict or ''
    local trend = (ware.trend == 'up' or ware.trend == 'flat' or ware.trend == 'down') and ware.trend or ''
    return concat({word, whole(ware.price), whole(ware.usual), whole(ware.off), ware.sold and whole(ware.sold * 10) or '',
        ware.sold and (ware.sold_by == 'f' or ware.sold_by == 't') and ware.sold_by or '', whole(ware.sell_at), whole(ware.paid), trend}, ';')
end

-- this character's auctions up: [key] = {units, lowest price}
local function auctions(now)
    local all = type(NyoTradesDB.journal_open) == 'table' and NyoTradesDB.journal_open[me()]
    local by = {}
    for _, auction in pairs(type(all) == 'table' and all or {}) do
        if type(auction) == 'table' and type(auction.key) == 'string' and type(auction.n) == 'number' and auction.n > 0 and not auction.sold
            and not (type(auction.ends) == 'number' and auction.ends < now) then
            local got = by[auction.key] or {0, nil}
            got[1] = got[1] + auction.n
            if type(auction.price) == 'number' and (not got[2] or auction.price < got[2]) then
                got[2] = auction.price
            end
            by[auction.key] = got
        end
    end
    return by
end

-- The lines of this writing (and the keys left out for the bound, nil: none); may raise: the caller keeps
-- what was there then. clock, from: the budget's clock and its start (nil: no budget)
local function lines_of(db, now, clock, from)
    -- (the keys in their order: held and priced, the most worth first; held without a price; auctions only; watched)
    local rows, by = {}, {}
    local function add(key, bags, bank, worth)
        if type(key) == 'string' and not by[key] and strmatch(key, '^%d[%d:]*$') then
            by[key] = {key = key, bags = bags or 0, bank = bank or 0, worth = worth}
            rows[#rows + 1] = by[key]
        end
        return by[key]
    end
    local items, unpriced = {}, {}
    if ns.held_items then
        items, unpriced = ns.held_items()
    end
    local priced = {}
    for _, item in ipairs(items or {}) do
        local e = ns.price and ns.price(item.key)
        local units = (tonumber(item.count) or 0) + (tonumber(item.bank) or 0)
        -- (a worth that is no finite number counts as 0: the order holds for any value)
        local worth = (e and finite(e.market) and e.market or 0) * units
        priced[#priced + 1] = {item = item, worth = finite(worth) and worth or 0}
    end
    sort(priced, function(a, b)
        if a.worth ~= b.worth then
            return a.worth > b.worth
        end
        return tostring(a.item.key) < tostring(b.item.key)
    end)
    for _, one in ipairs(priced) do
        add(one.item.key, one.item.count, one.item.bank)
    end
    for _, item in ipairs(unpriced or {}) do
        add(item.key, item.count, item.bank)
    end
    local up = auctions(now)
    local keys = {}
    for key in pairs(up) do
        keys[#keys + 1] = key
    end
    sort(keys)
    for _, key in ipairs(keys) do
        add(key)
    end
    for _, key in ipairs(type(db.watch) == 'table' and db.watch or {}) do
        add(key)
    end
    local lines, left = {}, nil
    for i, row in ipairs(rows) do
        if i > MOST_LINES then
            left = #rows - MOST_LINES
            break
        end
        local auction = up[row.key]
        local line = row.key .. ';' .. whole(row.bags) .. ';' .. whole(row.bank) .. ';' .. (auction and whole(auction[1]) or '0') .. ';'
            .. (auction and whole(auction[2]) or '')
        -- (the verdict while the budget lasts; one that fails leaves its line without)
        if not clock or clock() - from < BUDGET then
            local ok, said = pcall(judged, row.key)
            line = line .. ';' .. (ok and type(said) == 'string' and said or '')
        end
        lines[#lines + 1] = line
    end
    -- (the craft verdict, while the budget lasts: from this character's recipes worked out with known prices
    -- only (ns.crafts(_, true): nothing asked of the server; a recipe that would have needed it, row.lookup,
    -- gives none), of the keys in the list that are their products, judged in the order of the lines (the
    -- most worth first), the clock looked at after the recipes came and after each judged: what is judged
    -- when the budget is spent stays. The line made up to its 14 fields first.)
    local function spent()
        return clock and clock() - from >= BUDGET
    end
    if #lines > 0 and ns.crafts and ns.craft_judge and ns.craft_verdict and not spent() then
        local ok, recipes = pcall(ns.crafts, false, true)
        local of = {}
        for _, recipe in ipairs(ok and type(recipes) == 'table' and recipes or {}) do
            local key = type(recipe) == 'table' and not recipe.lookup and recipe.item_key
            if key then
                of[key] = of[key] or {}
                of[key][#of[key] + 1] = recipe
            end
        end
        for i, line in ipairs(lines) do
            if spent() then
                break
            end
            local best
            for _, recipe in ipairs(of[strmatch(line, '^(%d+)')] or {}) do
                if spent() then
                    break
                end
                local got, word = pcall(function() return ns.craft_verdict(ns.craft_judge(recipe)) end)
                if got and CRAFT_RANK[word] and (not best or CRAFT_RANK[word] > CRAFT_RANK[best]) then
                    best = word
                end
            end
            if best then
                local _, marks = gsub(line, ';', ';')
                lines[i] = line .. strrep(';', CRAFT_FIELD - 2 - marks) .. ';' .. best
            end
        end
    end
    return lines, left
end

local function write()
    if type(NyoTradesDB) ~= 'table' then
        return
    end
    -- (the budget's clock from the start: reading the bags and sorting them count too)
    local clock = debugprofilestop
    local from = clock and clock()
    local db, who, now = NyoTradesDB, me(), floor(ns.now())
    db.stock = type(db.stock) == 'table' and db.stock or {}
    local was = type(db.stock[who]) == 'table' and db.stock[who] or nil
    local no = was and finite(was.no) and was.no >= 1 and floor(was.no) or nil
    if not no then
        -- (one more than any number given: a stock_next lost never gives one twice)
        local top = finite(db.stock_next) and floor(db.stock_next) or 0
        for _, other in pairs(db.stock) do
            if type(other) == 'table' and finite(other.no) and other.no > top then
                top = floor(other.no)
            end
        end
        no = top + 1
        db.stock_next = no
    end
    local class = UnitClass and UnitClass('player')
    local level = UnitLevel and UnitLevel('player')
    local gold = tonumber(GetMoney and GetMoney())
    local entry = {no = no, house = ns.house_key and ns.house_key() or nil, at = now, gold = finite(gold) and gold >= 0 and floor(gold) or 0,
        class = type(class) == 'string' and class ~= '' and class:sub(1, CLASS_MOST) or nil,
        level = finite(level) and level > 0 and floor(level) or nil, bank_at = ns.bank_at and ns.bank_at() or nil}
    local ok, lines, left = pcall(lines_of, db, now, clock, from)
    if ok and type(lines) == 'table' then
        entry.items, entry.left = lines, left
    else
        -- (the lines could not be made: those of the writing before stay, with their own time)
        -- (lines before that are no table: none, and no time for them)
        local kept = was and type(was.items) == 'table' and was.items or nil
        entry.items = kept or {}
        entry.left = kept and finite(was.left) and was.left or nil
        entry.items_at = kept and (finite(was.items_at) and was.items_at or finite(was.at) and was.at) or nil
    end
    -- (other characters' entries not written for KEEP_DAYS: deleted, renamed or moved)
    for key, other in pairs(db.stock) do
        if key ~= who and not (type(other) == 'table' and finite(other.at) and now - other.at <= KEEP_DAYS * 86400) then
            db.stock[key] = nil
        end
    end
    -- (in place once, whole)
    db.stock[who] = entry
end

local events = CreateFrame('Frame')
events:RegisterEvent('PLAYER_LOGOUT')
events:SetScript('OnEvent', function(_, event)
    if event == 'PLAYER_LOGOUT' then
        pcall(write)
    end
end)

-- (for the checks: the writing as at logout)
ns.stock_write = function()
    return pcall(write)
end
