-- The full scan: every auction of the house the player stands at, read at once (the game's
-- C_AuctionHouse.ReplicateItems), after which each item's reading is what is listed now (Live.lua,
-- ns.live_scan: the same store the live readings are in, with a validity of their own). A button in
-- the window's foot starts it (ns.scan_button); the window's top says how far it is (ns.scan_status).
--
-- How the game is asked follows Trade Prince (core/scan.lua, replicate and watch_replicate; util/info.lua,
-- replicate_reader; MIT licence):
--   the auction house answers one request an account every 15 minutes, whichever addon asks, and one
--   asked sooner gets no answer and no error; nothing says when the next is allowed, so the time of the
--   last one is remembered (NyoTradesDB.full_scan_at, for the account) and other addons' requests are
--   watched (hooksecurefunc, never written into C_AuctionHouse)
--   the list comes with REPLICATE_ITEM_LIST_UPDATE (fired again and again as its items load), sometimes
--   minutes later; it is taken once its length has held still for SETTLE seconds
--   a listing is read by its index from 0; one whose item the game has not loaded yet is asked for
--   (C_Item.RequestLoadItemDataByID) and read again for LOAD_WAIT seconds, then given up
--   the list is read a share a frame, by the clock, so that the game does not stop
-- A request counts as one the game took (the 15 minutes start from it) only once a list has come for
-- it: another than the one held before. One left unanswered starts nothing: whether the game's clock
-- started anew by it is not known, and the next request may be answered.
--
-- Of each listing only its item, units, buyout and seller are read. Listings without a buyout say no
-- price; the player's own are left out, as in every live reading. The seller's name is only compared:
-- to count how many sell at a price (MOST_SELLERS at most, which is all the advice asks), and with the
-- player's own. No name is kept once the price's count is full, and none once the scan is over.
local _, ns = ...
local L = ns.L
-- whether this game's gear is judged (Game.lua): where it is not, gear is not read (Prices.lua, ns.unpriced_gear)
local GEAR = ns.game.gear

local floor, ceil, max, min, sort, pairs, ipairs, type, tostring, tonumber, next, select = floor, ceil, max, min, sort, pairs, ipairs, type, tostring, tonumber, next, select
local format, strfind, strmatch = format, strfind, strmatch

local COOLDOWN = 15 * 60 -- seconds the game wants between two full scans, for the account
local REPLY_WAIT = 10 * 60 -- how long an answer is waited for (Trade Prince saw it take over 5 minutes)
local SETTLE = 2 -- seconds the list's length must hold still before it is read
local LOOK_EVERY = 1 -- seconds between two looks whether a list came (the event comes in thousands)
local BUDGET = 4 -- milliseconds of reading a frame
local LOAD_WAIT = 30 -- seconds listings the game has not loaded are read again
local DRAW_EVERY = 1 -- seconds between two drawings of the window while a scan runs
-- the tiers kept of an item: the cheapest MOST_TIERS, and up to MORE_TIERS while they hold less than
-- half its units (the deals' market of the rest lies in its cheapest quarter, Deals.lua); the units of
-- the rest count to its total
local MOST_TIERS, MORE_TIERS = 20, 50
-- the sellers counted at a price, at most (the advice asks for up to 4: Rules.lua, lone_sellers; the
-- deals for 3: Deals.lua, MARKET_SELLERS)
local MOST_SELLERS = 5
-- A scan counts as whole (what it did not see is not listed now, Live.lua) only when it read at least
-- this share of the auctions with a buyout the program's data last counted on the house (fetcher/
-- outlook.py, auctions). An estimate: the house changes within the hour, but a list of half as many
-- is more likely cut short than a house half emptied. Without that count the scan is never whole.
local LEAST_SEEN_SHARE = .5

local frame, button
local ours = false -- true while the request is our own
-- a request (ours or another addon's) whose list has not come: {at (server time), since (GetTime),
-- mark (of the list held before)}
local pending
-- the scan under way: nil, or {phase ('wait', 'settle', 'read', 'retry', 'build'), ...}
local run
-- the last scan that ended: {items, auctions (read), bare (without a buyout), lost (never loaded)}
local last
local last_look = 0

