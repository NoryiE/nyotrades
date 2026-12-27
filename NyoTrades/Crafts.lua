-- Professions: what the character can make, what its materials cost at the auction house and what the
-- thing made sells for. No window here (Window\CraftsTab.lua's Professions tab shows it).
--
-- The game says a profession's recipes only while its window is open. So they are read whenever one is
-- opened (and when its list changes), and kept by character in NyoTradesDB.recipes: a line a recipe
-- ("profession;learned 0/1;difficulty 0-3;item made;made at least;at most;reagent:units,…;name"). A recipe
-- that makes no item (an enchantment) is left out, and so are the recipes of another's window (a link,
-- the guild's, an NPC's).
-- How the game is asked: C_TradeSkillUI (GetAllRecipeIDs, GetRecipeInfo, GetRecipeSchematic), as
-- TradeSkillMaster does on the same client (LibTSMWoW, TradeSkill.lua); where a client has only the
-- older functions (GetNumTradeSkills and the like), those. Every call is guarded: a recipe the game
-- raises an error for is left out, not the whole list.
-- A known limit: a material slot that takes one of several items (alternatives) is kept as its first
-- item only. A making done with another of them is not written down by Made.lua (the first item did not
-- go from the bags, so the bags do not confirm it): skipped, never written with the wrong material.
--
-- What a recipe makes: the units it makes (the middle of least and most) at the item's lowest price now
-- (a live reading's, else the data's market), less the auction house's cut, less what its materials cost
-- now (below). A material the auction house does not list is taken as a vendor's: what a vendor
-- pays for it times VENDOR_TIMES, a guess (the game does not say what a vendor asks), and said as one.
-- A material with neither has no price, and the recipe no profit. Where a vendor's own price is known and his
-- stock has no limit (Vendors.lua), no unit is counted dearer than that: no guess then, and said as a vendor's.
--
-- The price level (Level.lua) beside the price now. What an item's level carries at most (ceiling,
-- below): the recent level where the level stands or moves, the level before a jump; nothing for a dip,
-- swings, a short history or none. The product is reckoned at its price now (sell_now), unless that
-- stands more than LEVEL_OVER percent over what its level carries: then at that figure (on_level), never
-- higher than the price now. A product whose level still falls keeps that profit, but its day's guess
-- (daily, the ranking) is taken by FALLING_FACTOR (falling). The materials cost what they cost now (that
-- is what the player pays: the units of one making up a live reading's tiers, as Chains.lua buys them;
-- without a reading the data's market). Of those bought at the auction house on the recipe's way (not a
-- vendor's, not one the counted chain makes), the one whose units cost MATERIAL_OVER percent or more
-- over those units at what its level carries and adds most to a making is kept as dear, where that comes
-- to MATERIAL_SHARE percent of the making's cost at least; likewise the one clearly cheap now (cheap:
-- MATERIAL_OVER percent or more under a steady, lower or higher level, or under the band before a dip;
-- not under a falling one, it may fall further).
-- What a chosen recipe says of all that, by rank as an item's notes (ItemText.lua): ns.craft_notes.
local _, ns = ...
local L = ns.L

local ipairs, pairs, sort, type, tonumber, tostring, floor, min, max, format, strmatch, gmatch, select, pcall = ipairs, pairs, sort, type,
    tonumber, tostring, floor, min, max, format, strmatch, gmatch, select, pcall

local CUT = ns.game.cut -- percent the auction house keeps of a sale (Game.lua)
local VENDOR_TIMES = 4
local READ_AFTER = .5 -- seconds after the game says a profession's list is there
local KEEP_SECONDS = 5 -- how long what was worked out is kept
-- what the bags hold changed: worked out anew once they have been still this long (an estimate; making
-- many in a row changes them every second or two, and each time anew would be a walk each)
local BAG_SETTLE = 1
-- percent a product's price now may stand over what its level carries before the profit is reckoned at
-- the level instead
local LEVEL_OVER = 10
-- percent a material's price now stands over (under) what its level carries to be dear (cheap) now
local MATERIAL_OVER = 15
-- percent of a making's cost a dear (cheap) material must add (save) at least to be said
local MATERIAL_SHARE = 5
-- what is left of a recipe's day's guess while its product's level still falls (as Deals.lua's
-- LEVEL_FACTOR takes off a deal's trust then; Gear.lua mirrors that)
local FALLING_FACTOR = .8

local frame
local version = 0 -- moves when recipes are read
local pending = false

local function redraw()
    if ns.watch_refresh then
        ns.watch_refresh()
    end
end

-- this character's recipes: [recipe] = its line
local function book()
    if type(NyoTradesDB) ~= 'table' or not ns.game.crafting then
        return {}
    end
    if type(NyoTradesDB.recipes) ~= 'table' then
        NyoTradesDB.recipes = {}
    end
    local who = (UnitName and UnitName('player') or '?') .. '-' .. (GetRealmName and GetRealmName() or '?')
    if type(NyoTradesDB.recipes[who]) ~= 'table' then
        NyoTradesDB.recipes[who] = {}
    end
    return NyoTradesDB.recipes[who]
end

local function keep(recipes, id, profession, learned, difficulty, item, least, most, reagents, name)
    if type(item) ~= 'number' or item <= 0 or type(name) ~= 'string' or name == '' or #reagents == 0 then
        return
    end
    least = type(least) == 'number' and least > 0 and least or 1
    most = type(most) == 'number' and most >= least and most or least
    local parts = {}
    for i, reagent in ipairs(reagents) do
        parts[i] = reagent[1] .. ':' .. reagent[2]
    end
    recipes[id] = format('%s;%d;%d;%d;%d;%d;%s;%s', (profession:gsub(';', ',')), learned and 1 or 0, difficulty, item, least, most,
        table.concat(parts, ','), name)
    return true
end

local function item_of(link)
    return type(link) == 'string' and tonumber(strmatch(link, 'item:(%d+)')) or nil
end

-- the window open read by the game's newer functions; the count of recipes kept, nil when it is not ours
-- or not ready
local function read_new(api, recipes)
    if (api.IsTradeSkillLinked and api.IsTradeSkillLinked()) or (api.IsTradeSkillGuild and api.IsTradeSkillGuild())
        or (api.IsNPCCrafting and api.IsNPCCrafting()) or (api.IsTradeSkillReady and not api.IsTradeSkillReady()) then
        return
    end
    local ok, base = pcall(api.GetBaseProfessionInfo or error)
    local profession = ok and type(base) == 'table' and type(base.professionName) == 'string' and base.professionName or '?'
    local basic = Enum and Enum.CraftingReagentType and Enum.CraftingReagentType.Basic
    local count = 0
    for _, id in ipairs(api.GetAllRecipeIDs() or {}) do
        local got, info = pcall(api.GetRecipeInfo, id)
        local made, schematic = pcall(api.GetRecipeSchematic, id, false)
        if got and made and type(info) == 'table' and type(schematic) == 'table' then
            local reagents = {}
            for _, slot in ipairs(type(schematic.reagentSlotSchematics) == 'table' and schematic.reagentSlotSchematics or {}) do
                local first = type(slot.reagents) == 'table' and slot.reagents[1]
                if type(first) == 'table' and type(first.itemID) == 'number' and slot.required ~= false
                    and (basic == nil or slot.reagentType == nil or slot.reagentType == basic)
                    and type(slot.quantityRequired) == 'number' and slot.quantityRequired > 0 then
                    reagents[#reagents + 1] = {first.itemID, slot.quantityRequired}
                end
            end
            local difficulty = type(info.relativeDifficulty) == 'number' and max(0, min(3, info.relativeDifficulty)) or 3
            if keep(recipes, id, profession, info.learned ~= false, difficulty, schematic.outputItemID, schematic.quantityMin,
                schematic.quantityMax, reagents, info.name or schematic.name) then
                count = count + 1
            end
        end
    end
    return count
end

-- the same by the older functions (a recipe has no ID there: kept by the item it makes)
local OLD_DIFFICULTY = {optimal = 0, medium = 1, easy = 2, trivial = 3}
local function read_old(recipes)
    local profession = GetTradeSkillLine and GetTradeSkillLine()
    if type(profession) ~= 'string' or profession == '' or profession == 'UNKNOWN' or (IsTradeSkillLinked and IsTradeSkillLinked()) then
        return
    end
    local count = 0
    for i = 1, GetNumTradeSkills() or 0 do
        local name, kind = GetTradeSkillInfo(i)
        local item = kind ~= 'header' and GetTradeSkillItemLink and item_of(GetTradeSkillItemLink(i))
        if item then
            local reagents = {}
            for at = 1, GetTradeSkillNumReagents and GetTradeSkillNumReagents(i) or 0 do
                local reagent = item_of(GetTradeSkillReagentItemLink(i, at))
                local units = select(3, GetTradeSkillReagentInfo(i, at))
                if reagent and type(units) == 'number' and units > 0 then
                    reagents[#reagents + 1] = {reagent, units}
                end
            end
            local least, most = 1, 1
            if GetTradeSkillNumMade then
                least, most = GetTradeSkillNumMade(i)
            end
            if keep(recipes, 'i' .. item, profession, true, OLD_DIFFICULTY[kind] or 3, item, least, most, reagents, name) then
                count = count + 1
            end
        end
    end
    return count
end

local function read()
    pending = false
    if type(NyoTradesDB) ~= 'table' then
        return
    end
    local api = C_TradeSkillUI
    local recipes, count = book(), nil
    if api and api.GetAllRecipeIDs and api.GetRecipeInfo and api.GetRecipeSchematic then
        local ok, n = pcall(read_new, api, recipes)
        count = ok and n or nil
    elseif GetNumTradeSkills and GetTradeSkillInfo and GetTradeSkillReagentInfo and GetTradeSkillReagentItemLink then
        local ok, n = pcall(read_old, recipes)
        count = ok and n or nil
    end
    if count and count > 0 then
        version = version + 1
        redraw()
    end
end

-- a line as a recipe: {recipe, profession, learned, difficulty, item, least, most, reagents {{id, units}}, name}
local function parse(id, line)
    local profession, learned, difficulty, item, least, most, reagents, name =
        strmatch(type(line) == 'string' and line or '', '^([^;]*);([01]);(%d);(%d+);(%d+);(%d+);([%d:,]+);(.+)$')
    if not profession then
        return
    end
    local list = {}
    for reagent, units in gmatch(reagents, '(%d+):(%d+)') do
        list[#list + 1] = {tonumber(reagent), tonumber(units)}
    end
    return {recipe = id, profession = profession, learned = learned == '1', difficulty = tonumber(difficulty), item = tonumber(item),
        least = tonumber(least), most = tonumber(most), reagents = list, name = name}
end

-- what one of an item costs now: the lowest of a live reading, else the data's market; nil when neither
local function price_now(id)
    local key = tostring(id)
    local reading = ns.live(key)
    if reading and reading.tiers[1] then
        return reading.tiers[1][1]
    end
    local e = ns.price(key)
    return e and e.market or nil
end

-- While ns.crafts works with known prices only (its second argument: Stock.lua at logout), no item's data
-- is asked of the server: an item whose data the client has not cached is not looked up, and is noted in
-- `missed` (the rows that needed it are marked: row.lookup)
local lookups_off, missed = false, {}

-- what a vendor pays for one; nil when no vendor buys it (or, known prices only, when its data is not cached)
local function vendor_pays(id)
    if lookups_off and not (C_Item and C_Item.IsItemDataCachedByID and C_Item.IsItemDataCachedByID(id)) then
        missed[id] = true
        return nil
    end
    local get = C_Item and C_Item.GetItemInfo or GetItemInfo
    local pays = get and select(11, get('item:' .. id))
    return type(pays) == 'number' and pays > 0 and pays or nil
end

-- what a vendor is guessed to ask for an item the auction house does not list; nil when no vendor buys it
local function vendor_price(id)
    local pays = vendor_pays(id)
    return pays and pays * VENDOR_TIMES or nil
end

local function carried(id)
    local count = C_Item and C_Item.GetItemCount or GetItemCount
    return count and tonumber((count(id))) or 0
end

-- What an item's price level carries at most, in whole copper: the recent level where the level stands
-- or moves (steady, lower, higher, rising, falling), the level before a jump (a jump of a few days may
-- not hold); nil for a dip, swings, a short history, an unknown level or none (the price now stands).
-- (Snipes.lua's CARRIES is the other side of this: a level that lets a reference go up, so neither a
-- level still falling nor a jump. As a ceiling over a price, a falling level's recent figure is the
-- surest, and a jump's band the level that held.)
local CEILING = {steady = 'recent', lower = 'recent', higher = 'recent', rising = 'recent', falling = 'recent', jump = 'old'}
local function ceiling(lv)
    local field = lv and CEILING[lv.kind]
    local value = field and lv[field]
    return value and max(1, floor(value + .5)) or nil
end

-- whether a recipe's material (its i-th) is bought at the auction house on its way: priced, not a
-- vendor's, not one the counted chain makes instead (Chains.lua)
local function at_house(row, i)
    local reagent = row.reagents[i]
    local part = ns.chain_counts and ns.chain_counts(row.chain) and row.chain.parts[i]
    return reagent.price ~= nil and not reagent.vendor and not reagent.at_vendor and not (part and part.way == 'make')
end

-- What one unit of an item held brings sold, after the cut, reckoned as a recipe's product is (below):
-- price, its price now (nil: none at the auction house), as the goods take it (bait left out, one only
-- asked at its usual price), no higher than top (what its level carries) where it stands more than
-- LEVEL_OVER over that; second value 'market'. Where a vendor pays more, or the auction house has no
-- price, what a vendor pays, 'vendor'. nil where neither says. (ns.craft_judge: what held materials would
-- bring sold instead)
local function sell_value(id, price, top)
    if price and ns.asking_price then
        local asked_only, usual, _, cleaned = ns.asking_price(tostring(id), price)
        price = asked_only and usual and max(1, floor(usual + .5)) or cleaned or price
    end
    if price and top and price * 100 > top * (100 + LEVEL_OVER) then
        price = top
    end
    local net, pays = price and floor(price * (100 - CUT) / 100), vendor_pays(id)
    if pays and not (net and net >= pays) then
        return pays, 'vendor'
    end
    return net, net and 'market' or nil
end

-- the same of a material held: no more than a vendor asks for one without a limit (Vendors.lua), as it is had for
-- that again; so holding a vendor's goods never speaks for selling them instead of making
local function held_value(id, price, top)
    local net, cost = sell_value(id, price, top), ns.vendor_cost(id)
    return net and cost and min(net, cost) or net
end

-- The recipes of this character, each {key ("c" and the recipe), recipe, name, profession, learned,
-- difficulty (0: a skill point for sure … 3: none), item (made), item_key, yield (units made, the middle),
-- reagents {{id, units, price (of one, on average over the units of a making, nil when unknown), cost
-- (of those units), vendor (true: a guess by what a vendor pays), at_vendor (true: some of them, or all, at a
-- vendor's known price), net (what one unit held brings sold, after the cut: held_value), unit (what the row counts one unit for: its price, or its share of the
-- chain's cost where the chain counts)}},
-- unknown (how many reagents have no price), cost (of all reagents, nil with an unknown one), sell (the
-- lowest price of the item now, nil when not listed), brings (of the units made, after the cut), profit
-- (nil without cost or sell), percent (the profit of the cost), sold (units a day, the lower of Forever AH's and TSM's: ns.sold_a_day; nil without),
-- can (how many times the bags' materials make it: the game crafts from the bags alone), can_all (how
-- many times the bags' and the bank's together would, fetched first: Bank.lua; each reagent's have and
-- bank: its units in the bags and in the bank; short: its reading holds fewer units than a making
-- needs, the rest a guess), chain (Chains.lua's cheapest way to the materials,
-- by the market alone, nil when the player can make none of them; where it makes one and every unit
-- is listed, cost is its), plain_cost and
-- plain_profit (all bought), chain_new (pays only by the chain)}. Those that make a profit and sell first, by what
-- they are guessed to make in a day (the profit, less of it the less than once a day the item sells);
-- then the rest by their profit. Those whose product shows that it sells (sells: TSM's sold-a-day of
-- the rule sells_ok at least, the lower of Forever AH's and TSM's) before all others. A product's price that is only asked (one seller's
-- own, or far over usual with nothing to show it sells at it: ns.asking_price) is replaced by its usual
-- price, and the recipe marked on_usual. sell_now: the product's price now as the goods take it (bait
-- left out), whatever sell became; on_level, falling, dear and cheap ({id, percent, extra (copper a
-- making), price, level}): the price level's part, as the head of this file says. Second value, when
-- there are none: 'norecipes'.
-- A character has hundreds of recipes, and working them all out takes tens of milliseconds: so the
-- recipes are taken apart once (until they are read again), an item's price and count are asked once a
-- time, and what was worked out is kept for KEEP_SECONDS, whatever the rounds read meanwhile. What
-- the bags hold changing (BAG_UPDATE_DELAYED) lets it go at once, and so does what is remembered of
-- the bank (ns.bank_version).
-- (the professions' tab asks for it fresh; the start page, which only names a few to make, lets it
-- be KEEP_LONG seconds old)
local kept, kept_version, kept_at, kept_bank, kept_vendors
local bags_at -- when the bags last changed, while that has not been taken in
local KEEP_LONG = 30
local parsed, parsed_version
local function recipes()
    if parsed_version ~= version or not parsed then
        local rows = {}
        for id, line in pairs(book()) do
            local row = parse(id, line)
            if row then
                row.key, row.item_key, row.yield = 'c' .. tostring(id), tostring(row.item), (row.least + row.most) / 2
                rows[#rows + 1] = row
            end
        end
        -- (before the saved settings are there, there are none to keep)
        if type(NyoTradesDB) ~= 'table' then
            return rows
        end
        parsed, parsed_version = rows, version
    end
    return parsed
end
local vendor_of = {}

-- What `units` of a material cost bought now, given its price now (nil: none) and its live reading (with
-- tiers; false: none): up the reading's tiers (Chains.lua's walk), else the price times the units. Second
-- value: the units the reading lacks, counted at its dearest tier (0: none). nil without a price. Third value:
-- the units counted at a vendor's known price (cost: ns.vendor_cost's, nil: none known), those the house does not
-- have for less.
local function buy_units(units, price, reading, cost)
    if price and (reading or cost) then
        return ns.chain_buying({source = 'data', price = price, tiers = reading and reading.tiers or nil, vendor = cost}, units, 0)
    end
    return price and price * units or nil, 0, 0
end

-- A product's price as a recipe's row reckons it, from its price now and what its level carries (top):
-- a price only asked (ns.asking_price) at its usual price instead (on_usual), the cleaned price as the
-- goods take it (sell_now), no higher than top where it stands more than LEVEL_OVER over it (on_level).
-- sell, sell_now, on_usual, on_level; nil without a price.
local function product_sell(key, price, top)
    if not price then
        return nil
    end
    local sell, on_usual, on_level = price, nil, nil
    local asked_only, usual, _, cleaned = false, nil, nil, nil
    if ns.asking_price then
        asked_only, usual, _, cleaned = ns.asking_price(key, price)
        sell = cleaned or sell
    end
    local sell_now = sell
    if asked_only then
        sell, on_usual = max(1, floor(usual + .5)), true
    end
    if top and sell * 100 > top * (100 + LEVEL_OVER) then
        sell, on_level = top, true
    end
    return sell, sell_now, on_usual, on_level
end

-- what the units made bring at that price, after the cut
local function brings_of(sell, yield)
    return floor(yield * floor(sell * (100 - CUT) / 100))
end

-- A material's price as a row counts it, from its price now (nil: none at the house): that, else a
-- vendor's known one (cost), else a vendor's guess (vendor true; false: no vendor either). nil without any.
local function material_price(id, price, cost)
    local vendor = nil
    price = price or cost
    if not price then
        price = vendor_of[id]
        if not price then
            price = vendor_price(id)
            vendor_of[id] = price
        end
        vendor = price ~= nil
    end
    return price, vendor
end

-- the live reading a material's units are bought up (its tiers), false where none counts: a vendor's
-- guess or no price is no reading
local function material_reading(id, price, vendor)
    local reading = price and not vendor and ns.live(tostring(id)) or false
    return reading and reading.tiers[1] and ns.chain_buying and reading or false
end

-- an item's price level and what it carries (ceiling); nil, nil without a level
local function level_top(id)
    local lv = ns.level_of and ns.level_of(tostring(id))
    return lv, lv and ceiling(lv) or nil
end

-- The same reckoning for one item, outside a pass of ns.crafts, by the same functions as the pass below
-- (NyoTrades Professions' Retail window prices its quality tiers by these):
--   material_cost(id, units)  cost, vendor (true: a vendor's guess), short (true: the reading lacked
--                             units), at_vendor (true: some or all at a vendor's known price), as a row's
--                             reagent: price now or a vendor's, up a live reading
--   product_brings(id, yield) brings, sell, sell_now, on_usual, on_level, as a row's product
--   held_net(id)              what one unit held brings sold (held_value, with its level's ceiling)
local function material_cost(id, units)
    local known = ns.vendor_cost(id)
    local price, vendor = material_price(id, price_now(id), known)
    local cost, short, at_vendor = buy_units(units, price, material_reading(id, price, vendor), known)
    return cost, vendor, short > 0 or nil, at_vendor > 0 or nil
end
local function product_brings(id, yield)
    local _, top = level_top(id)
    local sell, sell_now, on_usual, on_level = product_sell(tostring(id), price_now(id), top)
    return sell and brings_of(sell, yield) or nil, sell, sell_now, on_usual, on_level
end
local function held_net(id)
    local _, top = level_top(id)
    return held_value(id, price_now(id), top)
end
local function crafts_now(fresh, known)
    if bags_at and GetTime() - bags_at >= BAG_SETTLE then
        kept, bags_at = nil, nil
    end
    -- (what the bank holds, remembered anew, or what a vendor asks: worked out anew at once; Bank.lua, Vendors.lua)
    local bank, vendors = ns.bank_version and ns.bank_version() or 0, ns.vendor_version()
    if kept and kept_version == version and kept_bank == bank and kept_vendors == vendors and GetTime() - kept_at < (fresh and KEEP_SECONDS or KEEP_LONG) then
        return kept, #kept == 0 and 'norecipes' or nil
    end
    local rows = recipes()
    local prices, counts, banks = {}, {}, {}
    -- (known prices only: no chain, whose walk looks up what vendors pay; what the recipes make, so that a
    -- row with such a material is known to want the chain)
    local walk = not known and ns.chain_walk and ns.chain_walk()
    local made = {}
    if known then
        for _, row in ipairs(rows) do
            made[row.item] = true
        end
    end
    local function price_of(id)
        local price = prices[id]
        if price == nil then
            price = price_now(id) or false
            prices[id] = price
        end
        return price or nil
    end
    -- (an item's level and what it carries, once a time as its price: {lv, top}; Level.lua keeps the
    -- level itself per item per data)
    local levels, walked = {}, {}
    local function level_of(id)
        local got = levels[id]
        if got == nil then
            local lv, top = level_top(id)
            got = lv and {lv = lv, top = top} or false
            levels[id] = got
        end
        return got or nil
    end
    -- (what one unit of a material held brings sold, once a time as its price: held_value; nil without)
    local nets = {}
    local function net_of(id)
        local got = nets[id]
        if got == nil then
            local level = level_of(id)
            got = held_value(id, price_of(id), level and level.top) or false
            nets[id] = got
        end
        return got or nil
    end
    for _, row in ipairs(rows) do
        local cost, unknown, can, can_all = 0, 0, nil, nil
        for _, reagent in ipairs(row.reagents) do
            local id = reagent[1]
            local price
            local asks = ns.vendor_cost(id)
            price, reagent.vendor = material_price(id, price_of(id), asks)
            -- (the units of one making bought up a live reading's tiers, as Chains.lua buys them: a unit or
            -- two cheap at the top do not make all of them cheap. Without a reading the data's market, a
            -- vendor's guess as it is. price: what one unit of them costs on average)
            local reading = not reagent.vendor and price and walked[id]
            if reading == nil then
                reading = material_reading(id, price, reagent.vendor)
                walked[id] = reading
            end
            -- (a reading that holds fewer units than one making needs: the missing ones are counted at its
            -- dearest tier, a guess; short, and no dear or cheap is said of it, below)
            local short, at_vendor
            reagent.cost, short, at_vendor = buy_units(reagent[2], price, reading, asks)
            reagent.short, reagent.at_vendor = short > 0 or nil, at_vendor > 0 or nil
            reagent.price = reagent.cost and reagent.cost / reagent[2]
            reagent.net = net_of(id)
            if price then
                cost = cost + reagent.cost
            else
                unknown = unknown + 1
            end
            local count = counts[id]
            if not count then
                count = carried(id)
                counts[id] = count
                banks[id] = ns.bank_count and ns.bank_count(id, true) or 0
            end
            reagent.have, reagent.bank = count, banks[id]
            local times = floor(count / reagent[2])
            can = can and min(can, times) or times
            times = floor((count + banks[id]) / reagent[2])
            can_all = can_all and min(can_all, times) or times
        end
        row.unknown, row.cost, row.can, row.can_all = unknown, unknown == 0 and cost or nil, can or 0, can_all or 0
        -- (the cheapest way to each material: bought, or made by a recipe the player knows; Chains.lua.
        -- Where that makes something, the cost is the chain's; plain_cost keeps what buying all costs.
        -- A recipe none of whose materials the player can make has no chain: nothing changes for it)
        -- (the chain by the market alone, so that every recipe is ranked alike; and only one whose
        -- every unit is listed: Chains.lua's chain_counts. What the bags change is said apart)
        row.plain_cost, row.chain = row.cost, walk and ns.chain_route(row, walk) or nil
        local counted = ns.chain_counts and ns.chain_counts(row.chain)
        if counted then
            row.cost = row.chain.cost
        end
        -- (what the row counts one unit of each material for: what its units cost, or where the chain
        -- counts, its part's share of the chain's cost; ns.craft_judge prices the missing ones by it)
        local parts = 0
        for i in ipairs(counted and row.reagents or {}) do
            parts = parts + (row.chain.parts[i].cost or 0)
        end
        for i, reagent in ipairs(row.reagents) do
            local part = counted and row.chain.parts[i].cost
            reagent.unit = counted and (part and parts > 0 and part * row.cost / parts / reagent[2] or nil) or not counted and reagent.price or nil
        end
        -- (a price of the product that is only asked, not paid (Window\GoodsTab.lua, ns.asking_price): the profit
        -- is of its usual price instead, and the recipe says so: on_usual. A price more than LEVEL_OVER over
        -- what the product's level carries, the usual one too: the profit at that figure, on_level; never
        -- higher than it was. A level still falling: falling. product_sell, above)
        local level = level_of(row.item)
        row.sell, row.sell_now, row.on_usual, row.on_level = product_sell(row.item_key, price_of(row.item), level and level.top)
        row.falling = level and level.lv.kind == 'falling' or nil
        row.brings, row.profit, row.percent, row.plain_profit = nil, nil, nil, nil
        if row.sell then
            row.brings = brings_of(row.sell, row.yield)
            if row.cost then
                row.profit = row.brings - row.cost
                row.percent = row.cost > 0 and floor(row.profit / row.cost * 100 + .5) or nil
            end
            row.plain_profit = row.plain_cost and row.brings - row.plain_cost or nil
        end
        -- (a recipe that pays only by its chain: a tip of its own; Advisor.lua says it)
        row.chain_new = ns.chain_counts and ns.chain_counts(row.chain) and (row.profit or 0) > 0 and not ((row.plain_profit or 0) > 0) or nil
        -- (what sells of the product a day: the lower of Forever AH's and TradeSkillMaster's, as the goods have it)
        row.sold = ns.sold_a_day and ns.sold_a_day(row.item_key) or nil
        -- (whether anything shows that the product sells: a sold-a-day figure of the rule sells_ok)
        row.sells = row.sold ~= nil and row.sold >= ns.rule.sells_ok or nil
        -- (known prices only: whether the row needed an item's data that was not looked up, or a material
        -- the player makes by a recipe of his own: without the chain it would be priced at what buying it
        -- costs, and the verdict could read otherwise than the window's; such a row gets none)
        row.lookup = nil
        if known then
            row.lookup = missed[row.item] or nil
            for _, reagent in ipairs(row.reagents) do
                row.lookup = row.lookup or missed[reagent[1]] or made[reagent[1]] or nil
            end
        end
        -- (what a recipe is guessed to make in a day by one who sells at most one making a day: its profit,
        -- less of it for an item that sells less than once a day; none for one that loses or does not sell)
        -- (and less of it while the product's level still falls: FALLING_FACTOR)
        row.daily = row.profit ~= nil and row.profit > 0 and row.profit * min(1, (row.sold or 0) / row.yield) * (row.falling and FALLING_FACTOR or 1) or 0
        -- (the material bought at the house that its level says is dear now, and the one cheap now: the
        -- one that adds (saves) most to a making, from MATERIAL_SHARE of its cost. Judged by what the
        -- making's units cost up the tiers (reagent.cost), against those units at the level; price in
        -- the table: what a unit of them costs on average, rounded. Not from a guess: a material whose
        -- reading holds fewer units than one making needs (reagent.short) is neither dear nor cheap)
        row.dear, row.cheap = nil, nil
        for i, reagent in ipairs(row.cost and row.cost > 0 and row.reagents or {}) do
            local material = at_house(row, i) and not reagent.short and level_of(reagent[1])
            local paid, units = reagent.cost, reagent[2]
            local over = material and material.top
            local kind = material and material.lv.kind
            local under = kind == 'dip' and material.lv.old or (kind == 'steady' or kind == 'lower' or kind == 'higher') and material.lv.recent
            under = under and max(1, floor(under + .5))
            if over and paid * 100 >= units * over * (100 + MATERIAL_OVER) then
                local extra = paid - units * over
                if extra * 100 >= row.cost * MATERIAL_SHARE and not (row.dear and row.dear.extra >= extra) then
                    row.dear = {id = reagent[1], percent = floor(extra * 100 / (units * over) + .5), extra = extra, price = floor(paid / units + .5), level = over}
                end
            elseif under and paid * 100 <= units * under * (100 - MATERIAL_OVER) then
                local saves = units * under - paid
                if saves * 100 >= row.cost * MATERIAL_SHARE and not (row.cheap and row.cheap.extra >= saves) then
                    row.cheap = {id = reagent[1], percent = floor(saves * 100 / (units * under) + .5), extra = saves, price = floor(paid / units + .5), level = under}
                end
            end
        end
    end
    sort(rows, function(a, b)
        if (a.sells or false) ~= (b.sells or false) then
            return a.sells == true
        elseif a.daily ~= b.daily then
            return a.daily > b.daily
        elseif (a.profit or -1e12) ~= (b.profit or -1e12) then
            return (a.profit or -1e12) > (b.profit or -1e12)
        end
        return a.name < b.name
    end)
    if known then
        -- (worked out with known prices only: not what the window is to show; the next asking works anew)
        kept = nil
    else
        kept, kept_version, kept_at, kept_bank, kept_vendors = rows, version, GetTime(), bank, vendors
    end
    return rows, #rows == 0 and 'norecipes' or nil
end

-- This character's recipes worked out (crafts_now, above). known: with known prices only (Stock.lua at
-- logout): nothing is asked of the server, a row that would have needed it, or the chain, is marked
-- (row.lookup), and what is worked out so is not kept for the window. What is kept already is answered as
-- it is (it asks nothing anew). Without `known` as ever.
-- Known prices only is for the writing at logout alone: like every pass it works on the shared row tables
-- of the recipes (recipes(), parsed once) in place, so after it they hold its figures (no chain, no
-- vendor where not cached) until the next pass; `kept` is let go so that the window's next asking works
-- them out anew, and at logout nothing draws them meanwhile.
function ns.crafts(fresh, known)
    -- (a game whose crafting is not judged yet, Retail: none, and why: 'off'; Game.lua, crafting)
    if not ns.game.crafting then
        return {}, 'off'
    end
    if not known then
        return crafts_now(fresh)
    end
    lookups_off, missed = true, {}
    local ok, rows, why = pcall(crafts_now, fresh, true)
    lookups_off = false
    if not ok then
        error(rows, 0)
    end
    return rows, why
end

ns.on_login(function()
    -- (no recipes are read where crafting is off: Game.lua)
    if not ns.game.crafting then
        return
    end
    frame = CreateFrame('Frame')
    for _, event in ipairs({'TRADE_SKILL_SHOW', 'TRADE_SKILL_LIST_UPDATE', 'NEW_RECIPE_LEARNED', 'BAG_UPDATE_DELAYED'}) do
        -- (an event this client does not know raises an error when asked for)
        pcall(frame.RegisterEvent, frame, event)
    end
    frame:SetScript('OnEvent', function(_, event)
        if event == 'BAG_UPDATE_DELAYED' then
            -- (what the bags hold changed: how often a recipe can be made, and what the bags change of
            -- a chain, are worked out anew once they have been still BAG_SETTLE seconds; the chains by the
            -- market do not hang on the bags and stay: Chains.lua)
            bags_at = GetTime()
            return
        end
        -- (the list comes in pieces: read once it has settled)
        if not pending then
            pending = true
            C_Timer.After(READ_AFTER, read)
        end
    end)
end)

ns.crafts = ns.timed('crafts', ns.crafts)

-- A chosen recipe's notes, as an item's are (ItemText.lua): {{rank, text, more}}, rank 1 a warning
-- (the side says it first), 2 a chance, 3 the rest. parts: what the side says of the product already
-- (ns.item_parts' parts, or nil): a sentence or a figure in it is not said again. name: the product's.
--   1  the product over its level: the profit at the level (its figures, where the product's sentence
--      does not say them); its level still falling: it may stand lower by the time it is sold; a
--      material dear now, where the recipe pays at that material's level but not at its price now
--   2  that dear material elsewhere; the product in a dip (Level.lua's sentence, the earlier dips under
--      "More"); a material clearly cheap now; the product's dear weekday and the cheap weekday of the
--      material that weighs most in the cost, today or soon (Weekly.lua, ns.weekly_craft_words)
--   3  the material bought at the house whose level rises, the one that weighs most
-- Fixed rules over the figures at hand; nothing here says what will come.
local function name_of(id)
    return ns.item_info and (ns.item_info(tostring(id))) or format(L.ADV_NAMELESS, tostring(id))
end
function ns.craft_notes(row, parts, name)
    local notes, money = {}, ns.money
    parts = parts or {}
    local situation = parts.situation or ''
    -- (whether the side says a text already: the product's sentence, its notes, "More". A figure
    -- (figure true) only where no digit stands before it and neither a digit nor another coin part
    -- after it: 1s is not said by 11s, 5g not by 5g 20s)
    local function told(text, figure)
        local at = situation:find(text, 1, true)
        while at do
            local after = situation:sub(at + #text, at + #text + 1)
            if not (situation:sub(at - 1, at - 1):find('%d') or figure and (after:find('^%d') or after:find('^ %d'))) then
                return true
            end
            at = situation:find(text, at + 1, true)
        end
        for _, n in ipairs(parts.notes or {}) do
            if n.text == text then
                return true
            end
        end
        for _, line in ipairs(parts.more or {}) do
            if line == text then
                return true
            end
        end
        return false
    end
    local function add(rank, text, more)
        if text and not told(text) then
            notes[#notes + 1] = {rank = rank, text = text, more = more}
        end
    end
    local lv = ns.level_of and ns.level_of(row.item_key)
    if row.on_level and row.sell_now then
        -- (the figures the product's sentence says already are left out)
        local over = floor((row.sell_now - row.sell) * 100 / row.sell + .5)
        local now_said, level_said = told(money(row.sell_now), true), told(money(row.sell), true)
        add(1, not now_said and format(L.CRAFT_S_ON_LEVEL, money(row.sell_now), over, money(row.sell))
            or level_said and format(L.CRAFT_S_ON_LEVEL_SAID, over) or format(L.CRAFT_S_ON_LEVEL_AT, over, money(row.sell)))
    end
    if row.falling and lv then
        -- (where the product's sentence says the fall already, only what it means for a making)
        add(1, told(ns.level_sentence(lv) or '\0') and L.CRAFT_S_FALLING_SAID or format(L.CRAFT_S_FALLING, ns.level_span(lv.since)))
    end
    local dear = row.dear
    if dear then
        local pays = row.profit and row.profit <= 0 and row.profit + dear.extra > 0
        add(pays and 1 or 2, format(pays and L.CRAFT_S_DEAR_PAYS or L.CRAFT_S_DEAR, name_of(dear.id), money(dear.price), dear.percent, money(dear.level), money(dear.extra)))
    end
    if lv and lv.kind == 'dip' then
        local dips = ns.level_dips(lv)
        add(2, ns.level_sentence(lv), dips and not told(dips) and {dips} or nil)
    end
    local cheap = row.cheap
    if cheap then
        add(2, format(L.CRAFT_S_CHEAP, name_of(cheap.id), money(cheap.price), cheap.percent, money(cheap.level)))
    end
    -- (the weekdays: the product's dear one, not for a price only asked nor for a recipe that makes no
    -- profit; the cheap one of the material that weighs most in the cost, not where that material is the
    -- dear one: "cheap day" beside "over its level" would say two things; nor for a recipe that makes no
    -- profit: a cheaper day to buy for a making that loses is no tip)
    if not row.on_usual and (row.profit or 0) > 0 and ns.weekly_craft_words then
        add(2, ns.weekly_craft_words(row.item_key, 'sell', name or row.name))
    end
    local most, weight, rising, rising_id, rising_weight
    for i, reagent in ipairs(row.reagents) do
        if at_house(row, i) then
            local part = reagent.price * reagent[2]
            if not weight or part > weight then
                most, weight = reagent[1], part
            end
            local level = ns.level_of and ns.level_of(tostring(reagent[1]))
            if level and level.kind == 'rising' and (not rising_weight or part > rising_weight) then
                rising, rising_id, rising_weight = level, reagent[1], part
            end
        end
    end
    if most and not (dear and dear.id == most) and (row.profit or 0) > 0 and ns.weekly_craft_words then
        add(2, ns.weekly_craft_words(tostring(most), 'buy', name_of(most)))
    end
    if rising then
        add(3, format(L.CRAFT_S_RISING, name_of(rising_id), ns.level_span(rising.since)))
    end
    return notes
end

-- What one making of a recipe gives up against what it brings: figures only, no words (NyoTrades
-- Professions says them; the Professions tab may too). All of it from the row as ns.crafts made it
-- (one snapshot of the prices): a material held (bags and bank, up to a making's units) at what one
-- unit of it brings sold (reagent.net: the player could sell it instead), one missing at what the row
-- counts a unit of it for (reagent.unit, the chain's share where the chain counts), whatever is held:
-- with nothing held, what is given up is the row's cost, and the judgement agrees with its profit.
-- count: a function (item) -> units in the bags, in the bank, the caller's own and fresh; without it the
-- counts ns.crafts read (reagent.have, reagent.bank).
-- Returns nil for a row without materials; else {brings, yield, held (units held, of a making's),
-- held_kinds (materials of which any is held), held_id and held_units (the one material held, where
-- only one is, and its units held), held_value (nil: one held has no value), buy_cost (of the units
-- missing; nil: one missing has no price), given_up, gap (brings - given_up), unknown (the ID of a
-- material without the value it needs, 0 for the product without a price), outcome ('noprice'; 'pays':
-- the gap is over 0; 'sell_mats': else, and what is held brings more sold than the making does;
-- 'loses': else), sells, sold}.
function ns.craft_judge(row, count)
    if type(row) ~= 'table' or type(row.reagents) ~= 'table' or #row.reagents == 0 then
        return nil
    end
    local j = {brings = row.brings, yield = row.yield, held = 0, held_kinds = 0, held_value = 0, buy_cost = 0, sells = row.sells, sold = row.sold}
    for _, reagent in ipairs(row.reagents) do
        local need, bags, bank = reagent[2], reagent.have, reagent.bank
        if count then
            bags, bank = count(reagent[1])
        end
        local held = min(need, (bags or 0) + (bank or 0))
        if held > 0 then
            j.held, j.held_kinds, j.held_id, j.held_units = j.held + held, j.held_kinds + 1, reagent[1], held
            if reagent.net and j.held_value then
                j.held_value = j.held_value + held * reagent.net
            else
                j.held_value, j.unknown = nil, j.unknown or reagent[1]
            end
        end
        if held < need then
            if reagent.unit and j.buy_cost then
                j.buy_cost = j.buy_cost + (need - held) * reagent.unit
            else
                j.buy_cost, j.unknown = nil, j.unknown or reagent[1]
            end
        end
    end
    if j.held_kinds ~= 1 then
        j.held_id, j.held_units = nil, nil
    end
    j.buy_cost = j.buy_cost and floor(j.buy_cost + .5)
    if not row.brings then
        j.unknown = j.unknown or 0
    end
    if j.unknown then
        j.outcome = 'noprice'
        return j
    end
    j.given_up = j.held_value + j.buy_cost
    j.gap = row.brings - j.given_up
    j.outcome = j.gap > 0 and 'pays' or j.held_value > row.brings and 'sell_mats' or 'loses'
    return j
end

-- The kind of a judgement (ns.craft_judge's), the one rule by which both addons say whether a recipe is
-- worth making: NyoTrades Professions' word for it, and the start page's and the companion's tips (only
-- 'pays' is one). 'noprice'; 'pays' where the gap is over 0 and the product shows that it sells, else
-- 'unsold'; one that does not pay but may still raise the skill (for_skill: the open profession says
-- so; NyoTrades itself does not know it) 'skill'; else 'sell_mats' or 'loses'. nil without a judgement.
function ns.craft_verdict(judge, for_skill)
    if not judge then
        return nil
    elseif judge.outcome == 'noprice' then
        return 'noprice'
    elseif judge.outcome == 'pays' then
        return judge.sells and 'pays' or 'unsold'
    end
    return for_skill and 'skill' or judge.outcome
end

-- (this character's recipes as kept, and a line of them as a recipe: Made.lua tells a making by them)
ns.crafts_book, ns.crafts_parse = book, parse
-- (one item reckoned as a row's material or product is: NyoTrades Professions' Retail window prices its
-- quality tiers by these; above, material_cost)
ns.craft_material_cost, ns.craft_product_brings, ns.craft_held_net = material_cost, product_brings, held_net
-- (moves when the recipes are read anew: what was looked up of them is looked up again)
function ns.crafts_version()
    return version
end
