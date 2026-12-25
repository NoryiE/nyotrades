-- The player's auctions tab: an auction's row, what to do about it, and the button that takes it
-- down. (Window\Core.lua says which file of the window holds what.)
local _, ns = ...
local L = ns.L
local dash = ns.window_dash

local floor, tostring = floor, tostring
local format = format
-- (the window's parts from its earlier files: Core.lua says which file holds what)
local QUESTION_MARK, GREEN, GRAY, ORANGE = dash.QUESTION_MARK, dash.GREEN, dash.GRAY, dash.ORANGE
local LIVE_MARK, DATA_MARK, item_info, colored_name = dash.LIVE_MARK, dash.DATA_MARK, dash.item_info, dash.colored_name
local left_text, show_sell, layout = dash.left_text, dash.show_sell, dash.layout

local STATE_TEXT = {sold = 'A_SOLD', undercut = 'A_UNDERCUT', lowest = 'A_LOWEST'}
local function state_text(auction)
    if ns.auction_cancelling(auction.id) then
        return GRAY .. L.A_CANCELLING .. '|r'
    end
    local state = ns.auction_state(auction)
    return state and (state == 'undercut' and ORANGE or GREEN) .. L[STATE_TEXT[state]] .. '|r' or ''
end

-- a row of the player's auctions: how many, at what price for one, how that is against what the item
-- usually goes for, how long, how many units others list cheaper, and what to do about it
local function fill_auction(row, key, auction)
    local name, link, quality, icon = item_info(auction.key)
    local cells = row.cells
    row.key, row.link = key, auction.link or link
    row.icon:SetTexture(icon or QUESTION_MARK)
    row.chosen:SetShown(key == dash.selected)
    row.plot:Hide()
    row.grade:Hide()
    local off = not auction.sold and ns.auction_off(auction)
    local said, _, ahead = ns.auction_advice(auction)
    cells[7]:SetText(tostring(auction.count))
    -- (by how much in percent of its price others undercut it, by the cheapest that is no bait: Selling.lua)
    local facts = ahead and ns.undercut_facts(auction)
    cells[6]:SetText(facts and facts.percent and ORANGE .. '-' .. (facts.percent >= 1 and facts.percent or '<1') .. '%|r' or '')
    cells[1]:SetText(ns.money(auction.price))
    -- (to a seller: 20 percent over the usual price and more is slow to sell)
    cells[2]:SetText(off and (off >= ns.rule.own_dear and ORANGE or '|cffffffff') .. format('%+d%%', off) .. '|r' or '')
    cells[3]:SetText(auction.sold and '' or left_text(ns.auction_left(auction)))
    cells[4]:SetText(ahead and ns.count_text(ahead) or not auction.sold and ns.live(auction.live or auction.key) and GRAY .. '-|r' or '')
    cells[5]:SetText(said)
    row.name:SetText((ns.live(auction.live or auction.key) and LIVE_MARK or DATA_MARK) .. colored_name(name, quality, auction.key))
    row:SetAlpha(1)
    row:Show()
end

-- An auction others undercut: how many units are listed under its price (by the live reading; nil when
-- none or nothing was read), and whether to wait or take it down: by what sells in a day (TSM), the
-- cheaper units are gone before the auction ends ('wait') or not ('cancel'); third value the seconds
-- they take. Taking down loses the deposit and sends the item to the mailbox, so it is the last resort;
-- 'keep' where posting it again would bring less than a vendor pays, 'hold' where less than the units
-- cost; 'wait' too with only bait under it or its time left not known. The rule is Selling.lua's
-- (ns.undercut_facts), one for the list, the side and the companion's page.
local function undercut_advice(auction)
    local facts = ns.undercut_facts(auction)
    if facts then
        return facts.ahead, facts.advice, facts.seconds
    end
end

-- how far an auction's price is from what the item usually goes for, in percent; nil when nothing says.
-- Held against the price level (Level.lua, ns.level_price): an auction of a rising item at its new
-- level is not "too dear" against the mean of a week ago (the list, its side and the companion's page).
function ns.auction_off(auction)
    local usual = ns.level_price(auction.key)
    return usual and usual > 0 and floor((auction.price / usual - 1) * 100 + .5) or nil
end

-- What the list says to do about an auction, in a word, and its rank for the order (what needs the
-- player first): take it down, undercut (nothing says whether waiting does it), too dear (the cheapest,
-- but half over the usual price and more: an asking price that waits for a buyer who does not know
-- better), wait, the cheapest, sold; third value: how many units others list under it. With mode
-- true: only those units.
function ns.auction_advice(auction, mode)
    local ahead, advice = undercut_advice(auction)
    if mode == true then
        return ahead
    end
    -- (mode 'before': as it stood before it was being taken down, for the journal)
    if mode ~= 'before' and ns.auction_cancelling(auction.id) then
        return GRAY .. L.A_CANCELLING .. '|r', 0, ahead
    elseif auction.sold then
        return GREEN .. L.A_SOLD .. '|r', 6, ahead
    elseif advice == 'cancel' then
        return ORANGE .. L.A_DOWN .. '|r', 1, ahead
    elseif advice == 'wait' or advice == 'keep' then
        return GREEN .. L.A_STAY .. '|r', 4, ahead
    elseif advice == 'hold' then
        -- (posted again under what it cost: left up, not taken down; Selling.lua)
        return GREEN .. L.A_HOLD .. '|r', 4, ahead
    end
    local state = ns.auction_state(auction)
    if state == 'undercut' then
        return ORANGE .. L.A_UNDERCUT .. '|r', 2, ahead
    elseif (ns.auction_off(auction) or 0) >= ns.rule.own_far then
        return ORANGE .. L.A_DEAR .. '|r', 3, ahead
    end
    return state and GREEN .. L.A_LOWEST .. '|r' or '', state and 5 or nil, ahead
end

-- The same button for one of the player's auctions: takes it down.
local function fill_cancel(auction)
    local d = dash.detail
    d.mode = 'cancel'
    d.again = function()
        fill_cancel(auction)
    end
    show_sell(d, false)
    d.quantity:Hide()
    d.bought = nil
    local busy = ns.auction_cancelling(auction.id)
    d.buy:SetShown(not auction.sold)
    d.buy.back:SetColorTexture(.55, .16, .16, 1)
    d.buy.auction, d.buy.can = auction.id, not busy and not auction.sold
    d.buy.label:SetText(busy and L.A_CANCELLING or L.CANCEL_AUCTION)
    d.buy:SetEnabled(d.buy.can)
    d.buy.back:SetAlpha(d.buy.can and 1 or .3)
    d.message:SetText(auction.sold and L.A_SOLD_HINT or ns.auction_message() or '')
    layout(d)
end

-- (what the window's other files use of this one)
dash.state_text, dash.fill_auction, dash.undercut_advice = state_text, fill_auction, undercut_advice
dash.fill_cancel = fill_cancel