local function clock()
    return debugprofilestop and debugprofilestop() or os.clock() * 1000
end

local function redraw()
    if ns.watch_refresh then
        ns.watch_refresh()
    end
end

local function saved()
    if type(NyoTradesDB) ~= 'table' then
        NyoTradesDB = {}
    end
    return NyoTradesDB
end

-- What tells one list from another: its length, and its first and last listing (item, units, buyout).
-- Trade Prince's list_mark (core/scan.lua). nil without a list. steady: without the item, which a
-- listing not loaded yet may not say until it is (while the list is read, the mark must not move by that).
local function list_mark(steady)
    local C = C_AuctionHouse
    local count = C.GetNumReplicateItems() or 0
    if count <= 0 then
        return
    end
    local function one(index)
        local _, _, units, _, _, _, _, _, _, buyout, _, _, _, _, _, _, id = C.GetReplicateItemInfo(index)
        return (steady and '' or tostring(id)) .. '/' .. tostring(units) .. '/' .. tostring(buyout or 0)
    end
    return count .. ':' .. one(0) .. ':' .. one(count - 1)
end

-- the request still waited for (one older than REPLY_WAIT is let go: the game did not answer it)
local function waited()
    if pending and GetTime() - pending.since > REPLY_WAIT then
        pending = nil
    end
    return pending
end

-- whether the list of the request waited for has come; if so the game took the request
local function answered()
    if not waited() then
        return false
    end
    local mark = list_mark()
    if mark and mark ~= pending.mark then
        saved().full_scan_at = pending.at
        pending = nil
        return true
    end
    return false
end

-- the seconds until the game allows the next full scan, as far as is known (0: now)
local function cooldown_left()
    local at = type(NyoTradesDB) == 'table' and tonumber(NyoTradesDB.full_scan_at)
    -- (never more than COOLDOWN: a time ahead of now, saved by a wrong clock or a damaged file, does
    -- not shut the button for longer)
    return at and min(COOLDOWN, max(0, at + COOLDOWN - ns.now())) or 0
end

local function available()
    return frame ~= nil and ns.at_house() and true or false
end

-- whether a full scan can be started now
function ns.scan_ready()
    return available() and not run and not waited() and cooldown_left() == 0
end

-- a scan ends: what was gathered is let go
local function stop(said)
    run = nil
    if frame then
        frame:SetScript('OnUpdate', nil)
    end
    if said then
        ns.say(said)
    end
    redraw()
end

---------------------------------------------------------------------------------------------------
-- reading the list

-- an item's key from a listing's link, as Auctions.lua and the bags take it (gear with an ending the
-- data has no prices under goes by its plain item, as the live readings take it); false for what is no
-- item (a pet in a cage). Kept per link while the scan lasts.
local function key_of(link, id)
    local keys = run.keys
    local kept = keys[link or id]
    if kept == nil then
        if type(link) == 'string' and not strfind(link, 'item:', 1, true) then
            kept = false
        elseif not GEAR and ns.unpriced_gear(id) then
            -- (gear without a price in this game: not read, as what is no item; Prices.lua)
            kept = false
        else
            local full = type(link) == 'string' and ns.link_key(link) or nil
            kept = full
            if not full or (ns.prices_made() and not ns.price(full)) then
                kept = tostring(id)
            end
            -- (an own auction of gear with an ending: its readings go under a name of their own, Auctions.lua)
            if full and run.bridge[full] then
                run.also[link] = run.bridge[full]
            end
        end
        keys[link or id] = kept
    end
    return kept
end

