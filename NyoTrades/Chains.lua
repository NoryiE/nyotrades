-- Chains: the cheapest way to each material of a recipe. A material is bought at the auction house, or
-- made by a recipe the player knows (this character's, or another of the player's characters' on the
-- same realm whose recipes Crafts.lua kept: then the words name that character, and that the materials
-- must be mailed there, which is not counted), and the materials of that recipe the same way again,
-- STEPS makings in a row at most. No window here: Crafts.lua asks for the way of each of its recipes
-- (ns.chain_route) and takes its cost where it makes something; Advisor.lua and the Professions tab
-- (Window\Detail.lua) say it (ns.chain_words, ns.chain_lines, ns.chain_shop).
--
-- Prices as Crafts.lua has them: the lowest of a live reading, else the data's market, else a vendor's
-- guessed (what a vendor pays times VENDOR_TIMES). Where a vendor's own price is known and his stock has no
-- limit (Vendors.lua), nothing is bought dearer than there: the listings under it first, the rest from him. Where a live reading has tiers, units are bought up
-- its tiers, and one chain's units of an item are bought up them together (what one step took is not
-- there for the next): the chain's cost is its shopping list's. Never more than is listed: what is
-- missing is counted at the dearest tier (a guess), said, and such a chain is no tip. The data says how
-- many were listed: more than that is missing too, and an item a whole full scan did not see (a reading
-- with nothing listed) has none to buy.
-- Two ways of counting. Which way is cheapest, and what a recipe makes, go by the market alone (no bags:
-- so a recipe is not ranked higher because the player owns its materials, and every recipe is ranked
-- alike). What the bags change is said apart, when the words are asked for: a material in the bags is
-- taken first, at what the player paid for it (Results.lua's ns.held_cost), else at what it would bring
-- sold (its price after the cut: what is given up), else at what a vendor pays; one with none of those
-- leaves what the bags make of it unknown, said so, never 0. The bank's units as remembered (Bank.lua)
-- are held too, taken after the bags' and valued alike; where the chain counts on them, the words say
-- how many lie in the bank (to be fetched first: the game crafts from the bags alone).
-- An intermediate is made in whole makings, as many as the least a making yields needs (a recipe that
-- makes 1 to 3: one making a unit); what is left over is not counted, only said.
-- A material without any price and no recipe makes the chain's cost unknown: said so, never 0.
-- A recipe whose materials include something on the way to it (a circle: A from B, B from A; a recipe
-- that takes its own product) is not used there, and every recipe's walk stops at NODES materials (then
-- the rest is bought, and the details say the chain was not worked out whole).
-- Known limits: a recipe's cooldown (transmutes, cloth of a day) is not in what Crafts.lua keeps, so a
-- chain may count on a making that cannot be done today. A character on another realm is not asked.
local _, ns = ...
local L = ns.L

local ipairs, pairs, type, tonumber, tostring, floor, ceil, min, max, format, select, pcall, sort, concat =
    ipairs, pairs, type, tonumber, tostring, floor, math.ceil, min, max, format, select, pcall, sort, table.concat

