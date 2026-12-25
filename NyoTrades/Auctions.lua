-- The player's own auctions: what is up, whether another undercuts it, and taking one down. No window
-- here (Window\AuctionsTab.lua's Auctions tab shows it).
--
-- How the game is asked follows Trade Prince (main.lua, query_owned_auctions; core/owned.lua;
-- tabs/auctions/core.lua; MIT licence): the list is asked for when the auction house opens, when the
-- tab is shown and after anything that changes it (an auction made, cancelled or run out), and read
-- when the game says it has come. A row's prices are for one unit (a sold entry's amount is the whole
-- sale's: divided by its units, its whole kept as total; read, below). An auction that sold stays in the
-- list until its gold is taken from the mailbox.
-- Whether an auction is undercut is told from the live readings (Live.lua, which reads the items of
-- the player's auctions in its rounds and leaves the player's own listings out), else from the data.
-- Cancelling needs a click an auction; it is over when the game says the auction is cancelled.
local _, ns = ...
local L = ns.L

local ipairs, pairs, sort, type, tostring, strmatch, tremove = ipairs, pairs, sort, type, tostring, strmatch, tremove
local floor, max = floor, max

local CANCEL_TIMEOUT = 10

local frame
-- the auctions as last read, each {id, item (its ID), item_key (the game's own of it), key, link, live (what its readings are under, when not its key), count, price (for one), total
-- (of all its units: a sold one's the game's amount exactly), sold, left (seconds, when read), at (GetTime when read), row (its key among the window's
-- rows: read)}; whole: true once a list has come
local list, whole = {}, false
local cancelling = {} -- [auction ID] = GetTime() of the request
local message
local version = 0 -- moves when the list does: the deals are fitted again (Deals.lua)

local function redraw()
    if ns.watch_refresh then
        ns.watch_refresh()
    end
end

-- the auctions, the sold ones first, then by item and price; second value: whether they were read
function ns.own_auctions()
    return list, whole or frame == nil
end

-- what came of the last cancelling, in words
function ns.auction_message()
    return message
end

function ns.auction_cancelling(id)
    return cancelling[id] ~= nil
end

-- whether any auction is being taken down just now (the live readings hold still meanwhile: Live.lua)
function ns.auction_cancels()
    return next(cancelling) ~= nil
end

-- the seconds an auction has left now, or nil when the game did not say
function ns.auction_left(auction)
    return auction.left and auction.left - (GetTime() - auction.at) or nil
end

-- How an auction stands: 'sold'; 'undercut' or 'lowest' with the cheapest price of the others (nil
-- when no other is listed); nil when nothing says.
function ns.auction_state(auction)
    if auction.sold then
        return 'sold'
    end
    local reading = ns.live(auction.live or auction.key)
    if reading then
        local lowest = reading.tiers[1] and reading.tiers[1][1]
        return lowest and lowest < auction.price and 'undercut' or 'lowest', lowest
    end
    -- (the data's lowest may be the player's own: it says something only when it is under it)
    local e = ns.price(auction.key)
    if e and e.low and e.low < auction.price then
        return 'undercut', e.low
    end
end

function ns.auctions_version()
    return version
end

-- What the player has up of an item, as {{unit price, units}}; nil when nothing. The readings leave the
-- player's own listings out, but they are sold into like any other's (Deals.lua). live: only those of
-- this variant (what their readings are under; gear with an ending), when given.
function ns.own_listed(key, live)
    local found
    for _, auction in ipairs(list) do
        if not auction.sold and auction.key == key and (live == nil or (auction.live or auction.key) == live) then
            found = found or {}
            found[#found + 1] = {auction.price, auction.count}
        end
    end
    return found
end

-- the plain items of the auctions that are up, for the rounds to read (Live.lua)
function ns.auction_keys()
    local keys = {}
    for _, auction in ipairs(list) do
        if not auction.sold and strmatch(auction.key, '^%d+$') then
            keys[#keys + 1] = auction.key
        end
    end
    return keys
end

local SORTS
function ns.auctions_ask()
    if frame and ns.at_house() then
        SORTS = SORTS or {{sortOrder = Enum.AuctionHouseSortOrder.Name, reverseSort = false}}
        ns.live_ours(C_AuctionHouse.QueryOwnedAuctions, SORTS)
    end
end

local function read()
    -- (a part of the list is not the list: the whole one comes with another of these)
    if C_AuctionHouse.HasFullOwnedAuctionResults and C_AuctionHouse.HasFullOwnedAuctionResults() == false then
        return
    end
    local sold_status = Enum.AuctionStatus and Enum.AuctionStatus.Sold or 1
    local now = GetTime()
    list = {}
    local skipped -- [auction ID] = true of those left out (for the journal: not gone)
    for i = 1, C_AuctionHouse.GetNumOwnedAuctions() or 0 do
        local info = C_AuctionHouse.GetOwnedAuctionInfo(i)
        local item = info and info.auctionID and type(info.itemKey) == 'table' and info.itemKey.itemID
        local price = item and ((info.buyoutAmount or 0) > 0 and info.buyoutAmount or info.bidAmount)
        if price and price > 0 then
            local key = type(info.itemLink) == 'string' and ns.link_key(info.itemLink) or nil
            if not key or (ns.prices_made() and not ns.price(key)) then
                key = tostring(item)
            end
            -- (gear with an ending the data has no prices under goes by its plain item; what others
            -- list of it is still of that ending alone, read under a name of its own)
            local ending = info.itemKey.itemSuffix or 0
            local count, sold = info.quantity or 1, info.status == sold_status
            -- (a sold entry's amount is the whole sale's, an active one's the price for one: the API's
            -- documentation says neither; this stands on what the game showed of two sold entries, whose
            -- amount over their units was the item's market price for one. total: the whole exactly, what
            -- the mailbox gets before the cut; price: for one, rounded to a copper, as every row's)
            local total = sold and price or price * count
            price = sold and max(1, floor(price / count + .5)) or price
            list[#list + 1] = {live = key == tostring(item) and ending ~= 0 and item .. '.' .. ending or nil, id = info.auctionID, item = item, item_key = info.itemKey, key = key, link = info.itemLink, count = count,
                price = price, total = total, sold = sold, left = info.timeLeftSeconds, at = now}
        elseif info and info.auctionID then
            skipped = skipped or {}
            skipped[info.auctionID] = true
        end
    end
    for i, auction in ipairs(list) do
        auction.at_read = i
    end
    sort(list, function(a, b)
        if a.sold ~= b.sold then
            return a.sold
        elseif a.key ~= b.key then
            return a.key < b.key
        elseif a.price ~= b.price then
            return a.price < b.price
        elseif a.id ~= b.id then
            return a.id < b.id
        end
        return a.at_read < b.at_read
    end)
    -- (a row's key in the window: "a" and the auction's ID; an entry whose ID an earlier one of the list
    -- has already (the game lists two so, e.g. two sales of one auction) "a<ID>#2" and on, so that each
    -- is a row of its own. Cancelling and what the journal writes go by the ID)
    local ids = {}
    for _, auction in ipairs(list) do
        ids[auction.id] = (ids[auction.id] or 0) + 1
        auction.row = 'a' .. auction.id .. (ids[auction.id] > 1 and '#' .. ids[auction.id] or '')
    end
    -- (before those being taken down that went are let go: the journal leaves them to the game's word)
    if ns.journal_owned then
        ns.journal_owned(list, skipped)
    end
    -- (an auction that went while it was being taken down, sold or cancelled elsewhere, is not waited for)
    local there = {}
    for _, auction in ipairs(list) do
        there[auction.id] = true
    end
    for id in pairs(cancelling) do
        if not there[id] then
            cancelling[id] = nil
        end
    end
    whole, version = true, version + 1
    redraw()
end

-- Takes an auction down. Called from a click.
function ns.auction_cancel(id)
    if not (frame and ns.at_house()) or cancelling[id] then
        return
    end
    if C_AuctionHouse.CanCancelAuction and C_AuctionHouse.CanCancelAuction(id) == false then
        message = L.CANCEL_NOT
        return redraw()
    end
    local cost = C_AuctionHouse.GetCancelCost and C_AuctionHouse.GetCancelCost(id) or 0
    if cost > GetMoney() then
        message = L.CANCEL_POOR
        return redraw()
    end
    local asked = GetTime()
    cancelling[id], message = asked, nil
    ns.live_ours(C_AuctionHouse.CancelAuction, id)
    C_Timer.After(CANCEL_TIMEOUT, function()
        if cancelling[id] == asked then
            cancelling[id], message = nil, L.CANCEL_NO_ANSWER
            ns.auctions_ask()
            redraw()
        end
    end)
    redraw()
end

ns.on_login(function()
    if not (C_AuctionHouse and C_AuctionHouse.QueryOwnedAuctions and C_AuctionHouse.GetOwnedAuctionInfo and C_AuctionHouse.CancelAuction) then
        return
    end
    frame = CreateFrame('Frame')
    for _, event in ipairs({'AUCTION_HOUSE_SHOW', 'AUCTION_HOUSE_CLOSED', 'OWNED_AUCTIONS_UPDATED', 'AUCTION_CANCELED',
        'AUCTION_HOUSE_AUCTION_CREATED', 'AUCTION_HOUSE_AUCTIONS_EXPIRED'}) do
        frame:RegisterEvent(event)
    end
    frame:SetScript('OnEvent', function(_, event, id)
        if event == 'OWNED_AUCTIONS_UPDATED' then
            read()
        elseif event == 'AUCTION_HOUSE_CLOSED' then
            cancelling, message = {}, nil
        elseif event == 'AUCTION_HOUSE_SHOW' then
            -- (what was read at the last visit is not what is up now)
            list, whole, version = {}, false, version + 1
            -- (the game's own answer to the opening comes first)
            C_Timer.After(0, ns.auctions_ask)
        else
            -- (for the ledger: the posting of one taken down, here or elsewhere, or run out ended now)
            if (event == 'AUCTION_CANCELED' or event == 'AUCTION_HOUSE_AUCTIONS_EXPIRED') and type(id) == 'number' and ns.ledger_ended then
                ns.ledger_ended(id)
            end
            -- (for the journal: one taken down elsewhere too)
            if event == 'AUCTION_CANCELED' and type(id) == 'number' and ns.journal_cancelled then
                local taken
                for _, auction in ipairs(list) do
                    if auction.id == id then
                        taken = auction
                        break
                    end
                end
                ns.journal_cancelled(id, taken)
            end
            if event == 'AUCTION_CANCELED' and cancelling[id] then
                cancelling[id], message = nil, L.CANCELLED
                ns.say(message)
                for i, auction in ipairs(list) do
                    if auction.id == id then
                        tremove(list, i)
                        version = version + 1
                        break
                    end
                end
                redraw()
            end
            ns.auctions_ask()
        end
    end)
end)
