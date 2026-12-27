-- What the learned recipes of the profession shown earn now: which of them, how many for a day, and the one to
-- suggest. Figures alone, no frames (EarnPage.lua draws them).
--   verdict   NyoTrades' own, as "Craft" says it of the same recipe (ns.recipe_verdict: Advice.lua); the group
--             follows from it, the first that fits:
--               few     no price, or a profit without any figure of its sales
--               pays    worth it with every material bought (the row's plain_profit)
--               own     worth it, but not with every material bought: only with what is held, as often as that goes
--               rare    a profit, but it hardly sells: one at most
--               loses   the others: a loss, better sell the materials, for the skill alone
--             What binds when picked up and what makes no item (an enchantment) is left out
--   count     DAY_SHARE of what sells a day (the price moves and others undercut while a larger lot waits), in whole
--             makings, one at least where it sells at all, less what is held of the product and what is up at the
--             auction house; one with a cooldown once. With the materials bought, no more than there is material for,
--             and none that gains nothing (payable)
--   offer     the days of sales all units listed last: over SMALL_LOT_DAYS the share is SMALL_LOT, over MUCH_DAYS it
--             is one making; not known: no such limit
--   profit    of the count: what it brings after the cut less its materials, each at the price of all its units at
--             once (ns.material_offer, the shopping list's rule), also what is held of them. In "own", and where a
--             loss is one against selling what is held, the materials count for what they bring sold. The profit of a
--             piece is that one shared out (none to make: a single making's)
--   trust     that the count sells, by the deals' own rule (NyoTrades' ns.lot_trust, as "Skill up" shows it of a
--             step's lot), asked for "pays" and "own" alone
--   order     by the profit of a piece; one not to be made now last: nothing to make, much on offer, a price still
--             falling (the craft row's falling), a thin margin (LEAST_MARGIN), a risky sale (a trust under the rule
--             trust_maybe), a cooldown running, a
--             making of more pieces than are counted for a day, an item the game has not told of (yet)
--   note      one a row, the first that holds: no material, stock suffices, much on offer, falling, thin, a cooldown
--             running, a risky sale, a cooldown
--   suggest   the first of "pays", else of "own", that is not one of those last; nil: none
-- Kept till the prices, the bags, the bank, the own auctions or the recipes change; a drawing works nothing out.
-- Nothing of it is saved. The gold is no part of it: the page says what is missing.
local _, ns = ...
-- (WoW Forever's window alone: on another game this file leaves at once, should a client load it despite
-- its .toc line; Retail\Probe.lua counts such loads)
if not (ns.nt and ns.nt.game and ns.nt.game.id == 'forever') then
    ns.forever_loaded = (ns.forever_loaded or 0) + 1
    return
end
local nt = ns.nt
local L = ns.L

local ipairs, tostring, select, floor, min, max, concat, sort = ipairs, tostring, select, floor, min, max, table.concat, table.sort

local GROUPS = {{'pays', 'ADVICE_PAYS'}, {'own', 'EA_G_OWN'}, {'rare', 'ADVICE_UNSOLD'}, {'loses', 'ADVICE_LOSES'}, {'few', 'EA_G_FEW'}}
-- the share of a day's sales that is made for a day (NyoTrades': the trust holds a lot's size against the same)
local DAY_SHARE = nt.DEAL_RULES.made_share
-- days of sales on offer over which only a small lot is made, and the share of a day's sales that is
local SMALL_LOT_DAYS, SMALL_LOT = 2, .1
-- days of sales on offer over which it is one making at most, and never the suggestion
local MUCH_DAYS = 7
-- percent of what the count brings after the cut that its profit is at least, to be the suggestion
local LEAST_MARGIN = 15
-- the share of what the materials cost bought from which on making them oneself is worth a word
local LEAST_ADDED = .1

local function group_of(row)
    local kind = row.kind
    if kind == 'noprice' or kind == 'unsold' and row.craft.sold == nil then
        return 'few'
    elseif kind == 'pays' then
        return row.buys and 'pays' or 'own'
    end
    return kind == 'unsold' and 'rare' or 'loses'
end

-- what the materials of n makings cost, all bought at once, after those of so many others (nil: none); nil without
-- a price for each. (What there is to buy of each is looked up once a row)
local function buying(row, n, after)
    if not row.materials then
        return nil
    end
    local cost = 0
    row.offers = row.offers or {}
    for i, material in ipairs(row.materials) do
        if material.unsold then
            return nil
        end
        row.offers[i] = row.offers[i] or ns.material_offer(material)
        cost = cost + nt.chain_buying(row.offers[i], n * material[2], (after or 0) * material[2])
    end
    return cost
end

-- What n makings of a row take and leave: the materials' cost, the profit; nil, nil without a price for all
function ns.earn_figures(row, n)
    local craft, judge = row.craft, row.judge
    if row.kind == 'noprice' then
        return nil, nil
    elseif row.held then
        return n * (judge.brings - judge.gap), n * judge.gap
    end
    local cost = buying(row, n)
    if not cost then
        return nil, nil
    end
    cost = floor(cost + .5)
    return cost, n * craft.brings - cost
end

-- The most of n makings whose materials are all held or listed and of which the last still gains; 0, and whether
-- the materials are what one lacks. How many the materials are there for is reckoned once. Up the listings each
-- making costs as much as the one before or more: so the last is tried first, then the border is searched by
-- halving: 1 + log2(n) tries at most (15 for 10000 makings), each the price of one making after the others
local function payable(row, n, count)
    -- (their offers looked up; one without a price: none to make)
    if not buying(row, 1) then
        return 0
    end
    for i, material in ipairs(row.materials) do
        local bags, bank = count(material[1])
        local want = n * material[2] - bags - bank
        if want > 0 then
            local _, short = nt.chain_buying(row.offers[i], want, 0)
            if short > 0 then
                n = min(n, floor((n * material[2] - short) / material[2]))
            end
        end
    end
    if n < 1 then
        return 0, true
    end
    local function pays(k)
        return row.craft.brings - buying(row, 1, k - 1) > 0
    end
    if pays(n) then
        return n
    end
    local low, high = 0, n
    while high - low > 1 do
        local middle = floor((low + high) / 2)
        if pays(middle) then
            low = middle
        else
            high = middle
        end
    end
    return low
end

-- the days of sales all units listed of a product last: by a reading of it, else by the prices' data; nil: not known
local function offer_days(craft)
    if not craft.sold or craft.sold <= 0 then
        return nil
    end
    local reading, e = nt.live and nt.live(craft.item_key), nt.price and nt.price(craft.item_key)
    local units = reading and reading.units or e and e.units
    -- (a scan broken off has not seen every listing: at least so many)
    if reading and reading.partial and e and e.units then
        units = max(units, e.units)
    end
    return units and units / craft.sold
end

-- the share of a day's sales that is made of a row
local function share_of(row)
    return (row.days or 0) > SMALL_LOT_DAYS and SMALL_LOT or DAY_SHARE
end

-- how many makings are for a day, and why none
local function count_of(row, count)
    local craft, days = row.craft, row.days or 0
    local sold, yield = craft.sold or 0, max(craft.yield or 1, .01)
    if sold <= 0 or row.group == 'loses' or row.group == 'few' then
        return 0
    end
    local bags, bank = count(craft.item)
    local own = bags + bank
    for _, up in ipairs(row.listed or {}) do
        own = own + (up[2] or 0)
    end
    -- (a hair more, for the division's rounding)
    local n = max(0, floor((max(sold * share_of(row), yield) - own) / yield + 1e-6))
    if n == 0 then
        -- (no material for one either: that is said first)
        return 0, row.buys and select(2, payable(row, 1, count)) and 'EA_N_SCARCE' or 'EA_N_STOCK'
    end
    if row.group == 'rare' or row.cooldown or days > MUCH_DAYS then
        n = 1
    end
    if not row.buys then
        n = min(n, row.all)
        if n == 0 then
            return 0, 'EA_N_MISSING'
        end
        return n
    end
    local scarce
    n, scarce = payable(row, n, count)
    return n, scarce and 'EA_N_SCARCE' or nil
end

-- one recipe's row, nil for one left out
local function row_of(entry, count, book)
    local recipe, craft = entry.recipe, entry.craft
    local judge = recipe.learned and craft and craft.item and nt.craft_judge(craft, count)
    if not judge then
        return nil
    end
    local _, bound, unknown = ns.item_facts(craft.item)
    if bound then
        return nil
    end
    book.owed = book.owed or unknown
    -- (the counts of this drawing, as "Craft" judges by: List.lua's rows may hold an older judgement)
    local row = {entry = entry, recipe = recipe, craft = craft, judge = judge, kind = ns.recipe_verdict(judge, recipe), buys = (craft.plain_profit or 0) > 0,
        all = entry.all or craft.can_all or 0}
    row.group = group_of(row)
    local _, materials = ns.making(recipe, craft)
    row.materials = materials
    if row.group == 'loses' then
        row.held = judge.held > 0
    else
        row.held = not row.buys and row.all > 0
    end
    if row.kind == 'pays' or row.kind == 'unsold' then
        row.cooldown = ns.has_cooldown(recipe.id)
        local left = row.cooldown and ns.cooldown_left(recipe.id)
        if left then
            row.cooling = true
            book.till = min(book.till or left, left)
        end
        row.listed = nt.own_listed and nt.own_listed(craft.item_key)
        row.days = offer_days(craft)
    end
    row.count, row.note = count_of(row, count)
    -- (of the count; with none to make, of a single making)
    local makings = max(1, row.count)
    local _, profit = ns.earn_figures(row, makings)
    row.piece = profit and profit / (makings * max(craft.yield or 1, .01))
    row.total = row.count > 0 and profit or nil
    if row.count > 0 and (row.group == 'pays' or row.group == 'own') and craft.sell and nt.lot_trust then
        row.trust, row.verdict = nt.lot_trust(craft.item_key, craft.item, craft.sell, max(1, floor(row.count * craft.yield + .5)))
    end
    -- (what making the materials oneself saves of buying them, of the count)
    local saved = (row.group == 'pays' or row.group == 'own' and row.count == 0) and craft.plain_cost and craft.cost and craft.plain_cost - craft.cost or 0
    row.added = saved > 0 and saved >= LEAST_ADDED * craft.plain_cost and saved * max(1, row.count) or nil
    -- (one making alone gives more than is counted for a day; a single piece never does)
    row.over = (row.group == 'pays' or row.group == 'own') and craft.yield > max(1, craft.sold * share_of(row)) or nil
    -- (what keeps a row that pays from being the suggestion, the first of them its note)
    local gate = (row.days or 0) > MUCH_DAYS and 'EA_N_OFFER' or craft.falling and 'EA_N_FALLING'
        or profit and craft.brings and profit * 100 < LEAST_MARGIN * makings * craft.brings and 'EA_N_THIN' or nil
    row.last = row.count == 0 or gate ~= nil or row.verdict == 'skip' or row.cooling or row.over or unknown or ns.skill_failed(craft.item) or (row.total or 0) <= 0
    if row.group == 'loses' or row.group == 'few' then
        -- (a group of several verdicts: each one's own word)
        row.note = ns.verdict_word(row.kind)
    else
        local note = row.note or gate or row.cooling and 'EA_N_COOLING' or row.verdict == 'skip' and 'EA_N_RISKY' or row.cooldown and 'EA_N_COOLDOWN'
        row.note = note and L[note] or nil
    end
    return row
end

local function before(a, b)
    if (a.last or false) ~= (b.last or false) then
        return not a.last
    end
    local x, y = a.piece or -1e12, b.piece or -1e12
    if x ~= y then
        return x > y
    end
    x, y = a.total or -1e12, b.total or -1e12
    if x ~= y then
        return x > y
    end
    return a.recipe.name < b.recipe.name
end

-- whether NyoTrades has not read the profession yet: a learned recipe makes an item, but there is no row of any
local function unread()
    for _, entry in ipairs(ns.rows()) do
        if entry.recipe.learned and not entry.craft and ns.materials(entry.recipe.id).item then
            return true
        end
    end
    return false
end

-- The page's figures: {lines (the list's rows in order: {head} or a recipe's), of (the recipes' by ID), best (the
-- one suggested, nil: none), state (nil: there are rows; 'no_data': no AH prices; 'wait': not read yet; 'empty':
-- nothing the profession makes can be sold)}. A new table each time it is worked out
local kept, kept_key, kept_rows
function ns.earn_book()
    local rows, made = ns.rows(), nt.prices_made and nt.prices_made()
    local key = concat({tostring(made), tostring(nt.live_version and nt.live_version()), tostring(nt.auctions_version and nt.auctions_version()),
        ns.crafts_figure(nt.crafts and nt.crafts(true) or {}), ns.skill_stamp()}, '|')
    if kept and kept_key == key and kept_rows == rows and not (kept.owed and kept.turn ~= ns.draw_turn) and not (kept.till and GetTime() >= kept.till) then
        return kept
    end
    local book = {lines = {}, of = {}, turn = ns.draw_turn}
    kept, kept_key, kept_rows = book, key, rows
    if not made then
        book.state = 'no_data'
        return book
    end
    local count, by = ns.counter(), {}
    for _, entry in ipairs(rows) do
        local row = row_of(entry, count, book)
        if row then
            by[row.group] = by[row.group] or {}
            by[row.group][#by[row.group] + 1] = row
            book.of[row.recipe.id] = row
        end
    end
    book.till = book.till and GetTime() + book.till
    for _, group in ipairs(GROUPS) do
        local list = by[group[1]]
        if list then
            sort(list, before)
            book.lines[#book.lines + 1] = {head = L[group[2]] .. ' (' .. #list .. ')'}
            for _, row in ipairs(list) do
                book.lines[#book.lines + 1] = row
            end
            if not book.best and (group[1] == 'pays' or group[1] == 'own') and not list[1].last then
                book.best = list[1]
            end
        end
    end
    if #book.lines == 0 then
        book.state = unread() and 'wait' or 'empty'
    end
    return book
end

-- whether a cooldown the figures were worked out by is over since (Frame.lua: looked at once a second)
function ns.earn_due()
    return kept ~= nil and kept.till ~= nil and GetTime() >= kept.till
end

-- What the player made of the product and sold, in NyoTrades' words, without the last of them (what the materials
-- would have brought); nil where nothing made of it was seen sold
local function experience(item)
    local said = nt.results_made_words and nt.results_made_words(item)
    local lead = said and nt.L.RS_MADE_WORTH:match('^(.-)%%s')
    local at = lead and lead ~= '' and said:find(lead, 1, true)
    return at and at > 1 and said:sub(1, at - 1):gsub('%s+$', '') or said
end

-- The sentences of a row that do not hang on the gold, in their order
function ns.earn_said(row)
    local out, sold = {}, row.craft.sold
    if row.group == 'pays' or row.group == 'own' then
        out[1] = row.over and L.EA_S_LOT:format(floor(row.craft.yield + .5)) or (row.days or 0) > SMALL_LOT_DAYS and L.EA_S_OFFER:format(floor(row.days + .5)) or L.EA_S_SOLD:format(nt.sold_text(sold))
    elseif row.group == 'rare' then
        out[1] = sold > 0 and L.EA_S_RARE or L.ADVICE_S_SALES_NONE
    elseif row.kind == 'unsold' then
        out[1] = L.ADVICE_S_SALES_FEW
    else
        -- (as "Craft" begins)
        local _, said = ns.advice_words(row.craft, row.judge, row.recipe)
        out[1] = said[1]
    end
    out[2] = experience(row.craft.item)
    return out
end
