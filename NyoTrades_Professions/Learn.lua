-- "Learn", the page of the recipes not learned: the three columns with their list in the place of the learned
-- ones' (state.unlearned; Groups.lua lists it, Frame.lua draws the rows), a recommendation over its rows.
--   groups    what keeps a recipe from being learned, the first that fits (ns.learn_book):
--               now      it can be: a trainer who listed it, or an item that teaches it whose skill is reached,
--                        in the bags, at the auction house at a price not only asked or at a vendor; the cheapest first
--               later    the skill it asks is known and not reached, or the level or an ability is missing
--               none     its item is known and its skill reached, but nobody offers it at such a price
--               missing  where it comes from, or the skill it asks, is not known
--   price     and way: ns.learning's (Skill.lua), so that "Skill up" and this page never differ. Only where that
--             finds no way is said here why
--   advice    one recommendation (ns.learn_advice), the first that fits: what the way of "Skill up" learns and
--             can be learned now, with what it saves (the way worked out once more without it, for MOST_WAYS
--             of them; the next is named without an amount); what it learns later, by the same measure;
--             without any of these a recipe that earns gold (NyoTrades' own verdict:
--             ns.craft_verdict, its sales: row.sells, row.sold, OWN_SHARE of them) and is repaid within
--             MOST_DAYS; else that none is worth it, or that
--             there is too little data
--   kept      both till something they come from changes; a drawing, a scroll step and a key in the search box
--             work nothing out. Nothing of it is saved. The gold is read as the sentence is drawn
local _, ns = ...
-- (WoW Forever's window alone: on another game this file leaves at once, should a client load it despite
-- its .toc line; Retail\Probe.lua counts such loads)
if not (ns.nt and ns.nt.game and ns.nt.game.id == 'forever') then
    ns.forever_loaded = (ns.forever_loaded or 0) + 1
    return
end
local nt = ns.nt
local L = ns.L
local state = ns.state

local ipairs, tostring, format, min, max, ceil, concat = ipairs, tostring, format, min, max, ceil, table.concat

local dash = nt.window_dash
local text, fill = dash.text, dash.fill
local GRAY = dash.GRAY

-- the groups in their order: their fold's key, their name
local GROUPS = {{'now', 'learn_now', 'LE_NOW'}, {'later', 'learn_later', 'LE_LATER'}, {'none', 'learn_none', 'LE_NONE'}, {'missing', 'learn_missing', 'LE_MISSING'}}
-- the days within which a recipe that earns gold has to earn its price back
local MOST_DAYS = 7
-- the share of the market's sales a day counted as the player's own there (an estimate: NyoTrades' rule for
-- crafts has no such figure, its sells_ok is only the least sales a day); "Earn" has its own (Earn.lua, DAY_SHARE)
local OWN_SHARE = .5
-- how many more ways one working out of the recommendation may take (ns.skill_path); the share of the way's cost
-- from which on a saving counts
local MOST_WAYS, LEAST_SAVED = 3, .01
-- the recommendation's lines, the room at its sides; how much of its lines words fill before they wrap
-- (an estimate)
local LINES, SIDE, FILLED = 3, 6, .9
local SOURCE = {trainer = 'LE_TRAINER', ah = 'LE_AH', vendor = 'LE_VENDOR', bags = 'LE_BAGS'}

-- (teaching items the game has not told of yet, so not whether one binds; how often one came. One it cannot
-- load is not waited for again: ns.skill_failed)
local waiting, arrived = {}, 0
function ns.learn_news(id, success)
    if success and waiting[id] then
        waiting, arrived = {}, arrived + 1
    end
end

-- what the items that teach one without a way have: the lowest skill they ask, and the price's cell: one only
-- asked (grey), else that none is offered or that it binds
local function offers(fact)
    local rank, asked_price, bound
    for _, item in ipairs(fact and fact.items or {}) do
        local asked = fact.item_skill[item]
        rank = asked and min(rank or asked, asked) or rank
        local price, _, binds = ns.teaching_price(item)
        asked_price, bound = price and min(asked_price or price, price) or asked_price, bound or binds
    end
    return rank, asked_price, asked_price and nt.money(asked_price) or bound and L.LE_BOUND or L.SK_NO_OFFER
