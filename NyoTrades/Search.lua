-- The search: the auction house browsed by a name, the listings of the item chosen among the results,
-- and buying from them. No window here (Window\SearchTab.lua shows it); this asks the game and keeps the answers.
--
-- How the game is asked follows Trade Prince (core/scan.lua, gui/buy_bar.lua; MIT licence):
--   a browse gives items, each with its lowest price and how many are listed; more of them are asked
--   for until MOST are here, and MOST more whenever the window asks (the list scrolled to its end)
--   the player's favorites (the game's own, kept by it) come the same way, by another request
--   an item's listings come by a search for its key: trade goods (commodities) as units at a price,
--   other items an auction a row
--   a request the server drops is sent again once it is ready
-- Buying trade goods: the click asks the server what the units cost right now (the game wants a click
-- for that); a price no higher than the one the button showed is paid at once, a higher one is not and
-- the listings are read again. Other items are bought an auction at a time, at its buyout.
-- A click that did not buy is said in the chat, under the button, and in a small dialog over the window
-- (Window\Notice.lua) until the player closes it or clicks Buy again.
local _, ns = ...
local L = ns.L
-- whether this game's gear is judged (Game.lua): where it is not, a gear row gets no key (Prices.lua, ns.unpriced_gear)
local GEAR = ns.game.gear

local max, min, sort, ipairs, pairs, format, tremove, tonumber, type = max, min, sort, ipairs, pairs, format, tremove, tonumber, type

local MOST = 200
local TICK = .2
local CACHED_AFTER = 3 -- seconds after which results the client holds are taken without an event
local TIMEOUT = 8
local THROTTLE_PATIENCE = 10
local BUY_TIMEOUT = 10
-- a purchase the server has been told to make may still come through: Buy stays shut this long
local PAID_TIMEOUT = 30

