-- What the profession shown really brought: what was made and sold of its recipes in a period, and what a skill
-- point really cost. Figures alone, no frames (BalancePage.lua draws them).
--   recipes   NyoTrades' own reckoning of made goods (its Results tab: ns.results_period, made.by), summed up here
--             and nowhere reckoned again. A making is a recipe's by the recipe's ID, else by the item it makes; what
--             is no recipe of the profession is counted as others. All characters together: a sale names none
--   skill     from the skill noted with a making (NyoTrades' Made.lua), of this character alone: the points from
--             one noted making to the next, against the materials of the later one. A step with more points than
--             pieces of that later one got them elsewhere (mining, a quest) and is left out, as is one down. A
--             material that is itself a making counted here is not counted again. Said from LEAST_POINTS on
-- Kept till the ledger, the makings, the bags' look, the recipes or the period change; a drawing works nothing out.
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

local ipairs, pairs, tonumber, floor, max, sort = ipairs, pairs, tonumber, floor, max, table.sort

local LEAST_POINTS = 5
local DAY = 86400
local FIGURES = {'units', 'sold', 'cost', 'got', 'lost', 'profit', 'bare', 'left', 'left_cost'}

local function add(to, m)
    for _, name in ipairs(FIGURES) do
        to[name] = (to[name] or 0) + m[name]
    end
    -- (nil: a price not known)
    if to.priceless or not m.worth then
        to.priceless, to.worth = true, nil
    else
        to.worth = (to.worth or 0) + m.worth
    end
end

-- the profession's recipe that makes an item, for a making whose recipe is not one of them: {[item] = recipe}
local function by_item(by_id)
    local out = {}
    for _, craft in ipairs(nt.crafts and nt.crafts(true) or {}) do
        local recipe = by_id[craft.recipe]
        if recipe and craft.item then
            out[craft.item] = out[craft.item] or recipe
        end
    end
    return out
end

local function before(a, b)
    if a.profit ~= b.profit then
        return a.profit > b.profit
    elseif a.sold ~= b.sold then
        return a.sold > b.sold
    elseif a.units ~= b.units then
        return a.units > b.units
    elseif a.recipe.name ~= b.recipe.name then
        return a.recipe.name < b.recipe.name
    end
    return a.recipe.id < b.recipe.id
end

-- what the skill points of the period cost: {points, from, to, paid, usual (nil: a price not known), back (what
-- the pieces brought so far), each in copper a point, bare (true: some of the materials have no cost)}; nil
-- where too few were noted
local function skill_cost(days, recipe_of)
    local who = ((UnitName and UnitName('player') or '?') .. '-' .. (GetRealmName and GetRealmName() or '?')):gsub(';', ',')
    local since = days and nt.now() - days * DAY or 0
    local out, last = {points = 0, paid = 0, usual = 0, back = 0, bare = false}, nil
    local counted = {}
    -- (what a making took of makings counted already: its cost, and the units by item)
    local function twice(lot)
        local cost, units = 0, {}
        for _, input in ipairs(lot.inputs or {}) do
            if input.lot and counted[input.lot] then
                cost, units[input.lot.id] = cost + input.cost, (units[input.lot.id] or 0) + input.n
            end
        end
        return cost, units
    end
    for _, lot in ipairs((nt.results_lots_now())) do
        if lot.skill and lot.who == who and lot.at >= since and recipe_of(lot.recipe, lot.id) then
            local points = last and lot.skill - last.skill
            if points and points >= 0 and points <= lot.units then
                local cost, units = twice(lot)
                counted[lot] = true
                out.points, out.from, out.to = out.points + points, out.from or last.skill, lot.skill
                out.paid, out.back, out.bare = out.paid + lot.total - cost, out.back + lot.got, out.bare or lot.bare == true
                for _, reagent in ipairs(lot.reagents) do
                    local n = max(0, reagent.n - (units[reagent.id] or 0))
                    if n > 0 then
                        out.usual = out.usual and reagent.price and out.usual + n * reagent.price or nil
                    end
                end
            end
            last = lot
        end
    end
    if out.points < LEAST_POINTS then
        return nil
    end
    out.paid, out.back = floor(out.paid / out.points + .5), floor(out.back / out.points + .5)
    out.usual = out.usual and floor(out.usual / out.points + .5)
    return out
end

-- The page's figures: {rows ({recipe, item, units (made), sold, got, cost, lost, profit, bare, worth, left, left_cost,
-- note}, by profit; left and left_cost are what is held of all ever made, whatever the period), sum (the same over all
-- of them, and what is held of those without a row), most, worst (the rows that brought and lost most, nil: none
-- did), others (units made by other recipes), skill (skill_cost)}. A new table each time it is worked out
local kept, kept_view, kept_recipes, kept_crafts, kept_version
function ns.balance_book()
    local days = ns.balance_days()
    local view = nt.results_period(days)
    local recipes, by_id = ns.recipes()
    local crafts = nt.crafts_version and nt.crafts_version()
    kept_version = nt.ledger_version()
    if kept and kept_view == view and kept_recipes == recipes and kept_crafts == crafts then
        return kept
    end
    local book, of, items = {rows = {}, sum = {}, others = 0}, {}, by_item(by_id)
    kept, kept_view, kept_recipes, kept_crafts = book, view, recipes, crafts
    local function recipe_of(key, item)
        return by_id[tonumber(key)] or items[item]
    end
    add(book.sum, {units = 0, sold = 0, cost = 0, got = 0, lost = 0, profit = 0, bare = 0, left = 0, left_cost = 0, worth = 0})
    for key, m in pairs(view.made.by or {}) do
        local recipe = recipe_of(key, m.id)
        if not recipe then
            book.others = book.others + m.units
        else
            of[recipe.id] = of[recipe.id] or {recipe = recipe, item = m.id}
            add(of[recipe.id], m)
            add(book.sum, m)
        end
    end
    -- (one that is only still held, made before the period: in the sum, no row)
    for _, row in pairs(of) do
        if row.units > 0 or row.sold > 0 or row.lost > 0 then
            book.rows[#book.rows + 1] = row
        end
    end
    sort(book.rows, before)
    for _, row in ipairs(book.rows) do
        row.note = row.bare > 0 and L.BA_NOTE or nil
    end
    local first, last = book.rows[1], book.rows[#book.rows]
    book.most = first and first.profit > 0 and first or nil
    book.worst = last and last.profit < 0 and last or nil
    book.skill = skill_cost(days, recipe_of)
    return book
end

-- the period chosen (days; nil: all that is kept), one of NyoTrades' (Window\Core.lua, PERIODS), and the next one
local PERIODS = nt.window_dash.PERIODS
function ns.balance_days()
    return PERIODS[state.balance_period] or nil
end
function ns.balance_next()
    state.balance_period = state.balance_period % #PERIODS + 1
end

-- whether the ledger or the makings moved since the page was drawn (Frame.lua: looked at once a second)
function ns.balance_due()
    return kept ~= nil and kept_version ~= nt.ledger_version()
end

-- the two sentences: what brought most, what lost most, in NyoTrades' words of made goods
function ns.balance_said(book)
    local out = {}
    for _, one in ipairs({{book.most, L.BA_S_MOST}, {book.worst, L.BA_S_LOST}}) do
        local row = one[1]
        if row then
            out[#out + 1] = nt.results_made_sold(row, one[2]:format(row.recipe.name))[1]
        end
    end
    return out
end

-- the sentence under the skill's cost: what was paid against what the materials usually cost then
function ns.balance_skill_said(skill)
    if skill.bare then
        return L.BA_S_PART
    elseif not skill.usual then
        return ''
    end
    local less = skill.usual - skill.paid
    return less == 0 and L.BA_S_EVEN or (less > 0 and L.BA_S_LESS or L.BA_S_MORE):format(nt.money(less > 0 and less or -less))
end
