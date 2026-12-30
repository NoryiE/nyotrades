-- The lines under an item's tooltip: what a vendor gives for one, what it costs now and how that stands
-- against its usual price, how much is listed, what it costs at Blackwater, and (with TradeSkillMaster)
-- how it sells. Only lines that say something are added: an item the data has nothing of gets none.
local _, ns = ...
local L = ns.L

local floor, max, format, type, pcall, strfind, strmatch, tonumber = floor, max, format, type, pcall, strfind, strmatch, tonumber
local select, ipairs, tostring = select, ipairs, tostring

local LABEL = {.62, .62, .62}
local VALUE = {1, 1, 1}
local TITLE = {1, .82, 0}
local UP, DOWN, NOTE = '|cff40c040', '|cffe05050', '|cff9d9d9d'
-- a coin's worth in copper and the game's own picture of it
local COINS = {{10000, [[|TInterface\MoneyFrame\UI-GoldIcon:0:0:2:0|t]]}, {100, [[|TInterface\MoneyFrame\UI-SilverIcon:0:0:2:0|t]]},
    {1, [[|TInterface\MoneyFrame\UI-CopperIcon:0:0:2:0|t]]}}

-- the pictures of gold, silver and copper
ns.coins = {COINS[1][2], COINS[2][2], COINS[3][2]}

-- An amount in copper as coins, the two largest that are not zero: 12 gold 40 silver, 1 silver 38 copper, 45 copper
function ns.money(copper)
    copper = max(0, floor(copper + .5))
    local text, shown = '', 0
    for _, coin in ipairs(COINS) do
        local amount = floor(copper / coin[1])
        copper = copper - amount * coin[1]
        if (amount > 0 or (coin[1] == 1 and shown == 0)) and shown < 2 then
            text = text .. (shown > 0 and ' ' or '') .. amount .. coin[2]
            shown = shown + 1
        elseif shown > 0 then
            shown = 2 -- (a zero between two coins: "12g" and not "12g 5c")
        end
    end
    return text
end

-- "1,234": the game's own grouping where it has one
local function count_text(n)
    return BreakUpLargeNumbers and BreakUpLargeNumbers(n) or tostring(n)
end

-- how a price stands against another, in percent with its sign and color: "+12%", "-8%"
local change_text
-- How an item's market stands against its usual price, as that text; second value: true when the usual
-- price is TSM's long-run mean, our own history being too short yet. nil when neither is known.
function ns.trend(e, tsm)
    if e and e.market then
        if e.usual then
            return change_text(e.market, e.usual), false
        elseif tsm and tsm.mean then
            return change_text(e.market, tsm.mean), true
        end
    end
end

function change_text(price, against)
    if against <= 0 then
        return ''
    end
    local percent = floor((price - against) / against * 100 + .5)
    if percent > 0 then
        return UP .. '+' .. percent .. '%|r'
    elseif percent < 0 then
        return DOWN .. percent .. '%|r'
    end
    return NOTE .. '0%|r'
end

-- "12" for 12.3 and up, "1.4" under 10
local function sold_text(n)
    return n >= 10 and tostring(floor(n + .5)) or format('%.1f', n)
end

ns.count_text, ns.sold_text = count_text, sold_text

