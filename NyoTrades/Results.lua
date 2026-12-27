-- Results: every purchase followed from the ledger, what came of it, and what that says. For the Results
-- tab its second table ("by purchase"), its sentences, figures, curve, best list and the gold goal; for
-- the Companion the sentences of what waits for the player and of the goal. Window\Rows.lua draws the table
-- and the side through ns.results_*; the parts over and under the table are made and filled here, with
-- Window\Frame.lua's own helpers (ns.window_kit).
--
-- A purchase (a "lot") is a lot of the ledger's book (Ledger.lua, ns.ledger_book): its "b" line, and the
-- sales matched to it oldest lot first, the same rule every figure of profit goes by (the table by item,
-- the tiles, the curve, the sentences and the pace all add up the same shares). What the journal
-- (Journal.lua) wrote in the same moment says whether it was a deal and what the deal said: its verdict,
-- its trust and the price to list at (the journal's "b" line: v, t, d), and where it came from with what
-- stood against it then (o, r, g: shown beside a lot, and Verdicts.lua's sums). A ledger "p" line of the same
-- moment says it was a deal, without the verdict: such a lot (older than the journal) is "verdict
-- unknown". Nothing new is written to the ledger or the journal.
-- What the matching cannot know, and how it is said (a lot so marked is "uncertain", shown with a "?",
-- and left out of the win rate, the return, the best and fastest flips, the hold time and promised
-- against kept, with a count of how many were left out):
--   - The ledger has no character and no house per line: a sale may be another character's, or of
--     another house, and fills the oldest lot all the same. Lots of one item bought by several
--     characters (the journal says who bought) are uncertain ("chars").
--   - The mails are read in their own order: a sale can fill a lot bought after it ("before").
--   - Units never bought here (farmed, crafted, bought with the game's own window) sell under the same
--     name: where some of the item's sales went to no lot ("own"), or the bags hold more of it than its
--     lots have left ("stock": a sale may have been of the player's own while the lot still lies there).
--   - A lost deposit is known only for auctions whose posting NyoTrades saw, through its Sell tab or the
--     game's own window (Ledger.lua).
-- A lot's state now: sold (after so many hours), sold at a loss, partly sold, listed (posted through
-- NyoTrades since it was bought: the journal's "p" lines, the oldest lot first), not listed, a reagent in
-- the bags, not sold yet, no longer in the bags, probably bought to craft with, or done (the player said
-- so with a right click). "Not listed" is said only where the addon can know it: bought by this character
-- (the journal says so), no post of the item through NyoTrades since, and units of it in this character's
-- bags now (the bags' units go to the newest such lots first). A lot once seen in the bags (kept in
-- NyoTradesDB.results_seen) whose units are no longer there, never posted or sold, is "no longer in the
-- bags" (used, sent, sold to a vendor: which, nothing says), or "probably bought to craft with" when the
-- item is a reagent of a recipe the character knows (Crafts.lua). Not yet seen there, it is "not sold
-- yet": it may still be in the mailbox, the bank, another character's bags. Once this character's bank
-- has been read (Bank.lua), its units are held too: the waiting lots the bags do not cover take them,
-- the newest first after the bags', "in the bank" (and seen); "no longer in the bags" and "probably
-- bought to craft with" are then said only where neither the bags nor the bank hold the units, and
-- "stock" counts the bank's units with the bags'. Never read, all is as without a bank.
-- What the player made (Made.lua) is a lot as well, a "made" one: the book (Ledger.lua) has it take its
-- materials from their oldest lots and cost what they cost. It is a row of the table like a purchase
-- ("made"), with the same states and the same rules for "Needs you" and "Holding"; its cost may be
-- known only in part (materials no lot had), said so and marked uncertain ("nocost"): left out of the
-- win rate as any uncertain lot. A lot used up so is "made into" its product, a fact (the making was
-- seen): not waiting, not held, no finished flip (the chain's result counts once, on the product). The
-- guess "probably bought to craft with" stays for units gone without a making seen.
--
-- Worked out in two layers: the lots once per change of the ledger or the journal (the book is the
-- ledger's own, also once per change); their states, which rest on the bags, at most once every
-- REBUILD_SECONDS and when a lot is marked done. Each period's sums once per such state. A drawing only
-- reads what is kept.
local _, ns = ...
local L = ns.L

local floor, ceil, min, max, abs, format, ipairs, pairs, sort, type, tonumber, tostring = floor, ceil, min, max, abs, format, ipairs, pairs, sort, type,
    tonumber, tostring
local strmatch, strlower, strupper, gsub, concat, date, select = strmatch, strlower, strupper, gsub, table.concat, date, select
-- (the game's time(); plain Lua's in the checks)
local clock_time = time or os and os.time

local DAY, HOUR = 86400, 3600
local KEEP_DAYS = 90 -- the days the ledger keeps (Ledger.lua): the period "all" is drawn over as many
local SAME = 180 -- seconds: a sale this much before a purchase may still be of it (as Ledger.lua)
local NEAR = 5 -- seconds: the ledger's and the journal's lines of one purchase are written in one moment
local REBUILD_SECONDS = 60 -- the states (the bags) are looked at again at most this often while nothing changed
local CUT = ns.game.cut -- percent the auction house keeps of a sale (Game.lua)
-- Promised against kept: a deal's trust is its own figure for the chance that a posting sells within
-- SOLD_WITHIN_DAYS days (times how sure it was). It is held against the share of a lot's units that sold
-- within as many days of its first posting seen through NyoTrades; only lots that carry a trust and were
-- posted so, SOLD_WITHIN_DAYS ago or more, count (a lot never seen posted is no miss). The shares are
-- said from JUDGED_LEAST such lots of a verdict, a conclusion from JUDGED_ENOUGH and a gap of
-- CALIBRATION_GAP points (estimates: a rough check, not a measurement).
local SOLD_WITHIN_DAYS, JUDGED_LEAST, JUDGED_ENOUGH, CALIBRATION_GAP = 2, 12, 25, 15
local WIN_LEAST = 3 -- lots sold in full before the share of them that made a profit is said in words (an estimate)
-- The pace towards the goal: the profit of the last PACE_DAYS days, said only when sales came on
-- PACE_LEAST_DAYS of them (fewer say nothing about a pace; an estimate); further than MOST_PACE_DAYS
-- days away is said as "more than a year"
local PACE_DAYS, PACE_LEAST_DAYS, MOST_PACE_DAYS = 7, 5, 365
local MOST_GOAL = 9999999 -- a goal is whole gold, up to this
local NEEDS_DAYS = 30 -- the Companion's "waits for you" looks at the purchases of so many days (older ones more likely went unseen)
local TOP_FLIPS = 2 -- best flips in the list under the table (with the best day, the fastest flip and the average hold: five rows)
-- The parts over the table, in rows of the table's height: the sentences, the tiles, the switch and the
-- goal. Under it the curve and the lists take BOTTOM_ROWS rows when open: by itself only when that
-- leaves the table OPEN_TABLE_ROWS rows, opened by hand when it leaves LEAST_TABLE_ROWS.
local SAY_ROWS, TILE_ROWS, BAR_ROWS, BOTTOM_ROWS, OPEN_TABLE_ROWS, LEAST_TABLE_ROWS = 2, 2, 1, 6, 10, 3
local SKIP_ROWS = SAY_ROWS + TILE_ROWS + BAR_ROWS
-- the sentences' lines: as high as the small font's (an estimate), and where the game cannot measure a
-- text, a letter as wide as SAY_LETTER (an estimate)
local SAY_LINE, SAY_LETTER = 13, 5.5
local BOX_GAP, BOX_LINE, BOX_TOP, BOX_LINES, CHART_GUTTER = 8, 15, 26, 7, 60
local BY_WIDTH, FILTER_WIDTH, MORE_WIDTH = 130, 150, 120
-- colours as Window\Core.lua has them
local GREEN, GRAY, ORANGE, RED, HEADING = '|cff40c040', '|cff9d9d9d', '|cffff9933', '|cffe05050', '|cffffd100'
local VERDICT_COLOR = {good = GREEN, maybe = ORANGE, skip = RED}
local VERDICT_WORD = {good = 'TRUST_GOOD', maybe = 'TRUST_MAYBE', skip = 'TRUST_SKIP'}
local STATE_WORD = {waiting = 'LS_WAITING', unlisted = 'LS_UNLISTED', reagent = 'LS_REAGENT', listed = 'LS_LISTED', partial = 'LS_PARTIAL',
    sold = 'LS_SOLD', loss = 'LS_LOSS', gone = 'LS_GONE', crafted = 'LS_CRAFTED', done = 'LS_DONE', made = 'LS_MADE', bank = 'LS_BANK'}
local STATE_COLOR = {waiting = GRAY, unlisted = ORANGE, reagent = ORANGE, listed = '|cffffffff', partial = '|cffffffff', sold = GREEN, loss = RED,
    gone = GRAY, crafted = GRAY, done = GRAY, made = GRAY, bank = GRAY}
-- (ordered by it: what wants something done first; a lot in the bank is held on purpose, after one
-- that waits)
local STATE_RANK = {unlisted = 10, reagent = 9, waiting = 8, bank = 7.5, listed = 7, partial = 6, loss = 5, sold = 4, gone = 3, crafted = 2, made = 2, done = 1}
-- what waits for the player, and what no longer counts as held
local NEEDS = {unlisted = true, reagent = true, waiting = true}
local NOT_HELD = {gone = true, crafted = true, done = true, made = true}
local UNCERTAIN_WORD = {before = 'LU_BEFORE', own = 'LU_OWN', chars = 'LU_CHARS', stock = 'LU_STOCK', nocost = 'LU_NOCOST'}
-- the table's filters: by where a purchase came from (made: what the player made; offered only when
-- there is any), and those a tile lists
local FILTERS, FILTER_COUNT = {nil, 'deals', 'other', 'made'}, 4
-- a made lot's chain beside the table: so many lines at most (the rest counted in one more), indented
-- by CHAIN_INDENT a step
local CHAIN_LINES, CHAIN_INDENT = 20, '    '

local function me()
    return (UnitName and UnitName('player') or '?') .. '-' .. (GetRealmName and GetRealmName() or '?')
end

-- how many of an item this character carries; nil when the game does not say
local function bag_count(id)
    local count = C_Item and C_Item.GetItemCount or GetItemCount
    return count and tonumber((count(id))) or nil
end

-- how many of it this character's bank holds as remembered (Bank.lua); nil while the bank was never
-- read for this character (or the client has none): then the states are as without a bank
local function bank_count(id)
    local state = ns.bank_state and ns.bank_state()
    return (state == 'open' or state == 'kept') and ns.bank_count(id) or nil
end

-- an item's name as the game gives it; its ID with a "#" while the game has none
local function item_name(id)
    local get = C_Item and C_Item.GetItemInfo or GetItemInfo
    local name = get and get('item:' .. id)
    return type(name) == 'string' and name ~= '' and name or '#' .. id
end

local function db()
    return type(NyoTradesDB) == 'table' and NyoTradesDB or {}
end

-- a table of the saved settings, made where it is missing
local function saved_table(name)
    if type(NyoTradesDB) ~= 'table' then
        return {}
    end
    NyoTradesDB[name] = type(NyoTradesDB[name]) == 'table' and NyoTradesDB[name] or {}
    return NyoTradesDB[name]
end

-- a text with a count: its "_ONE" form for one, where it has one (with the same arguments)
local function pick(key, n)
    return n == 1 and L[key .. '_ONE'] ~= key .. '_ONE' and L[key .. '_ONE'] or L[key]
end

-- "40 min", "14 h", "3 days"
local function span(seconds)
    if seconds < HOUR then
        return format(L.TIME_M, max(1, floor(seconds / 60)))
    end
    return seconds < 2 * DAY and format(L.TIME_H, floor(seconds / HOUR + .5)) or format(L.TIME_D, floor(seconds / DAY + .5))
end

local function signed(amount)
    return amount < 0 and RED .. '-' .. ns.money(-amount) .. '|r' or GREEN .. '+' .. ns.money(amount) .. '|r'
end

-- The calendar day a moment is in, where the player is, as a number of days (the same numbering as
-- Window\Core.lua's day_text reads: a day's noon)
local function local_day(t)
    local here = date('*t', t)
    return floor(clock_time({year = here.year, month = here.month, day = here.day, hour = 12}) / DAY)
end

---------------------------------------------------------------------------------------------------
-- the lots

-- The journal's purchases and posts by item ID: purchases {at, n, who, verdict, trust, sell, from,
-- risks, level, wait (where the purchase came from, its risk words by commas, its price level's kind, a
-- gear deal's wait in days: the journal's o, r, g, y; nil on lines without)}, posts {at, n, who}
local function journal_reads(journal)
    local bought, posted = {}, {}
    for _, line in ipairs(journal) do
        local kind, at, who, item, n, more = strmatch(line, '^([bp]);(%d+);([^;]*);[^;]*;%d+;(%d+)[%d:]*;(%d+);%d+(.*)$')
        if kind then
            local id, into = tonumber(item), kind == 'b' and bought or posted
            local said = {at = tonumber(at), n = tonumber(n), who = who}
            if kind == 'b' then
                said.verdict = strmatch(more, ';v=(%a+)')
                said.trust = tonumber(strmatch(more, ';t=(%d+)') or '')
                said.sell = tonumber(strmatch(more, ';d=(%d+)') or '')
                said.from, said.risks, said.level = strmatch(more, ';o=(%a+)'), strmatch(more, ';r=([%a,]+)'), strmatch(more, ';g=(%a+)')
                said.wait = tonumber(strmatch(more, ';y=(%d+)') or '')
            end
            into[id] = into[id] or {}
            into[id][#into[id] + 1] = said
        end
    end
    return bought, posted
end

-- the first not taken yet of a list's lines that is of n units and written within NEAR seconds of at (two
-- like purchases a moment apart: one line each, in their order)
local function take(list, used, at, n)
    for _, said in ipairs(list or {}) do
        if not used[said] and said.n == n and abs(said.at - at) <= NEAR then
            used[said] = true
            return said
        end
    end
end

-- Every purchase the ledger keeps, oldest first: {lot = true, key, ident (its key in the saved settings),
-- id, name, at, units, total, paid (copper for one), deal (true: bought from the Deals tab), verdict
-- ('good', 'maybe', 'skip'; nil: none, or not noted), trust, sell (what the deal said to list one at),
-- who (the character, where the journal says it), shares ({at, n, gold, cost} of the sales matched, as
-- the book has them), sold, got (copper after the cut), cost (of the units sold), losses ({at, money}:
-- the deposits laid on it), lost, left, trade (got less cost), profit (that less the deposits), each
-- (got for one), first_sold, last, hold (seconds from purchase to the last sale, once all sold), listed
-- (when first posted through NyoTrades, where seen), promised (for one, after the cut), expected (the
-- profit the deal promised on all its units), certain_not (why the match may be wrong, from the ledger
-- and the journal)}. Also: by_id {[item ID] = its lots}, sales and own (the times of the sales, and of
-- those with units of the player's own).
local base, base_key
local function lots_base()
    local list = ns.ledger_lines()
    local journal = ns.journal_lines and ns.journal_lines() or {}
    local key = ns.ledger_version() .. ':' .. #list .. ':' .. #journal
    if base_key == key then
        return base
    end
    local book = ns.ledger_book()
    local bought, posted = journal_reads(journal)
    local used, lots, by_id, groups, idents, of_entry = {}, {}, {}, {}, {}, {}
    -- (a lot of the book as the table has it; key: its own among the rows)
    local function add(entry, key)
        local lot = {lot = true, key = key, id = entry.id, name = entry.name, at = entry.at, units = entry.units, total = entry.total,
            paid = entry.total / entry.units, shares = entry.shares, losses = entry.lost, sold = 0, got = 0, cost = 0, lost = 0, deal = false,
            used = 0, uses = entry.uses or {}}
        of_entry[entry] = lot
        local ident = entry.at .. ':' .. entry.id .. ':' .. entry.units
        idents[ident] = (idents[ident] or 0) + 1
        lot.ident = idents[ident] > 1 and ident .. ':' .. idents[ident] or ident
        for _, share in ipairs(lot.shares) do
            lot.sold, lot.got, lot.cost = lot.sold + share.n, lot.got + share.gold, lot.cost + share.cost
            lot.first_sold, lot.last = min(lot.first_sold or share.at, share.at), max(lot.last or share.at, share.at)
            if share.at < lot.at - SAME then
                lot.certain_not = 'before'
            end
        end
        for _, x in ipairs(lot.losses) do
            lot.lost = lot.lost + x.money
        end
        -- (what of it went into makings: units and what they cost, the product's lot taking that cost)
        lot.used_cost = 0
        for _, use in ipairs(lot.uses) do
            lot.used, lot.used_cost = lot.used + use.n, lot.used_cost + use.cost
        end
        lot.left = lot.units - lot.sold - lot.used
        lot.trade = lot.got - lot.cost
        lot.profit = lot.trade - lot.lost
        lot.each = lot.sold > 0 and lot.got / lot.sold or nil
        lot.hold = lot.left == 0 and lot.used == 0 and max(0, lot.last - lot.at) or nil
        if entry.making then
            -- (made: by whom, of what, and how far its cost is known; no journal line, no deal)
            lot.made, lot.who, lot.recipe, lot.price_then = true, entry.who, entry.making.recipe, entry.making.price
            lot.need, lot.known, lot.bare, lot.worth, lot.missing = entry.need, floor(entry.known + 1e-6), entry.bare, entry.worth, entry.missing
            lot.inputs = entry.inputs
            -- (the skill noted with it and its materials with their usual prices then: what a skill point cost)
            lot.skill, lot.reagents = entry.making.skill, entry.making.reagents
            if lot.bare then
                lot.certain_not = lot.certain_not or 'nocost'
            end
        else
            local said = take(bought[lot.id], used, lot.at, lot.units)
            if said then
                lot.who, lot.trust, lot.sell = said.who, said.trust, said.sell
                lot.verdict = VERDICT_WORD[said.verdict or ''] and said.verdict or nil
                lot.deal = lot.verdict ~= nil
                -- (where it came from and what stood against it then, where the line says it; dealt: the line
                -- has what a deal said, as every deal's has, also those written before "o" came: Verdicts.lua)
                lot.from, lot.risks, lot.level, lot.wait = said.from, said.risks, said.level, said.wait
                lot.dealt = said.verdict ~= nil or said.trust ~= nil or said.sell ~= nil
            end
            local promise = take(book.promises[lot.id], used, lot.at, lot.units)
            if promise then
                lot.deal, lot.sell = true, lot.sell or promise.sell
            end
            if lot.sell then
                lot.promised = floor(lot.sell * (100 - CUT) / 100)
                lot.expected = floor(lot.units * (lot.promised - lot.paid) + .5)
            end
        end
        lots[#lots + 1] = lot
        by_id[lot.id] = by_id[lot.id] or {}
        by_id[lot.id][#by_id[lot.id] + 1] = lot
        groups[lot.name] = groups[lot.name] or {}
        groups[lot.name][#groups[lot.name] + 1] = lot
    end
    -- (the purchases in the ledger's order, the made lots among them by their time: oldest first)
    local made, next_made = book.made or {}, 1
    for i, entry in ipairs(book.lots) do
        while made[next_made] and made[next_made].at < entry.at do
            add(made[next_made], 'm' .. next_made)
            next_made = next_made + 1
        end
        add(entry, tostring(i))
    end
    for j = next_made, #made do
        add(made[j], 'm' .. j)
    end
    -- (what went in and what came out, as the table's lots: the chain)
    for _, lot in ipairs(lots) do
        if lot.inputs then
            local inputs = {}
            for k, input in ipairs(lot.inputs) do
                inputs[k] = {lot = of_entry[input.lot], n = input.n, cost = input.cost}
            end
            lot.inputs = inputs
        end
        local into = {}
        for k, use in ipairs(lot.uses) do
            into[k] = {lot = of_entry[use.into], n = use.n, cost = use.cost, at = use.at}
        end
        lot.into = into
    end
    -- (the player's own goods of an item, and lots of it bought by several characters: its matches uncertain)
    for name, group in pairs(groups) do
        local whos, chars = {}, 0
        for _, lot in ipairs(group) do
            if lot.who and not whos[lot.who] then
                whos[lot.who], chars = true, chars + 1
            end
        end
        local item = book.items[name]
        local why = item and #item.own > 0 and 'own' or chars > 1 and 'chars' or nil
        for _, lot in ipairs(group) do
            lot.certain_not = lot.certain_not or why
        end
    end
    -- (posted through NyoTrades: the units of each post on the oldest lots of the item bought before it, of
    -- the same character where the journal says it. A post of the player's own units, or one posted again
    -- after it came back, counts too: that errs towards "listed", never towards "not listed".)
    for id, posts in pairs(posted) do
        local group = by_id[id]
        for _, post in ipairs(group and posts or {}) do
            local units = post.n
            for _, lot in ipairs(group) do
                lot.posted = lot.posted or 0
                if units == 0 then
                    break
                end
                if lot.at <= post.at + NEAR and lot.posted < lot.units and (not lot.who or lot.who == post.who) then
                    local n = min(units, lot.units - lot.posted)
                    lot.posted, units = lot.posted + n, units - n
                    lot.listed = lot.listed or post.at
                end
            end
        end
    end
    local sales, own = {}, {}
    for _, item in pairs(book.items) do
        for _, sale in ipairs(item.sells) do
            sales[#sales + 1] = sale.at
        end
        for _, part in ipairs(item.own) do
            own[#own + 1] = part.at
        end
    end
    -- (what is kept of lots no longer in the ledger goes)
    for _, name in ipairs({'results_seen', 'results_done'}) do
        local kept = type(NyoTradesDB) == 'table' and NyoTradesDB[name]
        for ident in pairs(type(kept) == 'table' and kept or {}) do
            if not idents[strmatch(ident, '^(%d+:%d+:%d+)')] then
                kept[ident] = nil
            end
        end
    end
    base, base_key = {lots = lots, by_id = by_id, sales = sales, own = own, made = #made}, key
    return base
end

-- the items the character's known recipes take ([item ID] = true; Crafts.lua)
local function reagents()
    local set = {}
    for _, craft in ipairs(ns.crafts and (ns.crafts()) or {}) do
        if craft.learned then
            for _, reagent in ipairs(craft.reagents or {}) do
                set[reagent[1]] = true
            end
        end
    end
    return set
end

-- The lots with their states now: what the bags hold, what was seen in them, what the player marked done.
local states_key, done_version = nil, 0
local function lots_now()
    local all = lots_base()
    -- (and what is remembered of the bank: Bank.lua)
    local key = base_key .. ':' .. floor(ns.now() / REBUILD_SECONDS) .. ':' .. done_version .. ':' .. tostring(ns.bank_version and ns.bank_version())
        .. ':' .. tostring(ns.bank_state and ns.bank_state())
    if states_key == key then
        return all
    end
    local mine, seen, done, uses = me(), saved_table('results_seen'), saved_table('results_done'), reagents()
    for id, group in pairs(all.by_id) do
        local count, left, banked = bag_count(id), 0, bank_count(id)
        for _, lot in ipairs(group) do
            left = left + lot.left
        end
        -- (the bags and the bank hold more than the lots have left: what sold may have been the player's own)
        local stock = count and count + (banked or 0) > left
        local waiting = {} -- this character's lots of it, not posted, not sold, not done: newest first
        for i = #group, 1, -1 do
            local lot = group[i]
            lot.uncertain = lot.certain_not or (stock and lot.sold > 0 and 'stock') or nil
            if lot.left == 0 then
                -- (what went into a making, in part or in whole: made into its product, a fact)
                lot.state = lot.used > 0 and 'made' or lot.profit < 0 and 'loss' or 'sold'
            elseif done[lot.ident] then
                lot.state = 'done'
            elseif lot.sold > 0 then
                lot.state = 'partial'
            elseif lot.listed then
                lot.state = 'listed'
            elseif lot.who == mine and count then
                waiting[#waiting + 1] = lot
            else
                lot.state = 'waiting'
            end
        end
        -- (the units in the bags are the newest lots'; the bank's units the next ones', once the bags have
        -- taken theirs (a lot the bags hold in part has the rest from the bank first): "in the bank". An
        -- older one seen there before and in neither now went elsewhere)
        local room, vault = count or 0, banked or 0
        for _, lot in ipairs(waiting) do
            if room > 0 then
                room = room - lot.left
                lot.state = uses[id] and 'reagent' or 'unlisted'
                if type(NyoTradesDB) == 'table' then
                    seen[lot.ident] = true
                end
            elseif vault + min(room, 0) > 0 then
                vault, room = vault + min(room, 0) - lot.left, 0
                lot.state = 'bank'
                if type(NyoTradesDB) == 'table' then
                    seen[lot.ident] = true
                end
            elseif seen[lot.ident] then
                lot.state = uses[id] and 'crafted' or 'gone'
            else
                lot.state = 'waiting'
            end
        end
    end
    states_key = key
    return all
end

-- The lots of an item that hold units, in the order units are charged to them (a list, not to be
-- changed, with the first index, the last and the step): units of the bags (from = 'bags') take the
-- newest lots first, and none of a lot that is up as auctions (state 'listed'): what went up, was used
-- or sold took the oldest, the rule the lots' states follow (lots_now: "the units in the bags are the
-- newest lots'"). Units of the bank go by the same rule, after the bags': n units of the bags and the
-- bank together (from = 'bags') take the newest lots, the bags' first and the bank's the next ones, as
-- lots_now gives the bank its lots ("in the bank") once the bags have taken theirs. So what the Sell
-- tab says a banked unit cost and brings (Window\Rows.lua: its count and the bank's together) stands on
-- the lots the bank's units hold. Any other units held (the player's auctions that are up) take the
-- oldest first.
local NO_LOTS = {}
local function held_lots(id, from)
    local group = type(id) == 'number' and lots_now().by_id[id] or NO_LOTS
    if from == 'bags' then
        return group, #group, 1, -1
    end
    return group, 1, #group, 1
end
local function holds(lot, from)
    return lot.left > 0 and not NOT_HELD[lot.state] and not (from == 'bags' and lot.state == 'listed')
end

-- What n units of an item still held cost, for one: the lots not sold yet (held_lots: of the bags the
-- newest, else the oldest; the book's rule, the one every figure of profit here goes by), those not
-- marked done or gone, as far as they reach. Second value 'lots'. Where they do not hold n units (some
-- bought before the ledger's days, or never bought here), or one of them is uncertain, the mean of the
-- purchases of the last 14 days instead (Ledger.lua, ns.ledger_paid), second value 'mean' (said as
-- such). nil when neither knows (Window\SellTab.lua's Sell tab, Selling.lua's auctions).
-- A made lot among them costs what its materials cost: second value 'made', or 'made_part' when the
-- cost of some of the materials is not known (then the figure is of the known part only, and may be 0;
-- said as such). Its being uncertain for that alone does not send it to the mean.
function ns.held_cost(id, n, from)
    n = max(1, floor(tonumber(n) or 1))
    local units, spent, sure, made, part = 0, 0, true, false, false
    local group, first, last, step = held_lots(id, from)
    for i = first, last, step do
        local lot = group[i]
        if units >= n then
            break
        end
        if holds(lot, from) then
            local share = min(lot.left, n - units)
            units, spent = units + share, spent + lot.paid * share
            sure = sure and (not lot.uncertain or lot.uncertain == 'nocost')
            made, part = made or lot.made == true, part or lot.bare == true
        end
    end
    if units >= n and sure then
        return spent / units, made and (part and 'made_part' or 'made') or 'lots'
    end
    local mean = ns.ledger_paid and ns.ledger_paid(id)
    if mean then
        return mean, 'mean'
    end
end

-- What the goods bought through NyoTrades and not sold yet cost: the purchases' lots that still hold
-- units (holds: not marked done, not gone, not made into something; made lots are not bought and left
-- out), each unit at what it was paid. In all and by item ID, copper. The shopping plan's half of the
-- gold an item rests on what the player trades with, these among it (Plan.lua). From the ledger, which
-- is saved: the same after a /reload.
function ns.held_goods()
    local all, by_id = 0, {}
    for id, group in pairs(lots_now().by_id) do
        for _, lot in ipairs(group) do
            if not lot.made and holds(lot) then
                local cost = floor(lot.left * lot.paid + .5)
                all, by_id[id] = all + cost, (by_id[id] or 0) + cost
            end
        end
    end
    return all, by_id
end

-- Of n units of an item held, those whose cost is known for sure, by the lots as held_cost takes them
-- (from: the same): how many, and what they cost together (copper). Never a guess: no mean of
-- purchases, no lot matched uncertainly, no made lot whose materials' cost is known only in part
-- ("nocost", lot.bare); such units are left out, and the third value says some were (or that the lots
-- do not reach n). 0 units: none known. (The Sell tab's column "profit": Selling.lua, ns.bag_gain.)
function ns.held_cost_known(id, n, from)
    n = max(1, floor(tonumber(n) or 1))
    local units, spent, seen = 0, 0, 0
    local group, first, last, step = held_lots(id, from)
    for i = first, last, step do
        local lot = group[i]
        if seen >= n then
            break
        end
        if holds(lot, from) then
            local share = min(lot.left, n - seen)
            seen = seen + share
            if not lot.uncertain and not lot.bare then
                units, spent = units + share, spent + lot.paid * share
            end
        end
    end
    return units, spent, units < n
end

-- Every lot with its state now (oldest first; not to be changed), and the key that state was worked out
-- under: it moves with the ledger, the journal, a lot marked done and the bags' look every
-- REBUILD_SECONDS (Verdicts.lua keeps what it works out of them by it).
function ns.results_lots_now()
    local all = lots_now()
    return all.lots, states_key
end

-- moves forward when a lot is marked done or open again (what is held changes: Selling.lua's column)
function ns.results_done_version()
    return done_version
end

-- Marks a lot done (used or gone: no longer waiting, not held), or open again: the right click on its row.
function ns.results_toggle_done(lot)
    if not (lot and lot.lot and lot.left > 0) or type(NyoTradesDB) ~= 'table' then
        return
    end
    local done = saved_table('results_done')
    done[lot.ident] = not done[lot.ident] or nil
    done_version = done_version + 1
    local said = lot.made and (done[lot.ident] and L.LOT_DONE_MADE or L.LOT_UNDONE_MADE) or done[lot.ident] and L.LOT_DONE or L.LOT_UNDONE
    ns.say(format(said, lot.name, ns.window_kit.day_text(local_day(lot.at))))
end

-- whether a lot is one a filter lets through
local function passes(lot, filter)
    if filter == 'deals' then
        return lot.deal
    elseif filter == 'other' then
        return not lot.deal and not lot.made
    elseif filter == 'made' then
        return lot.made == true
    elseif filter == 'needs' then
        return NEEDS[lot.state]
    elseif filter == 'held' then
        return lot.left > 0 and not NOT_HELD[lot.state]
    elseif filter == 'loss' then
        return lot.state == 'loss'
    end
    return true
end

-- What a period says (days; nil: all that is kept), worked out once per state of the lots. One rule
-- for its edges: what sold belongs to the period the sale was in (a lot bought before it and sold in it
-- counts with the units sold in it); a lot sold in full belongs to the period of its last sale; what
-- waits and what is held are states now, of the lots bought in the period.
-- {lots (bought or sold in it, newest first), profit_of ([lot] = its profit in the period), sales (count),
-- own_sales (of them with units of the player's own), totals (the table by item's sums: ns.ledger_rows),
-- finished, won, profit, cost, hold (of the certain lots sold in full in it), unsure (uncertain ones left
-- out of those), best, fastest, needs {count, cost, bags (true: all of them known to lie in the bags),
-- reagents, made (of them made lots), made_cost, made_bags, made_bare (made lots of a cost known only in
-- part)}, held {units, value (at the usual price), missing (units without one), made (units of made
-- lots)}, loss {count, sum (what they sold under cost)}, kept {good, maybe: trust against what sold after
-- posting}, made {units (made in the period), names ({[name] = true}), kinds, sold (units of made lots
-- sold in it), cost (of those, their materials' as far as known), got (after the cut), lost (deposits),
-- profit (got less cost and lost: their share of the period's profit), bare (of the units sold, those of a cost known only in
-- part), worth (what their materials of unknown cost would have brought sold as they were; nil: a
-- price not known), before (true: some sold were made before the period), by ({[recipe, as its making's
-- line has it] = the same figures of that recipe's lots alone, their worth not rounded, and its product's
-- id and name (of its last making), left and left_cost (units not sold yet and held now, whenever made, and
-- their materials' cost as far as known)}: NyoTrades Professions' page "Balance")}}
-- A lot used in a making in the period is in its lots too (its row says what it was made into).
local views, views_key, current = {}, nil, nil
local function new_made()
    return {units = 0, names = {}, kinds = 0, sold = 0, cost = 0, got = 0, lost = 0, profit = 0, bare = 0, worth = 0, before = false}
end
-- a made lot added to a period's made (since: the period's start; made: the lot's profit in it, nil: the lot
-- has no part in it): what was made in the period, and what of the made sold in it
local function add_made(m, lot, since, made)
    if lot.at >= since then
        m.units = m.units + lot.units
        if not m.names[lot.name] then
            m.names[lot.name], m.kinds = true, m.kinds + 1
        end
    end
    for _, share in ipairs(lot.shares) do
        if share.at >= since then
            m.sold, m.cost, m.got = m.sold + share.n, m.cost + share.cost, m.got + share.gold
            m.before = m.before or lot.at < since
            if lot.bare then
                m.bare = m.bare + share.n
                m.worth = m.worth and lot.worth and m.worth + lot.worth * share.n / lot.units or nil
            end
        end
    end
    for _, x in ipairs(lot.losses) do
        m.lost = m.lost + (x.at >= since and x.money or 0)
    end
    m.profit = m.profit + (made or 0)
end
local function period(days)
    lots_now()
    if views_key ~= states_key then
        views, views_key = {}, states_key
    end
    local key = days or 'all'
    if views[key] then
        return views[key]
    end
    local all, now = base, ns.now()
    local since = days and now - days * DAY or 0
    local v = {days = days, lots = {}, profit_of = {}, sales = 0, own_sales = 0, finished = 0, won = 0, profit = 0, cost = 0, hold = 0, unsure = 0, best = {},
        needs = {count = 0, cost = 0, bags = true, reagents = 0, made = 0, made_cost = 0, made_bags = true, made_bare = 0},
        held = {units = 0, value = 0, missing = 0, made = 0}, loss = {count = 0, sum = 0}, kept = {},
        made = new_made()}
    v.made.by = {}
    v.totals = select(2, ns.ledger_rows(days))
    for _, t in ipairs(all.sales) do
        v.sales = v.sales + (t >= since and 1 or 0)
    end
    for _, t in ipairs(all.own) do
        v.own_sales = v.own_sales + (t >= since and 1 or 0)
    end
    for _, verdict in ipairs({'good', 'maybe'}) do
        v.kept[verdict] = {verdict = verdict, lots = 0, judged = 0, unsure = 0, units = 0, in_time = 0, trust = 0, sold = 0, waited = 0, got = 0, said = 0}
    end
    local judged_by = now - SOLD_WITHIN_DAYS * DAY
    for i = #all.lots, 1, -1 do
        local lot = all.lots[i]
        local made, active = 0, lot.at >= since
        for _, share in ipairs(lot.shares) do
            if share.at >= since then
                made, active = made + share.gold - share.cost, true
            end
        end
        for _, x in ipairs(lot.losses) do
            if x.at >= since then
                made, active = made - x.money, true
            end
        end
        for _, use in ipairs(lot.uses) do
            active = active or use.at >= since
        end
        if active then
            v.lots[#v.lots + 1], v.profit_of[lot] = lot, made
        end
        if lot.made then
            -- (and of its recipe alone: newest first, so its last making names it)
            local by = v.made.by
            local m = by[lot.recipe]
            if not m then
                m = new_made()
                m.id, m.name, m.left, m.left_cost = lot.id, lot.name, 0, 0
                by[lot.recipe] = m
            end
            add_made(v.made, lot, since, active and made)
            add_made(m, lot, since, active and made)
            if lot.left > 0 and not NOT_HELD[lot.state] then
                m.left, m.left_cost = m.left + lot.left, m.left_cost + lot.left * lot.paid
            end
        end
        if lot.left == 0 and lot.used == 0 and lot.last >= since then
            if lot.uncertain then
                v.unsure = v.unsure + 1
            else
                v.finished, v.profit, v.cost, v.hold = v.finished + 1, v.profit + lot.profit, v.cost + lot.total, v.hold + lot.hold
                if lot.profit > 0 then
                    v.won = v.won + 1
                    v.best[#v.best + 1] = lot
                    if not v.fastest or lot.hold < v.fastest.hold then
                        v.fastest = lot
                    end
                end
            end
            if lot.state == 'loss' then
                -- (what was sold under cost: the deposits are counted apart, all of them)
                v.loss.count, v.loss.sum = v.loss.count + 1, v.loss.sum + max(0, -lot.trade)
            end
        end
        if lot.at >= since and NEEDS[lot.state] then
            local needs = v.needs
            needs.count, needs.cost = needs.count + 1, needs.cost + lot.left * lot.paid
            if lot.made then
                -- (made goods are said apart: what lies in them is what their materials cost)
                needs.made, needs.made_cost = needs.made + 1, needs.made_cost + lot.left * lot.paid
                needs.made_bags = needs.made_bags and lot.state ~= 'waiting'
                needs.made_bare = needs.made_bare + (lot.bare and 1 or 0)
            else
                needs.bought_cost = (needs.bought_cost or 0) + lot.left * lot.paid
                needs.bags = needs.bags and lot.state ~= 'waiting'
                needs.reagents = needs.reagents + (lot.state == 'reagent' and 1 or 0)
            end
        end
        if lot.at >= since and lot.left > 0 and not NOT_HELD[lot.state] then
            -- (at the price level, Level.lua: a falling item's lots are not worth the mean of a week ago)
            local usual = ns.level_price and ns.level_price(tostring(lot.id))
            v.held.units = v.held.units + lot.left
            v.held.made = v.held.made + (lot.made and lot.left or 0)
            if usual then
                v.held.value = v.held.value + floor(lot.left * usual + .5)
            else
                v.held.missing = v.held.missing + lot.left
            end
        end
        -- (promised against kept: lots with a trust, posted through NyoTrades in the period; units weigh)
        local k = lot.trust and lot.listed and lot.listed >= since and v.kept[lot.verdict or '']
        if k then
            k.lots = k.lots + 1
            if lot.uncertain then
                k.unsure = k.unsure + 1
            elseif lot.listed <= judged_by then
                k.judged, k.units, k.trust = k.judged + 1, k.units + lot.units, k.trust + lot.trust * lot.units
                for _, share in ipairs(lot.shares) do
                    if share.at - lot.listed <= SOLD_WITHIN_DAYS * DAY then
                        k.in_time = k.in_time + share.n
                    end
                    k.sold, k.waited = k.sold + share.n, k.waited + max(0, share.at - lot.listed) * share.n
                end
                if lot.promised and lot.sold > 0 then
                    k.got, k.said = k.got + lot.got, k.said + lot.sold * lot.promised
                end
            end
        end
    end
    v.needs.cost, v.needs.made_cost, v.needs.bought_cost = floor(v.needs.cost + .5), floor(v.needs.made_cost + .5), floor((v.needs.bought_cost or 0) + .5)
    v.made.worth = v.made.worth and floor(v.made.worth + .5)
    for _, k in pairs(v.kept) do
        k.enough = k.judged >= JUDGED_LEAST
        k.trusted = k.units > 0 and floor(k.trust / k.units + .5) or nil
        k.kept = k.units > 0 and floor(k.in_time / k.units * 100 + .5) or nil
        k.hours = k.sold > 0 and k.waited / k.sold or nil
        k.price = k.said > 0 and floor(k.got / k.said * 100 + .5) or nil
    end
    sort(v.best, function(a, b)
        if a.profit ~= b.profit then
            return a.profit > b.profit
        end
        return a.at > b.at
    end)
    views[key] = v
    return v
end

-- the purchases of a period (days; nil: all kept) as the table shows them, through its filter, newest first
function ns.results_lots(days)
    local filter = db().results_filter
    current = period(days)
    if not filter then
        return current.lots
    end
    local list = {}
    for _, lot in ipairs(current.lots) do
        if passes(lot, filter) then
            list[#list + 1] = lot
        end
    end
    return list
end

-- the figures of a period, for the checks and the Companion
ns.results_period = period

-- whether the Results tab shows its table by purchase (else by item)
function ns.results_by_lot()
    return db().results_by == 'lots'
end

---------------------------------------------------------------------------------------------------
-- the curve: what the trades made, summed up day by day

-- What the trades of the last days (nil: KEEP_DAYS) made up to the end of each calendar day, a value a
-- day, today the last; empty without a purchase or sale in them. The book's shares, as every other
-- figure of profit: the last value is the period's profit. (What came before the first whole day of the
-- span is in the first.) Second value: what each day made by itself. Worked out anew when the ledger
-- changed, and once an hour.
local curve_kept, curve_days, curve_key
function ns.results_curve(days)
    local length, list = days or KEEP_DAYS, ns.ledger_lines()
    local now = ns.now()
    local key = ns.ledger_version() .. ':' .. #list .. ':' .. length .. ':' .. floor(now / HOUR)
    if curve_key == key then
        return curve_kept, curve_days
    end
    local since, today, daily, any = days and now - days * DAY or now - KEEP_DAYS * DAY, local_day(now), {}, false
    local function add(t, amount)
        if t >= since then
            local i = max(1, min(length, local_day(t) - today + length))
            daily[i] = (daily[i] or 0) + amount
        end
    end
    for _, item in pairs(ns.ledger_book().items) do
        for _, line in ipairs(item.buys) do
            any = any or line.at >= since
        end
        for _, line in ipairs(item.sells) do
            any = any or line.at >= since
        end
        for _, lot in ipairs(item.lots) do
            for _, share in ipairs(lot.shares) do
                add(share.at, share.gold - share.cost)
            end
            for _, x in ipairs(lot.lost) do
                add(x.at, -x.money)
            end
        end
        for _, part in ipairs(item.own) do
            add(part.at, part.gold)
        end
        for _, x in ipairs(item.lost) do
            add(x.at, -x.money)
        end
    end
    local values, sum = {}, 0
    for i = 1, any and length or 0 do
        sum = sum + (daily[i] or 0)
        values[i] = sum
    end
    curve_kept, curve_days, curve_key = values, daily, key
    return values, daily
end

---------------------------------------------------------------------------------------------------
-- the goal

-- the gold goal in copper; nil without one
function ns.results_goal()
    local goal = db().goal
    return type(goal) == 'number' and goal >= 1 and goal or nil
end

-- An amount of gold as typed: 4000, 4000g, "4000 g", 4.000, 4,000, 4k (also 2.5k); nil for anything else
local function gold_of(text)
    text = gsub(gsub(strlower(text), '%s', ''), 'g$', '')
    local thousands = strmatch(text, '^(%d+[.,]?%d*)k$')
    local gold
    if thousands then
        gold = floor(tonumber((gsub(thousands, ',', '.'))) * 1000 + .5)
    elseif strmatch(text, '^%d+$') then
        gold = tonumber(text)
    elseif strmatch(text, '^%d%d?%d?[.,]%d%d%d$') or strmatch(text, '^%d%d?%d?[.,]%d%d%d[.,]%d%d%d$') then
        gold = tonumber((gsub(text, '[.,]', '')))
    end
    return gold and gold <= MOST_GOAL and gold or nil
end

-- /nyo goal <gold>: sets it; 0 clears it; nothing says the goal and how to set it
function ns.results_goal_text(text)
    if type(NyoTradesDB) ~= 'table' then
        return
    end
    if strmatch(text or '', '^%s*$') then
        local goal = ns.results_goal()
        ns.say(goal and format(L.GOAL_NOW, ns.money(goal)) or L.GOAL_NONE)
        ns.say(L.GOAL_USAGE)
        return
    end
    local gold = gold_of(text)
    if gold == 0 then
        NyoTradesDB.goal = nil
        ns.say(L.GOAL_CLEARED)
    elseif gold then
        NyoTradesDB.goal = gold * 10000
        ns.say(format(L.GOAL_SET, ns.money(NyoTradesDB.goal)))
    else
        ns.say(L.GOAL_USAGE)
        return
    end
    -- (the Companion's words are said anew)
    if ns.learn then
        ns.learn.page_at = nil
    end
    if ns.watch_refresh then
        ns.watch_refresh()
    end
end

-- The pace: {profit (of the last PACE_DAYS days, as every figure of profit), days (calendar days of them
-- with a sale), enough, per_day, mixed (true: the profit may hold another character's trades: a sale has
-- no character, nor has a purchase the journal does not know; or another character bought in them)}
function ns.results_pace()
    local now, mine = ns.now(), me()
    local since, seen, days, mixed = now - PACE_DAYS * DAY, {}, 0, false
    for _, t in ipairs(lots_base().sales) do
        if t >= since then
            local day = local_day(t)
            mixed = true
            if not seen[day] then
                seen[day], days = true, days + 1
            end
        end
    end
    local _, sums = ns.ledger_rows(PACE_DAYS)
    for _, lot in ipairs(period(PACE_DAYS).lots) do
        mixed = mixed or lot.who ~= mine
    end
    local profit = sums and sums.profit or 0
    return {profit = profit, days = days, enough = days >= PACE_LEAST_DAYS, per_day = profit / PACE_DAYS, mixed = mixed}
end

-- what the goal comes to now: {goal, gold, share (percent), reached, pace, days (to the goal at the pace;
-- nil when the pace says none)}; nil without a goal
local function goal_state()
    local goal = ns.results_goal()
    if not goal then
        return
    end
    local gold = GetMoney and GetMoney() or 0
    local state = {goal = goal, gold = gold, share = floor(min(gold, goal) / goal * 100), reached = gold >= goal, pace = ns.results_pace()}
    if not state.reached and state.pace.enough and state.pace.profit > 0 then
        state.days = ceil((goal - gold) / state.pace.per_day)
    end
    return state
end

-- the goal in words for the Companion: where the gold stands, and the pace where the ledger shows one,
-- always with whose gold it is; nil without a goal
function ns.results_goal_words()
    local state = goal_state()
    if not state then
        return
    end
    if state.reached then
        return format(L.AG_REACHED, ns.money(state.gold), ns.money(state.goal))
    end
    local said, pace = {format(L.AG_PROGRESS, ns.money(state.gold), ns.money(state.goal), state.share)}, state.pace
    if not pace.enough then
        said[#said + 1] = format(L.AG_FEW, PACE_LEAST_DAYS, PACE_DAYS, pace.days)
    elseif pace.profit > 0 and state.days > MOST_PACE_DAYS then
        said[#said + 1] = format(L.AG_PACE_YEAR, PACE_DAYS, ns.money(floor(pace.per_day)))
    elseif pace.profit > 0 then
        said[#said + 1] = format(pick('AG_PACE', state.days), PACE_DAYS, ns.money(floor(pace.per_day)), state.days)
    elseif pace.profit == 0 then
        said[#said + 1] = format(L.AG_FLAT, PACE_DAYS)
    else
        said[#said + 1] = format(L.AG_LOSS, PACE_DAYS, ns.money(-pace.profit))
    end
    said[#said + 1] = L.AG_GOLD
    if pace.mixed then
        said[#said + 1] = L.AG_CHARS
    end
    return concat(said, ' ')
end

-- the goal in a short line, beside its bar (whose gold it is said in it)
local function goal_line(state)
    if not state then
        return GRAY .. L.RG_NONE .. '|r'
    elseif state.reached then
        return GREEN .. format(L.RG_REACHED, ns.money(state.goal)) .. '|r'
    end
    local pace = state.pace
    return format(L.RG_LINE, state.share, ns.money(state.goal)) .. GRAY .. (not pace.enough and L.RG_FEW
        or state.days and (state.days > MOST_PACE_DAYS and format(L.RG_PACE_YEAR, PACE_DAYS) or format(pick('RG_PACE', state.days), PACE_DAYS, state.days))
        or format(L.RG_FLAT, PACE_DAYS)) .. '|r'
end

---------------------------------------------------------------------------------------------------
-- words

-- what waits for the player, in a sentence: the purchases of the last days not seen posted or sold, the
-- gold in them, and which are reagents of the player's recipes; nil without any
-- (made goods so in a sentence of their own: what their materials cost, and of how many that is known
-- only in part)
local function needs_words(v, days)
    local needs = v.needs
    if needs.count == 0 then
        return
    end
    local said, bought = {}, needs.count - needs.made
    if bought > 0 then
        said[1] = format(pick(needs.bags and 'RS_NEEDS_BAGS' or 'RS_NEEDS', bought), bought, days or KEEP_DAYS, ns.money(needs.bought_cost))
        if needs.reagents > 0 then
            said[1] = said[1] .. ' ' .. format(pick('RS_NEEDS_REAGENT', needs.reagents), needs.reagents)
        end
    end
    if needs.made > 0 then
        said[#said + 1] = format(pick(needs.made_bags and 'RS_NEEDS_MADE_BAGS' or 'RS_NEEDS_MADE', needs.made), needs.made, days or KEEP_DAYS, ns.money(needs.made_cost))
        if needs.made_bare > 0 then
            said[#said + 1] = format(pick('RS_NEEDS_MADE_BARE', needs.made_bare), needs.made_bare)
        end
    end
    return concat(said, ' ')
end

-- What made goods sold for against what their materials cost, in sentences (a list): m as a period's
-- made (period), or the same of one item (ns.results_made_words). head: the first sentence's start.
-- The materials of unknown cost said as such, and what they would have brought sold as they were
-- (their usual price at the making, after the cut: an estimate), where that is known for all of them.
local function made_sold_words(m, head)
    local result = m.profit < 0 and format(L.RS_MADE_LOSS, ns.money(-m.profit)) or format(L.RS_MADE_PROFIT, ns.money(m.profit))
    local said = {head .. format(L.RS_MADE_FIGURES, ns.money(m.cost), ns.money(m.got), m.lost > 0 and format(L.RS_MADE_LOST, ns.money(m.lost)) or '', result)}
    if m.bare > 0 then
        said[2] = format(pick('RS_MADE_BARE', m.bare), m.bare)
        if m.worth then
            said[3] = format(L.RS_MADE_WORTH, ns.money(m.worth))
        end
    end
    return said
end
ns.results_made_sold = made_sold_words

-- What was made in a period and what of the made sold in it, in sentences (a list); nil without any
local function made_words(v)
    local m = v.made
    if m.units == 0 and m.sold == 0 then
        return
    end
    local what = m.kinds == 1 and format(L.RS_MADE_WHAT, m.units, (next(m.names))) or format(L.RS_MADE_KINDS, m.units, m.kinds)
    if m.sold == 0 then
        return {format(L.RS_MADE_UNSOLD, what)}
    elseif m.units == 0 then
        return made_sold_words(m, format(L.RS_MADE_EARLIER, m.sold))
    end
    return made_sold_words(m, format(m.before and L.RS_MADE_SOLD_ALSO or L.RS_MADE_SOLD, what, m.sold))
end

-- What the player made of an item and sold, over all that is kept, in sentences (one text: the
-- Companion, after a recipe's tip); nil when nothing made of it was seen sold
function ns.results_made_words(id)
    local m, name = {sold = 0, cost = 0, got = 0, lost = 0, profit = 0, bare = 0, worth = 0}, nil
    for _, lot in ipairs(type(id) == 'number' and lots_now().by_id[id] or {}) do
        if lot.made then
            name = name or lot.name
            for _, share in ipairs(lot.shares) do
                m.sold, m.cost, m.got = m.sold + share.n, m.cost + share.cost, m.got + share.gold
                if lot.bare then
                    m.bare = m.bare + share.n
                    m.worth = m.worth and lot.worth and m.worth + lot.worth * share.n / lot.units or nil
                end
            end
            m.lost = m.lost + lot.lost
        end
    end
    if m.sold == 0 then
        return nil
    end
    m.profit, m.worth = m.got - m.cost - m.lost, m.worth and floor(m.worth + .5)
    return concat(made_sold_words(m, format(L.RS_MADE_TIP, name, m.sold)), ' ')
end

-- the Companion's sentence of it, over the purchases of NEEDS_DAYS days
function ns.results_needs_words()
    return needs_words(period(NEEDS_DAYS), NEEDS_DAYS)
end

-- what was left out of a figure as uncertain: '' for none
local function unsure_text(n)
    return n > 0 and format(pick('RS_UNSURE', n), n) or ''
end

-- The sentences over the Results tab, a list: what the period made (and how many of its sales were of the
-- player's own goods), what the player made in it and what that brought against its materials (where
-- anything was made or sold of the made), how many of the purchases sold in full in it made a profit, the deals' trust against
-- what sold after posting (from JUDGED_LEAST lots of a verdict), and what waits for the player.
local function words_of(days)
    local v, said = period(days), {}
    local profit = v.totals and v.totals.profit or 0
    if v.sales == 0 then
        said[1] = format(days and L.RS_NO_SALES or L.RS_NO_SALES_ALL, days or KEEP_DAYS)
    else
        local key = (profit < 0 and 'RS_LOSS' or 'RS_PROFIT') .. (days and '' or '_ALL')
        said[1] = format(pick(key, v.sales), days or KEEP_DAYS, ns.money(abs(profit)), v.sales,
            v.own_sales > 0 and format(pick('RS_OWN', v.own_sales), v.own_sales) or '')
        -- (what of it came of made goods whose materials' cost is known only in part: the figure stays,
        -- what it holds is said)
        local bare = v.totals and v.totals.bare or 0
        if bare > 0 then
            local part = v.totals.bare_profit
            said[#said + 1] = format(pick('RS_PROFIT_BARE', bare), (part < 0 and '-' or '') .. ns.money(abs(part)), bare)
        end
    end
    for _, sentence in ipairs(made_words(v) or {}) do
        said[#said + 1] = sentence
    end
    if v.finished >= WIN_LEAST then
        said[#said + 1] = format(L.RS_WON, v.won, v.finished, unsure_text(v.unsure))
    elseif v.finished > 0 then
        said[#said + 1] = format(pick('RS_WON_FEW', v.finished), v.finished, unsure_text(v.unsure))
    elseif v.unsure > 0 then
        said[#said + 1] = format(pick('RS_UNSURE_ONLY', v.unsure), v.unsure)
    end
    local k = v.kept.good.enough and v.kept.good or v.kept.maybe.enough and v.kept.maybe or nil
    if k then
        local sentence = format(L.RS_KEPT, L[VERDICT_WORD[k.verdict]], k.trusted, k.kept, k.judged)
        local gap = k.kept - k.trusted
        if k.judged >= JUDGED_ENOUGH and abs(gap) >= CALIBRATION_GAP then
            sentence = sentence .. ' ' .. (gap < 0 and L.RS_KEPT_HIGH or L.RS_KEPT_LOW)
        end
        said[#said + 1] = sentence
    elseif v.kept.good.lots + v.kept.maybe.lots > 0 then
        said[#said + 1] = format(L.RS_KEPT_EARLY, JUDGED_LEAST, SOLD_WITHIN_DAYS)
    end
    said[#said + 1] = needs_words(v, days)
    return said
end

-- the same as one text (the Companion and the checks)
function ns.results_words(days)
    return concat(words_of(days), ' ')
end

-- The summary line's end: of the certain purchases sold in full in the period, how many made a profit,
-- the return on what they cost, and how long they were held on average; and how many were left out
function ns.results_summary(days)
    local v = period(days)
    local said = v.finished > 0 and format(L.RS_SUMMARY, v.won, v.finished, floor(v.won / v.finished * 100 + .5),
        v.cost > 0 and floor(v.profit / v.cost * 100 + .5) or 0, span(v.hold / v.finished)) or ''
    return said .. (v.unsure > 0 and format(L.RS_SUMMARY_UNSURE, v.unsure) or '')
end

---------------------------------------------------------------------------------------------------
-- the table by purchase, and its side

-- what a lot went into: the products' names, each once, in the order made
local function into_names(lot)
    local names, seen = {}, {}
    for _, use in ipairs(lot.into or {}) do
        local name = use.lot and use.lot.name or '?'
        if not seen[name] then
            seen[name], names[#names + 1] = true, name
        end
    end
    return concat(names, ', ')
end

-- a lot's state as the table says it, coloured; a match that may be wrong with a "?"
local function state_text(lot)
    local word = L[STATE_WORD[lot.state] or 'LS_WAITING']
    if lot.state == 'made' then
        word = format(word, into_names(lot))
    elseif lot.hold then
        word = format(word, span(lot.hold))
    end
    return (STATE_COLOR[lot.state] or GRAY) .. word .. '|r' .. (lot.uncertain and GRAY .. ' ?|r' or '')
end

-- the verdict a lot was bought at, as the deals say it: "Good 79"; "Deal" without it noted; "Snipe" for
-- a snipe hit (promised, no verdict); '' for no deal; "made" for what the player made
local function verdict_text(lot)
    if lot.made then
        return GRAY .. L.LV_MADE .. '|r'
    elseif lot.from == 'snipe' then
        return GRAY .. L.LV_SNIPE .. '|r'
    elseif lot.verdict then
        return VERDICT_COLOR[lot.verdict] .. L[VERDICT_WORD[lot.verdict]] .. (lot.trust and ' ' .. lot.trust or '') .. '|r'
    end
    return lot.deal and GRAY .. L.LV_DEAL .. '|r' or ''
end

-- what one unit of a lot cost: for a made one of a cost known only in part with a "+ ?" (its
-- materials of unknown cost), or only "?" when none is known
local function each_cost_text(lot)
    if lot.bare and lot.total == 0 then
        return GRAY .. '?|r'
    end
    return ns.money(floor(lot.paid + .5)) .. (lot.bare and GRAY .. ' + ?|r' or '')
end

-- a lot's profit in the period the table shows (its units sold in it), nil without any sold or lost in it
local function period_profit(lot)
    local made = current and current.profit_of[lot]
    return made and (lot.sold > 0 or lot.lost > 0) and made or nil
end

-- A row of the table by purchase (Window\Rows.lua has set its key, icon and link): when it was bought, units
-- sold of bought, paid and got for one, the profit in the period, what the deal promised, and its state
-- now; after the name the verdict at purchase. quality: the item's, for its name's colour. A made lot:
-- when it was made, and in "paid" what its materials cost for one.
function ns.results_fill_row(row, lot, quality)
    local kit, cells = ns.window_kit, row.cells
    local made = period_profit(lot)
    cells[6]:SetText(kit.day_text(local_day(lot.at)))
    cells[7]:SetText(lot.sold .. '/' .. lot.units)
    cells[1]:SetText(each_cost_text(lot))
    cells[2]:SetText(lot.each and ns.money(floor(lot.each + .5)) or '')
    cells[3]:SetText(made and signed(made) or '')
    cells[4]:SetText(lot.expected and GRAY .. (lot.expected < 0 and '-' .. ns.money(-lot.expected) or '+' .. ns.money(lot.expected)) .. '|r' or '')
    cells[5]:SetText(state_text(lot))
    local verdict = verdict_text(lot)
    row.name:SetText(kit.colored_name(lot.name, quality, lot.name) .. (verdict ~= '' and '  ' .. verdict or ''))
end

-- what a row of the table by purchase is ordered by, by its cell (as Window\Rows.lua's VALUE)
function ns.results_value(cell, lot)
    if cell == 0 then return strlower(lot.name) end
    if cell == 6 then return lot.at end
    if cell == 7 then return lot.sold end
    if cell == 1 then return lot.paid end
    if cell == 2 then return lot.each end
    if cell == 3 then return period_profit(lot) end
    if cell == 4 then return lot.expected end
    if cell == 5 then return STATE_RANK[lot.state] end
end

-- A made lot's chain, a {label, value} a line: the lot (units, what its materials cost), then what its
-- making took, a lot a line a step deeper (units of the lot's, their cost; a made one followed by what
-- its own making took, as deep as the chain goes), and the units of a material no lot had (no cost
-- known). CHAIN_LINES lines at most: there the walk stops (a long chain is not walked through to its end),
-- and one more line says that it goes on.
function ns.results_chain_lines(lot)
    local lines, more, day = {}, false, ns.window_kit.day_text
    -- (true while there is room)
    local function line(label, value)
        if #lines < CHAIN_LINES then
            lines[#lines + 1] = {label, value}
            return true
        end
        more = true
    end
    local function step(of, depth)
        local pad = CHAIN_INDENT:rep(depth)
        for _, input in ipairs(of.inputs or {}) do
            local from = input.lot
            if not line(pad .. format(from.made and L.DL_CHAIN_MADE or L.DL_CHAIN_BOUGHT, from.name, day(local_day(from.at))),
                format(L.DL_CHAIN_UNITS, input.n, from.units, ns.money(input.cost)) .. (from.bare and GRAY .. ' + ?|r' or '')) then
                return
            end
            if from.made then
                step(from, depth + 1)
            end
            if more then
                return
            end
        end
        for _, gap in ipairs(of.missing or {}) do
            if not line(pad .. item_name(gap.id), GRAY .. format(L.DL_CHAIN_NONE, gap.n) .. '|r') then
                return
            end
        end
    end
    line(lot.name, format(L.DL_CHAIN_TOP, lot.units, ns.money(lot.total)) .. (lot.bare and GRAY .. ' + ?|r' or ''))
    step(lot, 1)
    if more then
        lines[#lines + 1] = {GRAY .. L.DL_CHAIN_MORE .. '|r', ''}
    end
    return lines
end

-- A lot beside the table, a {label, value} a line: the same figures as its row, and what the row has no
-- room for (when it was first posted and last sold, the deposits, who bought it, why a match is uncertain;
-- what it was made into). A made lot: when and by whom it was made, what its materials cost (for how many
-- of their units that is known), what its sales brought against that, what its materials of unknown cost
-- would have brought sold as they were, and its chain.
function ns.results_lot_lines(lot)
    local lines = {}
    local function add(label, value)
        lines[#lines + 1] = {label, value}
    end
    if lot.made then
        add(L.DL_VERDICT_MADE, verdict_text(lot))
        add(L.DL_MADE_ON, date(L.DATE_TIME, lot.at))
        add(L.DL_UNITS, tostring(lot.units))
        add(L.DL_MADE_EACH, each_cost_text(lot))
        add(L.DL_MADE_COST, ns.money(lot.total) .. (lot.bare and GRAY .. ' + ?|r' or ''))
        add(L.DL_MADE_KNOWN, (lot.bare and ORANGE or '') .. format(L.DL_MADE_KNOWN_OF, lot.known, lot.need) .. (lot.bare and '|r' or ''))
    else
        local verdict = verdict_text(lot)
        add(L.DL_VERDICT, verdict ~= '' and verdict or GRAY .. L.LV_NONE .. '|r')
        -- (what it was bought as and what stood against it then, where the journal says it: Verdicts.lua)
        local as = ns.verdict_lot_text and ns.verdict_lot_text(lot)
        if as then
            add(L.VD_BOUGHT_AS, as)
        end
        add(L.DL_BOUGHT_ON, date(L.DATE_TIME, lot.at))
        add(L.DL_UNITS, tostring(lot.units))
        add(L.D_L_EACH_BUY, ns.money(floor(lot.paid + .5)))
        add(L.D_L_SPENT, ns.money(lot.total))
    end
    add(L.DL_LISTED, lot.listed and date(L.DATE_TIME, lot.listed) or GRAY .. L.DL_NOT_SEEN .. '|r')
    add(L.D_L_SOLD, format(L.DL_OF, lot.sold, lot.units))
    if lot.last then
        add(L.DL_SOLD_ON, date(L.DATE_TIME, lot.last))
    end
    if lot.each then
        add(L.D_L_EACH_SALE, ns.money(floor(lot.each + .5)))
    end
    if lot.made and lot.sold > 0 then
        add(L.DL_MADE_SOLD_COST, ns.money(lot.cost) .. (lot.bare and GRAY .. ' + ?|r' or ''))
        add(L.DL_MADE_GOT, ns.money(lot.got))
    end
    if lot.sold > 0 or lot.lost > 0 then
        add(L.D_L_PROFIT, signed(lot.profit))
        local made = period_profit(lot)
        if made and made ~= lot.profit then
            add(L.DL_IN_PERIOD, signed(made))
        end
    end
    if lot.made and lot.bare and lot.sold > 0 then
        -- (what the sold units' materials of unknown cost would have brought sold as they were)
        add(L.DL_MADE_WORTH, lot.worth and '~' .. ns.money(floor(lot.worth * lot.sold / lot.units + .5)) or GRAY .. L.DL_MADE_WORTH_NONE .. '|r')
    end
    if lot.lost > 0 then
        add(L.D_L_LOST, RED .. '-' .. ns.money(lot.lost) .. '|r')
    end
    if lot.expected then
        add(L.DL_EXPECTED, signed(lot.expected))
    end
    add(L.DL_STATE, state_text(lot))
    -- (what of it went into makings, by product: units, and the cost they took on)
    local into, order = {}, {}
    for _, use in ipairs(lot.into or {}) do
        local name = use.lot and use.lot.name or '?'
        if not into[name] then
            into[name], order[#order + 1] = {n = 0, cost = 0}, name
        end
        into[name].n, into[name].cost = into[name].n + use.n, into[name].cost + use.cost
    end
    for _, name in ipairs(order) do
        add(L.DL_MADE_INTO, format(L.DL_INTO, into[name].n, name, ns.money(into[name].cost)))
    end
    if lot.uncertain then
        add(L.DL_MATCH, ORANGE .. L[UNCERTAIN_WORD[lot.uncertain]] .. '|r')
    end
    if lot.who then
        add(lot.made and L.DL_MADE_BY or L.DL_WHO, lot.who)
    end
    if lot.left > 0 then
        add(L.DL_DONE_HINT, '')
    end
    if lot.made then
        add(HEADING .. L.DL_CHAIN .. '|r', '')
        for _, said in ipairs(ns.results_chain_lines(lot)) do
            lines[#lines + 1] = said
        end
    end
    return lines
end

---------------------------------------------------------------------------------------------------
-- the parts over and under the table

-- what the table by item was ordered by says nothing of the table by purchase: let go when it is switched
local function unsort(saved)
    if type(saved.sort_by) == 'table' then
        saved.sort_by.results = nil
    end
    if type(saved.sort_up) == 'table' then
        saved.sort_up.results = nil
    end
end

local function set_filter(filter)
    local saved = db()
    if saved.results_by ~= 'lots' then
        unsort(saved)
    end
    saved.results_by, saved.results_filter = 'lots', filter
    ns.window_kit.reset()
    ns.watch_refresh()
end

-- whether the curve and the lists are open under the table, for a window of so many rows: as the player
-- set it (NyoTradesDB.results_open), else when the table keeps OPEN_TABLE_ROWS rows; never with fewer
-- than LEAST_TABLE_ROWS left to it
local function open_under(rows)
    local want, room = db().results_open, rows - SKIP_ROWS - BOTTOM_ROWS
    if want == nil then
        return room >= OPEN_TABLE_ROWS
    end
    return want and room >= LEAST_TABLE_ROWS
end

local function new_button(parent, width, click)
    local kit = ns.window_kit
    local b = CreateFrame('Button', nil, parent)
    b:SetSize(width, 18)
    local dim = kit.fill(b, 1, 1, 1, .08)
    dim:SetAllPoints()
    local shine = kit.fill(b, 1, 1, 1, .08, 'HIGHLIGHT')
    shine:SetAllPoints()
    b.label = kit.text(b, 'GameFontHighlightSmall', 'CENTER')
    b.label:SetAllPoints()
    b:SetScript('OnClick', click)
    return b
end

-- a box under the table: its heading and lines of a label and a value; hovered, what it is
local function new_box(parent)
    local kit = ns.window_kit
    local box = CreateFrame('Button', nil, parent)
    local back = kit.fill(box, 1, 1, 1, .03)
    back:SetAllPoints()
    box.heading = kit.text(box)
    box.heading:SetPoint('TOPLEFT', 8, -7)
    box.value = kit.text(box, nil, 'RIGHT')
    box.value:SetPoint('TOPRIGHT', -8, -7)
    box.lines = {}
    for i = 1, BOX_LINES do
        local line = {}
        line.value = kit.text(box, 'GameFontHighlightSmall', 'RIGHT')
        line.value:SetPoint('TOPRIGHT', -8, -(BOX_TOP + (i - 1) * BOX_LINE))
        line.label = kit.text(box, 'GameFontHighlightSmall')
        line.label:SetPoint('TOPLEFT', 8, -(BOX_TOP + (i - 1) * BOX_LINE))
        line.label:SetPoint('RIGHT', line.value, 'LEFT', -6, 0)
        box.lines[i] = line
    end
    box:SetScript('OnEnter', function(self)
        GameTooltip:SetOwner(self, 'ANCHOR_TOP')
        GameTooltip:AddLine(self.tip or '', 1, 1, 1, true)
        GameTooltip:Show()
    end)
    box:SetScript('OnLeave', function()
        GameTooltip:Hide()
    end)
    return box
end

-- a box's heading and lines; lines its height has no room for stay empty
local function fill_box(box, heading, lines, tip, height)
    local room = floor((height - BOX_TOP - 4) / BOX_LINE)
    box.heading:SetText(HEADING .. heading .. '|r')
    box.value:SetText('')
    for i, line in ipairs(box.lines) do
        local said = i <= room and lines[i]
        line.label:SetText(said and said[1] or '')
        line.value:SetText(said and said[2] or '')
    end
    box.tip = tip
end

-- Made with the window (Window\Frame.lua's build): the sentences, the tiles, the switch, the filter, the goal's
-- bar and the button that opens what is under the table: the curve, the best of the period and promised
-- against kept.
function ns.results_new(parent)
    local kit = ns.window_kit
    local p = CreateFrame('Frame', nil, parent)
    p:SetAllPoints()
    -- (the sentences; hovered, those that did not fit, and what the ledger cannot see)
    local say = CreateFrame('Button', nil, p)
    say.text = kit.text(say, 'GameFontHighlightSmall')
    say.text:SetPoint('TOPLEFT', 2, -2)
    say.text:SetPoint('BOTTOMRIGHT', -2, 2)
    say.text:SetWordWrap(true)
    say.text:SetJustifyV('TOP')
    say:SetScript('OnEnter', function(self)
        GameTooltip:SetOwner(self, 'ANCHOR_BOTTOM')
        for _, sentence in ipairs(self.more or {}) do
            GameTooltip:AddLine(sentence, 1, 1, 1, true)
        end
        GameTooltip:AddLine(L.RS_CAVEAT, .6, .6, .6, true)
        GameTooltip:Show()
    end)
    say:SetScript('OnLeave', function()
        GameTooltip:Hide()
    end)
    p.say = say
    -- (the tiles look as the start page's; a click lists their purchases)
    p.tiles = kit.new_tiles(p)
    for _, tile in ipairs(p.tiles.tiles) do
        tile:SetScript('OnClick', function(self)
            if self.filter then
                set_filter(self.filter)
            end
        end)
    end
    p.by = new_button(p, BY_WIDTH, function()
        local saved = db()
        saved.results_by = saved.results_by ~= 'lots' and 'lots' or nil
        saved.results_filter = nil
        unsort(saved)
        kit.reset()
        ns.watch_refresh()
    end)
    p.filter = new_button(p, FILTER_WIDTH, function()
        -- (all, from the deals, the others, the made (only when anything was made), and round; a tile's
        -- list goes back to all)
        local saved, at = db(), nil
        for i = 1, FILTER_COUNT do
            if FILTERS[i] == saved.results_filter then
                at = i
            end
        end
        local filter = at and FILTERS[at % FILTER_COUNT + 1] or nil
        if filter == 'made' and lots_base().made == 0 then
            filter = nil
        end
        saved.results_filter = filter
        kit.reset()
        ns.watch_refresh()
    end)
    p.more = new_button(p, MORE_WIDTH, function()
        if type(NyoTradesDB) == 'table' then
            NyoTradesDB.results_open = not open_under(kit.rows())
        end
        ns.watch_refresh()
    end)
    p.goal = CreateFrame('Frame', nil, p)
    local back = kit.fill(p.goal, 1, 1, 1, .06)
    back:SetAllPoints()
    p.goal.bar = kit.fill(p.goal, .25, .75, .25, .5, 'ARTWORK')
    p.goal.bar:SetPoint('TOPLEFT')
    p.goal.bar:SetPoint('BOTTOMLEFT')
    p.goal.text = kit.text(p.goal, 'GameFontHighlightSmall')
    p.goal.text:SetPoint('LEFT', 6, 0)
    p.goal.text:SetPoint('RIGHT', -6, 0)
    -- (under the table)
    local curve = new_box(p)
    curve.plot = kit.new_plot(curve, 10, 10, 2)
    curve.plot:SetPoint('BOTTOMLEFT', CHART_GUTTER, 22)
    curve.high = kit.text(curve, 'GameFontDisableSmall')
    curve.high:SetPoint('TOPLEFT', curve.plot, 'TOPLEFT', -CHART_GUTTER + 8, 0)
    curve.low = kit.text(curve, 'GameFontDisableSmall')
    curve.low:SetPoint('BOTTOMLEFT', curve.plot, 'BOTTOMLEFT', -CHART_GUTTER + 8, 0)
    curve.from = kit.text(curve, 'GameFontDisableSmall')
    curve.from:SetPoint('TOPLEFT', curve.plot, 'BOTTOMLEFT', 0, -4)
    curve.to = kit.text(curve, 'GameFontDisableSmall', 'RIGHT')
    curve.to:SetPoint('TOPRIGHT', curve.plot, 'BOTTOMRIGHT', 0, -4)
    curve.note = kit.text(curve, 'GameFontDisableSmall', 'CENTER')
    curve.note:SetPoint('CENTER', curve.plot, 'CENTER', 0, 0)
    p.curve, p.top, p.kept = curve, new_box(p), new_box(p)
    return p
end

-- the rows over the table it takes (Window\Core.lua's list starts under them), and the table's rows in a
-- window of so many: the rest, less what is open under it
function ns.results_skip()
    return SKIP_ROWS
end
function ns.results_rows(rows)
    return max(1, rows - SKIP_ROWS - (open_under(rows) and BOTTOM_ROWS or 0))
end

-- the four tiles of a period: {label, value, note, filter (what a click lists)}
local function tiles_of(v)
    local needs, held, loss, sums = v.needs, v.held, v.loss, v.totals
    local lost, days = sums and sums.lost or 0, v.days or KEEP_DAYS
    local value = held.value > 0 and ns.money(held.value) or held.missing > 0 and '?' or '-'
    return {
        {label = L.RT_NEEDS, filter = needs.count > 0 and 'needs' or nil, value = needs.count > 0 and ns.money(needs.cost) or '-',
            note = needs.count == 0 and L.RT_NEEDS_NONE or needs.made == needs.count and format(L.RT_NEEDS_NOTE_ONLY_MADE, needs.made, days)
                or needs.made > 0 and format(L.RT_NEEDS_NOTE_MADE, needs.count - needs.made, needs.made, days) or format(L.RT_NEEDS_NOTE, needs.count, days)},
        {label = L.RT_HOLD, filter = held.units > 0 and 'held' or nil, value = value,
            note = held.units == 0 and L.RT_HOLD_NONE or held.missing > 0 and format(L.RT_HOLD_MISSING, held.units, days, held.missing)
                or held.made > 0 and format(L.RT_HOLD_NOTE_MADE, held.units, days, held.made) or format(L.RT_HOLD_NOTE, held.units, days)},
        {label = L.RT_LOSS, filter = loss.count > 0 and 'loss' or nil, value = loss.sum + lost > 0 and RED .. '-' .. ns.money(loss.sum + lost) .. '|r' or '-',
            note = format(L.RT_LOSS_NOTE, loss.count, ns.money(lost))},
        {label = L.RT_PROFIT, value = sums and (sums.spent > 0 or sums.earned > 0) and signed(sums.profit) or '-',
            note = v.sales > 0 and format(pick('RT_PROFIT_NOTE', v.sales), v.sales) or L.T_NONE_YET},
    }
end

-- the best of a period, a {label, value} a row: the best flips, the best calendar day, the fastest flip
-- and how long a purchase was held on average (of the certain ones; how many were left out last)
local function top_lines(v, daily, length)
    local lines = {}
    for i = 1, min(TOP_FLIPS, #v.best) do
        local lot = v.best[i]
        lines[#lines + 1] = {lot.name, format(L.RTOP_FLIP, ns.money(floor(lot.paid + .5)), ns.money(floor(lot.each + .5)),
            lot.total > 0 and floor(lot.profit / lot.total * 100 + .5) or 0, span(lot.hold))}
    end
    local best, gain = nil, 0
    for i = 1, length do
        if (daily[i] or 0) > gain then
            best, gain = i, daily[i]
        end
    end
    if best then
        lines[#lines + 1] = {L.RTOP_DAY, ns.window_kit.day_text(local_day(ns.now()) - length + best) .. '  ' .. signed(gain)}
    end
    if v.fastest then
        lines[#lines + 1] = {format(L.RTOP_FAST, v.fastest.name), span(v.fastest.hold)}
    end
    if v.finished > 0 then
        lines[#lines + 1] = {L.RTOP_HOLD, span(v.hold / v.finished)}
    end
    if #lines == 0 then
        lines[1] = {GRAY .. L.RTOP_NONE .. '|r', ''}
    end
    if v.unsure > 0 then
        lines[#lines + 1] = {GRAY .. format(pick('RS_UNSURE_ONLY', v.unsure), v.unsure) .. '|r', ''}
    end
    return lines
end

-- promised against kept, a {label, value} a row: per verdict how many were judged, and from JUDGED_LEAST
-- of them the trust they showed against what sold within the days after posting, how long that took and
-- the price reached
local function kept_lines(v)
    local lines, unsure = {}, 0
    for _, verdict in ipairs({'good', 'maybe'}) do
        local k = v.kept[verdict]
        unsure = unsure + k.unsure
        if k.lots > 0 then
            local head = VERDICT_COLOR[verdict] .. format(L.RK_LOTS, L[VERDICT_WORD[verdict]], k.judged) .. '|r'
            if k.enough then
                lines[#lines + 1] = {head, format(L.RK_SHARES, k.trusted, k.kept)}
                lines[#lines + 1] = {format(L.RK_WITHIN, SOLD_WITHIN_DAYS), format(L.RK_OF, k.in_time, k.units)}
                lines[#lines + 1] = {L.RK_SPEED, (k.hours and span(k.hours) or '-') .. '  \194\183  ' .. (k.price and format(L.RK_PRICE, k.price) or '-')}
            else
                lines[#lines + 1] = {head, GRAY .. format(L.RK_EARLY, k.judged, JUDGED_LEAST) .. '|r'}
            end
        end
    end
    if #lines == 0 then
        lines[1] = {GRAY .. L.RK_NONE .. '|r', ''}
    end
    if unsure > 0 then
        lines[#lines + 1] = {GRAY .. format(pick('RS_UNSURE_ONLY', unsure), unsure) .. '|r', ''}
    end
    return lines
end

-- whether a text fits a font string of a width in so many lines: measured where the game can, else
-- guessed by its letters (SAY_LETTER)
local function fits(text_string, text, width, height)
    text_string:SetText(text)
    local tall = tonumber((text_string:GetStringHeight()))
    if tall and tall > 0 then
        return tall <= height
    end
    return ceil(#text * SAY_LETTER / max(1, width)) <= floor(height / SAY_LINE)
end

-- Drawn with the Results tab (Window\Frame.lua): days the period (nil: all kept), shown the rows the table shows.
function ns.results_fill(p, days, shown)
    local kit = ns.window_kit
    local wide, tall = kit.size()
    local width, x, row = wide - 3 * kit.PAD - kit.DETAIL_WIDTH, kit.PAD, kit.ROW_HEIGHT
    local top = kit.TABLE_TOP
    local v = period(days)
    -- (the sentences: whole ones while they fit, the rest in the tooltip)
    local height = SAY_ROWS * row - 4
    p.say:ClearAllPoints()
    p.say:SetPoint('TOPLEFT', p, 'TOPLEFT', x, -top)
    p.say:SetSize(width, height)
    local shown_text, more = '', {}
    for i, sentence in ipairs(words_of(days)) do
        local try = i == 1 and sentence or shown_text .. ' ' .. sentence
        if i == 1 or #more == 0 and fits(p.say.text, try, width - 4, height) then
            shown_text = try
        else
            more[#more + 1] = sentence
        end
    end
    p.say.text:SetText(shown_text)
    p.say.more = more
    -- (the tiles, as the start page has them)
    local t, tile_height = p.tiles, TILE_ROWS * row - 4
    t:ClearAllPoints()
    t:SetPoint('TOPLEFT', p, 'TOPLEFT', x, -(top + SAY_ROWS * row))
    t:SetSize(width, tile_height)
    local each, tiles = (width - 3 * BOX_GAP) / 4, tiles_of(v)
    for i, tile in ipairs(t.tiles) do
        local says = tiles[i] or {}
        tile:ClearAllPoints()
        tile:SetPoint('TOPLEFT', (i - 1) * (each + BOX_GAP), 0)
        tile:SetSize(each, tile_height)
        tile.label:SetText(HEADING .. (says.label or '') .. '|r')
        tile.value:SetText(says.value or '')
        tile.note:SetText(says.note or '')
        tile.view, tile.filter = nil, says.filter
    end
    -- (the switch, the filter of the table by purchase, the goal, and the button for what is under the table)
    local y = top + (SAY_ROWS + TILE_ROWS) * row + 3
    local saved, open = db(), open_under(kit.rows())
    p.by:ClearAllPoints()
    p.by:SetPoint('TOPLEFT', p, 'TOPLEFT', x, -y)
    p.by.label:SetText(saved.results_by == 'lots' and L.RB_LOTS or L.RB_ITEMS)
    p.filter:ClearAllPoints()
    p.filter:SetPoint('LEFT', p.by, 'RIGHT', 6, 0)
    p.filter:SetShown(saved.results_by == 'lots')
    p.filter.label:SetText(L['RF_' .. strupper(saved.results_filter or 'all')])
    p.more:ClearAllPoints()
    p.more:SetPoint('TOPLEFT', p, 'TOPLEFT', x + width - MORE_WIDTH, -y)
    p.more.label:SetText(open and L.RB_LESS or L.RB_MORE)
    local from = BY_WIDTH + 6 + FILTER_WIDTH + 12
    local goal_width = max(40, width - from - MORE_WIDTH - 12)
    p.goal:ClearAllPoints()
    p.goal:SetPoint('TOPLEFT', p, 'TOPLEFT', x + from, -y)
    p.goal:SetSize(goal_width, 18)
    local state = goal_state()
    p.goal.bar:SetWidth(max(1, goal_width * (state and min(1, state.gold / state.goal) or 0)))
    p.goal.bar:SetShown(state ~= nil)
    p.goal.text:SetText(goal_line(state))
    -- (under the table, when open: the curve, the best, promised against kept; always clear of the foot)
    local below = top + (SKIP_ROWS + shown) * row + 10
    local box_height = min(BOTTOM_ROWS * row - 10, tall - below - kit.FOOTER - 4)
    local boxes = {p.curve, p.top, p.kept}
    for _, box in ipairs(boxes) do
        box:SetShown(open and box_height >= BOX_TOP + BOX_LINE)
    end
    if not p.curve:IsShown() then
        return
    end
    local box_width = (width - 2 * BOX_GAP) / 3
    local length = days or KEEP_DAYS
    local values, daily = ns.results_curve(days)
    for i, box in ipairs(boxes) do
        box:ClearAllPoints()
        box:SetPoint('TOPLEFT', p, 'TOPLEFT', x + (i - 1) * (box_width + BOX_GAP), -below)
        box:SetSize(box_width, box_height)
    end
    fill_box(p.curve, L.C_PROFIT .. '|r  ' .. GRAY .. format(L.RANGE, length), {}, L.C_TIP_PROFIT, box_height)
    local plot = p.curve.plot
    plot.width, plot.height = box_width - CHART_GUTTER - 12, max(10, box_height - 56)
    plot:SetSize(plot.width, plot.height)
    local points, low, high = ns.chart_points(values, 1, length, plot.width, plot.height)
    kit.draw(plot, points)
    local last = points[#points]
    local today = local_day(ns.now())
    p.curve.value:SetText(last and signed(last.value) or '')
    p.curve.high:SetText(high and high ~= low and signed(high) or '')
    p.curve.low:SetText(low and high ~= low and signed(low) or '')
    p.curve.from:SetText(kit.day_text(today - length + 1))
    p.curve.to:SetText(kit.day_text(today))
    p.curve.note:SetText(#points < 2 and L.C_COLLECTING or '')
    fill_box(p.top, L.RTOP_HEAD, top_lines(v, daily, length), L.RTOP_TIP, box_height)
    fill_box(p.kept, L.RK_HEAD, kept_lines(v), format(L.RK_TIP, SOLD_WITHIN_DAYS, JUDGED_LEAST, JUDGED_ENOUGH), box_height)
end
