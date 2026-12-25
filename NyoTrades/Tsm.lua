-- TradeSkillMaster, when the player runs it: what Blizzard's API cannot say. The API lists what is for
-- sale, never what sold; TSM's users report their sales, and TSM gives the region's figures from them.
-- Its prices are the same Blizzard snapshot as ours, so those are not asked for, except its long-run
-- mean as something to hold today's price against while our own history is still short.
-- Read through TSM_API, the interface TSM offers other addons, never its files. Without TSM in the game
-- the same figures come from TSM's public files where the fetcher wrote them into Data.lua (fetcher/tsm.py;
-- pricing data from TradeSkillMaster, named where they are shown); without either everything here
-- answers nil and the addon shows the rest.
local _, ns = ...

local type, pcall, tonumber, gmatch, huge = type, pcall, tonumber, gmatch, math.huge

-- seconds: how old (by updatedAt, the server's time) the files' figures of the house and of the region
-- may be to be served; older, the fetcher has stopped reading them
local REALM_AGE, REGION_AGE = 3 * 86400, 7 * 86400

function ns.tsm_here()
    local api = _G.TSM_API
    return type(api) == 'table' and type(api.GetCustomPriceValue) == 'function'
end

-- one of TSM's figures for an item, or nil (TSM has none, it is 0, or TSM raised an error: it does for
-- an item it does not know)
local function ask(source, item_id)
    local ok, value = pcall(_G.TSM_API.GetCustomPriceValue, source, 'i:' .. item_id)
    if ok and type(value) == 'number' and value > 0 then
        return value
    end
end

-- What TSM says of an item, kept for the session (its data changes only at login and /reload):
--   sold   how many its users sold a day over the region, for one house
--   rate   the share of their auctions that sold, 0 to 1
--   mean   its long-run mean price on this house, copper
--   paid   what buyers paid on average over the region, copper (the API has asking prices only)
--   market its market value on this house (DBMarket: TSM's mean over 14 days, the recent counting more),
--          the item's usual price here where our own history is too short, as with Trade Prince (core/tsm.lua)
--   recent the market of TSM's latest look at this house (DBRecent)
-- nil without TSM, for gear with a random ending (TSM has one figure for every ending), or when it has
-- nothing of the item. The two shares are asked times 1000, as TSM's own tooltip does, so that no
-- rounding on the way takes their decimals.
-- Without TSM in the game the same, from the files (from_files), and files = true.
-- Nil too for gear where this game's gear is not judged (Game.lua, gear: Retail; TSM's figure is of every
-- item level together: Prices.lua, ns.unpriced_gear).
local GEAR = ns.game.gear
local known, from_files = {}
function ns.tsm(item_id, key)
    if key ~= tostring(item_id) then
        return
    elseif not GEAR and ns.unpriced_gear(item_id) then
        return
    elseif not ns.tsm_here() then
        return from_files(item_id)
    end
    local e = known[item_id]
    if e == nil then
        local sold, rate = ask('DBRegionSoldPerDay * 1000', item_id), ask('DBRegionSaleRate * 1000', item_id)
        local mean, paid = ask('DBHistorical', item_id), ask('DBRegionSaleAvg', item_id)
        local market, recent = ask('DBMarket', item_id), ask('DBRecent', item_id)
        e = (sold or rate or mean or paid or market) and {sold = sold and sold / 1000, rate = rate and rate / 1000, mean = mean, paid = paid,
            market = (market or 0) > 0 and market or nil, recent = (recent or 0) > 0 and recent or nil} or false
        known[item_id] = e
    end
    return e or nil
end

-- What TSM's public files say of an item, as the fetcher wrote it into the own house (fetcher/export.py:
-- tsm[id] = "market,mean,recent,paid,sold,rate", sold and rate in thousandths; empty: the file has
-- nothing): the fields of ns.tsm, meaning the same, and files = true. nil as ns.tsm. The house's three
-- only while its file (tsmAt) is under REALM_AGE old, the region's three while theirs (tsmRegionAt) is
-- under REGION_AGE. Kept with the house, anew when one of them grows too old.
local function young(at, most)
    return type(at) == 'number' and ns.now() - at < most
end
function from_files(item_id)
    local house = ns.own_house()
    if not (house and type(house.tsm) == 'table') then
        return
    end
    local realm, region = young(house.tsmAt, REALM_AGE), young(house.tsmRegionAt, REGION_AGE)
    if not (realm or region) then
        return
    end
    local ages = (realm and 'r' or '') .. (region and 'g' or '')
    local kept = house.tsm_parsed
    if not kept or house.tsm_ages ~= ages then
        kept = {}
        house.tsm_parsed, house.tsm_ages = kept, ages
    end
    local e = kept[item_id]
    if e == nil then
        local v, i = {}, 0
        for value in gmatch((house.tsm[tostring(item_id)] or '') .. ',', '([^,]*),') do
            i = i + 1
            local number = tonumber(value)
            v[i] = number and number > 0 and number < huge and number or nil
        end
        if not realm then
            v[1], v[2], v[3] = nil, nil, nil
        end
        if not region then
            v[4], v[5], v[6] = nil, nil, nil
        end
        local market, mean, recent, paid, sold, rate = v[1], v[2], v[3], v[4], v[5], v[6]
        e = (sold or rate or mean or paid or market) and {sold = sold and sold / 1000, rate = rate and rate / 1000, mean = mean, paid = paid,
            market = market, recent = recent, files = true} or false
        kept[item_id] = e
    end
    return e or nil
end