local frame
local query, results, status -- status: nil, 'busy' or 'failed'
-- how many results are asked for by now, whether the auction house has more than are here, and
-- whether the list the client holds is no longer this search's (a live round has browsed since)
local most, more, lost = MOST, false, false
local held = 0 -- how many results the client holds of the search (it may hold more than are taken)
local take
-- the result whose listings are shown, what was read of them, and whether reading failed
local focus, reading, read_failed
-- what an answer is waited for ('browse' or 'read'), whether its request is still to send, and since when
local waiting, unsent, asked_at, sent_at
local buying, message
-- a single auction the auction house refused, waiting for the listings read again to tell more of why
-- ({auction, result, money (the player's gold at the click), total, notice (the dialog's number)})
local refine
-- A purchase the server was told to make that was said to have failed, kept LATE seconds after (until the
-- next purchase goes out or the house closes): a single auction's success may still come, and of either
-- kind the gold gone by just its total says it was made ({auction (nil: a trade good), commodity, n, total,
-- result, row, at, gold (the gold last seen), notice}). And the dialog of a failure that said no more than
-- that it failed, while an error's code may still come ({notice}).
local late, general
local LATE = 30
-- until when the success of a trade good booked by the gold may still come: one such is let pass then
-- (it carries nothing that tells it from the next purchase's)
local booked_until
local armed
-- A gear deal whose piece the game's key is not known of yet (Gear.lua, ns.gear_item_key) is found
-- first: among the keys of its item ID the round's list gave (Live.lua), else among those of one browse
-- by the item's name ('pick': {list, after = 'find' while that browse is still to come}); then read by
-- the key found. picked: the key found of a data key, and whether it was the only one that fits. (How a
-- piece is told among keys, and the browse for it, are Pieces.lua's, which the rounds use too; while a
-- browse of the rounds is out, no browse of the search's goes out: ns.piece_browse_out.)
local picking, find_query
-- a browse for a piece the player has since chosen away from was sent: the next browse answer is not
-- taken (a find then asks anew)
local find_stale = false
local picked = {}

local function redraw()
    if ns.watch_refresh then
        ns.watch_refresh()
    end
end

-- The dialog over the window (Window\Notice.lua: ns.notice, ns.notice_replace) asked through here, last,
-- once a purchase's own state is settled: whatever goes wrong in it cannot hold up buying. What went
-- wrong is told in the chat, once a session.
local dialog_broken = false
local function dialog(name, ...)
    local ok, result = pcall(ns[name], ...)
    if ok then
        return result
    elseif not dialog_broken then
        dialog_broken = true
        ns.say(format(L.NOTICE_BROKEN, tostring(result)))
    end
end

-- The purchase's timeline told (BuyTrace.lua, a tool for development, absent once the addon is shared):
-- protected, so that nothing in it can hold up or bend a purchase
local function trace(...)
    if ns.buy_trace then
        pcall(ns.buy_trace, ...)
    end
end

local function same_key(a, b)
    -- (gear of one ID is listed apart by its ending and its level, pets by their kind: Trade Prince, core/scan.lua)
    return a ~= nil and b ~= nil and a.itemID == b.itemID and (a.itemSuffix or 0) == (b.itemSuffix or 0)
        and (a.itemLevel or 0) == (b.itemLevel or 0) and (a.battlePetSpeciesID or 0) == (b.battlePetSpeciesID or 0)
end
ns.search_same_key = same_key

local tick
local function arm()
    if not armed then
        armed = true
        C_Timer.After(TICK, tick)
    end
end

local function ask(what)
    waiting, unsent, asked_at = what, true, GetTime()
    arm()
end

---------------------------------------------------------------------------------------------------
-- the results

-- The results of the last search (nil: none asked for yet), each {itemKey, id, row (a name of its own
-- among the results, the same when the list comes again), price (the lowest, of
-- one), units (listed in all), key (the price key of a plain item; nil for gear with an ending, which
-- the data has under keys a browse does not give)}; and 'busy' while more is on its way, 'failed'
-- when the auction house did not answer.
-- and as a third value whether the auction house has more of them than are here (ns.search_more)
function ns.search_results()
    return results, status, more
end

-- a live round is about to browse (Live.lua): what the client holds is not the search's any more
function ns.search_lost()
    lost = true
end

-- whether the answer of a browse for a piece chosen away from may still come (Pieces.lua sends no browse
-- of the rounds' meanwhile: that answer would be taken for theirs)
function ns.search_find_stale()
    return find_stale
end

-- MOST more results of the last search, when there are more; nothing while something is asked
function ns.search_more()
    if not (frame and ns.at_house() and results and more) or waiting or buying then
        return
    end
    most = #results + MOST
    if not lost and held > #results then
        -- (the client holds more than were taken: those first, without asking)
        take()
        local full = C_AuctionHouse.HasFullBrowseResults()
        more = not full or held > #results
        if #results >= most or full then
            redraw()
            return
        end
    end
    if lost then
        -- (browsed anew, down to as many: what is here stays shown until as much has come again)
        lost = false
        ask('browse')
    else
        waiting, unsent, asked_at, sent_at = 'browse', false, GetTime(), GetTime()
        ns.live_ours(C_AuctionHouse.RequestMoreBrowseResults)
        arm()
    end
    redraw()
end

-- whether an item is one of the player's favorites, and making it one or not (the game's own
-- favorites, as its own window's star has them)
function ns.favorite(result, on)
    local key = result and result.itemKey
    if not (key and C_AuctionHouse.IsFavoriteItem and C_AuctionHouse.SetFavoriteItem) then
        return false
    end
    if on ~= nil then
        C_AuctionHouse.SetFavoriteItem(key, on)
        return on
    end
    return C_AuctionHouse.IsFavoriteItem(key) and true or false
end

-- whether the search is asking the auction house just now (the live rounds hold still: Live.lua)
function ns.search_busy()
    return waiting ~= nil or buying ~= nil
end

-- A result's name, icon and quality as the game has them for its key (gear with its ending); nil
-- until the game has loaded them (ITEM_KEY_ITEM_INFO_RECEIVED draws again)
function ns.search_info(result)
    if not result.info and C_AuctionHouse.GetItemKeyInfo then
        local info = C_AuctionHouse.GetItemKeyInfo(result.itemKey)
        if info and info.itemName then
            result.info = {name = info.itemName, icon = info.iconFileID, quality = info.quality}
        end
    end
    return result.info
end

-- The price key a result's row shows its figures and its tooltip by: its own (result.key), else, of gear
-- with an ending whose key is not learned yet (endings, below), the one of the data's keys of its item that
-- the game names as it names the result: each ending has its own name (Pieces.lua, ns.piece_pick, finds a
-- piece the other way round so). nil where none or several are named so, and while that cannot be said
-- yet: names still loading, or the data's keys being gathered (Prices.lua, ns.ending_keys); the window is
-- drawn again when they are there. Decided once a result and kept with it (result.named: the key, or false).
-- For what is shown only: result.key stays nil, so that nothing is bought, booked, watched or read under
-- a key only a name gave, and the click that reads a listing's link still learns the key for good.
-- (awaited: the items a name of whose data keys the game is still loading. The window hears of items of
-- the rows it shows by the rows' own keys, which a result's is none of, and under an order by a figure the
-- waiting result may not be among the rows shown at all: so it asks here, ns.search_awaits.)
local awaited = {}
function ns.search_key(result)
    if result.key then
        return result.key
    end
    local item_key = result.itemKey
    if not GEAR or type(item_key) ~= 'table' or (item_key.itemSuffix or 0) == 0 then
        return nil
    end
    if result.named == nil then
        local info = ns.search_info(result)
        local keys = info and ns.ending_keys(result.id)
        if not keys or not ns.item_info then
            return nil
        end
        local fit, count = nil, 0
        for _, key in ipairs(keys) do
            local name = ns.item_info(key)
            if not name then
                awaited[result.id] = true
                return nil
            elseif name == info.name then
                fit, count = key, count + 1
            end
        end
        result.named = count == 1 and fit or false
    end
    return result.named or nil
end

-- Whether a result's key waits for a name of this item's data keys (ns.search_key), said once: the item
-- has come, the window draws again (Window\Frame.lua), and a name still missing then is waited for anew.
function ns.search_awaits(id)
    if id ~= nil and awaited[id] then
        awaited[id] = nil
        return true
    end
    return false
end

-- The categories the game's own auction house browses by: its own table (each {name, subCategories,
-- filters, implicitFilter}), there once its window is loaded; nil before. Read as Trade Prince reads
-- it (core/scan.lua, category_filters; MIT licence).
function ns.search_categories()
    return type(AuctionCategories) == 'table' and #AuctionCategories > 0 and AuctionCategories or nil
end

local QUALITIES = {[0] = 'PoorQuality', 'CommonQuality', 'UncommonQuality', 'RareQuality', 'EpicQuality', 'LegendaryQuality'}
local SORTS, READ_SORTS
-- Browses the auction house by a name (an empty one: everything), the cheapest first as the game's own
-- window does. by (nil: nothing): {category (one of ns.search_categories or of its subCategories),
-- min, max (levels; nil or 0: any), usable, uncollected (true: only those), qualities ([0 to 5] =
-- false: not that one; all or none left: any)}.
function ns.search(text, by)
    -- (not while a purchase is under way: its answer would be lost)
    if not (frame and ns.at_house()) or buying then
        return
    end
    local order = Enum.AuctionHouseSortOrder
    SORTS = SORTS or {{sortOrder = order.Price, reverseSort = false}, {sortOrder = order.Name, reverseSort = false}}
    by = by or {}
    -- (in another order when the window's list is: by.order 'price' or 'name', by.reverse the other way
    -- round. The auction house orders, so that the first MOST are the first of all.)
    local sorts = SORTS
    if by.order == 'name' then
        sorts = {{sortOrder = order.Name, reverseSort = by.reverse and true or false}, {sortOrder = order.Price, reverseSort = false}}
    elseif by.reverse then
        sorts = {{sortOrder = order.Price, reverseSort = true}, {sortOrder = order.Name, reverseSort = false}}
    end
    local kinds, filters = Enum.AuctionHouseFilter or {}, {}
    for quality = 0, 5 do
        if not (by.qualities and by.qualities[quality] == false) and kinds[QUALITIES[quality]] then
            filters[#filters + 1] = kinds[QUALITIES[quality]]
        end
    end
    if #filters == 6 then
        -- (every quality: said by none, which leaves out no item of a quality beyond these)
        filters = {}
    end
    if by.usable and kinds.UsableOnly then
        filters[#filters + 1] = kinds.UsableOnly
    end
    if by.uncollected and kinds.UncollectedOnly then
        filters[#filters + 1] = kinds.UncollectedOnly
    end
    local category = by.category
    if category and category.implicitFilter then
        filters[#filters + 1] = category.implicitFilter
    end
    query = {searchString = text or '', sorts = sorts, filters = filters, itemClassFilters = category and category.filters or {},
        minLevel = by.min or 0, maxLevel = by.max or 0}
    -- (the favorites: the game finds them itself, whatever the name and the filters)
    if by.favorites and C_AuctionHouse.SearchForFavorites then
        query = {favorites = true, sorts = sorts}
    end
    results, status = {}, 'busy'
    most, more, lost, find_stale = MOST, false, false, false
    focus, reading, read_failed, message, refine = nil, nil, false, nil, nil
    ask('browse')
    redraw()
end

-- The price key of gear with an ending, by "id.ending" as a browse says it. A browse does not say the
-- bonus IDs the data's key is made of; an auction's link does (ns.link_key). So it is learned for good when
-- the listings of such an item are read, and kept (NyoTradesDB.endings): from then on its rows have that
-- key. Until then a row's figures and tooltip, and nothing else, go by the key its name gives
-- (ns.search_key, above), which is never written here.
local function endings()
    if type(NyoTradesDB) ~= 'table' then
        return {}
    end
    if type(NyoTradesDB.endings) ~= 'table' then
        NyoTradesDB.endings = {}
    end
    return NyoTradesDB.endings
end

function take()
    local list, known = {}, endings()
    local all = C_AuctionHouse.GetBrowseResults() or {}
    held = #all
    for i, row in ipairs(all) do
        if i > most then
            break
        end
        local item_key = row.itemKey
        if item_key and item_key.itemID then
            local old = results and results[#list + 1]
            local same = old and same_key(old.itemKey, item_key)
            list[#list + 1] = {itemKey = item_key, id = item_key.itemID,
                row = 'r' .. item_key.itemID .. '.' .. (item_key.itemSuffix or 0) .. '.' .. (item_key.itemLevel or 0) .. '.' .. (item_key.battlePetSpeciesID or 0),
                price = row.minPrice or 0, units = row.totalQuantity or 0,
                -- (gear without a price in this game: no key, as a piece whose ending is not known; Prices.lua)
                key = (item_key.itemSuffix or 0) == 0 and (GEAR or not ns.unpriced_gear(item_key.itemID)) and tostring(item_key.itemID)
                    or (item_key.itemSuffix or 0) ~= 0 and known[item_key.itemID .. '.' .. item_key.itemSuffix] or nil,
                info = same and old.info or nil}
            -- (what its name said of its key, false among it: ns.search_key)
            if same then
                list[#list].named = old.named
            end
        end
    end
    -- (browsed anew for more: what was here stays until as much has come again)
    if #list >= #(results or {}) or C_AuctionHouse.HasFullBrowseResults() then
        results = list
    end
end

---------------------------------------------------------------------------------------------------
-- the listings of one result

-- the listings of the result shown asked for; a gear deal's piece found first where its key is not known
local function ask_focus()
    if focus.find then
        waiting, unsent, asked_at = 'pick', false, GetTime()
        picking = {list = ns.live_ending_keys and ns.live_ending_keys(focus.id) or {}, after = 'find'}
        arm()
    else
        ask('read')
    end
end

-- the game's key found for a gear deal's data key (this session), and whether it was the only one that
-- fits (Gear.lua, ns.gear_item_key)
function ns.search_piece_key(key)
    local found = picked[key]
    if found then
        return found[1], found[2]
    end
end

-- Shows the listings of a result (nil: of none). The same item again keeps what was read.
-- A deal is shown as a result too ({itemKey, id, key, loose = true}: its key is made from the item's
-- ID alone, so listings of that ID are its listings; a gear deal's, exact = true, is its piece's own
-- where known (real = true), else to be found first, find = true: Window\Trade.lua, deal_result).
-- fresh: what was read longer ago than this many seconds is read anew (the Sell tab's price goes by it).
function ns.search_focus(result, fresh)
    if not frame then
        return
    end
    -- (two pieces of gear can share an item key made from the ID alone: what was read of the one is
    -- not the other's, or a purchase would take the wrong piece)
    -- (and a result of the search, which reads every row of its key, is not a gear deal, which reads
    -- only its piece's: what the one read is not the other's)
    if result and focus and same_key(result.itemKey, focus.itemKey) and result.key == focus.key
        and (result.loose or false) == (focus.loose or false) and (result.exact or false) == (focus.exact or false) then
        focus = result
        if fresh and reading and not buying and not waiting and GetTime() - reading.at >= fresh then
            reading = nil
            ask('read')
        end
        return
    end
    if buying then
        -- (a purchase is of the result shown until it is over)
        return
    end
    -- (a browse for a piece already sent: its answer may still come, and is not the next one's)
    if waiting == 'find' and not unsent then
        find_stale = true
    end
    focus, reading, read_failed, buying, message, refine = result, nil, false, nil, nil, nil
    if waiting == 'read' or waiting == 'pick' or waiting == 'find' then
        waiting, picking = nil, nil
    end
    if result then
        result.notfound = nil
    end
    if result and waiting ~= 'browse' then
        ask_focus()
    end
end

-- The listings of the result shown asked for again after they got no answer: from a click only (a
-- redraw asks through ns.search_focus at every drawing, and would ask again and again), through the
-- same gate as any read.
function ns.search_again()
    if not (frame and ns.at_house() and focus and read_failed) or waiting or buying then
        return
    end
    read_failed = false
    ask_focus()
    redraw()
end

-- How the read of a deal's item stands, when it is the result shown: 'reading', 'read' (units listed),
-- 'gone' (read whole, none of it listed), 'failed' (no answer), 'notfound' (its piece could not be told
-- among the listings: not checked); nil when another is shown.
function ns.search_state(key)
    if not (focus and key and focus.key == key) then
        return nil
    elseif focus.notfound then
        return 'notfound'
    elseif read_failed then
        return 'failed'
    elseif reading then
        return reading.units > 0 and 'read' or 'gone'
    end
    return 'reading'
end

-- What is listed of the result shown: {commodity (true: a trade good, bought by units), tiers ({unit
-- price, units}, cheapest first, the player's own left out), units, auction ({id, price}: the cheapest
-- auction of an item that is no trade good; auctions: all of them as {id, price, count}, cheapest first)};
-- at (GetTime when read); nil while it is not read, then 'failed' when the
-- auction house did not answer.
function ns.search_reading()
    return reading, read_failed and 'failed' or nil
end

-- the result whose listings those are (a purchase under way keeps its own shown)
function ns.search_focused()
    return focus
end

local function by_price(a, b)
    return a[1] < b[1]
end
local function tiers_of(at_price, sellers)
    local tiers, units = {}, 0
    for price, count in pairs(at_price) do
        tiers[#tiers + 1] = {price, count, sellers and sellers[price] or 0}
        units = units + count
    end
    sort(tiers, by_price)
    return tiers, units
end

-- piece: of an item that is no trade good, the rows whose link is the very key the result has prices
-- under ({at_price, sellers}), and vendor what a vendor pays for one of them by its link
local function keep(commodity, at_price, auctions, sellers, piece, vendor)
    -- (a refused auction is judged by this read or not at all: read_item)
    refine = nil
    local tiers, units = tiers_of(at_price, sellers)
    reading, read_failed, waiting = {commodity = commodity, tiers = tiers, units = units, auctions = auctions, auction = auctions and auctions[1], at = GetTime(),
        vendor = vendor}, false, nil
    -- (what is listed is news to the deals too: of a trade good, and of a deal's other item, whose rows
    -- were told from those of its kin above. No row at all says nothing, as in Live.lua; but of a gear
    -- deal read whole by its piece's own key it says the piece is not listed now)
    if focus.key and commodity then
        ns.live_put(focus.key, tiers, units)
    elseif focus.key and focus.loose and (units > 0 or focus.exact and focus.real) then
        -- (a list of its own: of these the reading here loses what is bought, and so does that one)
        local copy = {}
        for i, tier in ipairs(tiers) do
            copy[i] = {tier[1], tier[2], tier[3]}
        end
        ns.live_put(focus.key, copy, units, vendor)
    elseif focus.key and not focus.loose and piece and strfind(focus.key, ':', 1, true) and (next(piece[1]) or focus.own) then
        -- (a result of the search, an auction's item, of gear with an ending: the rows of the very piece
        -- its key is are what the item's words and the deals know of it now; its other rows may be
        -- another key's. Of the player's own auction none at all says so too. A plain item's rows are
        -- not told apart by their links elsewhere either (Live.lua): its reading stays the rounds'.)
        local own_tiers, own_units = tiers_of(piece[1], piece[2])
        ns.live_put(focus.key, own_tiers, own_units, vendor)
    end
    -- (a gear deal whose key was one of several that fit, and none of it among the rows: its piece
    -- could not be told, so not checked; Gear.lua)
    if focus.exact and not focus.real and units == 0 then
        focus.notfound = true
    end
    redraw()
end

local function read_commodity(id)
    local at_price, sellers, sellers_of = {}, {}, ns.sellers_of
    for i = 1, C_AuctionHouse.GetNumCommoditySearchResults(id) or 0 do
        local row = C_AuctionHouse.GetCommoditySearchResultInfo(id, i)
        local price = row and row.unitPrice
        local count = row and (row.quantity or 0) - (row.numOwnerItems or 0)
        if price and price > 0 and count > 0 then
            at_price[price] = (at_price[price] or 0) + count
            sellers[price] = (sellers[price] or 0) + sellers_of(row, (row.numOwnerItems or 0) > 0)
        end
    end
    keep(true, at_price, nil, sellers)
end

-- A refused auction judged by the listings read whole after it, its dialog's sentence and the line under
-- the button told more: the gold gone by just its total, though no success came (taken: in the mail);
-- the auction still listed (stands), or another of that very item or piece at its price or cheaper
-- (auctions: as read; a row of like auctions may get another ID when one is bought, and a seller may
-- have taken it down): refused, one at that price stands; none at that price, the gold unchanged since
-- the click: gone, someone probably faster (not known: a seller's cancel or an expiry look the same).
-- Anything else leaves what was said. Asks the auction house nothing.
local function judge(stands, auctions)
    local r = refine
    if not (r and r.result == focus) then
        return
    end
    for _, other in ipairs(auctions) do
        stands = stands or other.price <= r.total and (not focus.exact or other.key == focus.key)
    end
    local lost, title, line, sentence = r.money - GetMoney(), L.NOTICE_NOT_BOUGHT
    if lost == r.total then
        line, title, sentence = format(L.BUY_PAID, ns.money(r.total)), L.NOTICE_PAID, format(L.NOTICE_PAID_TEXT, ns.money(r.total))
        -- (not what the chat was told of it: told again)
        ns.say(line)
    elseif stands then
        line, sentence = L.BUY_STILL, L.NOTICE_STILL
    elseif lost == 0 then
        line, sentence = L.BUY_FASTER, L.NOTICE_FASTER
    else
        return
    end
    message = line
    dialog('notice_replace', r.notice, title, sentence)
end

-- (a row is a bucket of `quantity` like auctions; its buyout is of one of them: Trade Prince, util/info.lua)
-- heard: the listings came as the auction house's answer (not those the client held already: they may
-- be from before a purchase was refused)
local function read_item(item_key, heard)
    local at_price, auctions, sellers = {}, {}, {}
    local piece, vendor, stands = {{}, {}}, nil, false
    local info = C_Item and C_Item.GetItemInfo or GetItemInfo
    for i = 1, C_AuctionHouse.GetNumItemSearchResults(item_key) or 0 do
        local row = C_AuctionHouse.GetItemSearchResultInfo(item_key, i)
        local price = row and row.buyoutAmount or 0
        stands = stands or refine ~= nil and row ~= nil and row.auctionID == refine.auction
        -- (gear with an ending: an auction's link says the key its prices are under; learned for good)
        if not focus.key and not focus.loose and (item_key.itemSuffix or 0) ~= 0 and row and type(row.itemLink) == 'string' then
            local link_key, link_id = ns.link_key(row.itemLink)
            if link_key and link_id == item_key.itemID and link_key ~= tostring(link_id) then
                focus.key = link_key
                ns.ending_put(item_key.itemID .. '.' .. item_key.itemSuffix, link_key)
            end
        end
        -- (a deal's key is of the item's ID alone: gear of that ID with an ending the data has prices
        -- under is another item, as in Live.lua)
        local other = false
        local row_key = row and type(row.itemLink) == 'string' and ns.link_key(row.itemLink) or nil
        if focus.loose then
            other = row_key ~= nil and row_key ~= focus.key and ns.price(row_key) ~= nil
            -- (a gear deal, Gear.lua: only rows whose link is that very piece; and its ending learned, so
            -- that it is read by the ending's own key from then on)
            if focus.exact then
                other = row_key ~= focus.key
                local its = row and row.itemKey
                if not other and type(its) == 'table' and (its.itemSuffix or 0) ~= 0 then
                    ns.ending_put(its.itemID .. '.' .. its.itemSuffix, focus.key)
                end
            end
        end
        if price > 0 and row.auctionID and not row.containsOwnerItem and not other then
            local count = max(1, row.quantity or 1)
            at_price[price] = (at_price[price] or 0) + count
            sellers[price] = (sellers[price] or 0) + max(1, ns.sellers_of(row))
            auctions[#auctions + 1] = {id = row.auctionID, price = price, count = count, key = row_key}
            -- (the very piece: its own rows, and what a vendor pays for it by its link, the level and
            -- ending in it; the item's ID alone says only about that of a variant)
            if row_key ~= nil and row_key == focus.key then
                piece[1][price] = (piece[1][price] or 0) + count
                piece[2][price] = (piece[2][price] or 0) + max(1, ns.sellers_of(row))
                local sell = info and select(11, info(row.itemLink))
                if type(sell) == 'number' and sell > 0 then
                    vendor = min(vendor or sell, sell)
                end
            end
        end
    end
    sort(auctions, function(a, b)
        if a.price ~= b.price then
            return a.price < b.price
        end
        return a.id < b.id
    end)
    if heard then
        judge(stands, auctions)
    end
    keep(false, at_price, auctions, sellers, piece, vendor)
end

local function read_held()
    local id, item_key = focus.id, focus.itemKey
    if (C_AuctionHouse.GetNumCommoditySearchResults(id) or 0) > 0 and C_AuctionHouse.HasFullCommoditySearchResults(id) then
        read_commodity(id)
        return true
    elseif C_AuctionHouse.HasSearchResults(item_key) and C_AuctionHouse.HasFullItemSearchResults(item_key) then
        read_item(item_key)
        return true
    end
    return false
end

---------------------------------------------------------------------------------------------------
-- buying

-- what the n cheapest units of the result shown cost in all, and the dearest of them; nil when fewer are listed
function ns.buy_cost(n)
    if not reading then
        return
    elseif not reading.commodity then
        local price = n == 1 and reading.auction and reading.auction.price or nil
        return price, price
    end
    local total, left = 0, n
    for _, tier in ipairs(reading.tiers) do
        local take_here = left < tier[2] and left or tier[2]
        total, left = total + take_here * tier[1], left - take_here
        if left == 0 then
            return total, tier[1]
        end
    end
end

function ns.buying()
    return buying ~= nil
end

-- what the last purchase came to, in words; nil when there is nothing to say
function ns.buy_message()
    return message
end

local function name_of(result)
    local info = ns.search_info(result)
    return info and info.name or tostring(result.id)
end

-- a purchase is over: what to say of it, and the listings are read again (they have changed, or were not what was shown)
-- (stay: what was read still stands, less the auction bought; how: what made a purchase bought, 'event'
-- (the game's success), 'gold' (the gold gone by its total) or 'late', for the purchase's timeline only:
-- trace, told once the purchase is settled)
local function finish(text, bought, stay, how)
    local was = buying
    buying, message = nil, text
    if was then
        trace('end', bought and how or text)
    end
    if bought then
        ns.say(text)
    end
    if focus and not stay then
        reading = nil
        ask('read')
    end
    redraw()
end

-- What is said of a click on Buy that bought nothing, or whose answer did not come (was: its purchase):
-- the line (under the button and in the chat), the dialog's sentence and title (nil: not bought), and
-- whether the gold was taken: gone by just the purchase's total, though no success came, the piece on
-- its way by mail.
local function word(was, line, sentence, title)
    local paid = was.total ~= nil and was.money - GetMoney() == was.total
    if paid then
        line, title = format(L.BUY_PAID, ns.money(was.total)), L.NOTICE_PAID
        sentence = format(L.NOTICE_PAID_TEXT, ns.money(was.total))
    end
    return line, sentence, title or L.NOTICE_NOT_BOUGHT, paid
end

-- Such a purchase over: told in the chat once, the line under the button, the listings read again; then,
-- last, the dialog over the window while that is shown (Window\Notice.lua). A single auction's purchase
-- is kept a while (late): its success may still come; so is a trade good's whose price was confirmed, for
-- the gold only. Returns the dialog's number (nil: none shown) and whether the gold was taken.
local function fail(line, sentence, title)
    local was = buying
    local said, words, heading, paid = word(was, line, sentence, title)
    ns.say(said)
    late = (not was.commodity or was.confirmed) and {auction = was.auction, commodity = was.commodity, n = was.n, total = was.total,
        result = was.result, row = was.row, at = GetTime(), gold = was.gold} or nil
    general = nil
    finish(said)
    local shown = dialog('notice', heading, words)
    if late then
        late.notice = shown
    end
    return shown, paid
end

-- the same when nothing more is known than that it failed: an error's code that comes after may say more
-- (general: the dialog that says only that)
local function fail_general()
    local shown, paid = fail(L.BUY_FAILED, L.NOTICE_FAILED)
    general = shown and not paid and {notice = shown} or nil
end

-- What an error's code (Enum.AuctionHouseError, by the names this client has: a name may be missing)
-- says of a purchase: 'poor', 'busy', 'gone' (the item not found or not available), or nil: no more
-- than that it failed (DatabaseError, Blizzard's "internal auction error", among them). Which code the
-- game sends for an auction someone else has just bought is not documented.
local function coded(code)
    local errors = type(Enum) == 'table' and type(Enum.AuctionHouseError) == 'table' and Enum.AuctionHouseError or {}
    local function is(name)
        return code ~= nil and errors[name] ~= nil and code == errors[name]
    end
    if is('NotEnoughMoney') then
        return 'poor'
    elseif is('IsBusy') then
        return 'busy'
    elseif is('ItemNotFound') or is('ItemNotAvailable') then
        return 'gone'
    end
end
local CODED = {poor = 'NOTICE_POOR', busy = 'NOTICE_BUSY', gone = 'NOTICE_NOT_FOUND'}

-- The auction house showed an error for the purchase: its code says what is known. A single auction
-- refused is judged again by the listings read after it (judge).
local function refused(code)
    local kind = coded(code)
    if kind == 'poor' then
        fail(L.BUY_POOR, L.NOTICE_POOR)
    elseif kind == 'busy' then
        fail(L.BUY_BUSY, L.NOTICE_BUSY)
    elseif buying.commodity then
        local shown, paid = fail(L.BUY_FAILED, kind and L[CODED[kind]] or L.NOTICE_REFUSED)
        general = not kind and shown and not paid and {notice = shown} or nil
    else
        local single = {auction = buying.auction, result = buying.result, money = buying.money, total = buying.total}
        local shown, paid = fail(L.BUY_FAILED, kind and L[CODED[kind]] or L.NOTICE_REFUSED)
        if not paid then
            single.notice, refine = shown, single
        end
    end
end

-- Buys n units of the result shown (an item that is no trade good: its cheapest auction). Called from
-- a click: the game takes the first request of a purchase only from one.
function ns.buy(n)
    local total = not buying and waiting ~= 'read' and focus and ns.buy_cost(n)
    if not total or total > GetMoney() then
        return
    end
    -- (a gear piece: only an auction whose link is that very piece, whatever was read)
    if focus.exact and not reading.commodity and reading.auction.key ~= focus.key then
        return
    end
    -- (the last one that did not buy is over with this click: its dialog goes, and what of it was waited for)
    message, refine, late, general = nil, nil, nil, nil
    dialog('notice_close')
    -- (what a row's purchase is bought as, taken at the click: the Deals tab's deal or the Snipes tab's hit,
    -- false for none; a drawing or another tab before the purchase is made changes nothing: Window\DealsTab.lua)
    local row = focus.loose and ns.deal_buying and ns.deal_buying(focus.key) or false
    -- (the purchase's timeline begun before its request goes out)
    trace('click', focus.id, focus.info and focus.info.name, reading.commodity and n or nil, total, not reading.commodity and reading.auction.id or nil)
    -- (money: the gold at the click; gold: the gold last seen, each change of it weighed: on_event)
    if reading.commodity then
        buying = {commodity = true, n = n, shown = total, at = GetTime(), result = focus, row = row, money = GetMoney(), gold = GetMoney()}
        ns.live_ours(C_AuctionHouse.StartCommoditiesPurchase, focus.id, n)
    else
        buying = {n = 1, shown = total, total = total, auction = reading.auction.id, at = GetTime(), result = focus, row = row, money = GetMoney(), gold = GetMoney()}
        ns.live_ours(C_AuctionHouse.PlaceBid, reading.auction.id, total)
    end
    arm()
    redraw()
end

-- (how: what made it bought, for the purchase's timeline: finish)
local function bought(how)
    -- An auction bought that stood alone in its row: the next cheapest is ready at once, without the
    -- listings read again, so that many are bought a click each without a wait between. (A row of
    -- several like auctions gets another ID for the next of them: read again.)
    local stay = false
    local auctions = not buying.commodity and reading and reading.auctions
    local first = auctions and auctions[1]
    if first and first.id == buying.auction and first.count == 1 and auctions[2] then
        tremove(auctions, 1)
        reading.auction, reading.units = auctions[1], reading.units - 1
        local tier = reading.tiers[1]
        if tier and tier[1] == first.price then
            tier[2] = tier[2] - 1
            if tier[2] == 0 then
                tremove(reading.tiers, 1)
            end
        end
        stay = true
    end
    -- (a deal bought: the window goes on to the next, Window\DealsTab.lua)
    if buying.result.loose and ns.deal_bought then
        ns.deal_bought(buying.result.key, buying.n, buying.row)
    end
    -- (the journal first: the advice and usual price as they were before the purchase)
    if ns.journal_bought then
        ns.journal_bought(buying.result.id, buying.result.key, buying.n, buying.total)
    end
    -- (what was bought is not listed any more: the reading kept of the item must not say it is)
    if buying.result.key then
        ns.live_take(buying.result.key, buying.n)
    end
    if ns.ledger_bought then
        ns.ledger_bought(buying.result.id, buying.n, buying.total, name_of(buying.result))
    end
    finish(format(L.BOUGHT, buying.n, name_of(buying.result), ns.money(buying.total)), true, stay, how)
end

-- The success of a single auction's purchase that was said to have failed, or the gold gone by just the
-- total of one (or of a trade good's confirmed), come within LATE seconds: bought after all. Kept as any
-- purchase made is, once; its dialog, while still open, says so (gold: by the gold alone, no success came:
-- said as that, not as a confirmation that came late).
local function late_bought(gold)
    local was = late
    late, refine, general = nil, nil, nil
    trace('late', was.auction)
    buying = was
    bought('late')
    dialog('notice_replace', was.notice, L.NOTICE_LATE, format(gold and L.NOTICE_LATE_GOLD or L.NOTICE_LATE_TEXT, was.n, name_of(was.result), ns.money(was.total)))
end

---------------------------------------------------------------------------------------------------

-- A gear deal's piece among the keys of its item ID (Pieces.lua, ns.piece_pick): the key and whether it
-- is the only one that fits; false when none does; nil while names are still loading (late: decided by
-- those there are).
local function pick(list, late)
    local item_key, only = ns.piece_pick(focus.key, focus.id, list, late)
    return item_key, only
end

local function pick_step(now)
    local late = now - asked_at >= TIMEOUT
    local item_key, only = pick(picking.list, late)
    if item_key then
        picked[focus.key] = {item_key, only or false}
        focus.itemKey, focus.find, focus.real = item_key, nil, only or nil
        picking = nil
        ask('read')
        return
    elseif item_key == nil then
        return
    end
    -- (not among them: one browse by the item's own name, the Search tab's way)
    if picking.after == 'find' then
        local query = ns.piece_find_query(focus.id)
        if query then
            find_query = query
            picking = nil
            ask('find')
            return
        elseif not late then
            return
        end
    end
    focus.notfound, waiting, picking = true, nil, nil
    redraw()
end

-- a browse for a gear deal's piece answered: the keys of its item ID, their endings learned for the
-- rounds' list (Live.lua), the piece then picked among them
local function found_rows()
    local all = C_AuctionHouse.GetBrowseResults() or {}
    if not C_AuctionHouse.HasFullBrowseResults() and #all < MOST then
        sent_at = GetTime()
        ns.live_ours(C_AuctionHouse.RequestMoreBrowseResults)
        return
    end
    picking, waiting, asked_at = {list = ns.piece_keys_of(focus.id, all)}, 'pick', GetTime()
    arm()
end

function tick()
    armed = false
    if not ns.at_house() then
        return
    end
    local now = GetTime()
    if waiting == 'pick' then
        pick_step(now)
    elseif waiting and unsent then
        -- (a browse not while one of the rounds' is out: its answer is not to be taken for this one's,
        -- Pieces.lua; a read of an item's key cannot be mistaken)
        local held_back = waiting ~= 'read' and ns.piece_browse_out and ns.piece_browse_out()
        if not held_back and (C_AuctionHouse.IsThrottledMessageSystemReady() or now - asked_at >= THROTTLE_PATIENCE) then
            unsent, sent_at = false, now
            if waiting == 'browse' and query.favorites then
                ns.live_ours(C_AuctionHouse.SearchForFavorites, query.sorts)
            elseif waiting == 'browse' then
                ns.live_ours(C_AuctionHouse.SendBrowseQuery, query)
            elseif waiting == 'find' then
                -- (the list the client holds is no longer the search's)
                lost = true
                ns.live_ours(C_AuctionHouse.SendBrowseQuery, find_query)
            else
                READ_SORTS = READ_SORTS or {{sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false}}
                ns.live_ours(C_AuctionHouse.SendSearchQuery, focus.itemKey, READ_SORTS, true)
            end
        end
    elseif waiting == 'read' and now - sent_at >= CACHED_AFTER and read_held() then
        -- (read)
    elseif waiting and now - sent_at >= TIMEOUT then
        local browsed = waiting == 'browse'
        if browsed then
            status = #results > 0 and nil or 'failed'
        else
            read_failed, refine = true, nil
        end
        waiting = nil
        -- (the result chosen while the list was coming is read all the same, once: a read that gets no
        -- answer ends as failed, so this asks no more)
        if browsed and focus and not reading and not focus.notfound then
            ask_focus()
        end
        redraw()
    end
    local paid = buying and (buying.confirmed or not buying.commodity)
    if buying and now - buying.at >= (paid and PAID_TIMEOUT or BUY_TIMEOUT) then
        if paid then
            -- (one the server was told to make may still have been made: not said to be not bought)
            fail(L.BUY_NO_ANSWER, L.BUY_NO_ANSWER, L.NOTICE_UNSURE)
        else
            -- (a trade good's price never came: no purchase was sent)
            C_AuctionHouse.CancelCommoditiesPurchase()
            fail(L.BUY_NO_QUOTE, L.BUY_NO_QUOTE)
        end
    end
    if waiting or buying then
        arm()
    end
end

local drawing
local function on_event(_, event, a, b)
    if event == 'PLAYER_MONEY' then
        -- (each change of the gold weighed by itself, other gold coming in between hides nothing: gone by
        -- just the total of a purchase the server was told to make, a single auction's bid or a trade
        -- good's price confirmed, it was made, as by the game's success; that success, should it still
        -- come, finds no purchase waiting and books nothing again (a trade good's one is let pass:
        -- booked_until). The same within LATE seconds after a failure was said: bought after all. Any
        -- other change: waited on.)
        local held, now = buying or late, GetMoney()
        if not (held and held.gold) then
            return
        end
        local gone = held.gold - now
        held.gold = now
        if not held.total or gone ~= held.total then
            return
        elseif buying and (buying.confirmed or not buying.commodity) then
            booked_until = buying.commodity and GetTime() + LATE or booked_until
            bought('gold')
        elseif not buying and GetTime() - late.at < LATE then
            booked_until = late.commodity and GetTime() + LATE or booked_until
            late_bought(true)
        end
        return
    elseif event == 'AUCTION_HOUSE_CLOSED' then
        local traced = buying ~= nil
        local was = buying and (buying.confirmed or not buying.commodity) and buying
        waiting, buying, reading, focus, message, picking, refine = nil, nil, nil, nil, nil, nil, nil
        late, general = nil, nil
        -- (no answer of a browse sent before comes once the house is closed)
        find_stale = false
        status = status == 'busy' and 'failed' or status
        -- (a purchase paid and unanswered: said once all else is settled, the dialog last)
        if was then
            local said, words, heading = word(was, L.BUY_NO_ANSWER, L.BUY_NO_ANSWER, L.NOTICE_UNSURE)
            ns.say(said)
            dialog('notice', heading, words)
        end
        if traced then
            trace('end', 'closed')
        end
    elseif event == 'ITEM_KEY_ITEM_INFO_RECEIVED' then
        -- (a name the list waited for has come: drawn again, once for a burst of them)
        if results and not drawing then
            drawing = true
            C_Timer.After(TICK, function()
                drawing = false
                redraw()
            end)
        end
    elseif event == 'AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED' then
        if buying and not buying.confirmed then
            fail(L.BUY_BUSY, L.NOTICE_BUSY)
        elseif waiting and not unsent then
            unsent, asked_at = true, GetTime()
        end
    elseif event == 'AUCTION_HOUSE_BROWSE_RESULTS_UPDATED' or event == 'AUCTION_HOUSE_BROWSE_RESULTS_ADDED' then
        if find_stale and waiting ~= 'browse' then
            -- (the answer of a browse for a piece chosen away from, or one that cannot be told from it:
            -- the find of the piece shown asks anew, through the same gates)
            find_stale = false
            if waiting == 'find' and not unsent then
                unsent, asked_at = true, GetTime()
                arm()
            end
        elseif waiting == 'find' and not unsent then
            found_rows()
        elseif waiting == 'browse' and not unsent then
            take()
            local full = C_AuctionHouse.HasFullBrowseResults()
            more = not full or held > #results
            if #results < most and not full then
                sent_at = GetTime()
                ns.live_ours(C_AuctionHouse.RequestMoreBrowseResults)
            else
                waiting, status = nil, nil
                -- (the result chosen while the list was coming: its listings now)
                if focus and not reading and not focus.notfound then
                    ask_focus()
                end
            end
            redraw()
        end
    elseif event == 'AUCTION_HOUSE_BROWSE_FAILURE' then
        if waiting == 'browse' then
            waiting, status = nil, 'failed'
            -- (the result chosen while the list was coming: read all the same, once, as on success)
            if focus and not reading and not focus.notfound then
                ask_focus()
            end
            redraw()
        elseif waiting == 'find' then
            waiting, read_failed = nil, true
            redraw()
        end
    elseif event == 'COMMODITY_SEARCH_RESULTS_UPDATED' or event == 'COMMODITY_SEARCH_RESULTS_ADDED' then
        if waiting == 'read' and not unsent and a == focus.id then
            if C_AuctionHouse.HasFullCommoditySearchResults(a) then
                read_commodity(a)
            else
                sent_at = GetTime()
                ns.live_ours(C_AuctionHouse.RequestMoreCommoditySearchResults, a)
            end
        end
    elseif event == 'ITEM_SEARCH_RESULTS_UPDATED' or event == 'ITEM_SEARCH_RESULTS_ADDED' then
        -- (a deal's item by its ID, whatever level the game gives the key; a gear deal's piece only by its
        -- own key, the game's, ending and level: an answer of another piece of that ID is not its)
        if waiting == 'read' and not unsent and type(a) == 'table' and (same_key(a, focus.itemKey) or focus.loose and not focus.exact and a.itemID == focus.id) then
            if C_AuctionHouse.HasFullItemSearchResults(a) then
                read_item(focus.loose and a or focus.itemKey, true)
            else
                sent_at = GetTime()
                ns.live_ours(C_AuctionHouse.RequestMoreItemSearchResults, a)
            end
        end
    elseif event == 'COMMODITY_PURCHASE_SUCCEEDED' and booked_until and GetTime() < booked_until then
        -- (the success of a trade good booked by the gold, come after all: let pass, once)
        booked_until = nil
    elseif not buying then
        if event == 'AUCTION_HOUSE_PURCHASE_COMPLETED' and late and late.auction and a == late.auction and GetTime() - late.at < LATE then
            -- (the success of an auction's purchase said to have failed: bought after all)
            late_bought()
        elseif event == 'AUCTION_HOUSE_SHOW_ERROR' and general then
            -- (an error's code after a failure that said no more than that: its dialog, while it still
            -- says that, told what the code says; never a second dialog)
            local kind = coded(a)
            if kind then
                dialog('notice_replace', general.notice, L.NOTICE_NOT_BOUGHT, L[CODED[kind]])
            end
            general = nil
        end
        return
    elseif event == 'COMMODITY_PRICE_UPDATED' then
        -- (a: the price of one, b: of all asked for)
        if buying.commodity and not buying.confirmed then
            if type(b) ~= 'number' or b > buying.shown then
                C_AuctionHouse.CancelCommoditiesPurchase()
                if type(b) == 'number' then
                    fail(format(L.BUY_PRICE_UP, ns.money(b)), format(L.NOTICE_PRICE_UP, ns.money(b)))
                else
                    fail_general()
                end
            elseif b > GetMoney() then
                C_AuctionHouse.CancelCommoditiesPurchase()
                fail(L.BUY_POOR, L.NOTICE_POOR)
            else
                buying.total, buying.confirmed, buying.at = b, true, GetTime()
                ns.live_ours(C_AuctionHouse.ConfirmCommoditiesPurchase, buying.result.id, buying.n)
            end
        end
    elseif event == 'COMMODITY_PRICE_UNAVAILABLE' then
        fail(L.BUY_GONE, L.NOTICE_GONE)
    elseif event == 'COMMODITY_PURCHASE_SUCCEEDED' then
        if buying.commodity and buying.confirmed then
            bought('event')
        end
    elseif event == 'AUCTION_HOUSE_PURCHASE_COMPLETED' then
        if buying.auction and a == buying.auction then
            bought('event')
        end
    elseif event == 'COMMODITY_PURCHASE_FAILED' then
        fail_general()
    elseif event == 'AUCTION_HOUSE_SHOW_ERROR' then
        -- (a: the error's code)
        refused(a)
    end
end

ns.on_login(function()
    if not (C_AuctionHouse and C_AuctionHouse.SendBrowseQuery and C_AuctionHouse.SendSearchQuery) then
        return
    end
    frame = CreateFrame('Frame')
    for _, event in ipairs({'AUCTION_HOUSE_CLOSED', 'ITEM_KEY_ITEM_INFO_RECEIVED', 'AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED',
        'AUCTION_HOUSE_BROWSE_RESULTS_UPDATED', 'AUCTION_HOUSE_BROWSE_RESULTS_ADDED', 'AUCTION_HOUSE_BROWSE_FAILURE',
        'COMMODITY_SEARCH_RESULTS_UPDATED', 'COMMODITY_SEARCH_RESULTS_ADDED', 'ITEM_SEARCH_RESULTS_UPDATED', 'ITEM_SEARCH_RESULTS_ADDED',
        'COMMODITY_PRICE_UPDATED', 'COMMODITY_PRICE_UNAVAILABLE', 'COMMODITY_PURCHASE_SUCCEEDED', 'COMMODITY_PURCHASE_FAILED',
        'AUCTION_HOUSE_PURCHASE_COMPLETED', 'AUCTION_HOUSE_SHOW_ERROR', 'PLAYER_MONEY'}) do
        frame:RegisterEvent(event)
    end
    frame:SetScript('OnEvent', on_event)
end)