local CUT = ns.game.cut -- percent the auction house keeps of a sale (Game.lua)
local VENDOR_TIMES = 4 -- a vendor is guessed to ask what it pays times this (as Crafts.lua; a guess)
local STEPS = 4 -- makings in a row at most, the recipe's own included (an estimate: deeper chains are rare and slow to walk)
local NODES = 200 -- materials looked at for one recipe at most (an estimate: a guard against webs of transmutes)
local MOST_SAID = 2 -- sentences of one kind (made, bought, short) at most
local MOST_LINES = 26 -- lines of a chain under the curve at most (the details have 60 in all)
local CAP_SAY = 20 -- how many makings the listings allow is said under this many (an estimate)
local SMALL = 1e-6 -- a part of a unit this small is none
local SHARED_SECONDS = 30 -- what was worked out is kept for the next walks this long at most (as Crafts.lua's KEEP_LONG)

local HEADING, GRAY, ORANGE = '|cffffd100', '|cff9d9d9d', '|cffff9933'

local function realm()
    return GetRealmName and GetRealmName() or '?'
end

local function me()
    return (UnitName and UnitName('player') or '?') .. '-' .. realm()
end

-- a character's name and realm, as the addon keeps them ("name-realm": a name has no "-")
local function split(who)
    local name, home = tostring(who):match('^([^%-]*)%-(.*)$')
    return name or tostring(who), home
end

local function name_of(id)
    local name = ns.item_info and ns.item_info(tostring(id))
    return name or format(L.ADV_NAMELESS, tostring(id))
end

-- units as said: whole, else to a tenth
local function units_text(n)
    if math.abs(n - floor(n + .5)) < SMALL then
        return tostring(floor(n + .5))
    end
    return format('%.1f', n)
end

-- what a vendor pays for one; nil when none buys it
local function vendor_pays(id)
    local get = C_Item and C_Item.GetItemInfo or GetItemInfo
    if not get then
        return nil
    end
    local ok, pays = pcall(function()
        return select(11, get('item:' .. id))
    end)
    return ok and type(pays) == 'number' and pays > 0 and pays or nil
end

local function carried(id)
    local count = C_Item and C_Item.GetItemCount or GetItemCount
    if not count then
        return 0
    end
    local ok, n = pcall(count, id)
    return ok and tonumber(n) or 0
end

-- what is held of an item, the bags' and the bank's remembered (Bank.lua) together: units, and of
-- them in the bags (the game crafts from the bags alone: what lies in the bank is fetched first). The
-- bank's bound units too: the game crafts with them as with any
local function held_now(walk, id)
    local all = walk.held[id]
    if all == nil then
        local bags = carried(id)
        all = bags + (ns.bank_count and ns.bank_count(id, true) or 0)
        walk.held[id], walk.in_bags[id] = all, bags
    end
    return all, walk.in_bags[id]
end

-- The recipes the player's characters on this realm know that make an item: [item] = {recipe (as
-- Crafts.lua parses it) + who, mine, yield (the middle)}, this character's first. Made anew when
-- Crafts.lua read recipes again, or the characters kept are others.
local index, index_key
local function makers()
    local all = type(NyoTradesDB) == 'table' and type(NyoTradesDB.recipes) == 'table' and NyoTradesDB.recipes or {}
    local count = 0
    for _ in pairs(all) do
        count = count + 1
    end
    local key = tostring(ns.crafts_version and ns.crafts_version() or 0) .. ':' .. count .. ':' .. tostring(all) .. ':' .. me()
    if index and index_key == key then
        return index
    end
    index, index_key = {}, key
    local mine, here = me(), realm()
    for who, book in pairs(all) do
        local _, home = split(who)
        if type(book) == 'table' and ns.crafts_parse and (who == mine or home == here) then
            for id, line in pairs(book) do
                local recipe = ns.crafts_parse(id, line)
                if recipe and recipe.learned then
                    recipe.who, recipe.mine, recipe.yield = who, who == mine, (recipe.least + recipe.most) / 2
                    local list = index[recipe.item]
                    if not list then
                        list = {}
                        index[recipe.item] = list
                    end
                    list[#list + 1] = recipe
                end
            end
        end
    end
    for _, list in pairs(index) do
        sort(list, function(a, b)
            if a.mine ~= b.mine then
                return a.mine
            end
            return tostring(a.who) .. ';' .. tostring(a.recipe) < tostring(b.who) .. ';' .. tostring(b.recipe)
        end)
    end
    return index
end

-- What can be bought of an item: {source ('live', 'data', 'vendor'), price (of one, the lowest), tiers
-- (live), listed (units listed; nil: not known), vendor (what a vendor asks for one, known, without a limit;
-- the house's price stays beside it: what one brings sold), guess (true: the vendor's price is guessed)}; nil
-- when nothing says a price
local function offer(walk, id)
    local o = walk.offers[id]
    if o == nil then
        local key = tostring(id)
        local reading = ns.live and ns.live(key)
        local vendor = ns.vendor_cost(id)
        if reading and reading.tiers[1] then
            o = {source = 'live', price = reading.tiers[1][1], tiers = reading.tiers, listed = reading.units, vendor = vendor}
        else
            local e = ns.price and ns.price(key)
            if e and e.market then
                -- (a reading of nothing listed: a full scan did not see it; nothing to buy now)
                o = {source = 'data', price = e.market, listed = reading and 0 or e.units, vendor = vendor}
            elseif vendor then
                o = {source = 'vendor', price = vendor, vendor = vendor}
            else
                local pays = vendor_pays(id)
                o = pays and {source = 'vendor', price = pays * VENDOR_TIMES, guess = true} or false
            end
        end
        walk.offers[id] = o
    end
    return o or nil
end

-- What m units cost bought after `after` units of the same chain were (up the tiers where there are
-- some), and how many of them are not to be had (counted at the dearest price listed: a guess). Third value:
-- how many of them a vendor sells (o.vendor: those the house does not have for less; then none is missing)
local function buying(o, m, after)
    after = after or 0
    if o.vendor then
        local cost, got, skip = 0, 0, after
        for i = 1, o.tiers and #o.tiers or o.source == 'data' and 1 or 0 do
            local price, there = o.price, o.listed or math.huge
            if o.tiers then
                price, there = o.tiers[i][1], o.tiers[i][2]
            end
            if price >= o.vendor or m - got <= SMALL then
                break
            end
            local gone = min(skip, there)
            local take = min(there - gone, m - got)
            skip, cost, got = skip - gone, cost + take * price, got + take
        end
        local rest = m - got > SMALL and m - got or 0
        return cost + rest * o.vendor, 0, rest
    end
    if o.tiers then
        local cost, got, skip = 0, 0, after
        for _, tier in ipairs(o.tiers) do
            local there = tier[2]
            if skip > 0 then
                local gone = min(skip, there)
                skip, there = skip - gone, there - gone
            end
            local take = min(there, m - got)
            if take > 0 then
                cost, got = cost + take * tier[1], got + take
            end
            if m - got <= SMALL then
                break
            end
        end
        local short = m - got
        if short > SMALL then
            return cost + short * o.tiers[#o.tiers][1], short, 0
        end
        return cost, 0, 0
    end
    local short = 0
    if o.source ~= 'vendor' and o.listed then
        local there = max(0, o.listed - after)
        short = m - there > SMALL and m - there or 0
    end
    return o.price * m, short, 0
end
-- (Crafts.lua: what a making's units of a material cost up a live reading's tiers, the same walk)
ns.chain_buying = buying

-- how many units of an item cost the same each, whoever bought before: the first tier's, the units the
-- data lists; all of a vendor's (and of an item with no price)
local function flat(walk, id)
    local o = offer(walk, id)
    if not o or o.source == 'vendor' or o.vendor and o.price >= o.vendor then
        return math.huge
    elseif o.tiers then
        return o.tiers[1][2]
    end
    return o.listed or math.huge
end

-- What one unit brings sold, after the cut, at a price that is not only asked (as Crafts.lua takes a
-- product's); nil when there is none
local function sell_net(walk, id)
    local net = walk.sells[id]
    if net == nil then
        local o = offer(walk, id)
        local price = o and o.source ~= 'vendor' and o.price or nil
        if price and ns.asking_price then
            local ok, asked_only, usual, _, cleaned = pcall(ns.asking_price, tostring(id), price)
            if ok then
                price = cleaned or price
                if asked_only and usual then
                    price = max(1, floor(usual + .5))
                end
            end
        end
        net = price and floor(price * (100 - CUT) / 100) or false
        walk.sells[id] = net
    end
    return net or nil
end

-- what h units in the bags are counted at, and as what: 'own' (what the player paid), 'market' (what
-- they would bring sold), 'vendor' (what a vendor pays); nil and 'none' when nothing says (unknown)
local function bag_value(walk, id, h)
    if ns.held_cost then
        local ok, each, basis = pcall(ns.held_cost, id, h, 'bags')
        if ok and type(each) == 'number' and basis ~= 'made_part' then
            return each * h, 'own'
        end
    end
    local net = sell_net(walk, id)
    if net then
        -- (no more than a vendor asks for it: it is had for that again)
        local o = offer(walk, id)
        return min(net, o and o.vendor or net) * h, 'market'
    end
    local pays = vendor_pays(id)
    if pays then
        return pays * h, 'vendor'
    end
    return nil, 'none'
end

local function copy(t)
    local out = {}
    for k, v in pairs(t) do
        out[k] = v
    end
    return out
end

-- a way {cost, short} better than another: one with a cost first, then one that is all to be had, then
-- the cheaper; a tie is not better
local function better(a, b)
    if not (a and a.cost) then
        return false
    elseif not (b and b.cost) then
        return true
    elseif (a.short > SMALL) ~= (b.short > SMALL) then
        return a.short <= SMALL
    end
    return a.cost < b.cost
end

-- units of items together ([id] = units): b's added to a
local function add_to(a, b)
    for id, units in pairs(b) do
        a[id] = (a[id] or 0) + units
    end
end

-- The cheapest way to n units of an item, made after `made` makings above it: a node {id, n, bags
-- (units from the bags), bag_cost (nil: unknown), bag_basis, rest (units to buy or make), way ('bags',
-- 'buy', 'make', 'unknown'), cost (nil: unknown), short (units not to be had, under it), buy {cost,
-- short, source}, make {recipe, crafts (whole), over (units left over), parts, cost, short} (the way
-- chosen, or the cheapest when buying is), maybe (a price under it is not read just now), buys ([id] =
-- units bought under it), ids ([id] = units priced of every item under it, every way tried)}.
-- st: the chain so far: left ([id] = what the bags still hold; only with st.bags), taken ([id] = units
-- the chain already buys).
-- What was worked out of a material is kept ([made][id][n] = node) where nothing in it hung on the way
-- to it: no bags, no units of the chain bought before it that pushed its own past the first tier (or
-- past what the data lists), no circle left out, the walk's room not used up (walk.impure counts those).
-- It is used again only where its items still fit in the first tier after what the chain buys already,
-- and (counting the bags) none of them is held. Recipes share materials (bars, cloth): most chains are
-- worked out once.
local solve
solve = function(walk, st, id, n, made, path)
    local of_item = walk.memo[made][id]
    local kept = of_item and of_item[n]
    if kept then
        local fits = true
        for seen, units in pairs(kept.ids) do
            local before = st.taken[seen] or 0
            if before > 0 and before + units > flat(walk, seen) or st.bags and (held_now(walk, seen)) > 0 then
                fits = false
                break
            end
        end
        if fits then
            add_to(st.taken, kept.buys)
            return kept
        end
    end
    local impure = walk.impure
    walk.nodes = walk.nodes + 1
    local node = {id = id, n = n, buys = {}, ids = {[id] = 0}}
    local h = 0
    if st.bags then
        -- (the bags' units first, then the bank's: node.bank, those of node.bags that lie in the bank)
        local held, in_bags = held_now(walk, id)
        if held > 0 then
            walk.impure = walk.impure + 1
            local have, have_bags = st.left[id] or held, st.left_bags[id] or in_bags
            h = min(have, n)
            if h > SMALL then
                local from_bags = min(have_bags, h)
                st.left[id], st.left_bags[id] = have - h, have_bags - from_bags
                node.bags = h
                node.bank = h - from_bags > SMALL and h - from_bags or nil
                node.bag_cost, node.bag_basis = bag_value(walk, id, h)
            else
                st.left[id], h = have, 0
            end
        end
    end
    local m = n - h
    node.rest = m
    if m <= SMALL then
        node.way, node.cost, node.short, node.rest = 'bags', node.bag_cost, 0, 0
        local o = offer(walk, id)
        node.maybe = node.bag_basis == 'market' and o ~= nil and o.source ~= 'live'
        return node
    end
    local o = offer(walk, id)
    local after = st.taken[id] or 0
    if o then
        node.ids[id] = m
        if after > 0 and after + m > flat(walk, id) then
            walk.impure = walk.impure + 1
        end
        local cost, short, at_vendor = buying(o, m, after)
        -- (sure: read just now, or all of it a vendor's known price)
        node.buy = {cost = cost, short = short, source = o.source, listed = o.listed, vendor = at_vendor > 0 or nil, guess = o.guess,
            sure = o.source == 'live' or m - at_vendor <= SMALL}
    end
    -- (making: by a recipe known, not past STEPS makings, none that takes what is on the way here)
    local list = made < STEPS and walk.makers[id]
    if list and walk.nodes >= NODES then
        -- (the walk's room is used up: bought, and not kept, as another walk might have made it)
        list, walk.impure, walk.cut = nil, walk.impure + 1, true
    end
    local best, best_st
    if list then
        local was = path[id]
        path[id] = true
        for _, recipe in ipairs(list) do
            local circle = false
            for _, reagent in ipairs(recipe.reagents) do
                circle = circle or path[reagent[1]] == true
            end
            if circle then
                walk.impure = walk.impure + 1
            elseif recipe.least > 0 then
                local trial = {left = copy(st.left), left_bags = copy(st.left_bags), taken = copy(st.taken), bags = st.bags}
                -- (whole makings, enough by the least one yields; what is over is not counted)
                local crafts = ceil(m / recipe.least - SMALL)
                local make = {recipe = recipe, crafts = crafts, over = max(0, crafts * recipe.yield - m), parts = {}, cost = 0, short = 0,
                    maybe = false, buys = {}}
                for i, reagent in ipairs(recipe.reagents) do
                    local part = solve(walk, trial, reagent[1], reagent[2] * crafts, made + 1, path)
                    make.parts[i] = part
                    make.cost = make.cost and part.cost and make.cost + part.cost or nil
                    make.short = make.short + part.short
                    make.maybe = make.maybe or part.maybe
                    add_to(make.buys, part.buys)
                    add_to(node.ids, part.ids)
                end
                if better(make, best) then
                    best, best_st = make, trial
                end
            end
        end
        path[id] = was
    end
    node.make = best
    local buy = node.buy
    if best and better(best, buy) then
        -- (the saving is against the price to buy: not read just now, it is "probably")
        node.way, node.cost, node.short = 'make', best.cost, best.short
        node.maybe = best.maybe or buy ~= nil and not buy.sure
        node.buys = best.buys
        st.left, st.left_bags, st.taken = best_st.left, best_st.left_bags, best_st.taken
    elseif buy then
        node.way, node.cost, node.short, node.maybe = 'buy', buy.cost, buy.short, not buy.sure
        node.buys[id] = m
        st.taken[id] = after + m
    else
        node.way, node.short = 'unknown', 0
    end
    if node.cost and node.bags then
        node.cost = node.bag_cost and node.cost + node.bag_cost or nil
    end
    node.maybe = node.maybe or node.bag_basis == 'market' and o ~= nil and o.source ~= 'live'
    if walk.impure == impure then
        if not of_item then
            of_item = {}
            walk.memo[made][id] = of_item
        end
        of_item[n] = node
    end
    return node
end

-- The walk of one ns.crafts: the recipes known, and what was looked up of prices and materials (each
-- once). Kept for the next walks too (none of it hangs on the bags), until a price is read or comes anew (a vendor's too),
-- the recipes are read, or SHARED_SECONDS pass (a reading ages without a new one).
local shared, shared_key
function ns.chain_walk()
    local list = makers()
    local made = ns.prices_made and ns.prices_made()
    local key = tostring(ns.live_version and ns.live_version() or 0) .. ':' .. tostring(made) .. ':' .. tostring(index_key)
        .. ':' .. ns.vendor_version() .. ':' .. floor(GetTime() / SHARED_SECONDS)
    if not shared or shared_key ~= key then
        shared, shared_key = {offers = {}, sells = {}, memo = {}}, key
        for step = 1, STEPS do
            shared.memo[step] = {}
        end
    end
    return {makers = list, offers = shared.offers, sells = shared.sells, memo = shared.memo, held = {}, in_bags = {}, nodes = 0, impure = 0}
end

-- every node of a chain, the deepest last, with its depth (1: a material of the recipe)
local function each_node(parts, f, depth)
    depth = depth or 1
    for _, node in ipairs(parts) do
        f(node, depth)
        if node.way == 'make' then
            each_node(node.make.parts, f, depth + 1)
        end
    end
end

-- What to buy for one making in all: {{id, units, cost (up the tiers, all the chain's units together),
-- short, listed, vendor (true: of a vendor, all or some)}}, the dearest first; what it costs together; and the makings the listings (and the
-- bags, counting them) allow (nil when no listing says how many there are)
local function shopping(walk, parts, bags)
    local buys, need, order = {}, {}, {}
    each_node(parts, function(node)
        local id = node.id
        if not need[id] then
            order[#order + 1] = id
            need[id] = 0
        end
        need[id] = need[id] + (node.bags or 0) + (node.way == 'buy' and node.rest or 0)
    end)
    for _, part in ipairs(parts) do
        add_to(buys, part.buys)
    end
    local list, total, cap = {}, 0, nil
    for _, id in ipairs(order) do
        local units = buys[id] or 0
        local o = offer(walk, id)
        if units > SMALL and o then
            local cost, short, at_vendor = buying(o, units, 0)
            list[#list + 1] = {id = id, units = units, cost = cost, short = short, listed = o.listed,
                vendor = at_vendor > 0 or nil, all_vendor = at_vendor >= units - SMALL or nil}
            total = total + cost
        end
        if need[id] > SMALL and o and o.listed and o.source ~= 'vendor' and not o.vendor then
            local times = floor((o.listed + (bags and walk.held[id] or 0)) / need[id] + SMALL)
            cap = cap and min(cap, times) or times
        end
    end
    sort(list, function(a, b)
        if a.cost ~= b.cost then
            return a.cost > b.cost
        end
        return a.id < b.id
    end)
    return list, total, cap
end

-- A chain worked out: by the market alone, or (bags) taking from the bags first
local function build(row, walk, bags)
    walk.nodes, walk.cut = 0, false
    local st, path = {left = {}, left_bags = {}, taken = {}, bags = bags}, {[row.item] = true}
    local chain = {parts = {}, route = false, steps = 1, maybe = false, vendor = false, short = false, bags = bags}
    local known = true
    for i, reagent in ipairs(row.reagents) do
        local part = solve(walk, st, reagent[1], reagent[2], 1, path)
        chain.parts[i] = part
        known = known and part.cost ~= nil
    end
    local held = 0
    each_node(chain.parts, function(node, depth)
        if node.way == 'make' then
            chain.route, chain.steps = true, max(chain.steps, depth + 1)
            node.net = sell_net(walk, node.id)
        elseif node.way == 'unknown' then
            chain.unknown = chain.unknown or node.id
        end
        if node.bags then
            if node.bag_cost then
                held = held + node.bag_cost
            else
                chain.unvalued = chain.unvalued or node.id
            end
        end
        chain.maybe = chain.maybe or node.maybe == true
        chain.vendor = chain.vendor or node.way == 'buy' and node.buy.guess == true
    end)
    local bought
    chain.shop, bought, chain.cap = shopping(walk, chain.parts, bags)
    for _, item in ipairs(chain.shop) do
        chain.short = chain.short or item.short > SMALL
    end
    -- (the cost is what the shopping list costs, every unit up the tiers once, and the bags' units)
    chain.bought, chain.held = bought, held
    chain.cost = known and not chain.unvalued and bought + held or nil
    chain.cut = walk.cut
    return chain
end

-- The way to a recipe's materials by the market (Crafts.lua, for each of its recipes, while it works
-- them out): nil when none of its materials is made by a recipe the player knows (then nothing
-- changes). Else {parts (a node a material), cost (nil: unknown), route (true: something is made),
-- steps (makings in a row, the recipe's own included), unknown (an item without price or recipe),
-- short (more is needed than is listed: then it is no tip), cap (makings the listings allow), maybe,
-- vendor, cut (the walk was not done whole), shop, bought}.
function ns.chain_route(row, walk)
    if not (walk and row and row.reagents) then
        return nil
    end
    local any = false
    for _, reagent in ipairs(row.reagents) do
        any = any or walk.makers[reagent[1]] ~= nil
    end
    if not any then
        return nil
    end
    return build(row, walk, false)
end

-- the chain with the bags: worked out when it is asked for (a few rows are shown), once a chain
local function bagged(row)
    local chain = row.chain
    if chain.with_bags == nil then
        chain.with_bags = build(row, ns.chain_walk(), true)
    end
    return chain.with_bags
end

-- whether a chain is a tip: something made, its cost known, all of it listed
local function counts(chain)
    return chain and chain.route and chain.cost ~= nil and not chain.short
end

-- the mark of a tip that rests on a chain, for the journal (j=: the makings in a row); nil for none
function ns.chain_mark(row)
    local chain = row and row.chain
    return counts(chain) and chain.steps or nil
end

-- (Crafts.lua: whether the chain's cost stands for the recipe's)
ns.chain_counts = counts

-- the character that makes it, where it is another
local function maker_name(recipe)
    return not recipe.mine and (split(recipe.who)) or nil
end

-- What a recipe's chain changes, in sentences (a list; nil without a chain): whether it only pays by
-- the chain or pays more by it, what making a material saves (and what is left over, and whether a
-- making yields the same), where buying is cheaper though the player could make it, where to stop
-- because a material made brings more than the product, what is not listed enough, an unknown cost,
-- what the bags change and at what they are counted, and how old the prices are.
function ns.chain_words(row)
    local chain = row and row.chain
    if not chain then
        return nil
    end
    local said, money = {}, ns.money
    local maybe = chain.maybe and L.CHAIN_MAYBE or ''
    if counts(chain) then
        if row.chain_new then
            said[#said + 1] = row.plain_cost and format(L.CHAIN_NEW, money(row.plain_cost), money(chain.cost))
                or format(L.CHAIN_NEW_UNBOUGHT, money(chain.cost))
        elseif row.plain_profit and row.profit and row.profit > row.plain_profit then
            said[#said + 1] = format(L.CHAIN_BETTER, money(row.plain_profit), money(row.profit))
        end
    end
    local makes, buys, mailed = 0, 0, nil
    each_node(chain.parts, function(node)
        local per_make = node.make and node.make.cost and node.rest > SMALL and node.make.cost / node.rest
        if node.way == 'make' and per_make and makes < MOST_SAID then
            makes = makes + 1
            local recipe = node.make.recipe
            local who = maker_name(recipe)
            mailed = mailed or who
            local buy, name = node.buy, name_of(node.id)
            if buy and buy.short <= SMALL then
                local total = buy.cost - node.make.cost
                said[#said + 1] = who and format(L.CHAIN_MAKE_BY, name, who, maybe, money(total / node.rest), money(total))
                    or format(L.CHAIN_MAKE, name, maybe, money(total / node.rest), money(total))
            else
                said[#said + 1] = who and format(L.CHAIN_MAKE_ONLY_BY, name, who, maybe, money(per_make))
                    or format(L.CHAIN_MAKE_ONLY, name, maybe, money(per_make))
            end
            if recipe.least < recipe.most then
                said[#said + 1] = format(L.CHAIN_VARIES, name, recipe.least, recipe.most, recipe.least)
            end
            if node.make.over > SMALL then
                said[#said + 1] = format(L.CHAIN_OVER, units_text(node.make.over), name)
            end
        elseif node.way == 'buy' and per_make and buys < MOST_SAID and node.buy.short <= SMALL then
            buys = buys + 1
            said[#said + 1] = format(L.CHAIN_BUY, name_of(node.id), money(node.buy.cost / node.rest), money(per_make))
        end
    end)
    if mailed then
        said[#said + 1] = format(L.CHAIN_MAIL, mailed)
    end
    -- (a material made, at any step, that brings more sold than what the product brings over the
    -- other materials: the one that brings the most more)
    if counts(chain) and row.brings then
        local stop, gain, rest_of
        each_node(chain.parts, function(node)
            if node.way == 'make' and node.net and node.cost then
                local alone = node.net * node.n
                local rest = row.brings - (chain.cost - node.cost)
                if alone > rest and (not gain or alone - rest > gain) then
                    stop, gain, rest_of = node, alone - rest, rest
                end
            end
        end)
        if stop then
            said[#said + 1] = format(L.CHAIN_STOP, name_of(stop.id), money(stop.net * stop.n), money(max(0, rest_of)))
        end
    end
    if chain.route then
        local shorts = 0
        for _, item in ipairs(chain.shop) do
            if item.short > SMALL and shorts < MOST_SAID then
                shorts = shorts + 1
                said[#said + 1] = format(L.CHAIN_SHORT, name_of(item.id), units_text(max(0, item.units - item.short)), units_text(item.units))
            end
        end
        if shorts > 0 then
            said[#said + 1] = L.CHAIN_NO_TIP
        elseif chain.cap and chain.cap >= 1 and chain.cap < CAP_SAY then
            said[#said + 1] = chain.cap == 1 and L.CHAIN_CAP_ONE or format(L.CHAIN_CAP, chain.cap)
        end
    end
    if chain.unknown then
        said[#said + 1] = format(L.CHAIN_UNKNOWN, name_of(chain.unknown))
    end
    -- (what the bags change: said apart, never in the figures above)
    if counts(chain) then
        local with = bagged(row)
        local own, market, unvalued, banked = {}, {}, {}, {}
        each_node(with.parts, function(node)
            if node.bags then
                local list = node.bag_basis == 'own' and own or node.bag_basis == 'none' and unvalued or market
                list[#list + 1] = format(L.CHAIN_UNITS, units_text(node.bags), name_of(node.id))
            end
            if node.bank then
                banked[#banked + 1] = format(L.CHAIN_UNITS, units_text(node.bank), name_of(node.id))
            end
        end)
        if #unvalued > 0 then
            said[#said + 1] = format(L.CHAIN_BAGS_NONE, concat(unvalued, ', '))
        elseif with.cost and #own + #market > 0 and with.cost < chain.cost then
            said[#said + 1] = format(L.CHAIN_BAGS_COST, money(with.cost))
        end
        if #own > 0 then
            said[#said + 1] = format(L.CHAIN_BAGS_OWN, concat(own, ', '))
        end
        if #market > 0 then
            said[#said + 1] = format(L.CHAIN_BAGS_MARKET, concat(market, ', '))
        end
        -- (of those, what lies in the bank: to be fetched before a making, the game crafts from the bags)
        if #banked > 0 then
            said[#said + 1] = format(L.CHAIN_BANK, concat(banked, ', '))
        end
    end
    if #said > 0 and chain.maybe then
        local made = ns.prices_made and ns.prices_made()
        said[#said + 1] = made and format(L.CHAIN_DATA, ns.age_text(max(0, ns.now() - made))) or L.CHAIN_DATA_UNDATED
    end
    if #said > 0 and chain.vendor then
        said[#said + 1] = L.CHAIN_VENDOR
    end
    return #said > 0 and said or nil
end

-- The chain as lines under the curve ({label, value}): a line a material, indented by its step, how it
-- is got and what it costs (the bags taken first); then what to buy in all. {} without a chain that
-- makes something.
function ns.chain_lines(row)
    local chain, lines = row and row.chain, {}
    if not (chain and chain.route) then
        return lines
    end
    local with = counts(chain) and bagged(row) or chain
    local money = ns.money
    local function add(label, value)
        if #lines < MOST_LINES then
            lines[#lines + 1] = {label, value}
        end
    end
    add(HEADING .. L.CHAIN_D_ROUTE .. '|r', '')
    each_node(with.parts, function(node, depth)
        local value
        if node.way == 'make' then
            local who = maker_name(node.make.recipe)
            value = who and format(L.CHAIN_D_MAKE_BY, who, money(node.make.cost or 0)) or format(L.CHAIN_D_MAKE, money(node.make.cost or 0))
        elseif node.way == 'buy' then
            value = format(L.CHAIN_D_BUY, money(node.buy.cost)) .. (node.buy.short > SMALL and '  ' .. ORANGE .. L.CHAIN_D_SHORT .. '|r'
                or node.buy.vendor and '  ' .. GRAY .. L.W_VENDOR .. '|r' or '')
        elseif node.way == 'bags' then
            value = GRAY .. (node.bag_cost and format(L.CHAIN_D_BAGS, money(node.bag_cost)) or L.CHAIN_D_BAGS_NONE) .. '|r'
        else
            value = GRAY .. L.CHAIN_D_UNKNOWN .. '|r'
        end
        if node.bags and node.way ~= 'bags' then
            value = value .. '  ' .. GRAY .. format(L.CHAIN_D_HELD, units_text(node.bags)) .. '|r'
        end
        if node.bank then
            value = value .. '  ' .. GRAY .. format(L.CHAIN_D_BANK, units_text(node.bank)) .. '|r'
        end
        add(string.rep('   ', depth - 1) .. '\194\183 ' .. units_text(node.n) .. 'x ' .. name_of(node.id), value)
    end)
    if chain.cut or with.cut then
        add(ORANGE .. L.CHAIN_D_CUT .. '|r', '')
    end
    add(HEADING .. L.CHAIN_D_SHOP .. '|r', '')
    for _, item in ipairs(with.shop) do
        add(units_text(item.units) .. 'x ' .. name_of(item.id), money(item.cost)
            .. (item.short > SMALL and '  ' .. ORANGE .. format(L.CHAIN_D_ONLY, units_text(max(0, item.units - item.short))) .. '|r'
                or item.vendor and '  ' .. GRAY .. L.W_VENDOR .. '|r' or ''))
    end
    if #with.shop == 0 then
        add(GRAY .. L.CHAIN_D_SHOP_NONE .. '|r', '')
    else
        add(L.CHAIN_D_SHOP_SUM, money(with.bought))
    end
    return lines
end

-- The shopping list of a chain that is a tip, less what the bags hold, for the companion's list at the
-- right: {{id, units, cost, short, vendor}}; {} else
function ns.chain_shop(row)
    local chain = row and row.chain
    return counts(chain) and bagged(row).shop or {}
end