end

-- what a recipe only a trainer has still needs, as its cell: the skill, else the level, else the ability
local function lacks(trained)
    return not trained.skilled and format(L.U_FROM, trained.rank) or not trained.grown and format(L.U_LEVEL, trained.level) or L.LE_ABILITY
end

-- one recipe's: {group, rank, cost, learn (ns.learning's), fact (what a trainer says), source, price (its
-- cells), last (true: after those that wait for skill, an ability alone is missing)}
local function told(recipe, trained, skill)
    local tables = ns.recipe_fact(recipe.id)
    for _, item in ipairs(tables and tables.items or {}) do
        if not ns.skill_failed(item) and not nt.item_info(tostring(item)) then
            waiting[item] = true
        end
    end
    local learn = ns.learning(tables or {items = {}}, trained)
    local function reached(rank)
        return skill ~= nil and rank <= skill
    end
    local one = {learn = learn, fact = trained, source = '', price = ''}
    if learn then
        one.rank, one.cost = learn.from, learn.cost
        -- (the cheapest way decides, as on "Skill up": a cheaper trainer from a higher skill means "later",
        -- though a dearer item at the auction house would teach it now)
        one.group = reached(learn.from) and 'now' or 'later'
        one.source = one.group == 'now' and L[SOURCE[learn.how]] or GRAY .. format(L.U_FROM, learn.from) .. '|r'
        one.price = learn.how ~= 'bags' and nt.money(learn.cost) or ''
    elseif trained then
        one.rank, one.cost = trained.rank, trained.cost > 0 and trained.cost or nil
        one.group = trained.now and 'now' or 'later'
        one.source = trained.now and L.LE_TRAINER or GRAY .. lacks(trained) .. '|r'
        one.last = trained.skilled and trained.grown and trained.extra
        -- (a price not known: said where it could be learned now; without a cost it is the last of them)
        one.price = one.cost and nt.money(one.cost) or trained.now and GRAY .. L.LE_UNKNOWN .. '|r' or ''
    else
        local asked, price, words = offers(tables)
        one.rank = asked or tables and tables.learn
        if one.rank and not reached(one.rank) then
            one.group, one.source = 'later', GRAY .. format(L.U_FROM, one.rank) .. '|r'
            one.price = price and GRAY .. words .. '|r' or ''
        elseif asked then
            one.group, one.price = 'none', GRAY .. words .. '|r'
            one.source = words ~= L.LE_BOUND and GRAY .. L.LE_AH .. '|r' or ''
        else
            one.group = 'missing'
        end
    end
    return one
end

