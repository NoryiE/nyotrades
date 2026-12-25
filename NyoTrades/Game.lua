-- The game the addon runs in, in one place: what differs between games stands in its profile, and the
-- other files take it from ns.game (as locals at their top, where they need it often). Two profiles,
-- WoW Forever's and WoW Retail's; the companion's side of it is fetcher/game.py and fetcher/forever.py.
--
-- ns.game = {id (as the companion names the game, NyoTradesData.game), cut (percent the own auction house
-- keeps of a sale), neutral_cut (the same of the neutral house; nil: not known), hours (how long an
-- auction runs, by the number the game knows its duration under: 1, 2, 3), deposit_share, deposit_least,
-- deposit_hours (a posting's deposit where the game was not asked: that share of the vendor price for a
-- posting of deposit_hours, deposit_least copper where no vendor price is known), house_keys (a function:
-- the character's own house and its neutral house as the data names them, "Normal-Alliance" and
-- "Normal-Blackwater"; asked at login with the data's houses), and the switches: gear (gear deals and
-- prices of gear: Gear.lua, Prices.lua's price keys), crafting (recipes, makings, NyoTrades Professions:
-- Crafts.lua, Made.lua, House.lua), craft_window (NyoTrades Professions has a window for this game's
-- professions: Forever's, or Retail's own build, its Retail\ files; whether it is loaded is House.lua's),
-- realms (houses found by realm: Prices.lua's words), old_hours (the old journal lines' wrong hours by the
-- real ones: Journal.lua; nil: none to repair)}
--
-- Also bound to the game, and left where they are: ns.link_key (Prices.lua: the data's item keys, as
-- fetcher/forever.py's item_key; plain IDs where gear is off) and the gear endings (itemSuffix: none on
-- Retail, nothing done).
local _, ns = ...

-- Forever has no realms: the game says which rules are on (C_GameRules; the same reading as Trade
-- Prince's core/market.lua), and the character's mode is named as the fetcher names it
-- (fetcher/forever.py, MODES)
local function rule(name)
    local id = Enum and Enum.GameRule and Enum.GameRule[name]
    return id ~= nil and C_GameRules ~= nil and C_GameRules.IsGameRuleActive ~= nil and C_GameRules.IsGameRuleActive(id) == true
end
local function mode()
    local rp, pvp = rule('RPRuleset'), rule('PvPRuleset')
    if rule('HardcoreRuleset') then
        return 'Hardcore'
    elseif rp and pvp then
        return 'Roleplay PvP'
    elseif rp then
        return 'Roleplay'
    elseif pvp then
        return 'PvP'
    end
    return 'Normal'
end

local PROFILES = {
    forever = {
        id = 'forever',
        cut = 5,
        -- (Blackwater's cut: the addon has no figure for it, and none is assumed)
        neutral_cut = nil,
        -- (the game's own sell page says 2, 8 and 24 hours on this client: Blizzard_AuctionHouseSellFrame.lua
        -- walks AUCTION_DURATION_ONE to _THREE as 1 to 3)
        hours = {2, 8, 24},
        -- (Trade Prince saw 60% for 24 hours on five items on Forever: Gear.lua says more)
        deposit_share = .6, deposit_least = 100, deposit_hours = 24,
        house_keys = function()
            local now_mode = mode()
            return now_mode .. '-' .. (UnitFactionGroup('player') or '?'), now_mode .. '-Blackwater'
        end,
        gear = true,
        crafting = true,
        craft_window = true,
        realms = false,
        -- (the journal's old h figure, by the real hours it stood for: Journal.lua)
        old_hours = {[12] = 2, [24] = 8, [48] = 24},
    },
    -- WoW Retail: one auction house per connected realm, both factions in it, no neutral house; the
    -- data's houses are named "Realm-<connected realm number>" and list the realms that share them
    -- (realms). Gear (bonus IDs and item levels) and crafting (qualities, concentration) are not judged
    -- in this first version: gear = false, crafting = false.
    retail = {
        id = 'retail',
        cut = 5,
        neutral_cut = nil,
        -- (the game's AUCTION_DURATION_ONE to _THREE: 12, 24 and 48 hours)
        hours = {12, 24, 48},
        -- (not verified on Retail; read only by the gear deals, which are off: Gear.lua. A posting's own
        -- deposit is the game's, asked when it is made: Sell.lua)
        deposit_share = .6, deposit_least = 100, deposit_hours = 48,
        -- (the house whose realms hold this character's realm: of several, the first by its key that is
        -- whole as Prices.lua reads a house, else the first by its key; with none, one named by the
        -- realm's own number, which the companion can place by its lists of realms. Third value, where a
        -- house was found under another key: that provisional key, whose own history Prices.lua moves over)
        house_keys = function(houses)
            local realm = GetRealmID and GetRealmID()
            if type(realm) ~= 'number' or realm <= 0 then
                return nil, nil
            end
            local own, found = 'Realm-' .. realm, {}
            for key, house in pairs(type(houses) == 'table' and houses or {}) do
                if type(key) == 'string' and type(house) == 'table' and type(house.realms) == 'table' then
                    for _, one in ipairs(house.realms) do
                        -- (a number as text counts too)
                        if tonumber(one) == realm then
                            found[#found + 1] = key
                            break
                        end
                    end
                end
            end
            table.sort(found)
            for _, key in ipairs(found) do
                local house = houses[key]
                if type(house.items) == 'table' and type(house.histFrom) == 'number' and type(house.at) == 'number' then
                    return key, nil, key ~= own and own or nil
                end
            end
            if found[1] then
                return found[1], nil, found[1] ~= own and own or nil
            end
            return own, nil
        end,
        gear = false,
        crafting = false,
        -- (its own window, qualities and concentration: NyoTrades Professions' Retail\ files)
        craft_window = true,
        realms = true,
        old_hours = nil,
    },
}

-- Which game this is: the client's project (Blizzard_ProjectConstants: WOW_PROJECT_ID is
-- WOW_PROJECT_CAMELOT, 18, on Forever; WOW_PROJECT_MAINLINE, 1, on Retail). Any other: Forever's.
local function which()
    if WOW_PROJECT_CAMELOT ~= nil and WOW_PROJECT_ID == WOW_PROJECT_CAMELOT then
        return 'forever'
    elseif WOW_PROJECT_MAINLINE ~= nil and WOW_PROJECT_ID == WOW_PROJECT_MAINLINE then
        return 'retail'
    end
    return 'forever'
end

ns.game = PROFILES[which()]
