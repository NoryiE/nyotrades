-- Buy verdicts: what the addon told the player to buy (a deal of the mass goods or of gear, a lot of the
-- shopping plan, a snipe hit) against what came of it. No window here: the companion's page says it
-- (Window\AdvisorTab.lua), and the side of a lot on the Results tab says what it was bought as.
--
-- A purchase counts where the journal says where it came from (its "b" line's o, Journal.lua) and the
-- Results tab's lot of it carries a promise (the price for one after the cut: Results.lua's lot.promised,
-- from the line's d or the ledger's "p" line). A line written before o came that has what a deal said
-- (d, t, v) counts as a deal of unknown kind, with the deals; others cannot be told and are left out. A
-- vendor's deal (o=vendor) is not judged: its units go to a vendor, and the ledger sees no such sale.
-- The lots are the Results tab's own (ns.results_lots_now): the same matching of sales to purchases,
-- nothing matched again here. Its window: SETTLE_DAYS, for a gear deal the wait it named (the line's y)
-- where that is longer. A purchase is
--   out      not judged: used in a making, marked done, gone from the bags without a sale (its lot's
--            state; Results.lua), or never posted through NyoTrades and nothing of it sold when its window
--            ended (kept, used: not the advice's miss)
--   unsure   its lot's match is uncertain (Results.lua's "?": own goods, several characters, the bags'
--            stock, a sale before the purchase): not judged, as the Results tab leaves it out of its win rate
--   reached  all its units sold within its window, and what they brought after the cut is REACHED percent
--            or more of its units times the promised price after the cut
--   late     all sold at that, the last of them after its window: not reached, told apart
--   missed   all sold, under that
--   open     not all sold, its window not over
--   lying    not all sold when its window was over, posted at least once: not reached, told apart
-- (the companion's rule, fetcher/learn.py: sold within its 3 days, reached at 90 %)
-- Settled are reached, late, missed and lying. Sums by where it came from, by trust kind (good, maybe),
-- by each risk word it carried, by its price level's kind then, and by item (the settled and open; the
-- unsure and those not judged in the sums by where they came from only). Shares are said from LEAST
-- settled purchases on. Where it was wrong: an item with ITEM_LEAST or more not reached, and a group of
-- purchases (a risk word, a level kind, a trust kind) that reached a share GAP points or more under the
-- others', with LEAST settled on each side; a falling level is one group, by the level's kind or the risk
-- words 'falling' and 'level'. MOST_EACH lines of each kind, MOST_WRONG in all (a kind's free places go
-- to the other); the same words are said once.
-- Kept until the lots' state moves (the ledger, the journal, a lot marked done, the bags' look once a
-- minute: Results.lua); nothing per frame.
local _, ns = ...
local L = ns.L

local floor, min, max, ipairs, pairs, sort, type, format, gmatch, concat = floor, min, max, ipairs, pairs, sort, type, format, gmatch, table.concat

