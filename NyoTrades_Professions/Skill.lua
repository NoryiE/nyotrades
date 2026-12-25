-- The way up in the profession shown that costs least: which recipe to make from which skill on, what is worth
-- learning for it, and what one step of it needs. Figures alone, no frames (SkillPage.lua draws them).
--   a point     each skill from the character's to the maximum less one. A making gives it by a chance the
--               game's data tables' thresholds say (Trainer.lua, ns.recipe_fact): sure below yellow, falling
--               evenly to none at grey; at the skill the character has, the game's own color goes first
--   a making    costs what buying its materials costs (NyoTrades' row, reagent.cost; an enchantment, which has
--               no row, by the same reckoning: nt.craft_material_cost), whether the player could make one
--               cheaper or not: that is the player's choice, so the recipe's column in "Craft", which counts
--               the cheaper way (craft.cost), may say less. Only a material with no price to buy it at counts
--               as what making it costs (reagent.unit). Less what it gives back: sold, as "Profit" counts it,
--               where the product shows that it sells (row.sells), for at most as many as sell a day
--               (row.sold); every other piece at what a vendor pays, and so where the vendor pays more
--   recipes     the learned ones the game does not say are grey; one not learned only from
--               a skill known and at a price known: a trainer's, or an item's that teaches it (at the auction
--               house, not a price only asked; one in the bags costs nothing). The tables' own word
--               on the skill a recipe is learned at is not used. The others are counted (.left_out), but
--               for those that cannot be learned below the maximum anyway
--   cooldowns   a recipe that has one is out, learned or not, ready or not, and not counted: one whose spell
--               has a base cooldown of LONG or more, where the client says so, and any seen on cooldown since
--               the last reload (Detail.lua, ns.cooled). So one running out changes nothing of the way
--   the choice  each point goes to the recipe by which the whole way costs least, the other points as they are:
--               its makings count at what a sale brings only while the way makes no more of the item than sell
--               a day, every further one at the vendor's price. First among the learned; then those not
--               learned, one at a time, always the one that saves most beyond its price, while one does (a
--               point nothing serves counts as very dear, so one that closes a gap comes first); then pass
--               after pass over the points, in whole makings a step as the figures shown are, till no point
--               given to another recipe makes the way cheaper. Then the way is tried without each of its
--               recipes. That is not proof of the cheapest way, but it seldom misses it (tests\professions.lua).
--               Last its steps are made fewer (tidy), for at most a hundredth of its cost in all
--   kept        till the skill, the recipes, NyoTrades' figures, what the trainers say or the recipes in the
--               bags change (ns.skill_plan); nothing of it is saved
local _, ns = ...
-- (WoW Forever's window alone: on another game this file leaves at once, should a client load it despite
-- its .toc line; Retail\Probe.lua counts such loads)
if not (ns.nt and ns.nt.game and ns.nt.game.id == 'forever') then
    ns.forever_loaded = (ns.forever_loaded or 0) + 1
    return
end
local nt = ns.nt

local type, pcall, pairs, ipairs, tostring, select, min, max, floor, ceil, concat = type, pcall, pairs, ipairs, tostring, select, min, max, floor, ceil, table.concat