-- All those of the profession shown: {of = {[recipe ID] = as above}, turn (which working out this is), any
-- (there is one not learned), priced (one's price is known), visit (no trainer of it has told anything)}. Kept
-- till the recipes, the prices, the skill or level, what the trainers say or the recipes in the bags change
local book, book_key, book_recipes, turns = nil, nil, nil, 0
function ns.learn_book()
    local recipes = ns.recipes()
    local key = concat({tostring(ns.open_line()), tostring(nt.prices_made and nt.prices_made()), tostring(nt.live_version and nt.live_version()), ns.trainer_stamp(),
        ns.owned_words(recipes), arrived, tostring(nt.vendor_version and nt.vendor_version())}, '|')
    if book and book_key == key and book_recipes == recipes then
        return book
    end
    turns, waiting = turns + 1, {}
    local find, known = ns.trainer_finder()
    local skill = ns.profession().level
    book, book_key, book_recipes = {of = {}, turn = turns, visit = not known}, key, recipes
    for _, recipe in ipairs(recipes) do
        if not recipe.learned then
            local one = told(recipe, find(recipe), skill)
            book.of[recipe.id], book.any, book.priced = one, true, book.priced or one.cost ~= nil
        end
    end
    return book
end

-- The list's groups: {{key (its fold's), name (with how many), entries}}, those without an entry left out;
-- and the order within them. entries: the rows that pass the search and the slot, each given .offer (the book's
-- of its recipe) and .learn (what a trainer says: its name's color)
function ns.learn_groups(entries)
    local by, out, of = {}, {}, ns.learn_book().of
    for _, entry in ipairs(entries) do
        local one = of[entry.recipe.id]
        entry.offer, entry.learn = one, one.fact
        by[one.group] = by[one.group] or {}
        by[one.group][#by[one.group] + 1] = entry
    end
    for _, group in ipairs(GROUPS) do
        local rows = by[group[1]]
        if rows then
            out[#out + 1] = {key = group[2], name = L[group[3]] .. ' (' .. #rows .. ')', entries = rows}
        end
    end
    return out
end
function ns.learn_order(a, b)
    local x, y = a.offer, b.offer
    if (x.last or false) ~= (y.last or false) then
        return not x.last
    end
    local field = x.group == 'now' and 'cost' or 'rank'
    local m, n = x[field] or 1e12, y[field] or 1e12
    if m ~= n and x.group ~= 'missing' then
        return m < n
    end
    return a.recipe.name < b.recipe.name
end

-- whether the way saves by a recipe it learns, and how much by the totals the pages show (nil: nothing there, the
-- sale of the other way is what is not sure); or nil and where it would end without; nil for less than
-- LEAST_SAVED of what the way costs (each of the two ways may be a little off the cheapest)
local function saves(plan, step)
    local others = {}
    for _, one in ipairs(plan.candidates) do
        if one ~= step.one then
            others[#others + 1] = one
        end
    end
    -- (by the same weights and the player's own choices, but for this recipe's; decided by the totals as the choice
    -- counts the sales: Skill.lua, trust)
    local without = ns.skill_path({skill = plan.level, most = plan.most, candidates = others, own = plan.own})
    if without.reach < plan.reach then
        return nil, nil, without.reach
    elseif without.judged - plan.judged < max(1, LEAST_SAVED * math.abs(plan.judged)) then
        return nil
    end
    local saved = without.total - plan.total
    return true, saved >= 1 and saved or nil
end

-- the recipe that earns its price back soonest: {kind = 'gold', recipe, learn, makings, gain (a making's)}, nil for none. A
-- making's gain is the lower of the judgement's (with what is held) and the row's profit (all bought)
local function earner(kept)
    local best
    for _, entry in ipairs(ns.rows()) do
        local one = kept.of[entry.recipe.id]
        local craft, judge = entry.craft, entry.judge
        if one and one.learn and one.group == 'now' and judge and craft.sells and (craft.sold or 0) > 0 and (craft.profit or 0) > 0
            and nt.craft_verdict(judge, false) == 'pays' and not ns.has_cooldown(entry.recipe.id) then
            local gain = min(judge.gap, craft.profit)
            local makings = max(1, ceil(one.cost / gain))
            local days = makings * craft.yield / (craft.sold * OWN_SHARE)
            if days <= MOST_DAYS and (not best or days < best.days or days == best.days and one.cost < best.learn.cost) then
                best = {kind = 'gold', recipe = entry.recipe, learn = one.learn, makings = makings, gain = gain, days = days}
            end
        end
    end
    return best
end

-- (what the way says: the first it learns now that saves, else the first it learns later that does; none within
-- MOST_WAYS: the first not looked at, as the way learns only what repays its price; nil for none at all)
local function for_skill(plan, kept)
    if plan.state == 'wait' or not kept.any then
        return {}
    elseif not (nt.prices_made and nt.prices_made()) or not kept.priced then
        return {kind = 'few', visit = kept.visit}
    end
    local ways = 0
    for _, later in ipairs({false, true}) do
        for _, step in ipairs(plan.steps) do
            local learn = step.learn
            if learn and (learn.from > plan.level) == later then
                if ways == MOST_WAYS then
                    return {kind = later and 'later' or 'part', recipe = step.one.recipe, learn = learn, reach = plan.reach}
                end
                ways = ways + 1
                local worth, saved, ends = saves(plan, step)
                if worth or ends then
                    return {kind = later and 'later' or ends and 'needed' or saved and 'saves' or 'part', recipe = step.one.recipe, learn = learn, saved = saved, reach = ends or plan.reach}
                end
            end
        end
    end
end

-- The recommendation, kept: {kind ('saves', 'needed', 'part', 'later', 'gold', 'nothing', 'few'; nil: nothing to
-- say, or the game still owes what it takes), recipe, learn, saved, reach, makings, gain, left_out, visit}. The bags
-- moving works out anew only what earns gold
local skilling, of_plan, of_book, earning, of_rows
function ns.learn_advice()
    local plan, kept, rows = ns.skill_plan(), ns.learn_book(), ns.rows()
    if of_plan ~= plan or of_book ~= kept then
        skilling, of_plan, of_book, of_rows = for_skill(plan, kept), plan, kept, nil
    end
    if skilling then
        return skilling
    elseif of_rows ~= rows then
        earning, of_rows = earner(kept) or {kind = 'nothing', left_out = plan.left_out, visit = plan.visit}, rows
    end
    return earning
end

-- and as words: the sentence, then what else has room (fits: whether words have)
function ns.learn_words(one, fits)
    local learn, tails = one.learn, {}
    local name = one.recipe and one.recipe.name
    local price = learn and (learn.how == 'bags' and L.LE_IN_BAGS or nt.money(learn.cost))
    local said
    if one.kind == 'saves' then
        said = format(L.LE_S_SAVES, name, price, one.reach, nt.money(one.saved))
    elseif one.kind == 'needed' then
        said = format(L.LE_S_NEEDED, name, price, one.reach)
    elseif one.kind == 'part' then
        said = format(L.LE_S_PART, name, price, one.reach)
    elseif one.kind == 'later' then
        return format(L.LE_S_LATER, name, learn.from)
    elseif one.kind == 'gold' then
        said = learn.cost == 0 and format(L.LE_S_GOLD_FREE, name, price, nt.money(one.gain))
            or one.makings == 1 and format(L.LE_S_GOLD_ONE, name, price) or format(L.LE_S_GOLD, name, price, one.makings)
    elseif one.kind == 'nothing' then
        said = L.LE_S_NOTHING
        if one.left_out > 0 then
            tails[1] = one.left_out == 1 and L.SK_LEFT_OUT_ONE or format(L.SK_LEFT_OUT, one.left_out)
            tails[2] = one.visit and L.SK_VISIT or nil
        end
    elseif one.kind == 'few' then
        said, tails[1] = L.LE_S_FEW, one.visit and L.SK_VISIT or nil
    else
        return ''
    end
    local short = learn and learn.cost - (GetMoney and GetMoney() or learn.cost) or 0
    if short > 0 then
        tails[1] = format(L.LE_S_SHORT, nt.money(short))
    end
    for _, tail in ipairs(tails) do
        if not fits(said .. ' ' .. tail) then
            break
        end
        said = said .. ' ' .. tail
    end
    return said
end

-- The recommendation's part over the rows, built with the list (Frame.lua, build_list): a click shows its
-- recipe, hovered it has the tooltip of the item that teaches it, else of what it makes
function ns.build_learn(frame, left, top, width, tall)
    local box = CreateFrame('Button', nil, frame.body)
    box:SetSize(width, tall)
    box:SetPoint('TOPLEFT', left, -top)
    local ground = fill(box, 1, .82, 0, .06)
    ground:SetAllPoints()
    box.words = text(box, 'GameFontHighlightSmall')
    box.words:SetPoint('LEFT', SIDE, 0)
    box.words:SetWidth(width - 2 * SIDE)
    box.words:SetWordWrap(true)
    box.words:SetMaxLines(LINES)
    box.fits = ns.text_fits(box, 'GameFontHighlightSmall', LINES * FILLED * (width - 2 * SIDE))
    box:SetScript('OnClick', function(self)
        if self.recipe then
            ns.to_recipe(self.recipe)
        end
    end)
    ns.item_hover(box, 'line')
    box:Hide()
    frame.advice = box
end
function ns.draw_learn(frame)
    local box = frame.advice
    box:SetShown(state.unlearned == true)
    if not state.unlearned then
        return
    end
    local one = ns.learn_advice()
    box.recipe = one.recipe and one.recipe.id or nil
    box.words:SetText(ns.learn_words(one, box.fits))
    ns.hover_item(box, one.learn and one.learn.item or one.recipe and ns.materials(one.recipe.id).item)
end
