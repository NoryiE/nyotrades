-- The Snipes tab's side: a snipe's price and its buy button (the tab's rows: Snipes.lua).
-- (Window\Core.lua says which file of the window holds what.)
local _, ns = ...
local L = ns.L
local dash = ns.window_dash

local floor, tostring = floor, tostring
local ipairs = ipairs
-- (the window's parts from its earlier files: Core.lua says which file holds what)
local deal_result, layout, fill_buy, box_number = dash.deal_result, dash.layout, dash.fill_buy, dash.box_number

-- A snipe at the side (Snipes.lua): its price to buy at or under in the posting's three boxes, the
-- price suggested by a click beside them; with a hit the buy button as for a deal, as many units at or
-- under the price as the gold pays for (a line says when the gold left some out). A price typed is kept
-- as it is typed. The boxes are written only where they say another price than the snipe's (another
-- snipe chosen, or the Sell tab's price in them), with this side's own d.again in place first: the
-- game calls it for every box written, and it must not take a box half written for a price typed.
-- A fallen market (Snipes.lua) keeps the button; under it, instead of a sum, that no profit is to be
-- expected (what a click said stays). A stale target: the button "Suggest" pulses until it is not. A hit
-- read longer ago than a reading stays fresh (Snipes.lua) offers no buy button.
function dash.fill_snipe(key)
    local d = dash.detail
    local deal, short = ns.snipe_deal(key)
    local result = deal and deal_result(deal) or nil
    fill_buy(result, deal)
    if deal and deal.fell and not (result and (ns.buy_message() or '') ~= '') then
        local fell = ns.snipe_fell(key)
        d.message:SetText(fell and fell.j.why == 'ref' and L.SN_NOPAY_NO_PROFIT or L.SN_FELL_NO_PROFIT)
    end
    if deal and short then
        d.message:SetText((d.message:GetText() or '') .. '\n' .. L.SN_GOLD_SHORT)
    elseif not deal then
        -- (a hit read longer ago: the side's sentence says when; "nothing listed now" would not be known)
        d.message:SetText(ns.snipe_hit_age(key) and '' or L.SN_NO_HIT)
    end
    d.again = function()
        if d.snipe_filling then
            return
        end
        local typed = box_number(d.price[1]) * 10000 + box_number(d.price[2]) * 100 + box_number(d.price[3])
        if typed ~= (ns.snipe_limit(key) or 0) and ns.snipe_set(key, typed) then
            ns.watch_refresh()
        else
            -- (how many to buy typed: the button says what they cost)
            dash.fill_snipe(key)
        end
    end
    local limit = ns.snipe_limit(key) or 0
    local shown_price = box_number(d.price[1]) * 10000 + box_number(d.price[2]) * 100 + box_number(d.price[3])
    if d.snipe_of ~= key or shown_price ~= limit then
        d.snipe_of, d.snipe_filling = key, true
        d.price[1]:SetText(tostring(floor(limit / 10000)))
        d.price[2]:SetText(tostring(floor(limit / 100) % 100))
        d.price[3]:SetText(tostring(limit % 100))
        d.snipe_filling = nil
    end
    for _, box in ipairs(d.price) do
        box:Show()
        box.coin:Show()
    end
    -- (moved by a reading just now: the tip says so; otherwise the side's sentences say what moved it)
    local _, _, suggest, _, age = ns.snipe_value(key)
    d.usual.price, d.usual.tip = suggest, L.SN_SUGGEST_TIP .. (ns.snipe_read_now(age) and '\n' .. L.SN_SUGGEST_LIVE or '')
    d.usual.label:SetText(L.SN_SUGGEST)
    d.usual:SetShown(suggest ~= nil)
    ns.pulse_set(d.usual, ns.snipe_stale(key) ~= nil)
    layout(d)
end