local function add(key, price, units, owner)
    local item = run.items[key]
    if not item then
        item = {}
        run.items[key] = item
    end
    local tier = item[price]
    if not tier then
        tier = {price, units, 0}
        item[price] = tier
    else
        tier[2] = tier[2] + units
    end
    -- (the names seen at this price stand after the count while it is not full: a name already there
    -- counts no more)
    local n = tier[3]
    if type(owner) ~= 'string' or owner == '' or n >= MOST_SELLERS then
        return
    end
    for i = 4, 3 + n do
        if tier[i] == owner then
            return
        end
    end
    n = n + 1
    tier[3] = n
    if n < MOST_SELLERS then
        tier[3 + n] = owner
    else
        for i = 4, 3 + MOST_SELLERS do
            tier[i] = nil
        end
    end
end

-- Reads a listing; false while the game has not loaded it (first: the first time, when it is asked for).
local function take(index, first)
    local C = C_AuctionHouse
    local _, _, count, _, _, _, _, _, _, buyout, _, _, _, owner, _, _, id, loaded = C.GetReplicateItemInfo(index)
    if not loaded or not id then
        if first then
            run.waiting[#run.waiting + 1] = index
            if id and not run.asked[id] then
                run.asked[id] = true
                if C_Item and C_Item.RequestLoadItemDataByID then
                    C_Item.RequestLoadItemDataByID(id)
                end
            end
        end
        return false
    end
    run.done = run.done + 1
    local link = C.GetReplicateItemLink(index)
    local key = key_of(link, id)
    if not key then
        run.partial[id] = true
        return true
    end
    -- (listed, but no price to read: without a buyout, or the player's own; such an item is not gone)
    if (buyout or 0) <= 0 then
        run.bare = run.bare + 1
        run.listed[key] = true
        return true
    end
    if owner ~= nil and owner == run.me then
        run.listed[key] = true
        return true
    end
    local units = max(1, count or 1)
    local price = ceil(buyout / units)
    add(key, price, units, owner)
    local also = link and run.also[link]
    if also then
        add(also, price, units, owner)
    end
    return true
end

-- a share of the list, by the clock
local function read_step(started)
    while run.index < run.count do
        take(run.index, true)
        run.index = run.index + 1
        if clock() - started >= BUDGET then
            return
        end
    end
    run.phase, run.since = 'retry', GetTime()
end

-- a share of the listings not loaded before, going round them
local function retry_step(started)
    local waiting = run.waiting
    if #waiting == 0 or GetTime() - run.since >= LOAD_WAIT then
        -- (given up: an item with listings that never loaded was not seen whole; one without an ID
        -- leaves the scan not whole)
        for _, index in ipairs(waiting) do
            local id = select(17, C_AuctionHouse.GetReplicateItemInfo(index))
            if id then
                run.partial[id] = true
            else
                run.whole = false
            end
        end
        run.lost = #waiting
        -- (the list as it was when its reading began, once more before anything of it is used)
        if list_mark(true) ~= run.mark then
            return stop(L.SCAN_CHANGED)
        end
        run.waiting, run.phase, run.cursor = {}, 'build', nil
        run.readings, run.made = {}, 0
        return
    end
    local tried = 0
    while tried < #waiting do
        if run.at_index > #waiting then
            run.at_index = 1
        end
        local i = run.at_index
        if take(waiting[i]) then
            waiting[i] = waiting[#waiting]
            waiting[#waiting] = nil
        else
            run.at_index = i + 1
        end
        tried = tried + 1
        if clock() - started >= BUDGET then
            return
        end
    end
end

local function by_price(a, b)
    return a[1] < b[1]
end

-- the items' readings made, a share a frame; at the end they go to the live readings
local function build_step(started)
    local items, readings = run.items, run.readings
    local key, item = next(items, run.cursor)
    while key do
        local id = tonumber(strmatch(key, '^%d+'))
        if not (id and run.partial[id]) then
            local all, units = {}, 0
            for _, tier in pairs(item) do
                all[#all + 1] = tier
                units = units + tier[2]
            end
            sort(all, by_price)
            local tiers, held = {}, 0
            for i, tier in ipairs(all) do
                if i > MORE_TIERS or (i > MOST_TIERS and held * 2 >= units) then
                    break
                end
                -- (a table of its own, of three: no name and no room for one stays)
                tiers[i], held = {tier[1], tier[2], tier[3]}, held + tier[2]
            end
            readings[key] = {tiers = tiers, units = units}
            run.made = run.made + 1
        end
        run.cursor = key
        key, item = next(items, key)
        if key and clock() - started >= BUDGET then
            return
        end
    end
    -- (whole: every listing read, and as many with a buyout as the data makes plausible)
    local outlook = ns.outlook and ns.outlook()
    local whole = run.whole and outlook ~= nil and (outlook.auctions or 0) > 0
        and run.done - run.bare >= outlook.auctions * LEAST_SEEN_SHARE
    -- (an own auction of gear with an ending nobody else lists: none listed under its name)
    if whole then
        for _, name in pairs(run.bridge) do
            readings[name] = readings[name] or {tiers = {}, units = 0}
        end
    end
    local at, partial, listed = run.at, run.partial, run.listed
    last = {items = run.made, auctions = run.count, bare = run.bare, lost = run.lost}
    -- (all that was gathered, the sellers' names with it, is let go here)
    run.items, run.keys, run.also = nil, nil, nil
    stop()
    ns.live_scan(readings, at, partial, whole, listed)
    ns.say(format(L.SCAN_SAID, ns.count_text(last.items), ns.count_text(last.auctions), ns.count_text(last.bare), ns.count_text(last.lost)))
end

-- the own auctions of gear with an ending whose readings go under a name of their own (Auctions.lua):
-- [the key of their link] = that name
local function bridges()
    local bridge = {}
    for _, auction in ipairs(ns.own_auctions and (ns.own_auctions()) or {}) do
        if auction.live and not auction.sold and type(auction.link) == 'string' then
            local full = ns.link_key(auction.link)
            if full then
                bridge[full] = auction.live
            end
        end
    end
    return bridge
end

local function step()
    local now = GetTime()
    if run.phase == 'wait' then
        if now - last_look >= LOOK_EVERY then
            last_look = now
            if answered() then
                run.phase, run.count, run.since = 'settle', C_AuctionHouse.GetNumReplicateItems() or 0, now
                return redraw()
            end
        end
        if now - run.asked_at > REPLY_WAIT then
            return stop(format(L.SCAN_NO_ANSWER, floor(REPLY_WAIT / 60)))
        end
        -- (the seconds waited, so that a long wait does not look stuck)
        if now - run.drawn >= DRAW_EVERY then
            run.drawn = now
            redraw()
        end
    elseif run.phase == 'settle' then
        local count = C_AuctionHouse.GetNumReplicateItems() or 0
        if count ~= run.count then
            run.count, run.since = count, now
        elseif now - run.since >= SETTLE then
            if count <= 0 then
                return stop(L.SCAN_EMPTY)
            end
            run.phase, run.at, run.index, run.mark = 'read', now, 0, list_mark(true)
            run.items, run.keys, run.also, run.bridge, run.listed = {}, {}, {}, bridges(), {}
            run.waiting, run.asked, run.partial, run.at_index = {}, {}, {}, 1
            run.done, run.bare, run.lost, run.whole = 0, 0, 0, true
            run.me = UnitName and UnitName('player') or nil
            return redraw()
        end
    else
        -- (another list in its place while it is read, of another length or with other listings first
        -- and last: what was read is of neither)
        if run.phase ~= 'build' and list_mark(true) ~= run.mark then
            return stop(L.SCAN_CHANGED)
        end
        if now - run.drawn >= DRAW_EVERY and not run.drew then
            -- (a frame for the window, none for the list; the next is the list's however slow the frames)
            run.drawn, run.drew = now, true
            return redraw()
        end
        run.drew = false
        local started = clock()
        if run.phase == 'read' then
            read_step(started)
        elseif run.phase == 'retry' then
            retry_step(started)
        else
            build_step(started)
        end
    end
end

local function on_update()
    if not run then
        frame:SetScript('OnUpdate', nil)
        return
    end
    local ok, failure = pcall(step)
    if not ok then
        stop(L.SCAN_FAILED)
        if geterrorhandler then
            geterrorhandler()(failure)
        end
    end
end

-- Starts a full scan. Called from a click.
function ns.scan_start()
    if not ns.scan_ready() then
        return
    end
    local mark = list_mark()
    ours = true
    local asked = pcall(C_AuctionHouse.ReplicateItems)
    ours = false
    if not asked then
        -- (the game refused the request: nothing waited for, the button as before)
        ns.say(L.SCAN_REFUSED)
        return redraw()
    end
    pending = {at = ns.now(), since = GetTime(), mark = mark}
    run = {phase = 'wait', asked_at = GetTime(), drawn = 0}
    last_look = 0
    frame:SetScript('OnUpdate', on_update)
    redraw()
end

---------------------------------------------------------------------------------------------------
-- what the window shows

local function ago(seconds)
    seconds = max(0, floor(seconds))
    return format(L.AGO, seconds < 60 and format(L.AGE_SECONDS, seconds) or ns.age_text(seconds))
end

-- how long ago the last full scan's reading began, in words ("2 min ago"), while its readings count; nil otherwise
function ns.scan_ago()
    local age = ns.scan_age and ns.scan_age()
    return age and ago(age) or nil
end

-- the full scan's state in words: under way, or the last one's while its readings count; nil otherwise
local function state_text()
    if run and run.phase == 'wait' then
        return format(L.SCAN_WAITING, floor(GetTime() - run.asked_at))
    elseif run and run.phase == 'settle' then
        return L.SCAN_COMING
    elseif run then
        local done = run.phase == 'read' and run.index or run.count
        return format(L.SCAN_PROGRESS, ns.count_text(done), ns.count_text(run.count))
    elseif last and ns.scan_ago() then
        local said = format(L.SCAN_DONE, ns.count_text(last.items), ns.scan_ago())
        -- (and the deals it found that nothing had before, once its readings are looked through: Live.lua)
        local new = ns.scan_new_deals and ns.scan_new_deals() or 0
        if new > 0 then
            said = said .. ', ' .. (new == 1 and L.SCAN_NEW_DEAL or format(L.SCAN_NEW_DEALS, ns.count_text(new)))
        end
        return said
    end
end

-- whether a full scan is under way (Snipes.lua: no listening meanwhile)
function ns.scan_running()
    return run ~= nil
end

-- the window's top line with the full scan's state after it, when there is one to say
function ns.scan_status(status)
    local said = state_text()
    return said and status .. '  \194\183  ' .. said or status
end

local function clock_text(seconds)
    seconds = ceil(seconds)
    return format('%d:%02d', floor(seconds / 60), seconds % 60)
end

-- the button's words and whether it can be clicked
local function draw(b)
    local left = cooldown_left()
    -- (not while listening to the snipes: their items alone are read then, Snipes.lua)
    local listening = ns.snipe_listening and ns.snipe_listening()
    local ready = ns.scan_ready() and not listening
    b.off = not ready
    if b.SetEnabled then
        b:SetEnabled(ready)
    end
    b.label:SetText((ready and '' or '|cff808080') .. (run and L.SCAN_BUSY or listening and L.SCAN or not ready and left > 0 and format(L.SCAN_IN, clock_text(left))
        or waited() and L.SCAN_BUSY or L.SCAN) .. (ready and '' or '|r'))
end

local function tip(self)
    GameTooltip:SetOwner(self, 'ANCHOR_TOPRIGHT')
    GameTooltip:SetText(L.SCAN, 1, .82, 0)
    GameTooltip:AddLine(L.SCAN_TIP, 1, 1, 1, true)
    local left, said = cooldown_left(), state_text()
    if said then
        GameTooltip:AddLine(said, .6, .6, .6, true)
    end
    if ns.snipe_listening and ns.snipe_listening() then
        GameTooltip:AddLine(L.SCAN_LISTENING, 1, .6, .2, true)
    elseif not run and waited() then
        GameTooltip:AddLine(L.SCAN_OTHER, .6, .6, .6, true)
    elseif not run and left > 0 then
        GameTooltip:AddLine(format(L.SCAN_AGAIN, clock_text(left)), .6, .6, .6, true)
    end
    GameTooltip:Show()
end

-- The button in the window's foot, at the left of `anchor` (Window\Frame.lua). Shown at the auction house
-- only (ns.scan_draw); its words say when the game allows the next scan.
function ns.scan_button(parent, anchor)
    local b = CreateFrame('Button', nil, parent)
    b:SetSize(96, 18)
    b:SetPoint('RIGHT', anchor, 'LEFT', -6, 0)
    local back = b:CreateTexture(nil, 'BACKGROUND')
    back:SetColorTexture(1, 1, 1, .08)
    back:SetAllPoints()
    local lit = b:CreateTexture(nil, 'HIGHLIGHT')
    lit:SetColorTexture(1, 1, 1, .08)
    lit:SetAllPoints()
    b.label = b:CreateFontString(nil, 'OVERLAY', 'GameFontHighlightSmall')
    b.label:SetJustifyH('CENTER')
    b.label:SetWordWrap(false)
    b.label:SetAllPoints()
    b:SetScript('OnClick', function()
        ns.scan_start()
    end)
    b:SetScript('OnEnter', tip)
    b:SetScript('OnLeave', function()
        GameTooltip:Hide()
    end)
    -- (the time left counts down while the button is shown, without the window drawn anew)
    b:SetScript('OnUpdate', function(self, elapsed)
        self.wait = (self.wait or 0) + (elapsed or 0)
        if self.wait >= 1 then
            self.wait = 0
            draw(self)
        end
    end)
    button = b
    draw(b)
    return b
end

-- the button as the window is drawn: shown where a full scan can be asked for (here: at the house)
function ns.scan_draw(b, here)
    b:SetShown(here and available())
    draw(b)
end

---------------------------------------------------------------------------------------------------

-- a request of another addon's: its list, once it comes, starts the 15 minutes (as ours does)
local function others_asked()
    if ours then
        return
    end
    pending = {at = ns.now(), since = GetTime(), mark = list_mark() or false}
    if button then
        draw(button)
    end
end

local looking = false
local function on_event(_, event)
    if event == 'AUCTION_HOUSE_CLOSED' then
        -- (a request waited for stays waited for: its list may still come)
        if run then
            stop(L.SCAN_CLOSED)
        end
    elseif event == 'REPLICATE_ITEM_LIST_UPDATE' and pending and not run then
        -- (another addon's list, or ours after the house was closed: looked at once a second at most,
        -- and once more a second after the last of a burst)
        local now = GetTime()
        if now - last_look >= LOOK_EVERY then
            last_look = now
            if answered() and button then
                draw(button)
            end
        elseif not looking then
            looking = true
            C_Timer.After(LOOK_EVERY, function()
                looking = false
                if pending and not run then
                    last_look = GetTime()
                    if answered() and button then
                        draw(button)
                    end
                end
            end)
        end
    end
end

ns.on_login(function()
    local C = C_AuctionHouse
    if not (C and C.ReplicateItems and C.GetNumReplicateItems and C.GetReplicateItemInfo and C.GetReplicateItemLink) then
        return
    end
    frame = CreateFrame('Frame')
    frame:RegisterEvent('AUCTION_HOUSE_CLOSED')
    frame:RegisterEvent('REPLICATE_ITEM_LIST_UPDATE')
    frame:SetScript('OnEvent', on_event)
    -- (pcall: an error in the watcher stays in it, and no request fails by it: Trade Prince, watch_replicate)
    if hooksecurefunc then
        pcall(hooksecurefunc, C, 'ReplicateItems', function()
            pcall(others_asked)
        end)
    end
end)