local DAY = 86400
local SETTLE_DAYS, REACHED = 3, 90
local LEAST, GAP, ITEM_LEAST, MOST_WRONG, MOST_EACH = 5, 20, 2, 4, 2
-- where a purchase came from, in the order the page says them; those judged; those said beside a lot
local FROMS = {'deal', 'gear', 'plan', 'snipe'}
local KNOWN_FROM = {deal = true, gear = true, plan = true, snipe = true}
local SAID_FROM = {deal = true, gear = true, plan = true, snipe = true, vendor = true}
local LEVEL_KINDS = {falling = true, rising = true, lower = true, higher = true, dip = true, jump = true, steady = true, swings = true}
local TRUSTS = {'good', 'maybe'}
-- the states of a lot that leave a purchase out (Results.lua's: done, no longer in the bags, probably crafted with)
local LEFT_OUT = {done = true, gone = true, crafted = true}
-- the risk words that say the falling level (as its kind does)
local FALLING_WORDS = {falling = true, level = true}

-- a text with a count: its "_ONE" form for one, where it has one
local function pick(key, n)
    return n == 1 and L[key .. '_ONE'] ~= key .. '_ONE' and L[key .. '_ONE'] or L[key]
end

local function new_sum()
    return {n = 0, open = 0, reached = 0, late = 0, missed = 0, lying = 0, out = 0, unsure = 0, settled = 0, got = 0, said = 0, under_got = 0, under_said = 0}
end

local SOLD = {reached = true, late = true, missed = true}
local SETTLED = {reached = true, late = true, missed = true, lying = true}
local function add(sum, state, lot)
    sum.n = sum.n + 1
    sum[state] = sum[state] + 1
    if SOLD[state] then
        local said = lot.units * lot.promised
        sum.got, sum.said = sum.got + lot.got, sum.said + said
        if state == 'missed' then
            sum.under_got, sum.under_said = sum.under_got + lot.got, sum.under_said + said
        end
    end
    if SETTLED[state] then
        sum.settled = sum.settled + 1
    end
end

-- where a counted purchase came from: the journal's o; a deal's line from before it: 'deal'; nil: not counted
local function from_of(lot)
    if KNOWN_FROM[lot.from or ''] then
        return lot.from
    end
    return not lot.from and lot.dealt and 'deal' or nil
end

-- a lot's window in seconds: SETTLE_DAYS, a gear deal's named wait where longer
local function window_of(lot)
    local wait = lot.from == 'gear' and type(lot.wait) == 'number' and lot.wait or 0
    return max(SETTLE_DAYS, wait) * DAY
end

-- a lot's verdict now (see the top)
local function state_of(lot, now)
    local window = window_of(lot)
    if lot.used > 0 or LEFT_OUT[lot.state] then
        return 'out'
    elseif lot.uncertain then
        return 'unsure'
    elseif lot.left == 0 then
        if lot.got * 100 < REACHED * lot.units * lot.promised then
            return 'missed'
        end
        return lot.last - lot.at <= window and 'reached' or 'late'
    elseif now - lot.at < window then
        return 'open'
    elseif not lot.listed and lot.sold == 0 then
        return 'out'
    end
    return 'lying'
end

-- the risk words of a lot, as a list (the journal's r: words by commas)
local function risks_of(lot)
    local list = {}
    for word in gmatch(type(lot.risks) == 'string' and lot.risks or '', '%a+') do
        list[#list + 1] = word
    end
    return list
end

-- a risk word as the deals say it (a word without a text of its own as it is)
local function risk_word(word)
    local key = 'RISK_' .. word:upper()
    return L[key] ~= key and L[key] or word
end

-- the groups a purchase is in, by their key, with their words: its risk words, its level kind, its
-- trust kind; a falling level once, however it is said
local function groups_of(lot)
    local list, fall = {}, lot.level == 'falling'
    for _, word in ipairs(risks_of(lot)) do
        if FALLING_WORDS[word] then
            fall = true
        else
            list['risk:' .. word] = risk_word(word)
        end
    end
    if LEVEL_KINDS[lot.level or ''] and lot.level ~= 'falling' then
        list['level:' .. lot.level] = L['VD_LEVEL_' .. lot.level:upper()]
    end
    if fall then
        list.falling = L.VD_LEVEL_FALLING
    end
    if lot.verdict == 'good' or lot.verdict == 'maybe' then
        list['trust:' .. lot.verdict] = format(L.VD_TRUST, L[lot.verdict == 'good' and 'TRUST_GOOD' or 'TRUST_MAYBE'])
    end
    return list
end

-- The verdicts on the purchases now: {all, by_from, by_trust, by_risk, by_level, by_group (each [kind] =
-- a sum; by_group's with its words), by_item ([item ID] = a sum and its name), purchases ({lot, from,
-- state}, oldest first)}. A sum: {n (purchases counted), open, reached, late, missed, lying, out, unsure,
-- settled, got and said (copper after the cut, of those all sold: what they brought and what was promised
-- for them), under_got and under_said (the same of the missed alone)}. The unsure and those not judged
-- are in all and by_from only.
local kept, kept_key
function ns.verdicts()
    local lots, key = ns.results_lots_now()
    if kept and kept_key == key then
        return kept
    end
    local now = ns.now()
    local v = {all = new_sum(), by_from = {}, by_trust = {}, by_risk = {}, by_level = {}, by_group = {}, by_item = {}, purchases = {}}
    local function into(list, kind, state, lot)
        list[kind] = list[kind] or new_sum()
        add(list[kind], state, lot)
        return list[kind]
    end
    for _, lot in ipairs(lots) do
        local from = not lot.made and lot.promised and from_of(lot)
        if from then
            local state = state_of(lot, now)
            v.purchases[#v.purchases + 1] = {lot = lot, from = from, state = state}
            add(v.all, state, lot)
            into(v.by_from, from, state, lot)
            if state ~= 'out' and state ~= 'unsure' then
                if lot.verdict == 'good' or lot.verdict == 'maybe' then
                    into(v.by_trust, lot.verdict, state, lot)
                end
                local seen = {}
                for _, word in ipairs(risks_of(lot)) do
                    if not seen[word] then
                        seen[word] = true
                        into(v.by_risk, word, state, lot)
                    end
                end
                if LEVEL_KINDS[lot.level or ''] then
                    into(v.by_level, lot.level, state, lot)
                end
                for group, words in pairs(groups_of(lot)) do
                    into(v.by_group, group, state, lot).words = words
                end
                into(v.by_item, lot.id, state, lot).name = lot.name
            end
        end
    end
    kept, kept_key = v, key
    return v
end

-- a sum's line on the page: the share reached of the settled, those lying and sold late, what the sold
-- brought of what was promised, and those open, unsure and not judged; under LEAST settled only that
-- there are too few
local function from_line(label, s)
    local said
    if s.settled < LEAST then
        said = format(L.VD_FEW, label, s.settled, LEAST)
    else
        said = format(L.VD_LINE, label, s.reached, s.settled) .. (s.lying > 0 and format(pick('VD_LYING', s.lying), s.lying) or '')
            .. (s.late > 0 and format(L.VD_LATE, s.late) or '') .. (s.said > 0 and format(L.VD_MEAN, floor(s.got / s.said * 100 + .5)) or '')
    end
    return said .. (s.open > 0 and format(L.VD_OPEN, s.open) or '') .. (s.unsure > 0 and format(L.VD_UNSURE, s.unsure) or '')
        .. (s.out > 0 and format(L.VD_OUT, s.out) or '')
end

-- Where it was wrong, a line each (see the top): the items (the most not reached first), then the groups
-- that did clearly worse (the widest gap first); MOST_EACH of each kind, MOST_WRONG in all.
local function wrong_lines(v)
    local items, groups, lines = {}, {}, {}
    local function missing(s)
        return s.missed + s.lying + s.late
    end
    for _, s in pairs(v.by_item) do
        if missing(s) >= ITEM_LEAST then
            items[#items + 1] = s
        end
    end
    sort(items, function(a, b)
        if missing(a) ~= missing(b) then
            return missing(a) > missing(b)
        end
        return a.name < b.name
    end)
    local all = v.all
    for _, s in pairs(v.by_group) do
        local so, ro = all.settled - s.settled, all.reached - s.reached
        -- (its share GAP points or more under the others': rw / sw <= ro / so - GAP / 100, in whole numbers)
        if s.settled >= LEAST and so >= LEAST and 100 * s.reached * so <= (100 * ro - GAP * so) * s.settled then
            groups[#groups + 1] = {gap = ro / so - s.reached / s.settled, words = s.words, text = format(L.VD_WITH, s.words, s.reached, s.settled, ro, so)}
        end
    end
    sort(groups, function(a, b)
        if a.gap ~= b.gap then
            return a.gap > b.gap
        end
        return a.words < b.words
    end)
    -- (the same words once: the widest gap's)
    local said, kept_groups = {}, {}
    for _, g in ipairs(groups) do
        if not said[g.words] then
            said[g.words], kept_groups[#kept_groups + 1] = true, g
        end
    end
    local n_items = min(#items, max(MOST_EACH, MOST_WRONG - #kept_groups))
    local n_groups = min(#kept_groups, MOST_WRONG - n_items)
    for i = 1, n_items do
        local s = items[i]
        lines[#lines + 1] = format(L.VD_ITEM, s.name, s.reached, s.settled)
            .. (s.under_said > 0 and format(L.VD_UNDER, floor((1 - s.under_got / s.under_said) * 100 + .5)) or '')
            .. (s.lying > 0 and format(pick('VD_LYING', s.lying), s.lying) or '') .. (s.late > 0 and format(L.VD_LATE, s.late) or '')
    end
    for i = 1, n_groups do
        lines[#lines + 1] = kept_groups[i].text
    end
    return lines
end

-- The page's block (Window\AdvisorTab.lua): {{heading, words}}, the verdicts by where the purchases came
-- from, a line each, and where it was wrong when the data says anything of it.
function ns.verdict_words()
    local v = ns.verdicts()
    if v.all.n == 0 then
        return {{L.VD_TITLE, L.VD_NONE}}
    end
    local lines = {}
    for _, from in ipairs(FROMS) do
        local s = v.by_from[from]
        if s then
            lines[#lines + 1] = from_line(L['VD_FROM_' .. from:upper()], s)
        end
    end
    local block = {{L.VD_TITLE, concat(lines, '\n')}}
    local wrong = wrong_lines(v)
    if wrong[1] then
        block[2] = {L.VD_WRONG, concat(wrong, '\n')}
    end
    return block
end

-- What a lot was bought as and what stood against it then, in a line (Results.lua, beside a lot):
-- "snipe hit · then: level falling, sells rarely"; nil where the journal does not say where it came from.
function ns.verdict_lot_text(lot)
    if not (lot and SAID_FROM[lot.from or '']) then
        return nil
    end
    local stood = {}
    if LEVEL_KINDS[lot.level or ''] then
        stood[1] = L['VD_LEVEL_' .. lot.level:upper()]
    end
    for _, word in ipairs(risks_of(lot)) do
        -- (a level still falling said once: by the level's kind, where it is there)
        if not (word == 'level' and lot.level == 'falling') then
            stood[#stood + 1] = risk_word(word)
        end
    end
    return L['VD_AS_' .. lot.from:upper()] .. (stood[1] and format(L.VD_THEN, concat(stood, ', ')) or '')
end
