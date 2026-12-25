-- Posting: an item of the bags put up for auction. No window here (Window\SellTab.lua's Sell tab shows it).
--
-- How the game is asked follows Trade Prince (tabs/sell/core.lua; MIT licence): trade goods
-- (commodities) go up as one listing of so many units at a price for one, other items an auction
-- each at a buyout, no bid. The game may ask whether a post is meant (a price far from the market):
-- the button then asks the player, and a second click confirms. The question is about that very post:
-- another item, price, number or duration on the side drops it (ns.post_asked_for), and the next click
-- posts anew. A post is over when the game says an auction was made, or that it was refused.
local _, ns = ...
local L = ns.L

local type, format, ipairs, pairs, tremove, strmatch, pcall = type, format, ipairs, pairs, tremove, strmatch, pcall

local POST_TIMEOUT = 10

-- How long an auction runs, in hours, by the number the game knows its duration under (1, 2, 3): the
-- game's (Game.lua, hours). The one table of them: the window, the ledger and the journal all go by it.
local HOURS = ns.game.hours
ns.DURATION_HOURS = HOURS

local frame
-- the post under way: {item, n, price, duration, location, commodity, confirm (true: the game asks),
-- sent (how many requests went out for it: wait), chance, chance_by, chance_ahead, chance_figures
-- (what the side said of it: ns.post)}
local posting
-- what NyoTrades' own post (or its confirmation) asked the game of its deposit, for the hook on the call
-- to take ({id, n, duration, deposit}; nil outside the call): heard_post
local own_deposit
-- what the last post came to, and the key of the item it was of
local message, message_key

local function redraw()
    if ns.watch_refresh then
        ns.watch_refresh()
    end
end

-- Whether what a slot holds (the containers' info of it) is the item meant: its ID, and its key where
-- the slot's link says one (no link, the same key, or an item known by its plain ID all pass). Another
-- variant of the same ID (gear with another ending) is not the piece.
local function the_piece(info, item)
    if not (info and info.itemID == item.id) then
        return false
    end
    local key = type(info.hyperlink) == 'string' and ns.link_key(info.hyperlink) or nil
    return not key or key == item.key or item.key == tostring(item.id)
end

-- Where n of an item lie right now, looked up as the post is made: what the window drew may have moved
-- since. A trade good goes up from any of its stacks; another item must be the one of its key.
local function find(item)
    if not (C_Container and C_Container.GetContainerNumSlots and ItemLocation and ItemLocation.CreateFromBagAndSlot) then
        return
    end
    for bag = 0, 5 do
        for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info and not info.isLocked and not info.isBound and the_piece(info, item) then
                return ItemLocation:CreateFromBagAndSlot(bag, slot)
            end
        end
    end
end

-- Where an item of the bags (Live.lua, ns.bag_items) lies, as the game wants it said: the slot the window
-- knows it in while it still lies there, else wherever it lies now (find), or nil. (A slot emptied since,
-- by a post just made or a move, must not be asked about: the game raises an error at
-- GetItemCommodityStatus and at the deposit's calls for a place where nothing lies. Seen in the game.)
-- The slot must hold the very piece, by the_piece as find has it: another variant of the same ID there
-- is not asked about in its place.
local function location_of(item)
    if not (item.bag and item.slot and ItemLocation and ItemLocation.CreateFromBagAndSlot) then
        return
    end
    local location = ItemLocation:CreateFromBagAndSlot(item.bag, item.slot)
    if not (C_Item and C_Item.DoesItemExist) then
        return location
    end
    local info = C_Container and C_Container.GetContainerItemInfo and C_Container.GetContainerItemInfo(item.bag, item.slot)
    if C_Item.DoesItemExist(location) and (not C_Item.GetItemID or C_Item.GetItemID(location) == item.id)
        and (info == nil or the_piece(info, item)) then
        return location
    end
    return find(item)
end

-- Whether an item of the bags is a trade good (true) or sold an auction each (false); nil when the
-- game does not say, and it cannot be posted.
function ns.sell_commodity(item)
    local location, kinds = location_of(item), Enum.ItemCommodityStatus
    if not (frame and location and kinds and C_AuctionHouse.GetItemCommodityStatus) then
        return
    end
    local status = C_AuctionHouse.GetItemCommodityStatus(location)
    if status == kinds.Commodity then
        return true
    elseif status == kinds.Item then
        return false
    end
end

-- The game's own auction key of an item of the bags, by where it lies (its own sell page asks the
-- listings by just this key: gear with its ending and level); nil when the game does not say, or says
-- another item's.
function ns.sell_item_key(item)
    local location = location_of(item)
    if not (frame and location and C_AuctionHouse.GetItemKeyFromItem) then
        return
    end
    local item_key = C_AuctionHouse.GetItemKeyFromItem(location)
    if type(item_key) == 'table' and item_key.itemID == item.id then
        return item_key
    end
end

-- the deposit n of an item cost for a duration (1, 2, 3: 2, 8, 24 hours), nil when the game does not say
function ns.post_deposit(item, n, duration)
    local location, commodity = location_of(item), ns.sell_commodity(item)
    local amount
    if commodity and C_AuctionHouse.CalculateCommodityDeposit then
        amount = C_AuctionHouse.CalculateCommodityDeposit(item.id, duration, n)
    elseif commodity == false and C_AuctionHouse.CalculateItemDeposit then
        amount = C_AuctionHouse.CalculateItemDeposit(location, duration, n)
    end
    return type(amount) == 'number' and amount or nil
end

-- whether a post is under way, whether the game asks the player to confirm it, and the key of its item
function ns.posting()
    return posting ~= nil, posting ~= nil and posting.confirm == true, posting and posting.item.key
end

-- Whether the game's question stands for this post: of this item at this price, number and duration.
-- For any other it is dropped, the way the game's own dialog is left by its Cancel (which tells the
-- game nothing: Blizzard_AuctionHouseFrame.lua): nothing was posted, nothing is sent, and the next
-- click posts anew with what the side says then. So the player is never held to a price, number or
-- duration he has changed since, nor kept from posting another item. Only the question is dropped: a
-- post sent and not yet answered stays (the game may still say an auction was made of it).
-- A number, price or duration not given (nil) is not compared: what the side cannot say for sure just
-- now (the number and the suggested duration while the game does not tell the item's kind) drops
-- nothing; with the key alone, whether the question is open for the item.
function ns.post_asked_for(key, n, price, duration)
    if not (posting and posting.confirm) then
        return false
    elseif posting.item.key == key and (n == nil or posting.n == n) and (price == nil or posting.price == price)
        and (duration == nil or posting.duration == duration) then
        return true
    end
    posting = nil
    return false
end

-- A click that could not be sent: the server was not ready for another request (a post sent then can
-- be dropped). The game takes a post only from a click (a hardware event: Trade Prince, gamepad.lua),
-- so it cannot be sent later by itself: it is remembered ({key, n, price, duration, at}) for POST_TIMEOUT
-- seconds, the line under the button says to click again once the server is ready (and says so when
-- it is), and the live readings ask nothing meanwhile (Live.lua), so that it is ready soon. Another
-- item, price, number or duration forgets it (Window\SellTab.lua, fill_sell); after POST_TIMEOUT it is said not sent.
local held_click

-- whether the server takes a post now: ready for another request, and no purchase under way
local function server_ready()
    return not (ns.buying and ns.buying()) and C_AuctionHouse.IsThrottledMessageSystemReady ~= nil
        and C_AuctionHouse.IsThrottledMessageSystemReady() and true or false
end

-- whether a click waits for the server (the live readings hold still meanwhile: Live.lua)
function ns.post_held()
    return held_click ~= nil
end

-- The click remembered, when it is of this item at this price, number and duration; any other forgets it.
function ns.post_held_for(key, n, price, duration)
    if held_click and not (held_click.key == key and held_click.n == n and held_click.price == price and held_click.duration == duration) then
        held_click = nil
        if message_key == key or message == L.POST_SERVER_BUSY or message == L.POST_SERVER_READY then
            message = nil
        end
    end
    return held_click ~= nil
end

local function hold_click(key, n, price, duration)
    local mine = {key = key, n = n, price = price, duration = duration, at = GetTime()}
    held_click, message, message_key = mine, L.POST_SERVER_BUSY, key
    local function look()
        if held_click ~= mine then
            return
        elseif GetTime() - mine.at >= POST_TIMEOUT then
            held_click, message = nil, L.POST_NOT_SENT
            redraw()
        elseif server_ready() then
            if message ~= L.POST_SERVER_READY then
                message = L.POST_SERVER_READY
                redraw()
            end
            C_Timer.After(.2, look)
        else
            C_Timer.After(.2, look)
        end
    end
    C_Timer.After(.2, look)
    redraw()
end

-- what the last post of an item came to, in words
function ns.post_message(key)
    return message_key == key and message or nil
end

local function finish(text, done)
    message, message_key, posting = text, posting.item.key, nil
    if done then
        ns.say(text)
    end
    redraw()
end

-- The wait for the game's answer to the request sent last (posting.sent counts them): the player's yes
-- to the game's question (ns.post_confirm) is waited for its own POST_TIMEOUT, and the first request's
-- wait ends with it. (Else a yes given 9 seconds after the first click was called unanswered a second
-- later, and the auction made of it went unsaid and out of the journal.)
local function wait()
    local mine = posting
    local turn = (mine.sent or 0) + 1
    mine.sent = turn
    C_Timer.After(POST_TIMEOUT, function()
        if posting == mine and mine.sent == turn and not mine.confirm then
            finish(L.POST_NO_ANSWER)
        end
    end)
end

-- Posts n of an item of the bags at a price for one (copper). Called from a click. chance, by, ahead: the
-- chance to sell the side said for it (Chance.lua: the percent, its basis, the units ahead, and the
-- figures it went by: {gd, pd, pf, tw}), for the journal; nil where it said none.
function ns.post(item, n, price, duration, chance, by, ahead, figures)
    if posting or not (frame and ns.at_house()) or n < 1 or n > item.count or price < 1 then
        return
    end
    -- (never while the server is not ready for another request, whatever asked it last (the search, a
    -- live reading, another addon): the click is held, and said so: hold_click)
    if not server_ready() then
        return hold_click(item.key, n, price, duration)
    end
    held_click = nil
    local commodity = ns.sell_commodity(item)
    if commodity == nil then
        return
    end
    local location = find(item)
    if not location then
        message, message_key = L.POST_GONE, item.key
        redraw()
        return
    end
    -- (an item that is no trade good goes up one auction a click: the others of its key may differ)
    if not commodity then
        n = 1
    end
    local name = C_Item and C_Item.GetItemInfo and C_Item.GetItemInfo('item:' .. item.id)
    posting = {item = item, n = n, price = price, duration = duration, location = location, commodity = commodity,
        name = name or tostring(item.id), chance = chance, chance_by = by, chance_ahead = ahead,
        chance_figures = figures}
    -- (what its deposit is, for the ledger: an auction that comes back unsold has lost it. Asked before
    -- the post, while the units surely lie where they are; the hook on the post takes it: heard_post)
    posting.deposit = ns.post_deposit(item, n, duration)
    message = nil
    wait()
    own_deposit = {id = item.id, n = n, duration = duration, deposit = posting.deposit}
    if commodity then
        ns.live_ours(C_AuctionHouse.PostCommodity, location, duration, n, price)
    else
        ns.live_ours(C_AuctionHouse.PostItem, location, duration, n, nil, price)
    end
    own_deposit = nil
    redraw()
end

-- the player's yes to a post the game asked about
function ns.post_confirm()
    if not (posting and posting.confirm) then
        return
    end
    if not server_ready() then
        return hold_click(posting.item.key, posting.n, posting.price, posting.duration)
    end
    held_click = nil
    posting.confirm = false
    wait()
    own_deposit = {id = posting.item.id, n = posting.n, duration = posting.duration, deposit = posting.deposit}
    if posting.commodity then
        ns.live_ours(C_AuctionHouse.ConfirmPostCommodity, posting.location, posting.duration, posting.n, posting.price)
    else
        ns.live_ours(C_AuctionHouse.ConfirmPostItem, posting.location, posting.duration, posting.n, nil, posting.price)
    end
    own_deposit = nil
    redraw()
end

-- Every post the game is asked for, NyoTrades' own and its own window's, is watched (hooksecurefunc on
-- C_AuctionHouse's posts and their confirmations: passive, after the call) and kept for the ledger once
-- the game says the auction was made (AUCTION_HOUSE_AUCTION_CREATED: Ledger.lua, ns.ledger_posted). One
-- path for both, so nothing is kept twice. The game's question (AUCTION_HOUSE_POST_WARNING) is of the post
-- just asked for: the newest not asked about yet is marked. Its confirmation takes its place (of the same
-- item, wherever it stands); the next post that is no confirmation lets go every one asked about (its
-- dialog is gone, or its confirmation comes as one of its own), and one asked about is let go after
-- WARNED_TIMEOUT seconds anyway. A refusal (AUCTION_HOUSE_POST_ERROR, _SHOW_ERROR, which the game also
-- sends for searches, purchases and cancels) lets go the oldest waiting only when it was asked for in the
-- last ERROR_RECENT seconds, and a second one within ERROR_TWICE seconds of one that let a post go
-- nothing (the game may send both for one failure). One not answered in POST_TIMEOUT seconds and not
-- asked about, and all at the house's closing, are let go. The game's answer that an auction was made is
-- of the oldest waiting and not asked about. A trade good makes one auction of its units; another item
-- one auction a unit, each kept by itself.
-- The deposit: what NyoTrades' own post asked the game before it (own_deposit), else asked of the game
-- just after the post (0 where it says none). Everything that touches the item's place is protected: what
-- cannot be told (the item, its name) keeps nothing, and nothing raises into the game's posting.
-- asked: {id, name, units (of each auction), auctions (how many it makes), hours, deposit (of each
-- auction), at (GetTime when asked for), warned (the game asked about it), made (the game told of an
-- auction of it: the next post lets it go)}, oldest first
local asked = {}
local WARNED_TIMEOUT, ERROR_RECENT, ERROR_TWICE = 120, 3, 1
local error_dropped -- GetTime when an error last let a post go

local function read_post(commodity, location, duration, quantity)
    local id = C_Item.GetItemID(location)
    local name = type(id) == 'number' and C_Item.GetItemInfo('item:' .. id)
    -- (an item that is no trade good: no number said is one)
    if quantity == nil and not commodity then
        quantity = 1
    end
    if type(name) ~= 'string' or name == '' or type(quantity) ~= 'number' or quantity < 1 then
        return
    end
    local deposit
    local own = own_deposit
    own_deposit = nil
    if own and own.id == id and own.n == quantity and own.duration == duration then
        deposit = own.deposit
    elseif commodity then
        deposit = C_AuctionHouse.CalculateCommodityDeposit(id, duration, quantity)
    else
        deposit = C_AuctionHouse.CalculateItemDeposit(location, duration, quantity)
    end
    deposit = type(deposit) == 'number' and deposit > 0 and deposit or 0
    local auctions = commodity and 1 or quantity
    return {id = id, name = name, units = commodity and quantity or 1, auctions = auctions, hours = HOURS[duration] or 0,
        deposit = deposit / auctions}
end

local function heard_post(commodity, confirm, location, duration, quantity)
    if not (ns.at_house and ns.at_house()) then
        return
    end
    local ok, post = pcall(read_post, commodity, location, duration, quantity)
    if not (ok and post) then
        return
    end
    post.at = GetTime()
    local placed
    if confirm then
        -- (in the place of the one asked about of the same item, the newest such)
        for i = #asked, 1, -1 do
            if asked[i].warned and asked[i].id == post.id then
                asked[i], placed = post, true
                break
            end
        end
    else
        -- (and every one the game has begun to answer: should it tell of a post of several units only
        -- once, what is left of that post must not take the next one's answer)
        for i = #asked, 1, -1 do
            if asked[i].warned or asked[i].made then
                tremove(asked, i)
            end
        end
    end
    if not placed then
        asked[#asked + 1] = post
    end
    C_Timer.After(POST_TIMEOUT, function()
        for i, one in ipairs(asked) do
            if one == post and not one.warned then
                tremove(asked, i)
                return
            end
        end
    end)
end

-- the oldest post waiting that the game did not ask about, and its place
local function oldest()
    for i, one in ipairs(asked) do
        if not one.warned then
            return one, i
        end
    end
end

-- the game's word of a post asked for: made (the auction's ID), refused, or asked about
local function answered(event, id)
    if event == 'AUCTION_HOUSE_CLOSED' then
        asked = {}
        return
    elseif event == 'AUCTION_HOUSE_POST_WARNING' then
        for i = #asked, 1, -1 do
            local post = asked[i]
            if not post.warned then
                post.warned = true
                C_Timer.After(WARNED_TIMEOUT, function()
                    for at, one in ipairs(asked) do
                        if one == post then
                            tremove(asked, at)
                            return
                        end
                    end
                end)
                return
            end
        end
        return
    end
    local post, at = oldest()
    if not post then
        return
    elseif event == 'AUCTION_HOUSE_AUCTION_CREATED' then
        post.made = true
        post.auctions = post.auctions - 1
        if post.auctions <= 0 then
            tremove(asked, at)
        end
        if ns.ledger_posted then
            ns.ledger_posted(post.name, post.units, post.hours, post.deposit, id)
        end
    elseif event == 'AUCTION_HOUSE_SHOW_ERROR' or event == 'AUCTION_HOUSE_POST_ERROR' then
        local now = GetTime()
        if now - post.at <= ERROR_RECENT and not (error_dropped and now - error_dropped <= ERROR_TWICE) then
            tremove(asked, at)
            error_dropped = now
        end
    end
end

ns.on_login(function()
    if not (C_AuctionHouse and C_AuctionHouse.PostCommodity and C_AuctionHouse.PostItem) then
        return
    end
    if hooksecurefunc then
        for name, kind in pairs({PostItem = 'item', ConfirmPostItem = 'item', PostCommodity = 'commodity', ConfirmPostCommodity = 'commodity'}) do
            if C_AuctionHouse[name] then
                local commodity, confirm = kind == 'commodity', strmatch(name, '^Confirm') ~= nil
                hooksecurefunc(C_AuctionHouse, name, function(...)
                    pcall(heard_post, commodity, confirm, ...)
                end)
            end
        end
    end
    frame = CreateFrame('Frame')
    for _, event in ipairs({'AUCTION_HOUSE_AUCTION_CREATED', 'AUCTION_HOUSE_SHOW_ERROR', 'AUCTION_HOUSE_POST_WARNING',
        'AUCTION_HOUSE_POST_ERROR', 'AUCTION_HOUSE_CLOSED'}) do
        frame:RegisterEvent(event)
    end
    frame:SetScript('OnEvent', function(_, event, id)
        -- (the posts watched first: whoever asked for them; protected, so that nothing of the watching
        -- can stop NyoTrades' own post below)
        pcall(answered, event, id)
        if event == 'AUCTION_HOUSE_CLOSED' then
            held_click = nil
        end
        if not posting then
            return
        elseif event == 'AUCTION_HOUSE_AUCTION_CREATED' then
            -- (the game says the new auction's ID: what comes of it is told by that)
            if ns.journal_posted then
                ns.journal_posted(id, posting.item.key, posting.n, posting.price, HOURS[posting.duration] or 0, posting.chance,
                    posting.chance_by, posting.chance_ahead, posting.chance_figures)
            end
            finish(format(L.POSTED, posting.n, posting.name, ns.money(posting.price)), true)
        elseif event == 'AUCTION_HOUSE_SHOW_ERROR' then
            finish(L.POST_FAILED)
        elseif event == 'AUCTION_HOUSE_CLOSED' then
            posting = nil
        else
            posting.confirm = true
            redraw()
        end
    end)
end)
