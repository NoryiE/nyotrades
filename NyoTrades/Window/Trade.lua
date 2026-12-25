-- What is done with an item at the window's side: the buy button and what it says, the posting's
-- boxes and buttons laid out under the title, an item as the search reads it, and how long a sale
-- is guessed to take. (Window\Core.lua says which file of the window holds what.)
local _, ns = ...
local L = ns.L
local dash = ns.window_dash

local ceil, min, max, tonumber, tostring = ceil, min, max, tonumber, tostring
local strmatch, format, ipairs = strmatch, format, ipairs
-- (the window's parts from its earlier files: Core.lua says which file holds what)
local GREEN, ORANGE, bought_units, signed = dash.GREEN, dash.ORANGE, dash.bought_units, dash.signed
local span_text = dash.span_text

-- A guess at how long units of an item take to sell at a price: the units listed under that price go
-- first (tiers: a reading's {price, units}; skip: so many of the cheapest are left out, those a deal
-- buys), then these, at what TSM says sells in a day. Returns the units ahead, and the seconds (nil
-- without TSM's figure). A guess: the figure is the region's mean for one house, and others may list
-- cheaper meanwhile.
local function sell_forecast(key, id, price, units, tiers, skip)
    local ahead = 0
    for _, tier in ipairs(tiers or {}) do
        if tier[1] < price then
            ahead = ahead + tier[2]
        end
    end
    ahead = max(0, ahead - (skip or 0))
    local tsm = ns.tsm(id, key)
    local sold = tsm and tsm.sold or 0
    return ahead, sold > 0 and (ahead + units) / sold * 86400 or nil
end
-- the guess in words: green when it is within the seconds it has, orange when not
local function forecast_text(seconds, within)
    return (seconds <= within and GREEN or ORANGE) .. format(L.ABOUT, span_text(seconds)) .. '|r'
end

-- a deal as the search shows a result (Search.lua, ns.search_focus), so that it can be bought: only at
-- the auction house, and only a plain item or gear (gear with an ending is read by its piece's key)
-- (an item of the bags too: its listings are read anew when it is chosen, for the price to post it at)
local as_result = {}
-- A gear deal with bonus IDs is read by its piece's own key where it is known (Gear.lua, ns.gear_item_key;
-- real: the only one that fits), its rows taken only where their link is that very piece (exact); where
-- it is not known, the piece is found first (find: Search.lua). The key is worked out anew at each
-- call, as it may become known meanwhile; the result stays the same table while it is the same key (the
-- Sell tab tells by it whether the search shows it), a new one when it changes (then read anew).
-- An item of the bags (Live.lua, ns.bag_items: told by its bag and slot, which no deal has) is read by
-- the game's own key of the piece where it lies (Sell.lua, ns.sell_item_key), never found by a browse:
-- of gear whose key is the piece's (bonus IDs) only the rows of that very piece count (exact, real: what
-- is read is written under its key, none listed too); of gear the data has no price for under its
-- piece's key (the key fell back to the ID, the game's has an ending) every row of the game's key counts
-- and nothing is written (that reading is not the plain ID's). Without the game's key nothing is asked.
local function deal_result(deal)
    if not (deal and ns.at_house() and C_AuctionHouse and C_AuctionHouse.MakeItemKey) then
        return
    end
    local plain = strmatch(deal.key, '^%d+$') ~= nil
    local bagged = deal.bag ~= nil and deal.slot ~= nil
    if not (plain or deal.gear or bagged) then
        return
    end
    local item_key, real, find, loose, exact
    local game_key = bagged and ns.sell_item_key and ns.sell_item_key(deal) or nil
    if bagged and not plain then
        if not game_key then
            return
        end
        item_key, real, loose, exact = game_key, true, true, true
    elseif bagged and game_key and (game_key.itemSuffix or 0) ~= 0 then
        item_key = game_key
    else
        exact = not plain
        if exact then
            item_key, real = ns.gear_item_key(deal.key, deal.id)
        end
        find, loose = exact and not item_key, true
        item_key = item_key or C_AuctionHouse.MakeItemKey(deal.id)
    end
    -- (an item of the bags kept apart from a deal of the same key: they may be read differently)
    local cached = bagged and 'b' .. deal.key or deal.key
    local result = as_result[cached]
    if not (result and ns.search_same_key(result.itemKey, item_key) and (result.find or false) == (find or false)
        and (result.loose or false) == (loose or false) and (result.exact or false) == (exact or false)) then
        result = {itemKey = item_key, id = deal.id, key = deal.key, loose = loose or nil, exact = exact or nil, find = find or nil}
        as_result[cached] = result
    end
    result.real = real or nil
    return result
end

-- one of the player's auctions as such a result, by the game's own key of its item (gear with an
-- ending too): what others list of it is read when the auction is chosen
function ns.auction_result(auction)
    if not (auction and not auction.sold and auction.item_key and ns.at_house()) then
        return
    end
    local result = as_result['a' .. (auction.live or auction.key)]
    if not result then
        result = {itemKey = auction.item_key, id = auction.item, key = auction.key, own = true,
            live = auction.live or strfind(auction.key, ':', 1, true) and auction.key or nil}
        as_result['a' .. (auction.live or auction.key)] = result
    end
    return result
end

-- the button to buy with: how many it buys and what they cost, or why it buys nothing. For a deal as
-- many as the deal says to start with, and none dearer than it says.
local function show_sell(d, on)
    for _, box in ipairs(d.price) do
        box:SetShown(on)
        box.coin:SetShown(on)
    end
    for _, button in ipairs(d.durations) do
        button:SetShown(on)
    end
    d.match:SetShown(on)
    d.under:SetShown(on)
    if not on then
        d.usual:Hide()
        d.near:Hide()
        d.chance:Hide()
        d.chance_value:Hide()
        d.chance_words:Hide()
        for _, pair in ipairs(d.sum) do
            pair.label:Hide()
            pair.value:Hide()
        end
    end
end

-- What is done with the item placed under the title, by what of it is shown: the price to post at, how
-- many and the button, what came of the last click; what scrolls takes the rest of the side.
local function layout(d)
    -- (under the title the row of the small "Snipe" button, kept on the tabs it may be on whether it is
    -- shown or not, so nothing below moves between items with and without it: Snipes.lua)
    local y = 34 + ns.snipe_row(dash.view)
    if d.price[1]:IsShown() then
        local x = 8
        for i, box in ipairs(d.price) do
            box:ClearAllPoints()
            box:SetPoint('TOPLEFT', x, -y)
            x = x + (i == 1 and 48 or 30) + 22
        end
        -- (on the Sell tab at the right edge, the durations having a row of their own; elsewhere (the
        -- snipes' "Suggest") where it stood beside the duration button: 8 + its 60 + 6)
        d.usual:ClearAllPoints()
        d.usual:SetPoint('TOPRIGHT', d.mode == 'sell' and -8 or -74, -y)
        y = y + 28
        -- (the row of the price has no room left: the three buttons have a row of their own under it,
        -- the third, near the usual price, where it is shown; none for a snipe's price)
        if d.match:IsShown() then
            d.match:ClearAllPoints()
            d.match:SetPoint('TOPLEFT', 8, -y)
            d.under:ClearAllPoints()
            d.under:SetPoint('LEFT', d.match, 'RIGHT', 6, 0)
            d.near:ClearAllPoints()
            d.near:SetPoint('LEFT', d.under, 'RIGHT', 6, 0)
            y = y + 24
        end
        -- (then the chance to sell at the price, its sentences, and the durations in a row, each with
        -- its own chance)
        if d.chance:IsShown() then
            d.chance:ClearAllPoints()
            d.chance:SetPoint('TOPLEFT', 8, -y)
            d.chance_value:ClearAllPoints()
            d.chance_value:SetPoint('TOPRIGHT', -8, -y)
            y = y + 15
        end
        local said = d.chance_words:IsShown() and d.chance_words:GetText()
        if said and said ~= '' then
            d.chance_words:ClearAllPoints()
            d.chance_words:SetPoint('TOPLEFT', 8, -y)
            d.chance_words:SetHeight(0)
            local high = ceil(tonumber((d.chance_words:GetStringHeight())) or 0) + 2
            d.chance_words:SetHeight(high)
            y = y + high + 2
        end
        if d.durations[1]:IsShown() then
            for i, button in ipairs(d.durations) do
                button:ClearAllPoints()
                if i == 1 then
                    button:SetPoint('TOPLEFT', 8, -y)
                else
                    button:SetPoint('LEFT', d.durations[i - 1], 'RIGHT', 6, 0)
                end
            end
            y = y + 24
        end
    end
    if d.buy:IsShown() or d.quantity:IsShown() then
        d.quantity:ClearAllPoints()
        d.quantity:SetPoint('TOPLEFT', 8, -y)
        d.buy:ClearAllPoints()
        d.buy:SetPoint('TOPLEFT', d.quantity:IsShown() and 66 or 8, -y)
        d.buy:SetPoint('TOPRIGHT', -8, -y)
        y = y + 30
    end
    local said = d.message:GetText()
    if said and said ~= '' then
        d.message:ClearAllPoints()
        d.message:SetPoint('TOPLEFT', 8, -y)
        -- (as high as its text, two lines at the least: a message of three lines is not cut; height 0
        -- lets the text say how high it is wrapped)
        d.message:SetHeight(0)
        local high = max(26, ceil(tonumber((d.message:GetStringHeight())) or 0) + 2)
        d.message:SetHeight(high)
        y = y + high + 4
    end
    -- (what scrolls keeps some room, also with the window at its lowest: of the lines under the button a
    -- note goes first (one with no figure: grey words), then the sentence of the units come back, then the
    -- deposit (both rank 2: of two alike the lower on the side goes first), then the others from the last
    -- up, and the profit or loss last of all, while it would be less than SCROLL_LEAST high; the side's
    -- height is not known before it is drawn)
    local SCROLL_LEAST, tall = 20, tonumber((d:GetHeight()))
    if tall and tall > 0 then
        local shown = 0
        for _, pair in ipairs(d.sum) do
            shown = shown + (pair.label:IsShown() and 1 or 0)
        end
        local function rank(pair)
            local label = pair.label:GetText() or ''
            -- (a line that says its own: the units come back, after the notes: Selling.lua)
            if pair.rank then
                return pair.rank
            elseif (pair.value:GetText() or '') == '' then
                return 1
            elseif label == L.SB_DEPOSIT then
                return 2
            elseif label == L.SB_PROFIT or label == L.SB_LOSS or label == L.SB_PROFIT_MADE or label == L.SB_LOSS_MADE then
                return 4
            end
            return 3
        end
        while shown > 0 and tall - (y + shown * 15) - 4 < SCROLL_LEAST do
            local drop
            for _, pair in ipairs(d.sum) do
                if pair.label:IsShown() and (not drop or rank(pair) <= rank(drop)) then
                    drop = pair
                end
            end
            drop.label:Hide()
            drop.value:Hide()
            shown = shown - 1
        end
    end
    for _, pair in ipairs(d.sum) do
        if pair.label:IsShown() then
            pair.label:ClearAllPoints()
            pair.label:SetPoint('TOPLEFT', 8, -y)
            pair.value:ClearAllPoints()
            pair.value:SetPoint('TOPRIGHT', -8, -y)
            y = y + 15
        end
    end
    d.scroll:ClearAllPoints()
    d.scroll:SetPoint('TOPLEFT', 0, -y)
    d.scroll:SetPoint('BOTTOMRIGHT', -6, 4)
    d.scroll_to(d.scroll:GetVerticalScroll() or 0)
end

-- what so many units of a deal cost and make, as a line under the button
local function part_text(deal, n)
    local units, cost, profit = ns.deal_part(deal, n)
    return format(L.DEAL_PART, units, ns.money(cost), signed(profit))
end

local function fill_buy(result, deal)
    local d = dash.detail
    d.mode = 'buy'
    d.again = function()
        fill_buy(result, deal)
    end
    show_sell(d, false)
    d.buy.back:SetColorTexture(.16, .45, .2, 1)
    local reading, failed
    if result then
        reading, failed = ns.search_reading()
    end
    d.buy:SetShown(result ~= nil)
    d.quantity:SetShown(reading ~= nil and reading.commodity == true)
    local said = result and ns.buy_message() or ''
    -- (nothing to say of a click: what the deal comes to for as many as the player's gold buys)
    d.message:SetText(said == '' and deal and deal.net and part_text(deal, deal.units) or said)
    if not result then
        d.bought = nil
        layout(d)
        return
    end
    -- (another item: one of it again, not as many as of the last)
    local id = (deal and 'd' .. deal.units .. ':' or '') .. result.id .. ':' .. (result.itemKey.itemSuffix or 0) .. ':' .. (result.itemKey.itemLevel or 0)
    if d.bought ~= id then
        d.bought = id
        d.quantity:SetText(tostring(deal and deal.units or 1))
    end
    local n = reading and reading.commodity and max(1, tonumber((d.quantity:GetText())) or 1) or 1
    -- (and for as many as are typed: how many is in the box and what they cost on the button, so only
    -- what they make)
    local typed = reading ~= nil and reading.commodity == true
    -- (a lot of the shopping plan with more typed than planned: the player decides; what they make and
    -- the dearest unit allowed are the whole deal's then, and said to be more than planned: Plan.lua)
    local beyond = deal and deal.whole and typed and n > deal.units
    if said == '' and deal and deal.net and typed then
        local _, _, profit = ns.deal_part(beyond and deal.whole or deal, n)
        d.message:SetText(format(L.DEAL_PART_PROFIT, signed(profit)) .. (beyond and '  ' .. format(L.DEAL_PART_OVER_PLAN, deal.units) or ''))
    end
    local total, dearest
    if reading then
        total, dearest = ns.buy_cost(n)
    end
    local over = deal ~= nil and dearest ~= nil and dearest > (beyond and deal.whole.limit or deal.limit)
    local can = total ~= nil and total <= GetMoney() and not over and not ns.buying()
    d.buy.n, d.buy.can = n, can
    -- (a gear deal whose piece could not be told among the listings: not checked, and so not bought;
    -- a deal none of which is listed now: gone, not "not that many")
    d.buy.label:SetText(ns.buying() and L.BUY_ASKING or result.notfound and L.BUY_NOT_FOUND
        or not reading and (failed and L.READ_FAILED or L.READING) or deal and reading.units == 0 and L.BUY_NOT_LISTED or not total and L.BUY_TOO_MANY
        or over and L.BUY_OVER or total > GetMoney() and L.BUY_POOR
        or typed and format(L.BUY_FOR_TYPED, ns.money(total)) or format(L.BUY_FOR, n, ns.money(total))
            -- (a deal of single auctions: which of them this click buys)
            .. (deal and not reading.commodity and deal.units > 1
                and '   ' .. min(deal.units, (bought_units[deal.key] or 0) + 1) .. '/' .. deal.units or ''))
    d.buy:SetEnabled(can)
    d.buy.back:SetAlpha(can and 1 or .3)
    layout(d)
end

local function box_number(box)
    return tonumber((box:GetText())) or 0
end

-- (what the window's other files use of this one)
dash.sell_forecast, dash.forecast_text, dash.deal_result = sell_forecast, forecast_text, deal_result
dash.show_sell, dash.layout, dash.fill_buy, dash.box_number = show_sell, layout, fill_buy, box_number
