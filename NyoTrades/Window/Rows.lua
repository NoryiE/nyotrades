-- The window's table: the keys of the tab shown, its rows and their cells, and the order a
-- heading's click puts them in. (Window\Core.lua says which file of the window holds what.)
local _, ns = ...
local L = ns.L
local dash = ns.window_dash

local floor, max, min, type, tonumber, tostring = floor, max, min, type, tonumber, tostring
local strmatch, gsub, format, ipairs, pairs, sort = strmatch, gsub, format, ipairs, pairs, sort
-- (the window's parts from its earlier files: Core.lua says which file holds what)
local PAD, ROW_HEIGHT, DETAIL_WIDTH, TABLE_TOP = dash.PAD, dash.ROW_HEIGHT, dash.DETAIL_WIDTH, dash.TABLE_TOP
local CELLS, WARE_CELLS, DEAL_CELLS, TODAY_CELLS = dash.CELLS, dash.WARE_CELLS, dash.DEAL_CELLS, dash.TODAY_CELLS
local CELL_ORDER, SEEK_CELLS, SPARK_HEIGHT = dash.CELL_ORDER, dash.SEEK_CELLS, dash.SPARK_HEIGHT
local RANGES, QUESTION_MARK, GREEN, GRAY, ORANGE = dash.RANGES, dash.QUESTION_MARK, dash.GREEN, dash.GRAY, dash.ORANGE
local RED, WARE_COLOR, VERDICT_COLOR, VERDICT_EDGE = dash.RED, dash.WARE_COLOR, dash.VERDICT_COLOR, dash.VERDICT_EDGE
local LIVE_MARK, DATA_MARK, COLUMNS, today_list = dash.LIVE_MARK, dash.DATA_MARK, dash.COLUMNS, dash.today_list
local my_wares, watched_ware, WARE_SORT, PERIODS = dash.my_wares, dash.watched_ware, dash.WARE_SORT, dash.PERIODS
local bought_deals, bought_units, show_view = dash.bought_deals, dash.bought_units, dash.show_view
local item_info, parts, colored_name, new_plot = dash.item_info, dash.parts, dash.colored_name, dash.new_plot
local draw, stretch, remove, take_cursor_item = dash.draw, dash.stretch, dash.remove, dash.take_cursor_item
local text, fill, price_now, signed, sold_cell = dash.text, dash.fill, dash.price_now, dash.signed, dash.sold_cell
local fill_result, fill_auction, fill_ledger = dash.fill_result, dash.fill_auction, dash.fill_ledger
local fill_craft, fill_ware, fill_today = dash.fill_craft, dash.fill_ware, dash.fill_today

-- the keys of the tab shown, in its order; for the deals also why there are none (ns.deals)
local alerted, ALERT_AGAIN = {}, 600 -- [key] = when a fresh deal of it was last said aloud
-- The gear list at the auction house, while the rounds read its pieces (Pieces.lua, ns.pieces_on): its rows
-- are the pieces read, the rest of the data's waits to be read (dash.gear_waiting, the best first;
-- gear_waits the same as a set), as many as fill the rows in view (dash.gear_need, worked out as drawn;
-- one more page once the wheel is turned down at the list's end, dash.gear_target). A piece read once
-- this visit stays a row (gear_seen), also when its reading has aged; it is read again in view. nil
-- everywhere else: the list as ever, a piece of the data marked unchecked.
dash.gear_seen = {}
local gear_waits = {}
local function listed()
    dash.gear_waiting = nil
    if dash.view == 'today' then
        return today_list()
    elseif dash.view == 'watch' then
        -- (two lists, one under the other: what the player sells often, found by the ledger, and
        -- what they put on the list themselves; an item of both is said once, with the first)
        local keys = {'h:mine'}
        dash.ware_by = {['h:mine'] = {head = L.W_MINE, note = L.W_MINE_NOTE}, ['h:watch'] = {head = L.W_WATCHED, note = L.W_WATCHED_NOTE}}
        -- (in the order of a column whose heading was clicked: db.ware_sort its cell, db.ware_up
        -- the least first; an item without that figure last either way)
        local by = WARE_SORT[dash.db.ware_sort]
        local function ordered(list)
            if by then
                local place = {}
                for i, ware in ipairs(list) do
                    place[ware] = i
                end
                sort(list, function(a, b)
                    local x, y = by(a), by(b)
                    if x ~= y and x and y then
                        if dash.db.ware_up then
                            return x < y
                        end
                        return x > y
                    elseif (x == nil) ~= (y == nil) then
                        return y == nil
                    end
                    return place[a] < place[b]
                end)
            end
            return list
        end
        -- (what the player's own goods bring after the cut, and how much of it is advised to sell now)
        local total, to_sell = 0, 0
        for _, ware in ipairs(ordered(my_wares())) do
            keys[#keys + 1], dash.ware_by[ware.key] = ware.key, ware
            total = total + ware.held * ware.net
            to_sell = to_sell + (ware.verdict == 'sell' and ware.held * ware.net or 0)
        end
        dash.ware_by['h:mine'].total, dash.ware_by['h:mine'].to_sell = total, to_sell
        local hidden = 0
        for _ in pairs(type(dash.db.ware_hidden) == 'table' and dash.db.ware_hidden or {}) do
            hidden = hidden + 1
        end
        if hidden > 0 then
            dash.ware_by['h:mine'].note = format(L.W_MINE_HIDDEN, hidden)
        elseif #keys == 1 then
            dash.ware_by['h:mine'].note = L.W_MINE_NONE
        end
        keys[#keys + 1] = 'h:watch'
        local watched = {}
        for _, key in ipairs(dash.db.watch) do
            if not dash.ware_by[key] then
                watched[#watched + 1] = watched_ware(key)
            end
        end
        for _, ware in ipairs(ordered(watched)) do
            keys[#keys + 1], dash.ware_by[ware.key] = ware.key, ware
        end
        -- (with neither there is nothing to head: the list says how it fills)
        return (#keys > 2 or hidden > 0) and keys or {}
    elseif dash.view == 'bags' then
        local keys = {}
        dash.bag_of = {}
        -- (each with what the goods say of it: its price against its usual one, and the advice; whether
        -- a vendor gives more than a sale after the cut; and what all of them bring, and those to sell now)
        -- (the bank's goods remembered stand among them, a key once: units in the bags (count) and in
        -- the bank (bank) apart; Bank.lua. What the bank's units bring is summed apart, third)
        local total, to_sell, banked = 0, 0, 0
        local info = C_Item and C_Item.GetItemInfo or GetItemInfo
        local items, unpriced = ns.held_items()
        for i, item in ipairs(items) do
            keys[i], dash.bag_of[item.key] = item.key, item
            local ware = watched_ware(item.key)
            item.ware = ware.price and ware or nil
            local vendor = info and select(11, info(item.id))
            item.vendor = item.ware and type(vendor) == 'number' and vendor > (ware.net or 0) and vendor or nil
            -- (what selling them brings against what they cost: Selling.lua, ns.bag_gain; of the bags'
            -- and the bank's units together, the lots as Results.lua's held_lots takes them)
            local reading = item.ware and ns.live(item.key)
            item.gain = item.ware and ns.bag_gain(item.bank > 0 and {key = item.key, id = item.id, count = item.count + item.bank, ware = item.ware} or item,
                reading and reading.tiers) or nil
            if item.ware and not item.vendor then
                total = total + item.count * (ware.net or 0)
                to_sell = to_sell + (ware.verdict == 'sell' and item.count * (ware.net or 0) or 0)
                banked = banked + item.bank * (ware.net or 0)
            end
        end
        -- (and what no price is known of at all: listed last (dash.order), in no sum)
        for _, item in ipairs(unpriced or {}) do
            keys[#keys + 1], dash.bag_of[item.key] = item.key, item
        end
        ns.bag_sum = {total, to_sell, banked}
        return keys
    elseif dash.view == 'search' then
        local keys = {}
        dash.result_of = {}
        local list, status = ns.search_results()
        for i, result in ipairs(list or {}) do
            keys[i], dash.result_of[result.row] = result.row, result
        end
        return keys, not list and 'start' or status or (#keys == 0 and 'none' or nil)
    elseif dash.view == 'auctions' then
        local keys = {}
        dash.auction_of = {}
        local list, read = ns.own_auctions()
        -- (each entry a row of its own: a second entry of one auction ID has a key of its own; Auctions.lua)
        for i, auction in ipairs(list) do
            local key = auction.row or 'a' .. auction.id
            keys[i], dash.auction_of[key] = key, auction
        end
        return keys, not read and 'reading' or nil
    elseif dash.view == 'crafts' then
        local keys = {}
        dash.craft_of = {}
        -- (the profession chosen, and the learned alone unless all are asked for: CraftsTab.lua; the
        -- window's own filter, ns.crafts keeps every recipe)
        local list, why = dash.craft_filter(ns.crafts(true))
        for i, craft in ipairs(list) do
            keys[i], dash.craft_of[craft.key] = craft.key, craft
        end
        return keys, why
    elseif dash.view == 'results' then
        local keys = {}
        dash.ledger_of = {}
        local list
        list, dash.ledger_totals = ns.ledger_rows(PERIODS[dash.db.period] or nil)
        -- (by item, or by purchase: Results.lua's lots, kept with the items' rows by their own keys)
        COLUMNS.results = ns.results_by_lot() and COLUMNS.lots or COLUMNS.items
        if ns.results_by_lot() then
            list = ns.results_lots(PERIODS[dash.db.period] or nil)
        end
        for i, line in ipairs(list) do
            local key = line.lot and 'p' .. line.key or 'l' .. line.name
            keys[i], dash.ledger_of[key] = key, line
        end
        return keys
    elseif dash.view == 'learn' then
        return ns.learn.details and ns.learn_keys() or {}
    elseif dash.view == 'snipes' then
        -- (the hits first: Snipes.lua)
        return ns.snipe_rows()
    elseif dash.view ~= 'deals' then
        return {}
    end
    -- The deals, with that setting those the player's gold pays for: which are any, how far each is
    -- trusted, how many to buy. What the list and the side say of a deal is of the whole of it: a deal is
    -- never cut to the gold (Deals.lua).
    -- (the third list, the weekly plan: Window\WeekTab.lua)
    if ns.week_list_on() then
        COLUMNS.deals = COLUMNS.week
        return dash.week_listed()
    end
    -- (the fourth, the shopping plan: its lots as deals of the units planned; Window\PlanTab.lua)
    if ns.plan_list_on() then
        COLUMNS.deals = COLUMNS.plan
        return dash.plan_listed()
    end
    local budget = ns.budget()
    -- (the mass goods, or gear: the switch over the table, Gear.lua)
    COLUMNS.deals = ns.gear_list_on() and COLUMNS.gear or COLUMNS.mass
    local deals, why = (ns.gear_list_on() and ns.gear_deals or ns.deals)(budget)
    local keys = {}
    local before = dash.deal_of
    dash.deal_of = {}
    local waiting = ns.gear_list_on() and ns.pieces_on and ns.pieces_on() and {} or nil
    gear_waits = {}
    -- (a full scan finds many at once: of its deals SCAN_ALERTS are said aloud at most in one drawing,
    -- the rest in one line after them, with one sound for all)
    local SCAN_ALERTS = 3
    local scan_said, scan_more, scan_sounded = 0, 0, false
    for _, deal in ipairs(deals) do
        local shown = ns.deal_shown(deal)
        if shown and waiting and not deal.unverified then
            dash.gear_seen[deal.key] = true
        end
        if shown and waiting and deal.unverified and not dash.gear_seen[deal.key] then
            waiting[#waiting + 1], gear_waits[deal.key] = deal.key, true
        elseif shown then
            keys[#keys + 1], dash.deal_of[deal.key] = deal.key, deal
        end
        -- (a good deal a round has just found is said aloud, once in ALERT_AGAIN seconds: it is gone soon,
        -- and the player may be looking elsewhere. A full scan's only when the tab shows it.)
        local now = GetTime()
        if dash.db.alarm ~= false and deal.fresh and deal.safe and now - (alerted[deal.key] or -ALERT_AGAIN) >= ALERT_AGAIN
            and (shown or not deal.scan) then
            alerted[deal.key] = now
            if deal.scan and scan_said >= SCAN_ALERTS then
                scan_more = scan_more + 1
            else
                local name, link = item_info(deal.key)
                ns.say(format(L.DEAL_ALERT, link or name or deal.key, ns.money(deal.profit), deal.trust))
                scan_said = scan_said + (deal.scan and 1 or 0)
                if PlaySound and not (deal.scan and scan_sounded) then
                    PlaySound(SOUNDKIT and SOUNDKIT.TELL_MESSAGE or 3081, 'Master')
                end
                scan_sounded = scan_sounded or deal.scan ~= nil
            end
        end
    end
    if scan_more > 0 then
        ns.say(format(L.DEAL_ALERT_MORE, scan_more))
    end
    -- (a deal of single auctions the player is buying, one a click: with every one bought less of it is
    -- left, and what is left may be no deal any more by itself. It stays as it was until it is bought.)
    local buying_now = dash.selected and before[dash.selected]
    if buying_now and not dash.deal_of[dash.selected] and bought_units[dash.selected] and not bought_deals[dash.selected] then
        keys[#keys + 1], dash.deal_of[dash.selected] = dash.selected, buying_now
    end
    dash.gear_waiting = waiting
    -- (none read yet, the data's being read: said in the list, Frame.lua)
    return keys, why or (waiting and #keys == 0 and #waiting > 0 and 'reading') or (#keys == 0 and #deals > 0 and 'nosafe' or nil)
end

-- The pieces of the data the gear list wants read now (Pieces.lua reads them as rows in view, after
-- those): of those waiting, the best first, as many as the rows in view still lack. One read since the
-- list was drawn counts as a row already; one read as not listed is none; one left alone or failed is
-- passed over (the next is wanted instead). Empty everywhere but the gear list at the auction house.
-- Worked out once per change (a drawing, a reading, a piece's read over, one left alone coming due
-- again) and kept: the rounds ask at every step. With it: how many of the data's wait beyond them, not
-- read yet and still to be (dash.gear_counts).
local NONE = {}
local kept = {list = NONE, left = 0}
local function wanted_now()
    local draws, live_v, piece_v = dash.gear_draws or 0, ns.live_version(), ns.piece_version and ns.piece_version() or 0
    if kept.draws == draws and kept.live_v == live_v and kept.piece_v == piece_v and (kept.till == nil or GetTime() < kept.till) then
        return kept
    end
    local list, need, open, till = NONE, dash.gear_need or 0, 0, nil
    if dash.gear_waiting and #dash.gear_waiting > 0 then
        local now = GetTime()
        for _, key in ipairs(dash.gear_waiting) do
            local is_open, until_at = ns.piece_open(key, now)
            if is_open then
                open = open + 1
            elseif until_at then
                till = till and min(till, until_at) or until_at
            end
            if need > 0 and not ns.piece_gone(key) then
                if ns.live(key) then
                    need = need - 1
                elseif is_open then
                    list = list == NONE and {} or list
                    list[#list + 1], need = key, need - 1
                end
            end
        end
    end
    kept = {draws = draws, live_v = live_v, piece_v = piece_v, till = till, list = list, left = max(0, open - #list)}
    return kept
end
function ns.window_gear_wanted()
    return wanted_now().list
end

-- whether the gear list waits for a piece to fill a row (Live.lua draws it at once when it is read)
function ns.window_gear_waits(key)
    return dash.gear_waiting ~= nil and gear_waits[key] == true
end

-- How many rows in view the gear list still lacks that are being read (the wanted), and how many pieces
-- of the data wait beyond them, not read yet and still to be (the foot says so: Frame.lua); nil where it
-- shows every piece.
function dash.gear_counts()
    if not dash.gear_waiting then
        return
    end
    local now = wanted_now()
    return #now.list, now.left
end

-- (the window drawn: how often, for what is kept of its rows, Pieces.lua)
function ns.window_draws()
    return dash.gear_draws or 0
end

-- The rows in view the gear list wants filled, worked out once the list is drawn: those in view, or the
-- page more the wheel asked for at its end (dash.gear_target), less the rows it has. That page is let go
-- once it is filled, and when the tab, the list, its order or what it shows has changed since (gear_order).
local function gear_order()
    local by, up = dash.sorted_by()
    return dash.view .. ':' .. tostring(ns.gear_list_on()) .. ':' .. tostring(by) .. ':' .. tostring(up) .. ':' .. tostring(dash.db.gear_safe_only) .. ':' .. tostring(dash.db.risky)
end
function dash.gear_fit(keys)
    dash.gear_draws = (dash.gear_draws or 0) + 1
    if dash.gear_target and (not dash.gear_waiting or #keys >= dash.gear_target or dash.gear_target_of ~= gear_order()) then
        dash.gear_target, dash.gear_target_of = nil, nil
    end
    dash.gear_need = dash.gear_waiting and max(0, max(dash.first_row + dash.shown_rows(), dash.gear_target or 0) - #keys) or 0
end

-- The wheel turned down at the end of the gear list in view: one more page of its pieces is wanted read.
function dash.gear_wheel(delta)
    local keys, rows = dash.keys or {}, dash.shown_rows()
    if delta < 0 and dash.gear_waiting and #keys >= rows and dash.first_row + rows >= #keys then
        dash.gear_target, dash.gear_target_of = max(dash.gear_target or 0, #keys + rows), gear_order()
    end
end

-- Scrolled down the gear list (not at its top: there new rows come in place, the best seen at once), the
-- row at the top of the view stays there as rows are added or taken away (before: the keys as last
-- drawn; dash.first_row may have moved since, by the wheel).
function dash.gear_anchor(keys, before)
    local top = dash.gear_waiting and before and dash.first_row > 0 and before[dash.first_row + 1]
    if top then
        for i, key in ipairs(keys) do
            if key == top then
                dash.first_row = i - 1
                return
            end
        end
    end
end

-- The row the gear list chooses for one chosen that is gone: the one now in its place (before: the keys as
-- last drawn), else the last; nil elsewhere.
function dash.gear_in_place(keys, before, was)
    if not (dash.gear_waiting and before and was) then
        return
    end
    for i, key in ipairs(before) do
        if key == was then
            return keys[min(i, #keys)]
        end
    end
end

-- a row's cells are right-aligned under their headings, the last at the row's right end
local function place_cells(parent, make)
    local cells, before = {}, nil
    for _, i in ipairs(CELL_ORDER) do
        local cell = make(i)
        cell:SetWidth(CELLS[i])
        if before then
            cell:SetPoint('RIGHT', before, 'LEFT', -6, 0)
        else
            cell:SetPoint('RIGHT', parent, 'RIGHT', -4, 0)
        end
        cells[i], before = cell, cell
    end
    return cells
end

-- the cells as wide as the tab shown has them
local function size_cells(cells)
    local widths = dash.view == 'deals' and (COLUMNS.deals.widths or DEAL_CELLS) or dash.view == 'today' and TODAY_CELLS or dash.view == 'watch' and WARE_CELLS or dash.view == 'search' and SEEK_CELLS or COLUMNS[dash.view] and COLUMNS[dash.view].widths or CELLS
    for i, cell in ipairs(cells) do
        cell:SetWidth(widths[i])
    end
end

local function new_row(parent, index)
    local row = CreateFrame('Button', nil, parent)
    -- (from the window's left to the side at its right, so as wide as the window leaves it)
    row:SetHeight(ROW_HEIGHT)
    row:SetPoint('TOPLEFT', PAD, -(TABLE_TOP + (index - 1) * ROW_HEIGHT))
    row:SetPoint('TOPRIGHT', parent, 'TOPRIGHT', -(2 * PAD + DETAIL_WIDTH), -(TABLE_TOP + (index - 1) * ROW_HEIGHT))
    row:RegisterForClicks('LeftButtonUp', 'RightButtonUp')
    -- (stripe, chosen, hover: as the professions' window's rows; Look.lua)
    dash.look.row_ground(row, index)
    row.icon = row:CreateTexture(nil, 'ARTWORK')
    row.icon:SetSize(ROW_HEIGHT - 6, ROW_HEIGHT - 6)
    row.icon:SetPoint('LEFT', 4, 0)
    row.icon:SetTexCoord(.08, .92, .08, .92)
    row.cells = place_cells(row, function()
        return text(row, nil, 'RIGHT')
    end)
    -- (a watched item's small curve, in the place of its first cell)
    row.plot = new_plot(row, CELLS[1], SPARK_HEIGHT, 1)
    row.plot:SetPoint('RIGHT', row.cells[1], 'RIGHT', 0, 0)
    -- (a deal's edge: green for a safe one, orange for a risky one)
    row.grade = fill(row, 1, 1, 1, 1, 'ARTWORK')
    row.grade:SetSize(2, ROW_HEIGHT - 4)
    row.grade:SetPoint('LEFT', 0, 0)
    row.grade:Hide()
    row.name = text(row)
    row.name:SetPoint('LEFT', row.icon, 'RIGHT', 6, 0)
    -- (what is said after a name, "vendor", "unchecked": at the end of the name's room, as wide as its
    -- words; the name is cut before it, never the tag. Its right end goes where the name's would:
    -- Fleeting.lua, ns.deal_age)
    row.tag = text(row)
    row.tag:SetPoint('RIGHT', row.cells[6], 'LEFT', -8, 0)
    row.name:SetPoint('RIGHT', row.tag, 'LEFT', 0, 0)
    -- (a deal's age: how old the reading is that it stands on, a narrow column before the units; the
    -- name then ends before it: Fleeting.lua, ns.deal_age)
    row.age = text(row, 'GameFontHighlightSmall', 'RIGHT')
    row.age:SetWidth(ns.AGE_WIDTH)
    row.age:SetPoint('RIGHT', row.cells[6], 'LEFT', -6, 0)
    row.age:Hide()
    row:SetScript('OnClick', function(self, button)
        -- (an item let go on a row may come as a drop and as a click: the click is then not the row's)
        if take_cursor_item() or dash.taken_at == GetTime() then
            return
        elseif button == 'RightButton' and dash.view == 'search' and IsShiftKeyDown and IsShiftKeyDown() and dash.result_of[self.key] then
            -- (with Shift held: a favorite, or none any more)
            ns.favorite(dash.result_of[self.key], not ns.favorite(dash.result_of[self.key]))
            ns.watch_refresh()
        elseif dash.view == 'learn' then
            -- (a rule is chosen; of the figures over them one answers a click)
            if not ns.learn_click(self.key) and button ~= 'RightButton' then
                dash.selected = self.key
            end
            ns.watch_refresh()
        elseif button == 'RightButton' and dash.view == 'snipes' then
            -- (a snipe: off the list)
            ns.snipe_remove(self.key)
            ns.watch_refresh()
        elseif button == 'RightButton' and dash.view == 'results' and dash.ledger_of[self.key] and dash.ledger_of[self.key].lot then
            -- (a purchase: marked done, used or gone, or open again; Results.lua)
            ns.results_toggle_done(dash.ledger_of[self.key])
            ns.watch_refresh()
        elseif button == 'RightButton' then
            -- (a watched item is taken off its list, any other put on it)
            local result = dash.view == 'search' and dash.result_of[self.key]
            local key = result and result.key or not result and self.key
            if dash.view == 'auctions' then
                key = dash.auction_of[self.key] and dash.auction_of[self.key].key
            elseif dash.view == 'results' then
                key = dash.ledger_of[self.key] and dash.ledger_of[self.key].id and tostring(dash.ledger_of[self.key].id)
            elseif dash.view == 'crafts' then
                key = dash.craft_of[self.key] and dash.craft_of[self.key].item_key
            elseif dash.view == 'today' then
                key = dash.today_of[self.key] and dash.today_of[self.key].item
            end
            local ware = dash.view == 'watch' and dash.ware_by[self.key]
            if ware and ware.own then
                -- (one of the goods found by the ledger: left out of them from now on)
                if type(dash.db.ware_hidden) ~= 'table' then
                    dash.db.ware_hidden = {}
                end
                dash.db.ware_hidden[self.key] = true
                ns.say(format(L.W_HID, item_info(self.key) or self.key))
                ns.watch_refresh()
            elseif dash.view == 'watch' then
                remove(self.key)
            elseif key then
                local name = item_info(key)
                ns.say(format(ns.watch_add(key, true) and L.ADDED or L.ALREADY_ADDED, name or key))
            end
        elseif dash.view == 'watch' and dash.ware_by[self.key] and dash.ware_by[self.key].head then
            -- (the heading of the player's own goods: those left out are back)
            if self.key == 'h:mine' and type(dash.db.ware_hidden) == 'table' and next(dash.db.ware_hidden) then
                dash.db.ware_hidden = {}
                ns.watch_refresh()
            end
        elseif dash.view == 'today' and dash.today_of[self.key] then
            -- (the start page: a click goes to where the thing is done, with it chosen)
            local action = dash.today_of[self.key]
            -- (a list of the tab's own first: the Deals tab's weekly plan; not while something is bought,
            -- as Gear.lua's switch: the deal bought would leave the list)
            if action.list and ns.buying() then
                return
            elseif action.list then
                dash.db.deal_list, dash.reveal = action.list, true
            end
            show_view(action.view)
            dash.selected = action.select
            ns.watch_refresh()
        elseif not ns.buying() then
            -- (a purchase is of the result shown until it is over)
            -- (the row already chosen clicked again: its listings, unanswered, are asked for once more;
            -- only by a click, never by a drawing: Search.lua, ns.search_again)
            if button == 'LeftButton' and dash.selected == self.key then
                ns.search_again()
            end
            dash.selected = self.key
            ns.watch_refresh()
        end
    end)
    row:SetScript('OnReceiveDrag', take_cursor_item)
    -- (kept by the row: fill_row makes the tooltip anew by it)
    function row.show_item(self)
        if self.link then
            GameTooltip:SetOwner(self, 'ANCHOR_RIGHT')
            -- (a result that is gear with an ending: the tooltip of that very piece; the plain item's link
            -- would show the piece without its ending, and our lines would look for prices the plain item does
            -- not have. As the game's own auction house does it: by the link of one of its listings where the
            -- game has one, with its stats, else by its item, level and ending. The row tells our lines the
            -- key the piece's prices are under, where a listing's link or its name has told it: Search.lua,
            -- ns.search_key; Tooltip.lua, ns.tooltip_tell)
            local piece = self.piece
            local item_key = piece and piece.itemKey
            if item_key then
                ns.tooltip_tell(self, piece, ns.search_key(piece))
                local sample = C_AuctionHouse.GetItemKeySampleLink and C_AuctionHouse.GetItemKeySampleLink(item_key)
                if ns.item_link_usable(sample) then
                    GameTooltip:SetHyperlink(sample)
                elseif GameTooltip.SetItemKey then
                    GameTooltip:SetItemKey(item_key.itemID, item_key.itemLevel or 0, item_key.itemSuffix or 0,
                        C_AuctionHouse.GetItemKeyRequiredLevel and C_AuctionHouse.GetItemKeyRequiredLevel(item_key) or nil)
                else
                    GameTooltip:SetHyperlink(self.link)
                end
                ns.tooltip_told()
            else
                -- (nothing told of this one: a piece told before, whose leaving was missed, is forgotten)
                ns.tooltip_tell()
                GameTooltip:SetHyperlink(self.link)
            end
            -- (one of the player's goods: what its advice goes by)
            local ware = dash.view == 'watch' and dash.ware_by[self.key]
            for _, line in ipairs(ware and ware.lines or {}) do
                GameTooltip:AddLine(line, 1, 1, 1, true)
            end
            if ware then
                GameTooltip:AddLine(L.W_HINT, .6, .6, .6, true)
            end
            -- (in the Sell tab what its profit is of: the three figures, and of how many units; the row's
            -- own figures only, never an explanation of a column or of a cell's colour: the tooltip stays
            -- the item's)
            local gain = dash.view == 'bags' and dash.bag_of[self.key] and dash.bag_of[self.key].gain
            if gain then
                GameTooltip:AddLine(format(L.BAG_GAIN_LINES, ns.money(gain.net), ns.money(gain.cost),
                    (gain.profit < 0 and RED .. '-' or GREEN .. '+') .. ns.money(abs(gain.profit)) .. '|r'), 1, 1, 1, true)
                if gain.part then
                    GameTooltip:AddLine(format(L.BAG_GAIN_PART, gain.units, gain.of), .6, .6, .6, true)
                end
            end
            -- (a deal of an item whose deals go fast or stay: the sentence the side says; Fleeting.lua)
            local lasts = dash.view == 'deals' and dash.deal_of[self.key] and ns.fleeting_words(self.key, (item_info(self.key)))
            if lasts then
                local fast = ns.fleeting_of(self.key).kind == 'fast'
                GameTooltip:AddLine(lasts, 1, fast and .6 or 1, fast and .2 or 1, true)
            end
            GameTooltip:Show()
        end
    end
    row:SetScript('OnEnter', row.show_item)
    row:SetScript('OnLeave', function()
        ns.tooltip_tell()
        GameTooltip:Hide()
    end)
    return row
end

-- An item of the Sell tab's two count cells: the units in the bags (cell 7) and in the bank (cell 1),
-- each empty where there are none (Window\Core.lua's COLUMNS.bags)
local function held_cells(cells, carried)
    local bank = carried.bank or 0
    cells[7]:SetText(carried.count > 0 and tostring(carried.count) or '')
    cells[1]:SetText(bank > 0 and tostring(bank) or '')
end

local function fill_row(row, key)
    size_cells(row.cells)
    row.cells[6]:SetText('')
    row.cells[7]:SetText('')
    row.tag:SetText('')
    -- (a result of the search that is gear with an ending says so itself: SearchTab.lua)
    row.piece = nil
    -- (a deal's age, and its row the paler the older its reading; a deal bought dim; no age on the other
    -- tabs, the row whole: Fleeting.lua)
    ns.deal_age(row, dash.view == 'deals' and dash.deal_of[key] or dash.view == 'snipes' and ns.snipe_age_deal(key) or nil, bought_deals[key], key == dash.selected)
    if dash.view == 'snipes' then
        return ns.snipe_fill(row, key, key == dash.selected)
    elseif dash.view == 'deals' and ns.week_list_on() then
        return dash.fill_week(row, key)
    elseif dash.view == 'today' then
        return fill_today(row, key, dash.today_of[key])
    elseif dash.view == 'crafts' then
        return fill_craft(row, key, dash.craft_of[key])
    elseif dash.view == 'watch' then
        return fill_ware(row, key, dash.ware_by[key])
    elseif dash.view == 'search' then
        fill_result(row, key, dash.result_of[key])
        -- (the piece under the mouse, whose price key was not known yet when its tooltip was made)
        if row.piece and ns.tooltip_late(row, row.piece, ns.search_key(row.piece)) then
            row:show_item()
        end
        return
    elseif dash.view == 'auctions' then
        return fill_auction(row, key, dash.auction_of[key])
    elseif dash.view == 'results' then
        return fill_ledger(row, key, dash.ledger_of[key])
    elseif dash.view == 'learn' then
        return ns.learn_fill(row, key)
    end
    local name, link, quality, icon = item_info(key)
    local id = parts(key)
    local e, tsm = ns.price(key), ns.tsm(id, key)
    local cells = row.cells
    row.key, row.link = key, link
    row.icon:SetTexture(icon or QUESTION_MARK)
    row.chosen:SetShown(key == dash.selected)
    local deal = dash.view == 'deals' and dash.deal_of[key] or nil
    local carried = dash.view == 'bags' and dash.bag_of[key] or nil
    local mark = ''
    row.plot:Hide()
    if deal then
        mark = deal.live and LIVE_MARK or DATA_MARK
        -- how many, what one costs (the mean over the lot) and is listed for, what all of them make
        -- (of the whole deal, whatever the player can pay of it: that is on the side, under the button)
        local whole = deal
        cells[6]:SetText(deal.gear and '' or tostring(whole.units))
        cells[7]:SetText(ns.money(floor(whole.cost / whole.units + .5)))
        cells[1]:SetText(ns.money(whole.sell))
        cells[2]:SetText(GREEN .. '+' .. ns.money(whole.profit) .. '|r')
        cells[3]:SetText(whole.cost > 0 and floor(whole.profit / whole.cost * 100 + .5) .. '%' or '')
        -- (gear: the wait in days, a range; Gear.lua. A lot of the shopping plan: the guess till it is
        -- sold, Window\PlanTab.lua)
        cells[4]:SetText(deal.gear and ns.gear_wait_cell(deal) or deal.planned and dash.plan_time_cell(deal) or sold_cell(tsm))
        -- (the figure in its kind's color; the word for the kind is on the side)
        cells[5]:SetText(VERDICT_COLOR[deal.verdict] .. deal.trust .. '|r')
    elseif carried and carried.unpriced then
        -- (an item nothing knows a price of: how many; that no price is known is said after its name)
        held_cells(cells, carried)
        for i = 2, 5 do
            cells[i]:SetText(i == 2 and GRAY .. '-|r' or '')
        end
    elseif carried then
        local price, is_live = price_now(key)
        local ware = carried.ware
        -- (the price as the goods take it: without the bait a live reading may begin with)
        price = ware and ware.price or price
        mark = is_live and LIVE_MARK or DATA_MARK
        held_cells(cells, carried)
        cells[2]:SetText(price and ns.money(price) or GRAY .. L.WATCH_NO_PRICE .. '|r')
        -- (the profit of selling them at the price the side starts with; of a part of them marked "*",
        -- empty where no unit's cost is known: Selling.lua, ns.bag_gain)
        local gain = carried.gain
        cells[3]:SetText(gain and signed(gain.profit) .. (gain.part and GRAY .. '*|r' or '') or '')
        cells[4]:SetText(ware and ware.off and (ware.lone and not ware.jump and GRAY or ware.off >= ns.rule.sell_over and GREEN or ware.off <= ns.rule.hold_under and ORANGE or '|cffffffff') .. format('%+d%%', ware.off) .. '|r' or '')
        -- (what speaks for selling it now; a vendor who gives more than a sale after the cut says so instead)
        cells[5]:SetText(carried.vendor and GRAY .. L.W_VENDOR .. '|r' or ware and ware.verdict and WARE_COLOR[ware.verdict] .. L['W_' .. strupper(ware.verdict)] .. '|r' or '')
    else
        local series = ns.series(key)
        cells[1]:SetText('')
        if series then
            local first, last = stretch(series, RANGES[#RANGES])
            draw(row.plot, (ns.chart_points(series.values, first, last, CELLS[1], SPARK_HEIGHT)))
        else
            draw(row.plot, {})
        end
        cells[2]:SetText(e and e.market and ns.money(e.market) or GRAY .. L.WATCH_NO_PRICE .. '|r')
        cells[3]:SetText(ns.trend(e, tsm) or '')
        cells[4]:SetText(e and e.units and ns.count_text(e.units) or '')
        cells[5]:SetText(sold_cell(tsm))
    end
    -- (a deal a round found says so; how long ago its listings were read is in its age, ns.deal_age)
    local fresh = ''
    if deal and deal.vendor then
        fresh = '  ' .. GREEN .. L.DEAL_VENDOR .. '|r' .. (deal.unverified and '  ' .. GRAY .. L.DEAL_UNCHECKED .. '|r' or '')
    elseif deal and deal.unverified then
        fresh = '  ' .. GRAY .. L.DEAL_UNCHECKED .. '|r'
    elseif deal and deal.fresh then
        fresh = '  ' .. ORANGE .. L.DEAL_FRESH .. '|r'
    elseif carried and carried.unpriced then
        fresh = '  ' .. GRAY .. L.BAG_NO_PRICE .. '|r'
    end
    row.name:SetText(mark .. colored_name(name, quality, key))
    row.tag:SetText(fresh)
    row.grade:SetShown(deal ~= nil)
    if deal then
        local edge = VERDICT_EDGE[deal.verdict]
        row.grade:SetColorTexture(edge[1], edge[2], edge[3], .9)
    end
    row:Show()
end

-- A list in the order of a column whose heading was clicked (cell 0: the name): the most first, at the
-- next click the least, at the one after as it came (a name: A first, then Z). What is ordered by is
-- kept by tab (db.sort_by, db.sort_up; the goods' own in db.ware_sort, db.ware_up, as they were).
do
    local function sold_of(id, key)
        local tsm = key and ns.tsm(id, key)
        return tsm and tsm.sold or nil
    end
    -- (a trend is said as text, "+38%": its figure)
    local function trend_of(key)
        local said = key and ns.trend(ns.price(key), ns.tsm(parts(key), key))
        return said and tonumber(strmatch(gsub(gsub(said, '|c%x%x%x%x%x%x%x%x', ''), '|r', ''), '([+-]?%d+)%%')) or nil
    end
    local function lower(name)
        return name and strlower(name) or nil
    end
    local ADVICE_RANK = {sell = 4, fair = 3, hold = 2, buy = 1}
    -- what a row is ordered by, by tab and cell: of the row's key; nil for a row without that figure
    local VALUE = {
        deals = function(cell, key)
            local deal = dash.deal_of[key]
            local whole = deal
            if cell == 0 then return lower((item_info(key))) end
            -- (gear has no units column)
            if cell == 6 and deal.gear then return nil end
            if cell == 6 then return whole.units end
            if cell == 7 then return whole.cost / max(whole.units, 1) end
            if cell == 1 then return whole.sell end
            if cell == 2 then return whole.profit end
            if cell == 3 then return whole.cost > 0 and whole.profit / whole.cost or nil end
            if cell == 4 and deal.gear then return deal.wait and deal.wait[2] or nil end
            -- (a lot of the shopping plan: its guess, the longest first)
            if cell == 4 and deal.planned then return deal.secs end
            if cell == 4 then return sold_of(parts(key), key) end
            if cell == 5 then return tonumber(deal.trust) end
        end,
        bags = function(cell, key)
            local carried = dash.bag_of[key]
            local ware = carried.ware
            local price = cell == 2 and (ware and ware.price or price_now(key)) or nil
            if cell == 0 then return lower((item_info(key))) end
            -- (the bags' units, and the bank's: none counts 0)
            if cell == 7 then return carried.count end
            if cell == 1 then return carried.bank or 0 end
            if cell == 2 then return price end
            if cell == 3 then return carried.gain and carried.gain.profit or nil end
            if cell == 4 then return ware and ware.off or nil end
            if cell == 5 then return carried.vendor and 0 or ware and ADVICE_RANK[ware.verdict] or nil end
        end,
        search = function(cell, key)
            local result = dash.result_of[key]
            if cell == 0 then
                local info = ns.search_info(result)
                return lower(info and info.name)
            end
            if cell == 2 then return result.price > 0 and result.price or nil end
            if cell == 3 then return ns.result_off(result) end
            if cell == 4 then return result.units end
            if cell == 5 then return sold_of(result.id, ns.search_key(result)) end
        end,
        auctions = function(cell, key)
            local auction = dash.auction_of[key]
            if cell == 0 then return lower((item_info(auction.key))) end
            if cell == 7 then return auction.count end
            if cell == 1 then return auction.price end
            if cell == 2 then return not auction.sold and ns.auction_off(auction) or nil end
            if cell == 3 then return not auction.sold and ns.auction_left(auction) or nil end
            if cell == 4 then return ns.auction_advice(auction, true) end
            if cell == 5 then return select(2, ns.auction_advice(auction)) end
            if cell == 6 then
                local facts = ns.undercut_facts(auction)
                return facts and facts.percent or nil
            end
        end,
        crafts = function(cell, key)
            local craft = dash.craft_of[key]
            if cell == 0 then return lower(craft.name) end
            if cell == 1 then return craft.can end
            if cell == 2 then return craft.sell end
            if cell == 3 then return craft.profit end
            if cell == 4 then return craft.percent end
            if cell == 5 then return craft.sold end
        end,
        results = function(cell, key)
            local line = dash.ledger_of[key]
            if line.lot then return ns.results_value(cell, line) end
            if cell == 0 then return lower(line.name) end
            if cell == 1 then return line.bought end
            if cell == 2 then return line.spent end
            if cell == 3 then return line.sold end
            if cell == 4 then return line.earned end
            if cell == 5 then return line.profit end
        end,
    }
    WARE_SORT[0] = function(ware)
        return lower((item_info(ware.key)))
    end

    -- whether the tab shown can be ordered by that cell
    function dash.sorts(cell)
        if dash.view == 'watch' then
            return WARE_SORT[cell] ~= nil
        end
        return VALUE[dash.view] ~= nil and (cell == 0 or (COLUMNS[dash.view][cell] or false) ~= false)
    end

    -- the cell the tab shown is ordered by (nil: as it came), and whether the least is first
    function dash.sorted_by()
        if dash.view == 'watch' then
            return dash.db.ware_sort, dash.db.ware_up
        end
        -- (the gear list its own order, under 'gear'; the weekly plan under 'week', the shopping plan under 'plan')
        local list = dash.view == 'deals' and (ns.week_list_on() and 'week' or ns.plan_list_on() and 'plan' or ns.gear_list_on() and 'gear') or dash.view
        return type(dash.db.sort_by) == 'table' and dash.db.sort_by[list] or nil, type(dash.db.sort_up) == 'table' and dash.db.sort_up[list] or nil
    end

    -- a click on a heading
    function dash.sort_click(cell)
        if not dash.sorts(cell) or ns.buying() then
            return
        end
        local by, up = dash.sorted_by()
        if by ~= cell then
            by, up = cell, nil
        elseif not up then
            up = true
        else
            by, up = nil, nil
        end
        if dash.view == 'watch' then
            dash.db.ware_sort, dash.db.ware_up = by, up
        else
            dash.db.sort_by = type(dash.db.sort_by) == 'table' and dash.db.sort_by or {}
            dash.db.sort_up = type(dash.db.sort_up) == 'table' and dash.db.sort_up or {}
            local list = dash.view == 'deals' and (ns.week_list_on() and 'week' or ns.plan_list_on() and 'plan' or ns.gear_list_on() and 'gear') or dash.view
            dash.db.sort_by[list], dash.db.sort_up[list] = by, up
        end
        dash.selected, dash.first_row = nil, 0
        -- (the search by price or name, or no longer: asked anew in that order)
        if dash.view == 'search' and ns.search_results() and (cell == 0 or cell == 2) then
            dash.seek.go(nil, dash.seek.by.favorites)
        end
        ns.watch_refresh()
    end

    -- the keys of the tab shown in that order (the goods order themselves, under their headings)
    function dash.order(keys)
        local by, up = dash.sorted_by()
        local value = dash.view == 'deals' and ns.week_list_on() and dash.week_value or VALUE[dash.view]
        if not (by and value) or #keys < 2 then
            return keys
        end
        -- (a name the other way round: A first)
        if by == 0 then
            up = not up
        end
        local of, place = {}, {}
        for i, key in ipairs(keys) do
            of[key], place[key] = value(by, key), i
        end
        -- (of the bags what no price is known of stays last, whatever the order)
        local last = {}
        for _, key in ipairs(dash.view == 'bags' and keys or {}) do
            last[key] = dash.bag_of[key] and dash.bag_of[key].unpriced or nil
        end
        sort(keys, function(a, b)
            local x, y = of[a], of[b]
            if (last[a] or false) ~= (last[b] or false) then
                return last[b] == true
            elseif x ~= y and x and y then
                if up then
                    return x < y
                end
                return x > y
            elseif (x == nil) ~= (y == nil) then
                return y == nil
            end
            return place[a] < place[b]
        end)
        return keys
    end
end

-- (what the window's other files use of this one)
dash.listed, dash.place_cells, dash.size_cells, dash.new_row = listed, place_cells, size_cells, new_row
dash.fill_row = fill_row