-- what a point nothing serves counts as (copper), the most recipes added that are not learned
local NOTHING, MOST_ADDED = 1e12, 40
-- the choosing: the most passes over the points till none changes (a handful in practice), what a change has to
-- save at least (copper: more than a sum's rounding), the inner steps after which the way is tried without no
-- further learned recipe (a usual profession's are all tried; a very large one's would take too long), the
-- share of the total that fewer steps may cost
local PASSES, LEAST, TRIED, TIDY, TRIALS = 50, 1e-4, 50000, .01, 200
-- the chance at the character's own skill by the game's color where the tables say none or a sure one there
local BY_COLOR = {[0] = 1, [1] = .75, [2] = .25}
-- the game's bindType of an item bound when picked up; a spell's base cooldown that makes its recipe one with a
-- cooldown (milliseconds: ten minutes)
local BIND_PICKUP, LONG = 1, 600000
-- how far above the skill an item asks the tables put yellow at most (but for a handful of some 1800)
local WIDE = 50

-- a recipe's bar (ns.skill_ranges): the least stretch before yellow where it is not known what skill it is learned
-- at, the grey end's share of what is before it
local LEAST_STRETCH, TAIL = 10, .1

-- the chance that a making gives skill at a skill, by the thresholds {yellow, grey}
function ns.skill_chance(fact, skill)
    if skill < fact.yellow then
        return 1
    elseif skill >= fact.grey then
        return 0
    end
    return (fact.grey - skill) / (fact.grey - fact.yellow)
end

-- the chance at the character's own skill, as the way counts it and the bar of a recipe shows it (SkillPage.lua):
-- of a learned recipe the thresholds' where the game's color says one is neither sure nor gone and they agree,
-- else the color's (0 where the game says it gives none); of one not learned the thresholds'
function ns.own_chance(recipe, fact, skill)
    local chance = ns.skill_chance(fact, skill)
    if not recipe.learned then
        return chance
    elseif not recipe.skill then
        return 0
    end
    return recipe.difficulty > 0 and chance > 0 and chance < 1 and chance or BY_COLOR[recipe.difficulty]
end

-- What the bar of a recipe shows at a skill: {left (the skill its left end stands for: the one it can be learned
-- at, by a trainer visited, else an item that teaches it, else the tables; not known: a stretch before yellow),
-- yellow, green, grey (where each begins; green by the names' own rule, ns.fact_color), right (its right end),
-- chance (ns.own_chance), color (the difficulty the name's color goes by)}; nil without a skill or thresholds
-- that rise
function ns.skill_ranges(recipe, skill)
    local fact = ns.recipe_fact(recipe.id)
    if not (skill and fact and fact.yellow and fact.grey > fact.yellow) then
        return nil
    end
    local yellow, green, grey = fact.yellow, fact.yellow, fact.grey
    while ns.fact_color(fact, green) < 2 do
        green = green + 1
    end
    local trained, learn = ns.trainer_finder()(recipe), nil
    for _, asked in pairs(fact.item_skill) do
        learn = min(learn or asked, asked)
    end
    learn = trained and trained.rank or learn or fact.learn or yellow - max(LEAST_STRETCH, floor((grey - yellow) / 2))
    local left = min(yellow, max(1, learn))
    local color = ns.fact_color(fact, skill)
    if recipe.learned then
        color = recipe.skill and recipe.difficulty or 3
    end
    return {left = left, yellow = yellow, green = green, grey = grey, right = grey + max(1, ceil((grey - left) * TAIL)), chance = ns.own_chance(recipe, fact, skill), color = color}
end

-- the makings a point takes on average (only where the recipe gives any there)
local function makings_at(one, skill, own)
    return 1 / ((skill == own and one.now or ns.skill_chance(one, skill)) * one.ups)
end

-- a sum of makings as a step has it: whole (a hair less, so that a sum that is whole but for its rounding
-- stays it)
local function whole(sum)
    return sum > 0 and max(1, ceil(sum - 1e-6)) or 0
end

-- The recipes as the choosing takes them: {one, base (what a making costs with its pieces to the vendor), yield,
-- learn (copper, 0: learned), from, last, uses (the points it serves), goods (its item's sales, shared by all
-- that make it: {cap (a day's), gain (what a piece sold brings beyond the vendor's price), made}, nil: none
-- counted), points and needs (one not learned: where it is worth a look, the makings there)}; and per point
-- those worth a look, at[skill], with the makings the point takes of each, need[skill], and the least each can
-- cost there, least[skill]. Left out is one that costs more there with every piece sold than a learned one with
-- all its pieces to the vendor: no way gets cheaper by it.
local function weighed(input, last, work)
    local own, goods, all = input.skill, {}, {}
    local at, need, least, most = {}, {}, {}, {}
    for skill = own, last do
        at[skill], need[skill], least[skill], most[skill] = {}, {}, {}, NOTHING
    end
    for i, one in ipairs(input.candidates) do
        local info = {one = one, base = one.cost - one.yield * one.vendor, yield = one.yield, learn = one.learn and one.learn.cost or 0, known = not one.learn,
            from = max(one.from, own), last = min(one.last, last), uses = 0,
            points = one.learn and {} or nil, needs = one.learn and {} or nil}
        if one.sale and one.item and one.sale > one.vendor then
            goods[one.item] = goods[one.item] or {cap = floor(one.sold or 0), gain = one.sale - one.vendor, made = 0}
            info.goods = goods[one.item]
        end
        all[i] = info
        if info.known then
            local dear, yellow, grey, sure, span = max(info.base, 0), one.yellow, one.grey, 1 / one.ups, (one.grey - one.yellow) / one.ups
            for skill = info.from, info.last do
                -- (makings_at's, written out: these two loops are most of the work)
                local cost = dear * ceil((skill == own and makings_at(one, skill, own) or skill < yellow and sure or span / (grey - skill)) - 1e-6)
                if cost < most[skill] then
                    most[skill] = cost
                end
            end
            work.steps = work.steps + max(0, info.last - info.from + 1)
        end
    end
    for _, info in ipairs(all) do
        local cheapest = info.base - (info.goods and info.goods.gain * info.yield or 0)
        local one = info.one
        local yellow, grey, sure, span = one.yellow, one.grey, 1 / one.ups, (one.grey - one.yellow) / one.ups
        for skill = info.from, info.last do
            local makings = skill == own and makings_at(one, skill, own) or skill < yellow and sure or span / (grey - skill)
            local cost = cheapest * makings
            if cost <= most[skill] then
                local list = at[skill]
                list[#list + 1] = info
                need[skill][#list] = makings
                least[skill][#list] = cost < 0 and cheapest * whole(makings) or cost
                if info.points then
                    local n = #info.points + 1
                    info.points[n], info.needs[n] = skill, makings
                end
            end
        end
        work.steps = work.steps + max(0, info.last - info.from + 1)
    end
    return all, at, need, least, goods
end

-- The last tidying of a way: fewer steps for (nearly) the same. A step's points all go to the recipe of the step
-- beside it, or two steps of one recipe come together, what is between them before or after; the cheapest change
-- first, each reckoned in whole makings, with the sales and the learned prices, as walk does. All of them raise
-- the total to the limit at most; one that raises nothing is always taken. who and mine: who serves each point
-- and the makings it takes, changed here; total: what the way costs; all: the recipes, their goods' pieces
-- counted
local function tidy(who, mine, own, last, limit, total, all, work)
    local runs = {}
    for _, info in ipairs(all) do
        info.runs, info.more, info.steps = 0, 0, 0
        if info.goods then
            info.goods.more = 0
        end
    end
    -- (a recipe's makings over some points, from its sums up to each)
    local function makings(info, from, upto)
        local sums = info.sums
        if not sums then
            sums = {[info.from - 1] = 0}
            for skill = info.from, info.last do
                sums[skill] = sums[skill - 1] + makings_at(info.one, skill, own)
            end
            info.sums = sums
        end
        return whole(sums[upto] - sums[from - 1])
    end
    for skill = own, last do
        local info, run = who[skill], runs[#runs]
        if not info then
            return
        elseif run and run.info == info then
            run.last = skill
        else
            runs[#runs + 1], info.runs = {info = info, from = skill, last = skill}, info.runs + 1
        end
    end
    for _, run in ipairs(runs) do
        run.makings = makings(run.info, run.from, run.last)
    end
    -- the steps a change puts in the place of those from first to final
    local fresh, n, at, first, final = {}, 0, 0, 0, 0
    local function put(info, points)
        local run = fresh[n]
        if n == 0 or run.info ~= info then
            n = n + 1
            run = fresh[n] or {}
            fresh[n], run.info, run.from = run, info, at
        end
        at = at + points
        run.last = at - 1
    end
    local function put_run(run)
        put(run.info, run.last - run.from + 1)
    end
    -- give: step i to this recipe; else steps i and j together, before what is between them or (after) behind it
    local function change(i, j, give, after)
        first, final, n = max(1, i - 1), min(#runs, j + 1), 0
        at = runs[first].from
        if first < i then
            put_run(runs[first])
        end
        local one = runs[i]
        if give then
            put(give, one.last - one.from + 1)
        else
            if not after then
                put_run(one)
                put_run(runs[j])
            end
            for k = i + 1, j - 1 do
                put_run(runs[k])
            end
            if after then
                put_run(one)
                put_run(runs[j])
            end
        end
        if final > j then
            put_run(runs[final])
        end
    end
    -- what the change raises the total by; nil: not fewer steps, or a recipe gives no skill at a point
    local touched = {}
    local function raises()
        if n > final - first then
            return nil
        end
        for i = 1, n do
            local run = fresh[i]
            if run.from < run.info.from or run.last > run.info.last then
                return nil
            end
        end
        local count, sum = 0, 0
        local function add(info, made, steps)
            if not info.touched then
                count = count + 1
                touched[count], info.touched = info, true
            end
            info.more, info.steps = info.more + made, info.steps + steps
        end
        for i = 1, n do
            local run = fresh[i]
            run.makings = makings(run.info, run.from, run.last)
            add(run.info, run.makings, 1)
        end
        for i = first, final do
            add(runs[i].info, -runs[i].makings, -1)
        end
        for i = 1, count do
            local info = touched[i]
            sum = sum + info.base * info.more
            if info.runs == 0 then
                sum = sum + info.learn
            elseif info.runs + info.steps == 0 then
                sum = sum - info.learn
            end
            if info.goods then
                info.goods.more = info.goods.more + info.more * info.yield
            end
        end
        for i = 1, count do
            local info = touched[i]
            local sales = info.goods
            if sales then
                sum = sum - sales.gain * (min(sales.made + sales.more, sales.cap) - min(sales.made, sales.cap))
                sales.more = 0
            end
            info.more, info.steps, info.touched = 0, 0, nil
        end
        work.steps = work.steps + n
        return sum
    end
    while true do
        local least, i_least, j_least, give_least, after_least
        local function try(i, j, give, after)
            change(i, j, give, after)
            local sum = raises()
            if sum and (not least or sum < least) then
                least, i_least, j_least, give_least, after_least = sum, i, j, give, after
            end
        end
        for i = 1, #runs do
            local info, before, behind = runs[i].info, runs[i - 1], runs[i + 1]
            if before then
                try(i, i, before.info)
            end
            if behind and not (before and before.info == behind.info) then
                try(i, i, behind.info)
            end
            for j = i + 2, #runs do
                if runs[j].info == info then
                    try(i, j, nil, false)
                    try(i, j, nil, true)
                    break
                end
            end
        end
        if not least or least > LEAST and total + least > limit then
            break
        end
        change(i_least, j_least, give_least, after_least)
        raises()
        local next_runs = {}
        for i = 1, first - 1 do
            next_runs[i] = runs[i]
        end
        for i = first, final do
            local info = runs[i].info
            info.runs = info.runs - 1
            if info.goods then
                info.goods.made = info.goods.made - runs[i].makings * info.yield
            end
        end
        for i = 1, n do
            local run = fresh[i]
            local info = run.info
            next_runs[#next_runs + 1], info.runs = {info = info, from = run.from, last = run.last, makings = run.makings}, info.runs + 1
            if info.goods then
                info.goods.made = info.goods.made + run.makings * info.yield
            end
        end
        for i = final + 1, #runs do
            next_runs[#next_runs + 1] = runs[i]
        end
        runs, total = next_runs, total + least
    end
    for _, run in ipairs(runs) do
        for skill = run.from, run.last do
            if who[skill] ~= run.info then
                who[skill], mine[skill] = run.info, makings_at(run.info.one, skill, own)
            end
        end
    end
end

-- One choosing: who serves each point from the skill to last, so that the way costs least as walk adds it up
-- below: whole makings a step, a day's sales of an item once at what a sale brings and the rest at the
-- vendor's price, what is learned paid once. work: counts the steps taken (work.steps)
local function choose(input, last, work)
    local own = input.skill
    local all, at, need, least, goods = weighed(input, last, work)
    -- the way as it stands: who serves a point, the makings it takes; what it costs
    local who, mine, total = {}, {}, 0

    -- One pass over the points, each given to whom the way costs least by, the others as they are. steps: count
    -- whole makings a step, else the bare sums. barred: a recipe whose points alone are given away, at any
    -- price. enough: what a change has to save (nil: LEAST). True where a point changed
    local tail = {}
    local function pass(steps, barred, enough)
        local moved, head = false, 0
        tail[last + 1] = 0
        for skill = last, own, -1 do
            tail[skill] = who[skill] and mine[skill] + (who[skill] == who[skill + 1] and tail[skill + 1] or 0) or 0
        end
        for skill = own, last do
            local now, lower, upper = who[skill], who[skill - 1], who[skill + 1]
            local above = tail[skill + 1]
            if not barred or now == barred then
                -- (what the way saves where it no longer serves the point)
                local freed, fewer = NOTHING, 0
                if now then
                    local makings = mine[skill]
                    if steps then
                        local left, right = now == lower and head or 0, now == upper and above or 0
                        makings = whole(left + makings + right) - whole(left) - whole(right)
                    end
                    freed, fewer = now.base * makings + (now.uses == 1 and now.learn or 0), makings * now.yield
                    local own_goods = now.goods
                    if own_goods then
                        freed = freed - own_goods.gain * (min(own_goods.made, own_goods.cap) - min(own_goods.made - fewer, own_goods.cap))
                    end
                end
                local best, best_cost, best_makings, best_more = nil, barred and math.huge or freed - (enough or LEAST), nil, 0
                local list, needs, leasts = at[skill], need[skill], least[skill]
                local n = #list
                -- (after the list its neighbours: their step may take the point for less than it would cost alone,
                -- so they are looked at though the list leaves them out)
                for i = 1, steps and n + 2 or n do
                    local info, makings, added
                    if i > n then
                        info = i == n + 1 and lower or i == n + 2 and upper or nil
                        if info and info ~= now and skill >= info.from and skill <= info.last then
                            local left, right = info == lower and head or 0, info == upper and above or 0
                            makings = makings_at(info.one, skill, own)
                            added = whole(left + makings + right) - whole(left) - whole(right)
                        end
                    elseif leasts[i] < best_cost then
                        info = list[i]
                        -- (in bare sums one not learned is added below, for all its points at once)
                        if info ~= now and (steps and info ~= lower and info ~= upper or not steps and (info.known or info.uses > 0)) then
                            makings = needs[i]
                            added = steps and whole(makings) or makings
                        end
                    end
                    if added then
                        local cost, sales = info.base * added + (info.uses == 0 and info.learn or 0), info.goods
                        if sales then
                            local made = sales.made - (now and now.goods == sales and fewer or 0)
                            cost = cost - sales.gain * (min(made + added * info.yield, sales.cap) - min(made, sales.cap))
                        end
                        if cost < best_cost then
                            best, best_cost, best_makings, best_more = info, cost, makings, added * info.yield
                        end
                    end
                end
                work.steps = work.steps + n
                if best then
                    if now then
                        now.uses = now.uses - 1
                        if now.goods then
                            now.goods.made = now.goods.made - fewer
                        end
                    end
                    best.uses = best.uses + 1
                    if best.goods then
                        best.goods.made = best.goods.made + best_more
                    end
                    who[skill], mine[skill], total, moved = best, best_makings, total + best_cost - freed, true
                end
            end
            head = who[skill] and mine[skill] + (who[skill] == who[skill - 1] and head or 0) or 0
        end
        return moved
    end

    -- the way counted anew, in whole makings a step or in bare sums
    local function counted(steps)
        total = 0
        for _, sales in pairs(goods) do
            sales.made = 0
        end
        for _, info in ipairs(all) do
            info.uses = 0
        end
        local sum = 0
        for skill = own, last do
            local info = who[skill]
            if info then
                sum = sum + mine[skill]
                if who[skill + 1] ~= info then
                    local makings = steps and whole(sum) or sum
                    total, sum = total + info.base * makings, 0
                    if info.goods then
                        info.goods.made = info.goods.made + makings * info.yield
                    end
                end
                total, info.uses = total + (info.uses == 0 and info.learn or 0), info.uses + 1
            else
                total = total + NOTHING
            end
        end
        for _, sales in pairs(goods) do
            total = total - sales.gain * min(sales.made, sales.cap)
        end
    end
    local function settle(steps)
        counted(steps)
        for _ = 1, PASSES do
            if not pass(steps) then
                break
            end
        end
    end
    -- (what one not learned saves over the points where it is cheaper, beyond its price; take: they are given
    -- to it. In bare sums)
    local function saving(info, take)
        local own_goods = info.goods
        local before = own_goods and own_goods.made
        local sum = -info.learn
        for i, skill in ipairs(info.points) do
            local now, makings = who[skill], info.needs[i]
            local freed, fewer = NOTHING, 0
            if now then
                freed, fewer = now.base * mine[skill], mine[skill] * now.yield
                local sales = now.goods
                if sales then
                    freed = freed - sales.gain * (min(sales.made, sales.cap) - min(sales.made - fewer, sales.cap))
                end
            end
            local cost, made = info.base * makings, nil
            if own_goods then
                made = own_goods.made - (now and now.goods == own_goods and fewer or 0)
                cost = cost - own_goods.gain * (min(made + makings * info.yield, own_goods.cap) - min(made, own_goods.cap))
            end
            if now ~= info and cost < freed then
                sum = sum + freed - cost
                if take then
                    if now then
                        now.uses = now.uses - 1
                        if now.goods then
                            now.goods.made = now.goods.made - fewer
                        end
                    end
                    who[skill], mine[skill], info.uses = info, makings, info.uses + 1
                end
                if own_goods then
                    own_goods.made = made + makings * info.yield
                end
            end
        end
        work.steps = work.steps + #info.points
        if own_goods and not take then
            own_goods.made = before
        end
        return sum
    end
    settle(false)
    -- those not learned, one at a time, always the one that saves most (a saving shrinks as others are added,
    -- but for what they leave of a day's sales: so one worked out before counts as the most it can be now, and
    -- only the highest is worked out anew, till the highest is of this turn)
    local open = {}
    for _, info in ipairs(all) do
        if info.points and #info.points > 0 then
            open[#open + 1] = info
            info.saves, info.turn = saving(info), 1
        end
    end
    for turn = 1, MOST_ADDED do
        local top
        repeat
            if top then
                top.saves, top.turn = saving(top), turn
            end
            top = nil
            for _, info in ipairs(open) do
                if not info.taken and (not top or info.saves > top.saves) then
                    top = info
                end
            end
            work.steps = work.steps + #open
        until not top or top.saves <= 0 or top.turn == turn
        if not top or top.saves <= 0 then
            break
        end
        top.taken = true
        saving(top, true)
    end
    settle(false)
    settle(true)
    -- (the way tried without each of its recipes, those learned or not: its points to the others, and all settled
    -- again; kept where the way costs less then. True where one was. Those learned only while TRIED lasts, the
    -- others always: points that only together fail to repay a price are found by this alone. turn: counts the
    -- ways kept; one tried of this very way is not tried again)
    local most, turn = work.steps + TRIED, 1
    local function without_each(known)
        local helped = false
        for _, info in ipairs(all) do
            if info.known == known and info.uses > 0 and info.tried ~= turn and (not known or work.steps < most) then
                info.tried = turn
                local before, who_before, mine_before = total, {}, {}
                for skill = own, last do
                    who_before[skill], mine_before[skill] = who[skill], mine[skill]
                end
                pass(true, info)
                settle(true)
                if total > before - LEAST then
                    who, mine = who_before, mine_before
                    counted(true)
                else
                    helped, turn = true, turn + 1
                end
            end
        end
        return helped
    end
    -- (every way kept costs less than the one before it, so the trials end by themselves; the count is a mere
    -- safeguard, that a game never hangs on them)
    local trials = 0
    local function again(known)
        trials = trials + 1
        return trials <= TRIALS and without_each(known)
    end
    repeat
        while again(false) do end
    until not again(true)
    -- (tidied; where a single point given to another saves more now than the tidying may cost, the way costs less
    -- than before it: settled and tidied anew from there; as often as the passes at most, the same safeguard)
    for _ = 1, PASSES do
        counted(true)
        local allowed = max(LEAST, TIDY * math.abs(total))
        tidy(who, mine, own, last, total + allowed, total, all, work)
        counted(true)
        if not pass(true, nil, allowed) then
            break
        end
        turn = turn + 1
        settle(true)
        while again(false) do end
    end
    local out = {}
    for skill = own, last do
        out[skill] = who[skill] and who[skill].one
    end
    return out
end

-- how far the recipes reach without a gap: the last point served, own - 1 for none
local function reach_of(input)
    local own, turns, open = input.skill, {}, 0
    for _, one in ipairs(input.candidates) do
        local from, last = max(one.from, own), min(one.last, input.most - 1)
        if from <= last then
            turns[from], turns[last + 1] = (turns[from] or 0) + 1, (turns[last + 1] or 0) - 1
        end
    end
    for skill = own, input.most - 1 do
        open = open + (turns[skill] or 0)
        if open <= 0 then
            return skill - 1
        end
    end
    return input.most - 1
end

-- The figures along the way of one choosing (who serves each point to last), as ns.skill_path returns them
local function walk(input, who, last, work)
    local own = input.skill
    local out = {steps = {}, total = 0, reach = own}
    local step, learned, left = nil, {}, {}
    for skill = own, last do
        local one = who[skill]
        if not one then
            break
        elseif not step or step.one ~= one then
            step = {one = one, from = skill, points = 0, sum = 0}
            if one.learn and not learned[one] then
                step.learn, learned[one] = one.learn, true
            end
            out.steps[#out.steps + 1] = step
        end
        step.points, step.to, step.sum = step.points + 1, skill + 1, step.sum + makings_at(one, skill, own)
        out.reach = skill + 1
        work.steps = work.steps + 1
    end
    for _, one in ipairs(out.steps) do
        local made = one.one
        -- (a hair less, so that a sum that is whole but for its rounding stays it)
        one.makings = max(1, ceil(one.sum - 1e-6))
        local pieces, sold = one.makings * made.yield, 0
        if made.sale and made.sale > made.vendor then
            -- (a day's sales of an item once, for all the steps that make it)
            local room = left[made.item] or floor(made.sold or 0)
            sold = min(pieces, room)
            left[made.item], one.limited = room - sold, pieces > room
        end
        one.returned = sold > 0 and sold * made.sale + (pieces - sold) * made.vendor or pieces * made.vendor
        one.cost = one.makings * made.cost - one.returned + (one.learn and one.learn.cost or 0)
        out.total = out.total + one.cost
    end
    out.gap = out.reach < input.most and out.reach or nil
    return out
end

-- whether a way is better than the one kept (nil: none yet): it leads further (one without a gap furthest),
-- or as far for less; as good a one is not
function ns.skill_better(way, than)
    if not than or way.reach ~= than.reach then
        return not than or way.reach > than.reach
    end
    return way.total < than.total - 1e-6
end

-- The cheapest way. input: {skill, most, candidates = {{from, last (the first and last skill it gives any at),
-- yellow, grey, now (its chance at the skill the character has, nil: the thresholds'), ups, cost, yield, item,
-- sale (what a piece sold brings, nil: none counted), vendor (what a vendor pays for one), sold (a day),
-- learn ({cost, …}, nil: learned)}}}. Returns {steps, total, reach (the skill it leads to), gap (the skill
-- nothing serves any more, nil: it leads to the maximum), inner (the steps the working out took)}. A step:
-- {one, from, to, points, makings, learn (at its first step alone), returned (what the pieces give back),
-- cost (its materials less that, and what learning costs), limited (more pieces than sell a day)}
function ns.skill_path(input)
    local work, last = {steps = 0}, reach_of(input)
    local way = walk(input, choose(input, last, work), last, work)
    way.inner = work.steps
    return way
end

-- (the items the game has not told of yet, whose price at a vendor or name came to be asked: once one comes,
-- all is worked out anew; ns.skill_news. failed: those it said it cannot load, which are not asked for again
-- till the next reload: asking brings the same answer, and with it the next working out, without end)
local missing, failed = {}, {}
function ns.skill_missing(id)
    if not failed[id] then
        missing[id] = true
    end
end
function ns.skill_failed(id)
    return failed[id] == true
end

-- what a vendor pays for an item (0: nothing, or not known) and whether it binds when picked up
local function item_facts(id)
    local get = C_Item and C_Item.GetItemInfo or GetItemInfo
    if failed[id] or type(get) ~= 'function' then
        return 0, false
    end
    local ok, name, pays, bind = pcall(function()
        local link = 'item:' .. tostring(id)
        local pays, _, _, bind = select(11, get(link))
        return (get(link)), pays, bind
    end)
    if not ok or not name then
        missing[id] = true
        return 0, false
    end
    return type(pays) == 'number' and pays > 0 and pays or 0, bind == BIND_PICKUP
end

-- how many of an item the bags hold (the bank does not count: a recipe is learned from the bags)
local function carried(id)
    local get = C_Item and C_Item.GetItemCount or GetItemCount
    local count = type(get) == 'function' and get(id)
    return type(count) == 'number' and count or 0
end

-- How a recipe not learned can be, the one rule of "Skill up" and "Learn" (Learn.lua) both: {cost, from (the
-- skill it can be learned at), how ('trainer', 'ah', 'bags'),
-- item, trained (a trainer's fact: ns.trainer_finder)}, the cheapest way; nil for none, second value then:
-- whether its skill or its price is what is not known (a level too low or an ability asked is known, and is
-- none) while it could be learned below the maximum at all: by a skill that is known, an item's or a
-- trainer's; where one is not, by the tables' yellow, which lies at most WIDE above the skill an item asks.
-- fact: the tables' (ns.recipe_fact); most: that maximum, nil: none asked about
function ns.learning(fact, trained, most)
    local best
    local function offer(cost, from, how, item)
        if not best or cost < best.cost or cost == best.cost and from < best.from then
            best = {cost = cost, from = from, how = how, item = item}
        end
    end
    if trained and trained.cost > 0 and trained.grown and not trained.extra then
        offer(trained.cost, trained.rank, 'trainer')
        best.trained = trained
    end
    -- the lowest skill known to teach it, and whether a way to it has none
    local least, blank = trained and trained.rank or nil, not trained and #fact.items == 0
    for _, item in ipairs(fact.items) do
        local asked = fact.item_skill[item]
        least, blank = asked and min(least or asked, asked) or least, blank or not asked
        if asked and carried(item) > 0 then
            offer(0, asked, 'bags', item)
        elseif asked and not failed[item] then
            local price, grey = ns.teaching_price(item)
            if price and not grey then
                offer(price, asked, 'ah', item)
            end
        end
    end
    if best or trained and trained.cost > 0 then
        return best, false
    end
    most = most or 1e9
    return nil, least ~= nil and least < most or blank and (fact.yellow or 0) - WIDE < most
end

-- a recipe's makings: what the materials of one cost to buy, and those {item, units, unit (what one unit counts
-- for), unsold (no price to buy it at: the unit is what making it costs)}; nil without a cost. Third value: the game has not said what it needs yet; fourth: it makes an item,
-- but NyoTrades has no row of it
local function making(recipe, craft)
    local materials = {}
    if craft then
        local sum
        for i, reagent in ipairs(craft.reagents or {}) do
            -- (no price to buy it at: the row's unit is the chain's then, or none; Crafts.lua)
            local cost = reagent.cost or reagent.unit and reagent.unit * reagent[2]
            if not cost then
                return nil
            end
            sum, materials[i] = (sum or 0) + cost, {reagent[1], reagent[2], unit = cost / reagent[2], unsold = not reagent.cost or nil}
        end
        return sum, materials
    end
    local needs = ns.materials(recipe.id)
    -- (one that makes an item has a row, or NyoTrades has not read it yet)
    if needs.unknown or needs.item or #needs == 0 or not nt.craft_material_cost then
        return nil, nil, needs.unknown, needs.item ~= nil
    end
    local sum = 0
    for i, need in ipairs(needs) do
        local cost = nt.craft_material_cost(need[1], need[2])
        if not cost then
            return nil
        end
        sum, materials[i] = sum + cost, {need[1], need[2], unit = cost / need[2]}
    end
    return sum, materials
end

-- whether a recipe is one with a cooldown, ready or not (the head of this file); its ID is its spell's
function ns.has_cooldown(id)
    ns.cooldown_left(id)
    if ns.cooled[id] then
        return true
    elseif type(GetSpellBaseCooldown) ~= 'function' then
        return false
    end
    local ok, base = pcall(GetSpellBaseCooldown, id)
    return ok and type(base) == 'number' and base >= LONG
end

-- The recipes of the profession shown as the way takes them (ns.skill_path's candidates, each with .recipe,
-- .materials, .craft, .bound besides), and {left_out (how many not learned could give skill below the maximum
-- but their skill or price is not known), visit (no trainer of the profession has told anything), gives (something gives skill,
-- whatever it costs), rows (NyoTrades has any row of them), unread (it has none of one that makes an item),
-- unknown (the game still owes what one needs)}
function ns.skill_candidates(skill, crafts, most)
    local out, said = {}, {left_out = 0, gives = false, rows = false}
    most = most or 1e9
    local craft_of = {}
    for _, craft in ipairs(crafts) do
        craft_of[craft.key] = craft
    end
    local find, known = ns.trainer_finder()
    said.visit = not known
    for _, recipe in ipairs((ns.recipes())) do
        local fact = ns.recipe_fact(recipe.id)
        local craft = craft_of['c' .. tostring(recipe.id)]
        said.rows = said.rows or craft ~= nil
        local usable = fact and fact.grey and fact.grey > 0 and fact.grey >= fact.yellow
        -- (one learned gives any where the game says so: at the skill now too, whatever the tables say)
        local gives = recipe.learned and recipe.skill or not recipe.learned and usable and fact.grey > skill
        said.gives = said.gives or recipe.learned and gives or false
        if gives and usable and not ns.has_cooldown(recipe.id) then
            local cost, materials, unknown, unread = making(recipe, craft)
            said.unknown, said.unread = said.unknown or unknown, said.unread or unread
            local learn, unclear
            if cost and not recipe.learned then
                learn, unclear = ns.learning(fact, find(recipe), most)
                said.left_out = said.left_out + (unclear and 1 or 0)
                said.gives = said.gives or learn ~= nil
            end
            if cost and (recipe.learned or learn) then
                local one = {recipe = recipe, craft = craft, materials = materials, cost = cost, learn = learn, yellow = fact.yellow, grey = fact.grey,
                    from = learn and learn.from or skill, last = fact.grey - 1, ups = max(1, recipe.learned and recipe.ups or fact.ups or 1), yield = craft and craft.yield or 0,
                    vendor = 0}
                if recipe.learned then
                    one.last = max(one.last, skill)
                    one.now = ns.own_chance(recipe, fact, skill)
                end
                if craft and craft.item then
                    one.item, one.sold = craft.item, craft.sold
                    one.vendor, one.bound = item_facts(craft.item)
                    if craft.sells and craft.brings and craft.yield > 0 and not one.bound then
                        one.sale = craft.brings / craft.yield
                    end
                end
                out[#out + 1] = one
            end
        end
    end
    return out, said
end

-- (the recipes in the bags that teach one not learned, as words; asked anew once the bags have moved)
local owned, owned_of
function ns.owned_words(recipes)
    if owned and owned_of == recipes then
        return owned
    end
    local out = {}
    for _, recipe in ipairs(recipes) do
        local fact = not recipe.learned and ns.recipe_fact(recipe.id)
        for _, item in ipairs(fact and fact.items or {}) do
            if carried(item) > 0 then
                out[#out + 1] = item
            end
        end
    end
    owned, owned_of = concat(out, ','), recipes
    return owned
end

-- how often the bags have moved or a name has come (SkillPage.lua: when its left side is drawn anew)
local news = 0
function ns.skill_stamp()
    return news
end

local kept, kept_key, kept_recipes, pending
-- told of the game's events while the window is shown, and as it opens (Frame.lua)
-- (success false, or nothing at all for an item there is none of: the game cannot load the item)
function ns.skill_news(event, id, success)
    if event == 'GET_ITEM_INFO_RECEIVED' then
        if not success then
            if id then
                failed[id], missing[id] = true, nil
            end
        elseif missing[id] then
            missing, kept, news = {}, nil, news + 1
        end
    else
        owned, news = nil, news + 1
    end
end

-- NyoTrades' figures of all its rows as one number: its rows are worked over in place, their table says
-- nothing of it (the materials' buy prices besides the cost, which may be the chain's)
local function figure(crafts)
    local sum = #crafts
    for _, craft in ipairs(crafts) do
        local own = (craft.cost or -1) + 3 * (craft.brings or -1) + 7 * (craft.sold or -1)
        for i, reagent in ipairs(craft.reagents or {}) do
            own = own + (10 + i) * (reagent.cost or -1)
        end
        sum = sum + (type(craft.recipe) == 'number' and craft.recipe % 97 + 1 or 1) * own
    end
    return sum
end

-- The way of the profession shown, kept: ns.skill_path's, with .state (nil: there is one; 'max'; 'no_data': no AH
-- prices; 'none': nothing gives skill; 'gap': nothing with a known cost does at this very skill; 'wait': the
-- game has not told enough to say, or NyoTrades has not read the profession yet), .level, .most, .left_out, .visit,
-- .candidates (what it was chosen from: Learn.lua)
function ns.skill_plan()
    local recipes = ns.recipes()
    local now = ns.profession()
    local crafts = nt.crafts and nt.crafts(true) or {}
    local made = nt.prices_made and nt.prices_made()
    local key = concat({tostring(ns.open_line()), tostring(now.level), tostring(now.most), tostring(made), tostring(nt.live_version and nt.live_version()),
        tostring(nt.crafts_version and nt.crafts_version()), figure(crafts), ns.trainer_stamp(), ns.owned_words(recipes)}, '|')
    if kept and kept_key == key and kept_recipes == recipes and (pending == nil or pending == ns.draw_turn) then
        return kept
    end
    local plan = {steps = {}, left_out = 0, level = now.level, most = now.most}
    kept, kept_key, kept_recipes, pending, missing = plan, key, recipes, nil, {}
    if not now.level then
        plan.state = 'wait'
    elseif now.level >= now.most then
        plan.state = 'max'
    elseif not made then
        plan.state = 'no_data'
    end
    if plan.state then
        return plan
    end
    local candidates, said = ns.skill_candidates(now.level, crafts, now.most)
    plan.left_out, plan.visit, plan.candidates = said.left_out, said.visit, candidates
    -- (materials the game has not given yet: asked again at the next drawing)
    pending = said.unknown and (ns.draw_turn or 0) or nil
    -- (NyoTrades reads a profession half a second after it opens: no way before, and no sentence either, the
    -- AH prices may well be there; the window draws anew once it has read, Frame.lua)
    if said.unread and not said.rows then
        plan.state = 'wait'
        return plan
    end
    local path = ns.skill_path({skill = now.level, most = now.most, candidates = candidates})
    for name, value in pairs(path) do
        plan[name] = value
    end
    if #plan.steps == 0 then
        plan.state = said.unknown and 'wait' or said.gives and 'gap' or 'none'
    end
    return plan
end

-- What a step's makings need, by a drawing's counter (List.lua, ns.counter): {{item, need, bags, bank, buy
-- (missing), price (what those cost, in whole copper; nil: none to buy it at)}}, own (what the material held that
-- it uses up counts for, by the unit of one making), spend (the prices and what learning it costs). A price is of
-- all the units missing at once, up the listings as NyoTrades reads them (the cheap ones may not last for so
-- many: so it can be more than the way counts, which goes by one making); where nothing of it is read, by the
-- unit of one making, which is the same then (and nothing is asked of the game about the item: a drawing)
local function bought(item, units)
    local reading = nt.live and nt.craft_material_cost and nt.live(tostring(item))
    if reading and reading.tiers and reading.tiers[1] then
        return (nt.craft_material_cost(item, units))
    end
end
function ns.skill_shopping(step, count)
    local out = {own = 0, spend = step.learn and step.learn.cost or 0}
    for i, material in ipairs(step.one.materials) do
        local need = material[2] * step.makings
        local bags, bank = count(material[1])
        local held = min(need, bags + bank)
        local price
        if not material.unsold then
            price = floor((need > held and bought(material[1], need - held) or (need - held) * material.unit) + .5)
        end
        out[i] = {item = material[1], need = need, bags = bags, bank = bank, buy = need - held, price = price}
        out.own, out.spend = out.own + held * material.unit, out.spend + (price or 0)
    end
    return out
end