-- The lines for an item, by its price key and ID: a list of {left, right}, empty when there is nothing
-- to say. Apart from the tooltip itself so that it can be tested without one.
function ns.tooltip_lines(key, item_id)
    local lines = {}
    local e = ns.price(key)
    local tsm = ns.tsm(item_id, key)
    if e then
        if e.market then
            local right = ns.money(e.market)
            local trend, from_tsm = ns.trend(e, tsm)
            -- (a level still falling or rising, Level.lua: held against its recent level, said so; the
            -- mean of a week before would call a falling price cheap)
            local moving = ns.level_moving and ns.level_moving(key)
            if moving then
                right = right .. '  ' .. format(moving == 'falling' and L.TT_VS_LEVEL_DOWN or L.TT_VS_LEVEL_UP, change_text(e.market, ns.level_price(key)))
            elseif trend then
                -- (TSM's long-run mean standing in for our own history is named)
                right = right .. '  ' .. (from_tsm and format(L.TT_VS_TSM, trend) or format(L.TT_VS_USUAL, trend, e.days))
            end
            lines[#lines + 1] = {L.TT_MARKET, right}
            local listed = count_text(e.units)
            if e.low < e.market then
                listed = listed .. '  ' .. NOTE .. format(L.TT_LOWEST, ns.money(e.low)) .. '|r'
            end
            lines[#lines + 1] = {L.TT_LISTED, listed}
        else
            local right = L.TT_NOT_LISTED
            if e.usual then
                right = right .. '  ' .. NOTE .. format(L.TT_USUALLY, ns.money(e.usual)) .. '|r'
            end
            lines[#lines + 1] = {L.TT_MARKET, right}
        end
    end
    local blackwater = ns.price(key, true)
    if blackwater and blackwater.market then
        local right = ns.money(blackwater.market)
        if e and e.market then
            right = right .. '  ' .. change_text(blackwater.market, e.market)
        end
        lines[#lines + 1] = {L.TT_BLACKWATER, right}
    end
    if tsm and tsm.sold then
        local right = sold_text(tsm.sold)
        if tsm.rate then
            right = right .. '  ' .. NOTE .. format(L.TT_SELL_RATE, floor(tsm.rate * 100 + .5)) .. '|r'
        end
        lines[#lines + 1] = {L.TT_SOLD, right}
    end
    -- (what a vendor gives for one, above the rest: the game's own line counts the stack. Only where there
    -- are lines anyway: an item the data has nothing of still gets none)
    local vendor = #lines > 0 and ns.vendor_of and ns.vendor_of(item_id)
    if vendor then
        table.insert(lines, 1, {L.TT_VENDOR, ns.money(vendor)})
    end
    return lines
end

-- A value the game keeps from addons in some places (Forever has them: issecretvalue) cannot be
-- compared or searched; a tooltip whose item is one gets no lines.
local function secret(value)
    return issecretvalue ~= nil and issecretvalue(value) == true
end

local function usable(link)
    return type(link) == 'string' and not secret(link) and strfind(link, 'item:', 1, true) ~= nil
end

local function id_of(link)
    return tonumber(strmatch(link, 'item:(%d+)'))
end

-- the link the tooltip itself gives for its item, or nil
local function shown_link(tooltip)
    if tooltip.GetItem then
        local ok, _, link = pcall(tooltip.GetItem, tooltip)
        if ok and usable(link) then
            return link
        end
    end
end

-- The link of the item a tooltip shows: from the data the game built it from (its link, else its item's
-- GUID, as a bag slot gives), else from the tooltip. A recipe's data may carry the link of what it makes
-- (Trade Prince's notes, 2026-11-25: a Blueprint showed the prices of its Fishing Hut): a link that
-- names another item than the data's own ID gives way to the tooltip's own, else to the plain item.
local function tooltip_link(tooltip, data)
    local link, id
    if type(data) == 'table' then
        if data.hyperlink ~= nil then
            if secret(data.hyperlink) then
                return
            end
            link = data.hyperlink
        elseif data.guid ~= nil and not secret(data.guid) and C_Item and C_Item.GetItemLinkByGUID then
            local ok, resolved = pcall(C_Item.GetItemLinkByGUID, data.guid)
            link = ok and resolved or nil
        end
        if not secret(data.id) and type(data.id) == 'number' then
            id = data.id
        end
    end
    if not usable(link) then
        return shown_link(tooltip)
    elseif id and id_of(link) ~= id then
        local shown = shown_link(tooltip)
        return shown and id_of(shown) == id and shown or 'item:' .. id
    end
    return link
end

-- (whether a link can be shown and read as an item's: Window\Rows.lua)
ns.item_link_usable = usable

-- The piece a row of ours shows in the tooltip: gear with an ending, set by a link of the auction house's or
-- by its item key (Window\Rows.lua). The link such a tooltip has may name the plain item only, or carry other
-- bonus IDs than those the piece's prices are under, so the row tells the key it knows the piece by while the
-- mouse is on it: owner (the row), piece (the result: Search.lua), key (nil: not known yet). Without
-- arguments: none any more.
local told
function ns.tooltip_tell(owner, piece, key)
    told = owner and piece and {owner = owner, row = piece.row, id = piece.id, key = key} or nil
end

-- Whether the key of the piece a row shows in the tooltip has become known since the tooltip was made (its
-- name came late, or a click read its listings): the row makes the tooltip anew then. (By the result's own
-- name, piece.row: a list that comes again has new results of the same pieces.)
function ns.tooltip_late(owner, piece, key)
    return told ~= nil and key ~= nil and told.owner == owner and told.row == piece.row and told.key ~= key
        and GameTooltip:GetOwner() == owner
end

-- Our lines for a key's item at the tooltip's end; true where there were any. The first of the keys that has
-- lines is taken.
local function put_lines(tooltip, item_id, ...)
    local lines
    for i = 1, select('#', ...) do
        local key = select(i, ...)
        lines = key and ns.tooltip_lines(key, item_id)
        if lines and #lines > 0 then
            break
        end
    end
    if not lines or #lines == 0 then
        return false
    end
    local made = ns.prices_made()
    tooltip:AddLine(' ')
    tooltip:AddDoubleLine('NyoTrades', made and format(L.AGO, ns.age_text(ns.now() - made)) or '',
        TITLE[1], TITLE[2], TITLE[3], LABEL[1], LABEL[2], LABEL[3])
    for _, line in ipairs(lines) do
        tooltip:AddDoubleLine(line[1], line[2], LABEL[1], LABEL[2], LABEL[3], VALUE[1], VALUE[2], VALUE[3])
    end
    if told and tooltip == GameTooltip then
        told.lined = true
    end
    return true
end

-- The row's piece is in the tooltip: our lines by the key it told, where the hook below added none (a tooltip
-- that names its item in a way the hook cannot tell the piece by). Nothing in a tooltip the game left empty.
function ns.tooltip_told()
    if told and told.key and not told.lined and (GameTooltip:NumLines() or 0) > 0 then
        put_lines(GameTooltip, told.id, told.key)
    end
end

local function add_lines(tooltip, data)
    if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip then
        return
    elseif tooltip.IsForbidden and tooltip:IsForbidden() then
        return
    end
    -- (a tooltip that names a second item inside it, as a recipe does what it makes: lines for its own item only)
    local primary = tooltip.GetPrimaryTooltipData and tooltip:GetPrimaryTooltipData()
    if type(primary) == 'table' and primary.type ~= nil and type(data) == 'table' and primary ~= data then
        return
    end
    local link = tooltip_link(tooltip, data)
    local key, item_id = nil, nil
    if link then
        key, item_id = ns.link_key(link)
    end
    -- (a piece a row of ours shows, while the tooltip is that row's: the key the row told before all, so that
    -- the lines say what the row's own figures do; its link may say the plain item, nothing, or bonus IDs
    -- nothing is known under)
    local row_key
    if told and told.key and tooltip == GameTooltip and tooltip.GetOwner and tooltip:GetOwner() == told.owner then
        local id = item_id or type(data) == 'table' and not secret(data.id) and type(data.id) == 'number' and data.id or nil
        if id == told.id then
            row_key, item_id = told.key, id
        end
    end
    if not (key or row_key) then
        return
    end
    -- (last the plain item's: also of bonus IDs that are no ending the auction house lists the item under)
    local plain = tostring(item_id)
    put_lines(tooltip, item_id, row_key or false, key ~= plain and key or false, plain)
end

-- Forever builds item tooltips through TooltipDataProcessor: one call after each is filled (the same
-- hook Trade Prince and TradeSkillMaster use there).
ns.on_login(function()
    if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, add_lines)
    end
end)
