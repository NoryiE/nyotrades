-- The Sell tab: the price to post an item at, the posting at the side, and the others' prices
-- under the list. (Window\Core.lua says which file of the window holds what.)
local _, ns = ...
local L = ns.L
local dash = ns.window_dash

local floor, ceil, min, max, tostring = floor, ceil, min, max, tostring
local format, ipairs, sort = format, ipairs, sort
-- (the window's parts from its earlier files: Core.lua says which file holds what)
local PAD, FOOTER, DETAIL_WIDTH, DURATIONS, CUT = dash.PAD, dash.FOOTER, dash.DETAIL_WIDTH, dash.DURATIONS, dash.CUT
local GREEN, GRAY, ORANGE, RED, deal_price = dash.GREEN, dash.GRAY, dash.ORANGE, dash.RED, dash.deal_price
local item_info, text, fill = dash.item_info, dash.text, dash.fill
local deal_result, show_sell, layout = dash.deal_result, dash.show_sell, dash.layout
local box_number = dash.box_number

-- The price to post an item of the bags at to start with, as Trade Prince picks it (tabs/sell/rules.lua;
-- MIT licence), in our own figures:
--   just under the cheapest another lists it at (or at that very price: the setting db.undercut, or where a
--   copper is much of that price: ns.undercut_by). Also where that price is only asked. A few units far under what the item goes for are bait
--   and not that: listings under the rule bait_share of its price (what a deal is checked against, else the
--   data's market), the rule bait_units at most together; more than that so cheap is the market.
--   What a deal that was bought said to list it at, while no other is listed at that or under it.
--   Never under what gives back what was paid for it (the ledger's).
-- tiers: what others list it at now ({unit price, units}, cheapest first), nil when nothing was read.
local FRESH = 60
local function post_price(carried, tiers)
    local key, e = carried.key, ns.price(carried.key)
    local cheapest, listed
    if tiers then
        -- (against the same usual price the goods take, so that the list and this price agree)
        -- (the price level, Level.lua, as the goods take it: after a fall the new level is no bait)
        local usual = ns.level_price(key) or ns.check_price(key, carried.id) or e and e.market
        local bait = 0
        for _, tier in ipairs(tiers) do
            if usual and tier[1] < usual * ns.rule.bait_share / 100 and bait + tier[2] <= ns.rule.bait_units then
                bait = bait + tier[2]
            else
                cheapest, listed = tier[1], true
                break
            end
        end
    end
    -- (none listed, or bait only: what the item goes for by the data)
    cheapest = cheapest or e and e.market
    -- (a copper under it, or with that setting off the very price: db.undercut; the very price too where
    -- a copper is much of it: ns.undercut_by. A price only asked (ware.lone) is no reason to go far under
    -- the cheapest: being the cheapest puts the units first in line, and the side says what posting near
    -- the usual price would bring instead (item_words), its button puts that price in the boxes.)
    local price = cheapest and max(1, floor(cheapest) - (dash.db.undercut == false and 0 or ns.undercut_by(floor(cheapest)))) or 0
    -- (what a deal bought counted on, while nobody lists at it or under; not where the market has gone
    -- far over it (ns.far_under): then the price as found here, and the side says why, fill_sell)
    local named = deal_price(key)
    if named and not (listed and cheapest <= named) and not ns.far_under(named, cheapest) then
        price = named
    end
    -- (what the units cost, by the lots still unsold (of the bags the newest, of an auction up the
    -- oldest: carried.up), else the recent mean: Results.lua's ns.held_cost; a part of a copper: a
    -- whole one more counts as paid, as the warning says it)
    local paid = ns.held_cost(carried.id, carried.count, not carried.up and 'bags' or nil)
    paid = paid and ceil(paid)
    local before = price
    if paid and floor(price * (100 - CUT) / 100) < paid then
        price = ceil(paid * 100 / (100 - CUT))
    end
    -- (second value: the price before that lift, the one that would undercut: Selling.lua)
    return price, before
end
-- (the same price for one of the player's auctions posted again: Selling.lua, ns.undercut_facts)
ns.post_price = post_price

-- The chance to sell, under the price (Chance.lua): for the hours chosen its step and rough percent,
-- why in a sentence (the units ahead, and what goes a day as measured on this house, else TSM's figure
-- named as such), and up to what price it stays high where a wall of listings sets that; on each
-- duration's button its own step. Only of what was read: nothing is asked for it. Where nothing says,
-- "too little data", and the buttons their hours alone. What the side said goes with a post into the
-- journal (d.buy.chance, chance_by, chance_ahead: Window\Detail.lua, Sell.lua).
local CHANCE_WORD = {high = 'CHANCE_HIGH', mid = 'CHANCE_MID', low = 'CHANCE_LOW'}
local CHANCE_COLOR = {high = GREEN, mid = '', low = ORANGE}
-- a figure a day as said: two significant digits, whole units
local function rough(x)
    local step = x >= 1000 and 10 ^ (floor(math.log10(x)) - 1) or x >= 100 and 10 or 1
    return floor(x / step + .5) * step
end
-- a text as it reads: a coin's picture one letter, without colors; a sentence of the lives is short to
-- LIVES_SHORT letters so read (the pooled variants' words only where it stays so)
local LIVES_SHORT = 100
local function visible(said)
    return (said:gsub('|T.-|t', 'c'):gsub('|c%x%x%x%x%x%x%x%x', ''):gsub('|r', ''))
end
-- a price with every coin that is not zero, in ns.money's way ("1g 19s 99c"; ns.money says two at most):
-- how far the price may go is said to the copper
local COIN_WORTH = {10000, 100, 1}
local function money_exact(copper)
    copper = max(0, floor(copper + .5))
    local text = ''
    for i, worth in ipairs(COIN_WORTH) do
        local amount = floor(copper / worth)
        copper = copper - amount * worth
        if amount > 0 or worth == 1 and text == '' then
            text = text .. (text ~= '' and ' ' or '') .. amount .. ns.coins[i]
        end
    end
    return text
end
-- The duration in effect for the item shown (its number, 1 to 3), and the chances behind it, kept in got
-- for chance_lines. The player's click on a duration holds for the item (d.duration_click, until another
-- item is put in); else the duration suggested by the chances (Chance.lua, ns.chance_preset: the shortest
-- that is high, else the longest). Tried at every drawing while there is none; once there is one, worked
-- out anew only when the item is put in, its listings arrive (anew: the price's way, fill_sell, the
-- fresh reading come or aged out) or the price or the number typed changes, never at a redraw alone,
-- so the lit duration does not move under the cursor; without a suggestion the player's last choice
-- (dash.db.duration, which only his click writes).
local got = {}
local function duration_for(d, carried, known, kind, unit, n, anew)
    local tiers = known and known.tiers
    local own = tiers and ns.own_listed(carried.key)
    local click = d.duration_click
    -- (anew too while there is none yet: listings come later by the rounds (ns.live) without a fresh
    -- reading, and the suggestion is made at the first drawing that has them)
    anew = anew or d.preset == nil or d.preset_unit ~= unit or d.preset_n ~= n
    local chosen = click or not anew and (d.preset or dash.db.duration) or nil
    local two, eight, day, ahead, figure, basis, upto, dear, suggested, facts
    if tiers and kind ~= nil and unit > 0 then
        two, eight, day, ahead, figure, basis, upto, dear, suggested, facts = ns.sell_chances(carried.key, unit, n, tiers, own, chosen)
    end
    if not click and anew then
        d.preset, d.preset_unit, d.preset_n = suggested, unit, n
    end
    got.two, got.eight, got.day, got.ahead, got.figure, got.basis, got.upto, got.dear = two, eight, day, ahead, figure, basis, upto, dear
    got.facts, got.key = facts, carried.key
    d.duration_now = click or d.preset or dash.db.duration
    return d.duration_now
end
-- asked: the message over it says already that the price is only asked (fill_sell): then no sentence
-- why the price holds the chance down
local function chance_lines(d, reads, asked)
    local chosen = d.duration_now
    local two, eight, day, ahead, figure, basis, upto, dear = got.two, got.eight, got.day, got.ahead, got.figure, got.basis, got.upto, got.dear
    local pct = chosen == 1 and two or chosen == 2 and eight or chosen == 3 and day or nil
    for i, button in ipairs(d.durations) do
        local its = i == 1 and two or i == 2 and eight or i == 3 and day or nil
        local step = its and ns.chance_step(its)
        button.label:SetText(step and format(L.CHANCE_FOR, DURATIONS[i], L[CHANCE_WORD[step]]) or format(L.HOURS, DURATIONS[i]))
        button.lit = i == chosen
        if i == chosen then
            button.back:SetColorTexture(1, .82, 0, .25)
        else
            button.back:SetColorTexture(1, 1, 1, .08)
        end
    end
    d.chance:Show()
    d.chance_value:Show()
    d.buy.chance, d.buy.chance_by, d.buy.chance_ahead, d.buy.chance_figures = nil, nil, nil, nil
    if not pct then
        d.chance_value:SetText(GRAY .. (reads and L.READING or L.CHANCE_FEW) .. '|r')
        d.chance_words:SetText('')
        d.chance_words:Hide()
        return
    end
    local step, said = ns.chance_step(pct)
    d.chance_value:SetText(CHANCE_COLOR[step] .. (said and format(L.CHANCE_AT, L[CHANCE_WORD[step]], said)
        or format(L.CHANCE_UNDER, L[CHANCE_WORD[step]])) .. (CHANCE_COLOR[step] ~= '' and '|r' or ''))
    -- (why: a price far over the usual one holds it down, said here unless the message over it says the
    -- price is only asked; next to nothing going a day; else the units ahead and what goes a day. Of the
    -- lives (single items, gear with an ending): the price from which auctions ran out where that holds
    -- it down; else the units ahead, and what was bought only where the side's row "Probable sales"
    -- does not say it already, the same finding: Lives.lua's ns.lives_row, Window\Detail.lua)
    local why
    local facts = got.facts
    if (basis == 'l' or basis == 'p') and facts then
        if facts.ranout then
            why = format(L.CHANCE_WHY_RANOUT, ns.money(facts.ranout))
        elseif ns.lives_row(got.key) and ns.lives_sales(got.key) == facts.finding then
            why = ahead == 0 and L.CHANCE_WHY_ALONE or format(L.CHANCE_WHY_AHEAD, ns.count_text(ahead))
        else
            local bought = facts.bought == 1 and L.LIVES_AUCTION_ONE or format(L.LIVES_AUCTIONS, facts.bought)
            local mid = ns.money(facts.mid)
            -- (the variants pooled said only where the sentence stays short)
            local function sentence(price)
                return ahead == 0 and format(L.CHANCE_WHY_LIVES_FIRST, facts.days, bought, price)
                    or format(L.CHANCE_WHY_LIVES, ns.count_text(ahead), facts.days, bought, price)
            end
            why = sentence(mid)
            if facts.pooled then
                local longer = sentence(mid .. L.LIVES_POOLED)
                why = #visible(longer) <= LIVES_SHORT and longer or why
            end
        end
    elseif dear then
        why = not asked and L.CHANCE_WHY_DEAR or nil
    elseif figure < .5 then
        why = L.CHANCE_WHY_NONE
    else
        local a_day = ns.count_text(rough(figure))
        if ahead == 0 then
            why = format(basis == 't' and L.CHANCE_WHY_TSM_FIRST or L.CHANCE_WHY_FIRST, a_day)
        else
            why = format(basis == 't' and L.CHANCE_WHY_TSM or L.CHANCE_WHY, ns.count_text(ahead), a_day)
        end
    end
    local up = upto and format(L.CHANCE_UPTO, money_exact(upto))
    d.chance_words:SetText(why and up and why .. ' ' .. up or why or up or '')
    d.chance_words:SetShown(why ~= nil or up ~= nil)
    d.buy.chance, d.buy.chance_by, d.buy.chance_ahead = floor(pct + .5), basis, ahead
    -- (the figures the chance went by, for the journal: Journal.lua's gd, pd, pf, tw)
    d.buy.chance_figures = facts and {gd = facts.gd, pd = facts.pd, pf = facts.pf, tw = facts.tw[chosen], sp = facts.sp} or nil
end

-- The same button for an item of the bags, at the auction house: how many to post, at what price for
-- one (to start with just under the cheapest listed now), and for how long.
local function fill_sell(carried)
    local d = dash.detail
    d.mode = 'sell'
    d.again = function()
        fill_sell(carried)
    end
    d.buy:Show()
    d.quantity:Show()
    show_sell(d, true)
    d.buy.back:SetColorTexture(.55, .38, .08, 1)
    d.snipe_of = nil
    -- (the button beside the price is the usual price's here; a snipe's side makes it its suggestion)
    d.usual.label:SetText(L.POST_USUAL)
    d.usual.tip = nil
    -- (the snipes' pulse on the same button ends here: Window\SnipesTab.lua)
    ns.pulse_set(d.usual, false)
    -- (the item's listings are read anew when it is chosen, Search.lua by ns.search_focus: the price is
    -- set by what was known before, and again once they have come)
    -- (a reading counts when it is of this item, a purchase under way keeps another's shown, and not old)
    local result = deal_result(carried)
    local fresh = result and ns.search_focused() == result and ns.search_reading() or nil
    if fresh and GetTime() - fresh.at >= FRESH then
        fresh = nil
    end
    local known = fresh or ns.live(carried.key)
    local id = 's' .. carried.key
    local another = d.bought ~= id
    if another then
        d.bought, d.price_set, d.price_read, d.wait_from = id, nil, nil, GetTime()
        -- (a click on a duration holds for one item; the next is suggested its own: duration_for)
        d.duration_click, d.preset = nil, nil
    end
    -- (the amount: all the bags hold, put in for a row chosen anew; and again where the bags now hold
    -- more of it while the box still says what was put in (the goods fetched from the bank: Bank.lua),
    -- d.quantity_set and d.quantity_of: what was put in, and for how many)
    if another or carried.count > (d.quantity_of or 0) and d.quantity:GetText() == d.quantity_set then
        d.quantity_set, d.quantity_of = tostring(carried.count), carried.count
        d.quantity:SetText(d.quantity_set)
    end
    d.quantity_of = min(d.quantity_of or carried.count, carried.count)
    -- (the duration is suggested anew with the item, with its listings come anew, and as the price or
    -- the number is typed: duration_for)
    local anew = another
    if another or d.price_read ~= (fresh or false) then
        d.price_read, anew = fresh or false, true
        -- (a price the player has typed stays: only the one put here is put anew)
        local typed = box_number(d.price[1]) * 10000 + box_number(d.price[2]) * 100 + box_number(d.price[3])
        if another or typed == d.price_set then
            local price = post_price(carried, known and known.tiers)
            d.price_set = price
            d.price[1]:SetText(tostring(floor(price / 10000)))
            d.price[2]:SetText(tostring(floor(price / 100) % 100))
            d.price[3]:SetText(tostring(price % 100))
        end
    end
    local kind = ns.sell_commodity(carried)
    local ware = carried.ware
    d.usual.price = ware and ware.sell_at or nil
    d.usual:SetShown(d.usual.price ~= nil and kind ~= nil)
    -- (an item that is no trade good goes up one auction a click)
    d.quantity:SetShown(kind ~= false)
    local n = kind ~= false and max(1, box_number(d.quantity)) or 1
    local unit = box_number(d.price[1]) * 10000 + box_number(d.price[2]) * 100 + box_number(d.price[3])
    -- (the duration in effect: the player's click for this item, else the one suggested, else his last
    -- choice; everything below goes by it, and the post: d.duration_now, Window\Detail.lua)
    local duration = duration_for(d, carried, known, kind, unit, n, anew)
    -- (a click the server was not ready for is forgotten when the item, the price, the number or the
    -- duration changes: Sell.lua)
    if ns.post_held_for then
        ns.post_held_for(carried.key, kind == false and 1 or n, unit, duration)
    end
    -- (the game's question whether a post is meant stands for that post alone: another item, price,
    -- number or duration here drops it, and the button posts anew with what is shown: Sell.lua)
    -- (while the game does not say the item's kind, the number is not known and no duration is
    -- suggested: those two are then not held against the question, only the price and a duration the
    -- player clicked)
    local sure = kind ~= nil
    local asked = ns.post_asked_for(carried.key, sure and (kind == false and 1 or n) or nil, unit, (sure or d.duration_click) and duration or nil)
    local busy = ns.posting()
    -- (While the listings are asked for, an item with no reading of the last LIVE_SECONDS waits for
    -- it, POST_WAIT seconds at most (Live.lua); then it goes by what the data says, and says so. One
    -- with a reading goes by that meanwhile: Sell.lua posts while the search asks when the server is
    -- ready.)
    local asking = ns.search_busy() and not known
    local reads = asking and GetTime() - (d.wait_from or 0) < ns.POST_WAIT
    if reads and not d.wait_timer then
        d.wait_timer = true
        C_Timer.After(max(.1, ns.POST_WAIT - (GetTime() - d.wait_from)) + .05, function()
            d.wait_timer = nil
            ns.watch_refresh()
        end)
    end
    local by_data = asking and not reads
    -- (posted from the bags alone: as many as they hold; an item only in the bank says why it cannot be
    -- posted, on the button; Bank.lua)
    local in_bank = carried.count <= 0 and (carried.bank or 0) > 0
    local can = not busy and not reads and kind ~= nil and unit > 0 and n <= carried.count
    d.buy.n, d.buy.unit, d.buy.item, d.buy.can, d.buy.asked = n, unit, carried, can or asked, asked
    d.buy.label:SetText(asked and L.POST_CONFIRM or busy and L.POSTING or in_bank and L.POST_IN_BANK or reads and L.READING or kind == nil and L.POST_UNKNOWN
        or unit <= 0 and L.POST_NO_PRICE or n > carried.count and L.POST_TOO_MANY or format(L.POST_FOR, n, ns.money(unit)))
    d.buy:SetEnabled(d.buy.can)
    d.buy.back:SetAlpha(d.buy.can and 1 or .3)
    local deposit = can and ns.post_deposit(carried, n, duration)
    -- (a price that gives back less than was paid for the item is said so, in the deposit's place)
    -- (what these units cost: the oldest lots still unsold, else the mean of the last 14 days, said so)
    local paid, basis = ns.held_cost(carried.id, n, 'bags')
    paid = paid and ceil(paid)
    local loss = paid and unit > 0 and floor(unit * (100 - CUT) / 100) < paid
    -- (and one under what the deal it was bought as counted on, with that: others list it cheaper now)
    local named = deal_price(carried.key)
    local under = named and unit > 0 and unit < named and can
    -- (a vendor gives more than this price brings after the cut; or it is well under what the item
    -- usually goes for: waiting may pay)
    local to_vendor = carried.vendor and unit > 0 and floor(unit * (100 - CUT) / 100) < carried.vendor and can
    -- (not while the level still falls, Level.lua: waiting there is no promise)
    local low = ware and ware.usual and ware.moving ~= 'falling' and unit > 0 and unit < ware.usual * (1 + ns.rule.post_low / 100) and can
    -- (the cheapest other price that is no bait, and a copper under it, for the two buttons; the
    -- warning of a price far under the usual one stays the message's, as for a price typed)
    local lowest, why
    if known then
        lowest, why = ns.sell_lowest(carried.key, known.tiers, carried.id)
    else
        why = 'stale'
    end
    -- (a price typed far under the cheapest other one read now (ns.far_under) gives much away: said so.
    -- What a deal bought counted on that the market has gone far over is not the price to start with
    -- (post_price): why not is said while the box has another)
    local far = can and ns.far_under(unit, lowest)
    local e_now = ns.price(carried.key)
    local dropped = named and unit ~= named and can and ns.far_under(named, lowest or e_now and e_now.market)
    -- (a price over the cheapest other one because under it the units would bring less than they cost
    -- (post_price's lift, or typed so): said, with from where on it is no loss)
    local lifted = can and lowest and unit > lowest and paid and floor(lowest * (100 - CUT) / 100) < paid and not loss
    -- (no cheapest read now (none fresh, bait only), and the data's price only asked: said where it comes from;
    -- in a jump now (Jumps.lua) only where it comes from, never "only asked")
    local from_data = unit > 0 and not lowest and ware and (ware.lone or ware.jump) and not ware.live and not ware.absent and ns.price_from(ware)
    d.message:SetText(ns.post_message(carried.key) or by_data and can and ORANGE .. L.POST_BY_DATA .. '|r' or loss and RED .. format(basis == 'mean' and L.POST_LOSS_MEAN
        or (basis == 'made' or basis == 'made_part') and L.POST_LOSS_MADE or L.POST_LOSS, ns.money(paid)) .. '|r'
        or lifted and ORANGE .. format(L.POST_LIFTED, ns.money(lowest), ns.money(ceil(paid * 100 / (100 - CUT)))) .. '|r'
        or from_data and ORANGE .. format(ware.jump and L.POST_DATA_JUMP or L.POST_DATA_ASKED, from_data) .. '|r'
        or far and ORANGE .. format(L.POST_FAR_UNDER, ns.money(lowest)) .. '|r'
        or dropped and format(L.POST_DEAL_DROPPED, ns.money(named))
        or under and '|cffff9933' .. format(L.POST_UNDER_DEAL, ns.money(named), ns.money(n * floor(unit * (100 - CUT) / 100))) .. '|r'
        or to_vendor and ORANGE .. format(L.POST_VENDOR, ns.money(carried.vendor)) .. '|r'
        or low and ORANGE .. format(L.POST_LOW, floor((1 - unit / ware.usual) * 100 + .5), ns.money(ware.sell_at)) .. '|r' or '')
    -- (the chance to sell at the price, under it; whether the message says the price is only asked)
    local said_asked = from_data and not ware.jump and d.message:GetText() == ORANGE .. format(L.POST_DATA_ASKED, from_data) .. '|r'
    chance_lines(d, reads, said_asked)
    -- (what the post brings, a line each: the price, the cut, what arrives, the deposit, against what was paid)
    -- (and, where units of it came back unsold since its last sale, what that cost: by its name)
    local lines = ns.sell_breakdown(unit, n, deposit or nil, paid, basis, ns.item_info and ns.item_info(carried.key) or nil)
    for i, pair in ipairs(d.sum) do
        pair.label:SetText(lines[i] and lines[i][1] or '')
        pair.value:SetText(lines[i] and lines[i][2] or '')
        pair.rank = lines[i] and lines[i][3] or nil
        pair.label:SetShown(lines[i] ~= nil)
        pair.value:SetShown(lines[i] ~= nil)
    end
    for _, button in ipairs({d.match, d.under}) do
        -- (nothing is under a copper: then "undercut" would set what "match" sets, and is shut)
        local floor_price = button == d.under and lowest == 1
        local price = lowest and not floor_price and (button == d.under and lowest - 1 or lowest) or nil
        button.price = price
        button.tip = price and format(button == d.under and L.PB_UNDER_TIP or L.PB_MATCH_TIP, ns.money(price))
            or floor_price and L.PB_FLOOR or why == 'bait' and L.PB_BAIT or why == 'none' and L.PB_NONE or L.PB_STALE
        button:SetEnabled(price ~= nil)
        button:SetAlpha(price and 1 or .4)
    end
    -- (near the usual price: the price from which the goods advise to sell, at most a copper under the
    -- cheapest other one (ns.usual_post); only where a usual price is known, and not where it would put
    -- what one of the others puts, or without a cheapest what "sell from" does)
    local near = ns.usual_post(ware, lowest)
    if near and (near == d.match.price or near == d.under.price or not lowest and d.usual:IsShown() and near == d.usual.price) then
        near = nil
    end
    d.near.price = near
    d.near.tip = near and (lowest and format(L.PB_USUAL_TIP, ns.money(floor(ware.usual + .5)), ns.money(near))
        or format(L.PB_USUAL_TIP_NONE, ns.money(floor(ware.usual + .5)), ns.money(near))) or nil
    d.near:SetShown(near ~= nil)
    layout(d)
    -- (the hint on the hours, in the side's words, goes by the duration in effect (Window\Detail.lua,
    -- d.hint_duration): where a price or a number typed, or a button that puts a price, has moved it, the
    -- side is drawn again, only then; the boxes keep what is typed and where the cursor is)
    if not d.drawing and d.hint_duration ~= d.duration_now and dash.fill_detail then
        dash.fill_detail(dash.selected)
    end
end

-- The others' prices of the item chosen on the Sell tab, in a list of its own under the items: each
-- price they list it at, the cheapest first, how many at it, and how many stand before it in all
-- (the player's own are not among them). It scrolls by itself; a click on a price puts the price to
-- post at just under it (or at it: db.undercut).
do
    local TIER_ROW, TIER_ROWS = 20, 6
    local RIGHTS = {-250, -130, -12} -- where the three figures end, from the list's right
    local tier = {first = 0}
    dash.tiers = tier

    local function build()
        local f = CreateFrame('Frame', nil, dash.frame)
        f:SetPoint('BOTTOMLEFT', PAD, FOOTER + 6)
        f:SetPoint('BOTTOMRIGHT', dash.frame, 'BOTTOMRIGHT', -(2 * PAD + DETAIL_WIDTH), FOOTER + 6)
        f:SetHeight(22 + TIER_ROWS * TIER_ROW)
        local back = fill(f, 0, 0, 0, .25)
        back:SetAllPoints()
        local edge = fill(f, 1, .82, 0, .5, 'BORDER')
        edge:SetPoint('TOPLEFT')
        edge:SetPoint('TOPRIGHT')
        edge:SetHeight(1)
        f.title = text(f, 'GameFontNormal')
        f.title:SetPoint('TOPLEFT', 6, -5)
        f.title:SetPoint('RIGHT', f, 'RIGHT', RIGHTS[1] - 90, 0)
        for i, name in ipairs({'COL_PRICE', 'COL_UNITS', 'COL_BEFORE'}) do
            local heading = text(f, 'GameFontDisable', 'RIGHT')
            heading:SetPoint('TOPRIGHT', RIGHTS[i], -5)
            heading:SetText(L[name])
        end
        f.note = text(f, 'GameFontDisable', 'CENTER')
        f.note:SetPoint('CENTER', 0, -10)
        f.lines = nil
        f.steps = {}
        for i = 1, TIER_ROWS do
            local step = CreateFrame('Button', nil, f)
            step:SetHeight(TIER_ROW)
            step:SetPoint('TOPLEFT', 0, -(22 + (i - 1) * TIER_ROW))
            step:SetPoint('TOPRIGHT', 0, -(22 + (i - 1) * TIER_ROW))
            if i % 2 == 0 then
                local stripe = fill(step, 1, 1, 1, .025)
                stripe:SetAllPoints()
            end
            local lit = fill(step, 1, 1, 1, .06, 'HIGHLIGHT')
            lit:SetAllPoints()
            step.own = fill(step, 1, .82, 0, .12)
            step.own:SetAllPoints()
            step.mark = text(step, 'GameFontNormalSmall')
            step.mark:SetPoint('LEFT', 8, 0)
            step.cells = {}
            for at = 1, 3 do
                step.cells[at] = text(step, nil, 'RIGHT')
                step.cells[at]:SetPoint('RIGHT', RIGHTS[at], 0)
            end
            step:SetScript('OnClick', function(self)
                local d = dash.detail
                if not (self.price and d and d.mode == 'sell') then
                    return
                end
                local price = max(1, self.price - (dash.db.undercut == false and 0 or 1))
                d.price[1]:SetText(tostring(floor(price / 10000)))
                d.price[2]:SetText(tostring(floor(price / 100) % 100))
                d.price[3]:SetText(tostring(price % 100))
                d.again()
            end)
            step:SetScript('OnEnter', function(self)
                if self.price and dash.detail and dash.detail.mode == 'sell' then
                    GameTooltip:SetOwner(self, 'ANCHOR_TOPLEFT')
                    GameTooltip:SetText(dash.db.undercut == false and L.TIER_TIP_AT or L.TIER_TIP_UNDER, 1, 1, 1, 1, true)
                    GameTooltip:Show()
                end
            end)
            step:SetScript('OnLeave', function()
                GameTooltip:Hide()
            end)
            f.steps[i] = step
        end
        f:EnableMouseWheel(true)
        f:SetScript('OnMouseWheel', function(_, delta)
            -- (where the player put it stays, until another item or deal is shown)
            tier.first, tier.wheeled = tier.first - delta * 2, true
            ns.watch_refresh()
        end)
        tier.frame = f
        dash.frame.tiers_list = tier
    end

    -- The deal of the Deals tab whose prices the list shows: the one chosen in the lists of trade goods
    -- and of gear, read or not (the two plans have none): so the list keeps its height while the player
    -- goes through the deals. It has its rows' room then (Window\Core.lua, shown_rows), set at each
    -- drawing before the rows: Frame.lua.
    function tier.deal_shown()
        if dash.view ~= 'deals' or not dash.selected or ns.week_list_on() or ns.plan_list_on() then
            return nil
        end
        return dash.deal_of[dash.selected]
    end

    -- A deal's story in the list: the tiers its buy button takes, marked; a row of its own for the sale,
    -- at its price; the player's own listings. The marks are what a click buys: the deal's units of its
    -- tiers, the cheapest first (as ns.deal_part counts them, Deals.lua). The sale stands before the
    -- tiers at its price for trade goods (what is strictly under it sells first: Deals.lua), after them
    -- for gear (Gear.lua counts the same price as ahead). A vendor's deal is not listed: no row for it.
    -- Returns the rows and where a long list starts: the last tier bought and the sale's row in view.
    local function deal_rows(deal, tiers, mine)
        local all, take, left = {}, {}, deal.units
        for _, at in ipairs(deal.tiers or {}) do
            local n = min(left, at[2])
            take[at[1]], left = (take[at[1]] or 0) + n, left - n
            if left <= 0 then
                break
            end
        end
        for i, at in ipairs(tiers) do
            local n = min(at[2], take[at[1]] or 0)
            if n > 0 then
                take[at[1]] = take[at[1]] - n
            end
            all[#all + 1] = {at[1], at[2], bought = n, i = i}
        end
        for i, at in ipairs(mine or {}) do
            all[#all + 1] = {at[1], at[2], mine = true, bought = 0, i = i}
        end
        if not deal.vendor then
            all[#all + 1] = {deal.sell, deal.units, sale = true, bought = 0, i = 0}
        end
        local late = deal.gear and true or false
        sort(all, function(a, b)
            if a[1] ~= b[1] then
                return a[1] < b[1]
            elseif (a.sale or false) ~= (b.sale or false) then
                return (a.sale == true) ~= late
            elseif (a.mine or false) ~= (b.mine or false) then
                return a.mine == true
            end
            return a.i < b.i
        end)
        local bought, sale
        for i, at in ipairs(all) do
            if at.bought > 0 then
                bought = i
            elseif at.sale then
                sale = i
            end
        end
        -- (two rows over the last bought where there is room; the sale's row in view all the same)
        local start = (bought or sale or 1) - 3
        if sale then
            start = max(start, sale - TIER_ROWS)
        end
        return all, bought and min(start, bought - 1) or start
    end

    -- drawn for an item of the bags (nil: gone); own: for one of the player's auctions, whose own
    -- listings of the item stand among the others' then, marked, each before the others at its price;
    -- deal: for a deal of the Deals tab (carried is the deal then; deal_rows). There the third figure is
    -- what stays listed before a row once the purchase is made: only the units not bought, and nothing
    -- for a tier bought whole; so the sale's row says the deal's ahead. A click on a price does nothing.
    function tier.show(carried, own, deal)
        if not carried then
            if tier.frame then
                tier.frame:Hide()
            end
            return
        end
        if not tier.frame then
            build()
        end
        local f = tier.frame
        -- (a deal's list starts where its own story is, not where the same item's stood on another tab)
        local id = deal and 'd' .. carried.key or carried.key
        local fresh = tier.key ~= id
        if fresh then
            tier.key, tier.first, tier.wheeled, tier.story = id, 0, false, nil
        end
        local focused = ns.search_focused()
        local read = focused and focused.key == carried.key and ns.search_reading() or ns.live(not deal and carried.live or carried.key)
        local tiers = read and read.tiers
        f.title:SetText(format(deal and L.TIERS_DEAL or L.TIERS_OF, item_info(carried.key) or carried.key))
        -- (nothing read: a deal's list waits for it at the auction house; away from it none comes. At the
        -- house the read's own state says why: no answer (a click on the row reads anew), its piece not
        -- told, or nothing asked for it at all; only a read under way is said to be reading)
        local note = ''
        if not tiers then
            local state = ns.search_state(carried.key)
            note = deal and not ns.at_house() and L.TIERS_AWAY or state == 'failed' and L.TIERS_FAILED
                or state == 'notfound' and L.TIERS_NOTFOUND or state == nil and L.TIERS_UNREAD or L.READING
        elseif #tiers == 0 then
            note = L.TIERS_NONE
        end
        f.note:SetText(note)
        local mine = own and ns.own_listed(carried.key, carried.live or carried.key)
        if deal and tiers then
            -- (the own listings as the deal counts them: of the item, whatever its ending; ns.held_of)
            local start
            tiers, start = deal_rows(deal, tiers, ns.own_listed(carried.key))
            -- (it starts anew where the deal is judged again with another price or other units, until the
            -- player turns the wheel on it)
            local story = deal.sell .. ':' .. deal.units
            if story ~= tier.story and not tier.wheeled then
                tier.first, tier.story = start, story
            end
        end
        -- (a deal without a reading: no rows at all, neither the sale's nor the own listings')
        tiers = tiers or {}
        if mine then
            local all = {}
            for i, at in ipairs(tiers) do
                all[i] = at
            end
            for _, at in ipairs(mine) do
                all[#all + 1] = {at[1], at[2], mine = true}
            end
            sort(all, function(a, b)
                if a[1] ~= b[1] then
                    return a[1] < b[1]
                end
                return a.mine and not b.mine or false
            end)
            tiers = all
            -- (a long list starts where the player's own first stands)
            for i, at in ipairs(fresh and all or {}) do
                if at.mine then
                    tier.first = i - 3
                    break
                end
            end
        end
        tier.first = max(0, min(tier.first, #tiers - TIER_ROWS))
        -- (what a row puts before the next: its units, for a deal those not bought; the sale's none, it
        -- is not listed yet)
        local function stays(at)
            return at.sale and 0 or at[2] - (at.bought or 0)
        end
        local before = 0
        for i = 1, tier.first do
            before = before + stays(tiers[i])
        end
        -- (the price up to which buying up pays, by what is listed now: Buyup.lua; not of a deal's story)
        local up = not deal and ns.buyup(carried.key)
        up = up and up.up and up.up.limit
        for i, step in ipairs(f.steps) do
            local at = tiers[tier.first + i]
            local whole = at and at.bought and at.bought >= at[2]
            step.price = at and not own and not deal and at[1] or nil
            step.own:SetShown(at ~= nil and (at.mine or at.sale) == true)
            step.mark:SetText(at and (at.mine and L.TIERS_YOU or at.sale and L.TIERS_SALE
                or whole and GREEN .. L.TIERS_BUY .. '|r' or (at.bought or 0) > 0 and GREEN .. format(L.TIERS_BUY_PART, ns.count_text(at.bought)) .. '|r'
                or not at.mine and at[1] == up and GREEN .. L.TIERS_UP .. '|r') or '')
            step.cells[1]:SetText(at and ns.money(at[1]) or '')
            step.cells[2]:SetText(at and ns.count_text(at[2]) or '')
            step.cells[3]:SetText(at and not whole and (before > 0 and ns.count_text(before) or GRAY .. '-|r') or '')
            before = before + (at and stays(at) or 0)
            step:SetShown(at ~= nil)
        end
        f.count = #tiers
        f:Show()
    end
end

-- (what the window's other files use of this one)
dash.FRESH, dash.fill_sell = FRESH, fill_sell
