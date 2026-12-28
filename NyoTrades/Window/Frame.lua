-- The window's frame: built when first opened, drawn anew (ns.watch_refresh), shown and hidden;
-- the status line, and what Live.lua reads of the window. (Window\Core.lua says which file of
-- the window holds what.)
local _, ns = ...
local L = ns.L
local dash = ns.window_dash

local floor, ceil, min, max, type, tonumber, tostring = floor, ceil, min, max, type, tonumber, tostring
local format, ipairs, pairs, tinsert = format, ipairs, pairs, tinsert
-- (the window's parts from its earlier files: Core.lua says which file holds what)
local WIDTH, PAD, HEADER, FOOTER, ROW_HEIGHT = dash.WIDTH, dash.PAD, dash.HEADER, dash.FOOTER, dash.ROW_HEIGHT
local DETAIL_WIDTH, TABLE_TOP, HEIGHT, LEAST_HEIGHT = dash.DETAIL_WIDTH, dash.TABLE_TOP, dash.HEIGHT, dash.LEAST_HEIGHT
local MOST_WIDTH, MOST_HEIGHT, LEAST_SCALE = dash.MOST_WIDTH, dash.MOST_HEIGHT, dash.LEAST_SCALE
local MOST_SCALE, SCALE_STEP, CUT, HEADING = dash.MOST_SCALE, dash.SCALE_STEP, dash.CUT, dash.HEADING
local LIVE_MARK, VIEWS, ICONS, NEEDS_HOUSE = dash.LIVE_MARK, dash.VIEWS, dash.ICONS, dash.NEEDS_HOUSE
local COLUMNS, PERIODS, bought_deals, today_skip = dash.COLUMNS, dash.PERIODS, dash.bought_deals, dash.today_skip
local shown_rows, show_view, listed, row_item = dash.shown_rows, dash.show_view, dash.listed, dash.row_item
local colored_name, day_text, new_plot, draw = dash.colored_name, dash.day_text, dash.new_plot, dash.draw
local watch_key, take_cursor_item, text, fill = dash.watch_key, dash.take_cursor_item, dash.text, dash.fill
local place_cells, size_cells, new_row, signed = dash.place_cells, dash.size_cells, dash.new_row, dash.signed
local fill_row, new_detail, undercut_advice = dash.fill_row, dash.new_detail, dash.undercut_advice
local deal_result, FRESH, fill_detail = dash.deal_result, dash.FRESH, dash.fill_detail

local rows

-- The line at the foot's right: whose prices these are and how old, how far the live readings of the
-- tab are (Live.lua: those of its items that have one, of how many), and why they wait while another
-- uses the auction house (the seconds counted down: Live.lua draws this line alone, ns.window_status)
function dash.status()
    local made = ns.prices_made()
    -- (without the fetcher's data the prices are TradeSkillMaster's, where it is there)
    -- (the data of another game, or where houses go by realm none for this character's: said first)
    local reason = ns.prices_why and ns.prices_why()
    reason = reason == 'game' and L.STATUS_FOOT_GAME or reason == 'nohouse' and ns.game.realms and L.STATUS_FOOT_REALM or nil
    local status = ns.prices_alone() and (ns.tsm_here() and L.STATUS_ALONE or L.STATUS_OWN)
        or made and format(L.STATUS_DATA, ns.age_text(ns.now() - made)) or ns.tsm_here() and L.STATUS_ALONE or reason or L.WATCH_NO_DATA
    if reason and status ~= reason then
        status = reason .. '  ·  ' .. status
    end
    local at, of, scanning, why, left = ns.live_round()
    -- (listening to the snipes: what and how often each is read, instead of the tab's count; Snipes.lua)
    local listening = ns.snipe_status()
    if listening then
        status = status .. '  ·  ' .. listening
    elseif scanning then
        status = status .. '  ·  ' .. L.LIVE_SCAN
    elseif at and of > 0 then
        status = status .. '  ·  ' .. format(L.LIVE_ROUND, at, of)
    end
    -- (the gear list at the auction house: how many pieces are read to fill its rows in view, else how
    -- many more wait to be read as it is scrolled; Window\Rows.lua)
    local missing, left_over = dash.gear_counts()
    if missing and missing > 0 then
        status = status .. '  ·  ' .. (missing == 1 and L.GEAR_READ_MORE_ONE or format(L.GEAR_READ_MORE, missing))
    elseif left_over and left_over > 0 then
        status = status .. '  ·  ' .. (left_over == 1 and L.GEAR_READ_LEFT_ONE or format(L.GEAR_READ_LEFT, left_over))
    end
    if why then
        status = status .. '  ·  ' .. (why == 'page' and L.LIVE_WAIT_PAGE or why == 'search' and L.LIVE_WAIT_SEARCH or why == 'server' and L.LIVE_WAIT_THROTTLE
            or left and format(L.LIVE_WAIT_OTHER, max(1, ceil(left))) or L.LIVE_WAIT_SERVER)
    end
    -- (a full scan under way, or how old the last one is while its readings count: Scan.lua)
    dash.frame.status:SetText(ns.scan_status(status))
    -- (a longer or shorter line: the top's first row fitted anew, Header.lua)
    ns.header_refit()
end
function ns.window_status()
    if dash.frame and dash.frame:IsShown() then
        dash.status()
    end
end

-- The price keys of the tab's rows as last drawn, for what the live readings read first (Live.lua):
-- those in view first, then the rest in their order. The deals (the shopping plan: its lots), the bags
-- and the goods are their rows' items; the player's auctions those up; the start page its tips' items; the professions the
-- items made and their materials of the recipes in view alone (there are hundreds). The search,
-- the results and the companion's tab give none. Second value: how many of them are those in view.
function ns.window_items()
    local keys, out, seen = dash.keys_view == dash.view and dash.keys or {}, {}, {}
    local function add(key)
        if type(key) == 'string' and not seen[key] then
            seen[key], out[#out + 1] = true, key
        end
    end
    local function of(key)
        if dash.view == 'deals' or dash.view == 'snipes' or dash.view == 'bags' and dash.bag_of[key] and not dash.bag_of[key].unpriced then
            add(key)
        elseif dash.view == 'auctions' then
            local auction = dash.auction_of[key]
            add(auction and not auction.sold and auction.key or nil)
        elseif dash.view == 'watch' then
            add(dash.ware_by[key] and not dash.ware_by[key].head and key or nil)
        elseif dash.view == 'today' then
            add(dash.today_of[key] and dash.today_of[key].item)
        elseif dash.view == 'crafts' and dash.craft_of[key] then
            add(dash.craft_of[key].item and tostring(dash.craft_of[key].item))
            for _, reagent in ipairs(dash.craft_of[key].reagents or {}) do
                add(tostring(reagent[1]))
            end
        end
    end
    local last = min(#keys, dash.first_row + shown_rows())
    for i = dash.first_row + 1, last do
        of(keys[i])
    end
    -- (the weekly plan, up to 300 items: the rows in view and the one chosen, no more; Window\WeekTab.lua)
    local week = dash.view == 'deals' and ns.week_list_on()
    if week and dash.selected and dash.week_of[dash.selected] then
        of(dash.selected)
    end
    local in_view = #out
    for i = 1, dash.view ~= 'crafts' and not week and #keys or 0 do
        of(keys[i])
    end
    return out, in_view
end

-- The price key of the item chosen on a tab whose side the search does not read (it reads the chosen
-- deal, item of the bags, auction and result itself: ns.search_focus), for the live readings to read
-- it first (Live.lua); nil on the others, and where a rule or a figure is chosen.
function ns.window_selected()
    if not dash.selected then
        return
    elseif dash.view == 'watch' then
        return dash.ware_by[dash.selected] and not dash.ware_by[dash.selected].head and dash.selected or nil
    elseif dash.view == 'crafts' then
        return dash.craft_of[dash.selected] and dash.craft_of[dash.selected].item and tostring(dash.craft_of[dash.selected].item) or nil
    elseif dash.view == 'today' then
        return dash.today_of[dash.selected] and dash.today_of[dash.selected].item or nil
    elseif dash.view == 'deals' and ns.week_list_on() then
        -- (the weekly plan: an item as a watched one, read by the rounds)
        return dash.week_of[dash.selected] and dash.selected or nil
    elseif dash.view == 'snipes' then
        -- (a snipe with a hit is read by the search, for the buy button)
        return not ns.snipe_deal(dash.selected) and dash.selected or nil
    end
end

-- everything in the window drawn anew; nothing while it is closed
function ns.watch_refresh()
    if not (dash.frame and dash.frame:IsShown()) then
        return
    end
    local here = ns.at_house()
    -- (a tab that lives on the auction house, away from it: the deals for now. The tab stays the one
    -- remembered, and is back at the auction house unless the player has chosen another since.)
    if NEEDS_HOUSE[dash.view] and not here then
        local away = dash.view
        show_view('deals')
        dash.db.view, ns.view_away = away, away
    elseif here and ns.view_away and dash.view == 'deals' then
        show_view(ns.view_away)
    end
    local keys, why = listed()
    keys = dash.order(keys)
    -- (the rows as last drawn: the gear list at the auction house keeps its top row and its row chosen by
    -- them, Rows.lua)
    local before = dash.keys_view == dash.view and dash.keys or nil
    dash.gear_anchor(keys, before)
    -- (the rows as shown, for what the live readings read first: ns.window_items)
    dash.keys, dash.keys_view = keys, dash.view
    -- (an item searched for from the companion's list: chosen once it is among the results; given up
    -- when the search is through without it, or another tab is shown)
    if dash.pick then
        for _, key in ipairs(dash.view == 'search' and keys or {}) do
            if dash.result_of[key].key == dash.pick then
                dash.selected, dash.pick, dash.reveal = key, nil, true
                break
            end
        end
        if dash.view ~= 'search' or why ~= 'busy' then
            dash.pick = nil
        end
    end
    -- (a thing chosen from the companion's lists: the rows scrolled so that it is among them)
    if dash.reveal then
        dash.reveal = nil
        for i, key in ipairs(keys) do
            if key == dash.selected then
                dash.first_row = i > shown_rows() and i - shown_rows() or 0
                break
            end
        end
    end
    dash.first_row = max(0, min(dash.first_row, #keys - shown_rows()))
    -- (the search scrolled to its end: more of it, when the auction house has more)
    local more = dash.view == 'search' and select(3, ns.search_results())
    if more and #keys > 0 and dash.first_row + shown_rows() >= #keys then
        ns.search_more()
    end
    -- (an item of the Sell tab whose last units in the bags were posted while the bank holds more: its row
    -- stays, but it is gone as from the bags (dash.bag_left: the item chosen at the last drawing, while
    -- its bags held some); on to the next to sell, as for a row gone)
    local emptied = dash.view == 'bags' and dash.selected ~= nil and dash.bag_left == dash.selected and dash.bag_of[dash.selected] ~= nil
        and dash.bag_of[dash.selected].count <= 0
    if not dash.selected or emptied or (dash.view == 'deals' and not (ns.week_list_on() and dash.week_of or dash.deal_of)[dash.selected]) or (dash.view == 'bags' and not dash.bag_of[dash.selected])
        or (dash.view == 'search' and not dash.result_of[dash.selected]) or (dash.view == 'auctions' and not dash.auction_of[dash.selected])
        or (dash.view == 'results' and not dash.ledger_of[dash.selected]) or (dash.view == 'crafts' and not dash.craft_of[dash.selected]) or (dash.view == 'watch' and not (dash.ware_by[dash.selected] and not dash.ware_by[dash.selected].head))
        or (dash.view == 'today' and not dash.today_of[dash.selected]) or (dash.view == 'learn' and not ns.learn.of[dash.selected]) then
        local gone, was = dash.selected ~= nil, dash.selected
        dash.selected = keys[dash.first_row + 1]
        -- (of what was learned a rule, not a figure over them)
        if dash.view == 'learn' then
            dash.selected = ns.learn.first
        end
        -- (on the start page a thing to do, not a figure of the overview)
        for _, key in ipairs(dash.view == 'today' and keys or {}) do
            if not dash.today_of[key].info then
                dash.selected = key
                break
            end
        end
        -- (an item posted and gone from the bags: on to the next that is advised to sell, of those in
        -- the bags: one only in the bank cannot be posted)
        for _, key in ipairs(dash.view == 'bags' and gone and keys or {}) do
            local item = dash.bag_of[key]
            if item.ware and item.ware.verdict == 'sell' and not item.vendor and item.count > 0 then
                dash.selected = key
                break
            end
        end
        -- (of the goods an item, not a heading)
        for i = dash.view == 'watch' and 1 or #keys + 1, #keys do
            local key = keys[max(dash.first_row + 1, i)]
            if key and not dash.ware_by[key].head then
                dash.selected = key
                break
            end
            dash.selected = nil
        end
        -- (an auction taken down: on to the next that is better taken down, so one click after another does it)
        for _, key in ipairs(dash.view == 'auctions' and gone and keys or {}) do
            if select(2, undercut_advice(dash.auction_of[key])) == 'cancel' then
                dash.selected = key
                break
            end
        end
        -- (of the deals the best not bought yet: a purchase goes on to the next)
        for _, key in ipairs(dash.view == 'deals' and keys or {}) do
            if not bought_deals[key] then
                dash.selected = key
                break
            end
        end
        -- (the gear list at the auction house: the row now in the place of the one gone, Rows.lua)
        -- (not one bought just now: the choice above passed it over)
        local in_place = gone and dash.gear_in_place(keys, before, was)
        if in_place and not bought_deals[in_place] then
            dash.selected = in_place
        end
    end
    dash.bag_left = dash.view == 'bags' and dash.selected and dash.bag_of[dash.selected] and dash.bag_of[dash.selected].count > 0 and dash.selected or nil
    -- (the Deals tab: the prices of the deal chosen under its list, which then has fewer rows; the row
    -- chosen stays in view; with it gone the list grows: no empty rows at its end)
    dash.deal_panel = dash.tiers.deal_shown()
    dash.first_row = max(0, min(dash.first_row, #keys - shown_rows()))
    if dash.deal_panel then
        for i, key in ipairs(keys) do
            if key == dash.selected and i > dash.first_row + shown_rows() then
                dash.first_row = i - shown_rows()
                break
            end
        end
    end
    -- (the gear list at the auction house: how many of its rows in view are still to be read, Rows.lua)
    dash.gear_fit(keys)
    -- (the listings of what is chosen are read: a result of the search, or a deal to buy)
    if dash.view == 'search' then
        ns.search_focus(dash.result_of[dash.selected])
    else
        ns.search_focus(dash.view == 'deals' and dash.selected and deal_result(dash.deal_of[dash.selected])
            or dash.view == 'snipes' and dash.selected and deal_result((ns.snipe_deal(dash.selected)))
            or dash.view == 'bags' and dash.selected and deal_result(dash.bag_of[dash.selected]) or ns.auction_result(dash.view == 'auctions' and dash.selected and dash.auction_of[dash.selected]),
            (dash.view == 'bags' or dash.view == 'auctions') and FRESH or nil)
    end
    -- (what was read of an auction's item with an ending, which the rounds do not read, says how the
    -- auction stands as a round's reading would. Only where its link said no piece ("id.ending"): one
    -- whose key is the piece's has the rows of that very piece written by the search itself, Search.lua,
    -- not every row of the game's key)
    do
        local focused, reading = ns.search_focused(), ns.search_reading()
        if focused and focused.own and reading and focused.put ~= reading and focused.live and focused.live ~= focused.key then
            focused.put = reading
            local copy = {}
            for i, tier in ipairs(reading.tiers) do
                copy[i] = {tier[1], tier[2], tier[3]}
            end
            ns.live_put(focused.live, copy, reading.units)
        end
    end
    dash.frame.search:SetShown(dash.view == 'search')
    -- (the companion's tab as it opens: its words and lists in the place of the table and the side)
    local talk = dash.view == 'learn' and not ns.learn.details
    dash.frame.heads:SetShown(not talk)
    dash.frame.learn_button:SetShown(dash.view == 'learn')
    dash.frame.learn_button.label:SetText(talk and L.ADV_DETAILS or L.ADV_BACK)
    -- (the search has the game's categories at its left: the table begins after them)
    dash.seek.show(dash.view == 'search')
    local indent = dash.view == 'search' and dash.seek.width() or 0
    -- (the Deals tab's headings a row down: the switch between its lists stands alone over them; the
    -- Professions tab's too, for its sub-tabs: CraftsTab.lua)
    local drop = (dash.view == 'deals' or dash.view == 'crafts') and ROW_HEIGHT or 0
    if dash.frame.heads.indent ~= indent or dash.frame.heads.drop ~= drop then
        dash.frame.heads.indent, dash.frame.heads.drop = indent, drop
        dash.frame.heads:SetPoint('TOPLEFT', PAD + indent, -(HEADER + 4 + drop))
        dash.frame.heads:SetPoint('TOPRIGHT', dash.frame, 'TOPRIGHT', -(2 * PAD + DETAIL_WIDTH), -(HEADER + 4 + drop))
    end
    dash.frame.classic:SetShown(here)
    dash.frame.item:ClearAllPoints()
    -- (the Deals tab: its two lists' switch over the headings; Gear.lua)
    ns.gear_switch_draw(dash.frame.gear_switch, dash.view == 'deals')
    -- (no sub-tabs where crafting is off: only its sentence; Game.lua)
    dash.craft_switch_draw(dash.frame.craft_switch, dash.view == 'crafts' and ns.game.crafting)
    if dash.view == 'search' and dash.seek.button then
        dash.frame.item:SetPoint('LEFT', dash.seek.button, 'RIGHT', 10, 0)
    else
        dash.frame.item:SetPoint('LEFT', dash.frame.heads, 'LEFT', dash.view == 'search' and 280 or 28, 0)
    end
    for name, tab in pairs(dash.frame.tabs) do
        local off = NEEDS_HOUSE[name] and not here
        tab.off = off
        -- (the Snipes tab says a hit while listening, from any tab: Snipes.lua)
        tab.label:SetText((off and '|cff555555' or name == dash.view and '|cffffd100' or '|cffc0c0c0') .. tab.name .. (name == 'snipes' and ns.snipe_tab_mark() or '') .. '|r')
        if name == 'snipes' then
            ns.snipe_tab_draw(tab)
            -- (its count makes its word wider: the row of tabs fitted anew where it changed, as built)
            local full = 8 + 16 + 6 + (tonumber((tab.label:GetStringWidth())) or 60) + 8
            if full ~= tab.full then
                tab.full = full
                ns.header_tabs(dash.frame, dash.frame.tab_list)
            end
        end
        tab.icon:SetDesaturated(name ~= dash.view)
        tab.icon:SetAlpha(off and .3 or name == dash.view and 1 or .75)
        tab.under:SetShown(name == dash.view)
    end
    size_cells(dash.frame.columns)
    for i, heading in ipairs(dash.frame.columns) do
        local name = COLUMNS[dash.view] and COLUMNS[dash.view][i]
        heading:SetText(name and (dash.sorted_by() == i and HEADING or '') .. L[name] or '')
    end
    dash.frame.item:SetText((dash.sorted_by() == 0 and HEADING or '') .. L.COL_ITEM)
    dash.frame.age_head:SetShown(dash.view == 'deals' and not ns.week_list_on() or dash.view == 'snipes')
    -- (the line under the list from the left; the companion's tab ends it before the foot's buttons)
    if dash.view == 'watch' then
        dash.frame.empty:SetText(L.WARES_EMPTY)
        local mine = dash.ware_by['h:mine']
        dash.frame.hint:SetText((mine and (mine.total or 0) > 0 and format(L.WARES_SUM, ns.money(mine.total), ns.money(mine.to_sell)) .. '  \194\183  ' or '') .. L.WARES_HINT)
    elseif dash.view == 'bags' then
        dash.frame.empty:SetText(L.BAGS_EMPTY)
        local sum = ns.bag_sum
        -- (what the bank's goods bring said apart, with how old its reading is; where it was never read
        -- for this character, that it is read when opened; nothing where the client has no bank to read)
        local bank, age = ns.bank_state(), ns.bank_age()
        local banked = sum and (sum[3] or 0) > 0 and ns.money(sum[3])
        bank = bank == 'never' and L.BANK_NEVER or bank ~= 'none' and (banked and (age and format(L.BANK_SUM_AGE, banked, age) or format(L.BANK_SUM, banked))
            or age and format(L.BANK_AGE, age)) or nil
        dash.frame.hint:SetText((sum and sum[1] > 0 and format(L.BAGS_SUM, ns.money(sum[1]), ns.money(sum[2])) .. '  \194\183  ' or '')
            .. (bank and dash.GRAY .. bank .. '|r  \194\183  ' or '') .. format(L.LIVE_HINT, LIVE_MARK))
    elseif dash.view == 'search' then
        dash.frame.empty:SetText(why == 'busy' and L.SEARCHING or why == 'failed' and L.SEARCH_FAILED or why == 'none' and (dash.seek.by.favorites and L.SEARCH_NO_FAVORITES or L.SEARCH_NONE) or L.SEARCH_START)
        dash.frame.hint:SetText(L.SEARCH_HINT)
    elseif dash.view == 'auctions' then
        dash.frame.empty:SetText(why == 'reading' and L.AUCTIONS_READING or L.AUCTIONS_NONE)
        -- (with auctions up: the gold that lies in them, and what the sold ones bring from the mailbox)
        local up, waiting = 0, 0
        for _, auction in ipairs((ns.own_auctions())) do
            -- (a sold one's whole as the game says it, the cut taken off that: Auctions.lua)
            local worth = auction.total or (auction.price or 0) * (auction.count or 0)
            if auction.sold then
                waiting = waiting + floor(worth * (100 - CUT) / 100)
            else
                up = up + worth
            end
        end
        dash.frame.hint:SetText(up + waiting > 0 and format(L.AUCTIONS_TIED, ns.money(up), ns.money(waiting)) or L.AUCTIONS_HINT)
    elseif dash.view == 'learn' then
        dash.frame.empty:SetText('')
        dash.frame.hint:SetText(talk and L.ADV_HINT or ns.learn_hint())
    elseif dash.view == 'today' then
        dash.frame.empty:SetText(L.TODAY_EMPTY)
        dash.frame.hint:SetText(L.TODAY_HINT)
    elseif dash.view == 'crafts' then
        -- (no learned recipe where the switch says "Learned": that "All recipes" shows the others)
        dash.frame.empty:SetText(why == 'off' and L.CRAFTS_OFF or why == 'nolearned' and L.CRAFTS_NONE_LEARNED or L.CRAFTS_EMPTY)
        dash.frame.hint:SetText(L.CRAFTS_HINT)
    elseif dash.view == 'results' then
        dash.frame.empty:SetText(ns.results_by_lot() and L.RL_NONE or L.RESULTS_NONE)
        local sums = dash.ledger_totals
        -- (and of the purchases wholly sold: how many made a profit, the return, how long they were held)
        dash.frame.hint:SetText(sums and (sums.spent > 0 or sums.earned > 0)
            and format(L.RESULTS_TOTAL, ns.money(sums.spent), ns.money(sums.earned), signed(sums.profit), signed(sums.flip), signed(sums.own))
                .. (sums.lost > 0 and format(L.RESULTS_LOST, ns.money(sums.lost)) or '') .. ns.results_summary(PERIODS[dash.db.period] or nil) or '')
    elseif dash.view == 'snipes' then
        -- (and that the companion has suggestions, where it has some: SnipeTips.lua)
        local tips = ns.snipe_tips_hint and ns.snipe_tips_hint()
        dash.frame.empty:SetText(tips and L.SN_EMPTY .. '\n' .. tips or L.SN_EMPTY)
        dash.frame.hint:SetText(format(L.SN_HINT, #ns.snipe_list(), ns.SNIPE_MOST))
    elseif dash.view ~= 'deals' then
        dash.frame.empty:SetText(L.SOON)
        dash.frame.hint:SetText('')
    elseif ns.week_list_on() then
        -- (the weekly plan: why it is empty, and what it rests on; Window\WeekTab.lua)
        dash.frame.empty:SetText(dash.week_empty(why))
        dash.frame.hint:SetText(dash.week_hint())
    elseif ns.plan_list_on() then
        -- (the shopping plan: why it is empty, and what it comes to; Window\PlanTab.lua)
        dash.frame.empty:SetText(dash.plan_empty(why))
        dash.frame.hint:SetText(dash.plan_hint())
    else
        -- (with the setting "only deals I can pay for", how many cost more than the gold: Deals.lua, kept)
        local _, _, over_gold = (ns.gear_list_on() and ns.gear_deals or ns.deals)(ns.budget())
        dash.frame.empty:SetText(ns.gear_list_on() and why ~= 'gold' and why ~= 'nosafe' and (why == 'off' and L.GEAR_OFF or why == 'nodata' and L.DEALS_NO_DATA or why == 'working' and L.GEAR_WORKING
            or why == 'reading' and ((dash.gear_counts() or 0) > 0 and L.GEAR_READ_EMPTY or L.GEAR_READ_PAUSED) or L.GEAR_NONE)
            or why == 'unchecked' and L.DEALS_UNCHECKED or why == 'nodata' and (ns.prices_made() and L.DEALS_NO_DATA or L.DEALS_COLLECT) or why == 'nosafe' and L.DEALS_NO_SAFE
            or why == 'gold' and L.DEALS_ALL_GOLD or why == 'alone' and (here and L.DEALS_ALONE_HERE or L.DEALS_ALONE) or L.DEALS_NONE)
        -- (while our own history is short the deals are checked against TradeSkillMaster's prices alone)
        local missing = ns.history_missing()
        dash.frame.hint:SetText((here and L.QUEUE_HINT or format(L.LIVE_HINT, LIVE_MARK))
            .. (over_gold and '  ·  ' .. (over_gold == 1 and L.DEALS_GOLD_HIDDEN_ONE or format(L.DEALS_GOLD_HIDDEN, over_gold)) or '')
            .. (missing and missing > 0 and '  ·  ' .. format(L.DEALS_YOUNG, missing) or ''))
    end
    for i, row in ipairs(rows) do
        -- (rows made for a taller window stay, hidden)
        local at = i - today_skip()
        -- (on the Deals tab a row down, under the switch over its headings: drop; one row fewer, shown_rows)
        if row.indent ~= indent or row.drop ~= drop then
            row.indent, row.drop = indent, drop
            row:SetPoint('TOPLEFT', PAD + indent, -(TABLE_TOP + drop + (i - 1) * ROW_HEIGHT))
            row:SetPoint('TOPRIGHT', dash.frame, 'TOPRIGHT', -(2 * PAD + DETAIL_WIDTH), -(TABLE_TOP + drop + (i - 1) * ROW_HEIGHT))
        end
        local key = at >= 1 and at <= shown_rows() and keys[dash.first_row + at]
        if key then
            fill_row(row, key)
        else
            row:Hide()
        end
    end
    dash.frame.empty:SetShown(#keys == 0)
    do
        local up = dash.view == 'auctions' and here and dash.selected and dash.auction_of[dash.selected]
        up = up and not up.sold and up or nil
        dash.tiers.show(dash.deal_panel or dash.view == 'bags' and here and dash.selected and dash.bag_of[dash.selected] or up, up ~= nil, dash.deal_panel)
    end
    dash.frame.count:SetText(#keys > shown_rows() and format(L.FOOT_COUNT, dash.first_row + 1, dash.first_row + shown_rows(), #keys) .. (more and '+' or '') or '')
    dash.frame.rounds:SetShown(here and dash.view == 'deals')
    ns.snipe_header_draw(here, dash.view)
    ns.scan_draw(dash.frame.full_scan, here)
    -- (the shopping plan has the good deals alone: no "safe only" either)
    dash.frame.safe:SetShown(dash.view == 'deals' and not ns.week_list_on() and not ns.plan_list_on())
    dash.frame.period:SetShown(dash.view == 'results')
    dash.frame.period.label:SetText(PERIODS[dash.db.period] and format(L.PERIOD_DAYS, PERIODS[dash.db.period]) or L.PERIOD_ALL)
    dash.frame.safe.label:SetText((ns.gear_list_on() and dash.db.gear_safe_only or not ns.gear_list_on() and dash.db.safe_only) and L.SAFE_ONLY or L.SAFE_ALL)
    -- (the foot: the count of rows left of its buttons, the hint up to the count; the top's buttons as
    -- the house is there or not: Header.lua)
    ns.footer_layout(dash.frame)
    ns.header_layout()
    dash.frame.rounds.label:SetText(ns.snipe_listening() and L.ROUNDS_PAUSED or dash.db.rounds == false and L.ROUNDS_OFF or L.ROUNDS_ON)
    dash.status()
    dash.frame.gold:SetText(ns.money(GetMoney()))
    -- (after the gold: how wide it is now decides the room the button has)
    ns.reload_draw(dash.frame.reload)
    -- (the start page has the market at its right, not an item)
    dash.detail:SetShown(dash.view ~= 'today' and not talk)
    dash.frame.market:SetShown(dash.view == 'today')
    dash.frame.charts:SetShown(dash.view == 'today')
    dash.frame.tiles:SetShown(dash.view == 'today')
    dash.frame.results:SetShown(dash.view == 'results')
    dash.frame.advisor:SetShown(talk)
    fill_detail(dash.view ~= 'today' and dash.selected or nil)
    if dash.view == 'today' then
        dash.fill_market()
        dash.fill_charts()
        dash.fill_tiles()
    elseif dash.view == 'results' then
        ns.results_fill(dash.frame.results, PERIODS[dash.db.period] or nil, shown_rows())
    elseif talk then
        dash.fill_advisor()
    end
end

-- What Results.lua draws the Results tab's parts with: this file's helpers and measures (a table, not
-- names of this file: it has room for no more); and the guess at how long a sale takes, which the
-- shopping plan weighs its lots by (Plan.lua)
ns.window_kit = {text = text, fill = fill, new_plot = new_plot, draw = draw, day_text = day_text, colored_name = colored_name,
    new_tiles = dash.new_tiles, sell_forecast = dash.sell_forecast, PAD = PAD, TABLE_TOP = TABLE_TOP, ROW_HEIGHT = ROW_HEIGHT, DETAIL_WIDTH = DETAIL_WIDTH, FOOTER = FOOTER,
    -- (the window's size now, and how many rows of the table it has room for)
    size = function()
        return tonumber((dash.frame:GetWidth())) or WIDTH, tonumber((dash.frame:GetHeight())) or HEIGHT
    end,
    rows = function()
        return dash.ROWS
    end,
    -- (nothing chosen, the list at its top: another table or filter)
    reset = function()
        dash.selected, dash.first_row = nil, 0
    end}

-- true while the window is hidden for the game's own window, which keeps the visit
local leaving = false
-- whether the window came up by itself at the auction house: then it goes with it
local by_house = false

local function build()
    -- (kept as the window only once all of it is built, so an error on the way leaves nothing half done)
    local frame = CreateFrame('Frame', 'NyoTradesFrame', UIParent, 'BackdropTemplate')
    local wide, tall = WIDTH, HEIGHT
    if type(dash.db.size) == 'table' and type(dash.db.size[1]) == 'number' and type(dash.db.size[2]) == 'number' then
        -- (a size saved with a lower top: as much taller as the top grew, so the list keeps its rows)
        if dash.db.size_top ~= HEADER then
            dash.db.size[2], dash.db.size_top = dash.db.size[2] + HEADER - (tonumber(dash.db.size_top) or 40), HEADER
        end
        wide, tall = max(WIDTH, min(MOST_WIDTH, dash.db.size[1])), max(LEAST_HEIGHT, min(MOST_HEIGHT, dash.db.size[2]))
    end
    frame:SetSize(wide, tall)
    frame:SetResizable(true)
    if frame.SetResizeBounds then
        frame:SetResizeBounds(WIDTH, LEAST_HEIGHT, MOST_WIDTH, MOST_HEIGHT)
    end
    -- (its ground, the top's band, its buttons and rows: parts the professions' window shares; Look.lua)
    dash.look.backdrop(frame)
    -- (over the chat's buttons and the like, which a window at the game's usual height lets through)
    frame:SetFrameStrata('HIGH')
    frame:SetToplevel(true)
    frame:SetClampedToScreen(true)
    local at = dash.db.window
    if not (type(at) == 'table' and type(at[1]) == 'string' and type(at[2]) == 'string'
        and type(at[3]) == 'number' and type(at[4]) == 'number') then
        at = {'CENTER', 'CENTER', 0, 0}
    end
    frame:SetPoint(at[1], UIParent, at[2], at[3], at[4])
    if type(dash.db.scale) == 'number' then
        frame:SetScale(max(LEAST_SCALE, min(MOST_SCALE, dash.db.scale)))
    end
    frame:EnableMouse(true)
    frame:SetMovable(true)
    frame:RegisterForDrag('LeftButton')
    frame:SetScript('OnDragStart', frame.StartMoving)
    frame:SetScript('OnDragStop', function(self)
        self:StopMovingOrSizing()
        local point, _, relative, x, y = self:GetPoint(1)
        dash.db.window = {point, relative, x, y}
    end)
    frame:SetScript('OnMouseUp', take_cursor_item)
    frame:SetScript('OnReceiveDrag', take_cursor_item)
    frame:EnableMouseWheel(true)
    frame:SetScript('OnMouseWheel', function(_, delta)
        GameTooltip:Hide() -- (a row's tooltip would stay, of the item that was under the mouse)
        -- (down at the gear list's end: a page more of its pieces read, Rows.lua)
        dash.gear_wheel(delta)
        dash.first_row = dash.first_row - delta * 3
        ns.watch_refresh()
    end)

    -- the top, two rows (Header.lua): over the tabs what the data is, the window's buttons and the
    -- player's gold; under it the tabs alone (no name: the tabs take the row)
    dash.look.top(frame, HEADER)
    local between = fill(frame, 0, 0, 0, .5, 'BORDER')
    between:SetPoint('TOPLEFT', 1, -ns.HEADER_TOP)
    between:SetPoint('TOPRIGHT', -1, -ns.HEADER_TOP)
    between:SetHeight(1)
    frame.tabs, frame.tab_list = {}, {}
    local before
    for i, name in ipairs(VIEWS) do
        local tab = CreateFrame('Button', nil, frame)
        tab.icon = tab:CreateTexture(nil, 'ARTWORK')
        tab.icon:SetSize(16, 16)
        tab.icon:SetPoint('LEFT', 8, 0)
        tab.icon:SetTexture(ICONS[name])
        tab.icon:SetTexCoord(.08, .92, .08, .92)
        tab.name = L['TAB_' .. strupper(name)]
        tab.label = text(tab, 'GameFontNormal')
        tab.label:SetPoint('LEFT', tab.icon, 'RIGHT', 6, 0)
        tab.label:SetText(tab.name)
        tab.full = 8 + 16 + 6 + (tonumber((tab.label:GetStringWidth())) or 60) + 8
        tab:SetSize(tab.full, HEADER - 6 - ns.HEADER_TOP)
        if before then
            tab:SetPoint('LEFT', before, 'RIGHT', 2, 0)
        else
            tab:SetPoint('LEFT', frame, 'TOPLEFT', PAD - 6, -ns.HEADER_TOP - (HEADER - 4 - ns.HEADER_TOP) / 2 - 1)
        end
        tab.under = fill(tab, 1, .82, 0, 1, 'ARTWORK')
        tab.under:SetPoint('BOTTOMLEFT', 6, 0)
        tab.under:SetPoint('BOTTOMRIGHT', -6, 0)
        tab.under:SetHeight(2)
        local hover = fill(tab, 1, 1, 1, .05, 'HIGHLIGHT')
        hover:SetAllPoints()
        tab:SetScript('OnClick', function(self)
            if not self.off and name == 'snipes' and ns.snipe_newest_hit() then
                -- (a hit: to it, chosen)
                ns.window_show('snipes', ns.snipe_newest_hit())
            elseif not self.off then
                show_view(name)
                ns.watch_refresh()
                if name == 'search' then
                    frame.search:SetFocus()
                end
            end
        end)
        tab:SetScript('OnEnter', function(self)
            if self.off then
                GameTooltip:SetOwner(self, 'ANCHOR_BOTTOMRIGHT')
                GameTooltip:SetText(self.name, 1, .82, 0)
                GameTooltip:AddLine(L.NEEDS_HOUSE, 1, 1, 1, 1, true)
                GameTooltip:Show()
            elseif self.compact then
                -- (drawn as an icon where the row is short: its name here; Header.lua)
                GameTooltip:SetOwner(self, 'ANCHOR_BOTTOMRIGHT')
                GameTooltip:SetText(self.name, 1, .82, 0)
                GameTooltip:Show()
            end
        end)
        tab:SetScript('OnLeave', function()
            GameTooltip:Hide()
        end)
        frame.tabs[name], before = tab, tab
        frame.tab_list[i] = tab
    end
    ns.header_tabs(frame, frame.tab_list)
    -- at the right end: to close the window, and the settings
    local function head_button(texture, x, tip)
        return dash.look.head_button(frame, texture, x, tip)
    end
    local close = head_button([[Interface\Buttons\UI-StopButton]], -12, CLOSE or 'Close')
    close:SetScript('OnClick', function()
        frame:Hide()
    end)
    local gear = head_button([[Interface\Buttons\UI-OptionsButton]], -36, L.SETTINGS)
    frame.gear = gear
    frame.gold = text(frame, 'GameFontHighlight', 'RIGHT')
    frame.gold:SetPoint('RIGHT', frame, 'TOPRIGHT', -ns.HEADER_GOLD_RIGHT, ns.header_y())
    -- left of the gold: the reload, which glows when one is worth it (Reload.lua), and the window's other
    -- buttons left of it (Header.lua); the status text from the left up to them, cut short where long
    frame.reload = ns.reload_button(frame, frame.gold)
    frame.status = text(frame, 'GameFontDisable', 'LEFT')
    ns.header_start(frame, frame.gold, frame.status, frame.reload)
    -- to the game's own auction house window (House.lua); only at the auction house
    local classic = dash.look.flat_button(frame, 110, 18, L.CLASSIC)
    classic:SetPoint('BOTTOMRIGHT', frame, 'BOTTOMRIGHT', -PAD - 56, 4)
    -- (its place by what else the foot shows: Header.lua, ns.footer_layout)
    classic:SetScript('OnClick', function()
        ns.use_blizzard(true)
    end)
    classic:SetScript('OnEnter', function(self)
        GameTooltip:SetOwner(self, 'ANCHOR_BOTTOMRIGHT')
        GameTooltip:SetText(L.CLASSIC, 1, .82, 0)
        GameTooltip:AddLine(L.CLASSIC_TIP, 1, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    classic:SetScript('OnLeave', function()
        GameTooltip:Hide()
    end)
    frame.classic = classic
    -- the rounds through the whole house on and off (Live.lua): the Deals tab's own, in its foot (Header.lua's
    -- footer_layout). Paused while listening to the snipes (Live.lua reads their items alone then): said so,
    -- the setting kept, so they go on as set when listening ends; switched on by hand meanwhile, listening ends.
    local rounds = CreateFrame('Button', nil, frame)
    rounds:SetSize(96, 18)
    local shade = fill(rounds, 1, 1, 1, .08)
    shade:SetAllPoints()
    local glow = fill(rounds, 1, 1, 1, .08, 'HIGHLIGHT')
    glow:SetAllPoints()
    rounds.label = text(rounds, 'GameFontHighlightSmall', 'CENTER')
    rounds.label:SetAllPoints()
    -- (a right click: whether a good deal a round finds is said aloud)
    rounds:RegisterForClicks('LeftButtonUp', 'RightButtonUp')
    local function rounds_tip(self)
        GameTooltip:SetOwner(self, 'ANCHOR_TOPRIGHT')
        GameTooltip:SetText(ns.snipe_listening() and L.ROUNDS_PAUSED or L.ROUNDS_ON, 1, .82, 0)
        if ns.snipe_listening() then
            GameTooltip:AddLine(L.ROUNDS_PAUSED_TIP, 1, .6, .2, true)
        end
        GameTooltip:AddLine(L.ROUNDS_TIP, 1, 1, 1, 1, true)
        GameTooltip:AddLine(dash.db.alarm == false and L.ALARM_OFF or L.ALARM_ON, .6, .6, .6, true)
        GameTooltip:Show()
    end
    rounds:SetScript('OnClick', function(self, button)
        if button == 'RightButton' then
            dash.db.alarm = dash.db.alarm == false
            rounds_tip(self)
            return
        end
        if ns.snipe_listening() then
            -- (paused: a click switches them on, and listening ends; said in one line)
            ns.snipe_listen(false)
            dash.db.rounds = nil
            ns.say(L.ROUNDS_ENDS_LISTEN)
        else
            dash.db.rounds = dash.db.rounds == false and true or false
        end
        ns.watch_refresh()
    end)
    rounds:SetScript('OnEnter', rounds_tip)
    rounds:SetScript('OnLeave', function()
        GameTooltip:Hide()
    end)
    frame.rounds = rounds
    -- the full scan of the whole house (Scan.lua); only at the auction house. In the top's group, right
    -- to left: Reload, Full scan, Rounds (and what is added later: ns.header_button)
    frame.full_scan = ns.scan_button(frame, rounds)
    ns.header_button({button = frame.full_scan})
    -- (listening to the snipes: the Snipes tab's own toggle, in its foot like the rounds; Snipes.lua)
    frame.listen = ns.snipe_header(frame)
    -- every deal, or only the safe ones (Deals.lua)
    local safe = CreateFrame('Button', nil, frame)
    safe:SetSize(110, 18)
    safe:SetPoint('RIGHT', classic, 'LEFT', -6, 0)
    local dark = fill(safe, 1, 1, 1, .08)
    dark:SetAllPoints()
    local bright = fill(safe, 1, 1, 1, .08, 'HIGHLIGHT')
    bright:SetAllPoints()
    safe.label = text(safe, 'GameFontHighlightSmall', 'CENTER')
    safe.label:SetAllPoints()
    -- (a right click: whether the deals better left are listed too)
    safe:RegisterForClicks('LeftButtonUp', 'RightButtonUp')
    safe:SetScript('OnClick', function(_, button)
        -- (not while something is bought: the deal bought might leave the list)
        if ns.buying and ns.buying() then
            return
        end
        if button == 'RightButton' then
            dash.db.risky = not dash.db.risky or nil
        elseif ns.gear_list_on() then
            dash.db.gear_safe_only = not dash.db.gear_safe_only or nil
        else
            dash.db.safe_only = not dash.db.safe_only or nil
        end
        dash.selected, dash.first_row = nil, 0
        ns.watch_refresh()
    end)
    safe:SetScript('OnEnter', function(self)
        GameTooltip:SetOwner(self, 'ANCHOR_TOPRIGHT')
        GameTooltip:SetText((ns.gear_list_on() and dash.db.gear_safe_only or not ns.gear_list_on() and dash.db.safe_only) and L.SAFE_ONLY or L.SAFE_ALL, 1, .82, 0)
        GameTooltip:AddLine(L.SAFE_TIP, 1, 1, 1, 1, true)
        GameTooltip:AddLine(dash.db.risky and L.RISKY_ON or L.RISKY_OFF, .6, .6, .6, true)
        GameTooltip:Show()
    end)
    safe:SetScript('OnLeave', function()
        GameTooltip:Hide()
    end)
    frame.safe = safe
    -- the days the ledger is shown over (in the same place: one tab has the one, another the other)
    local period = CreateFrame('Button', nil, frame)
    period:SetSize(110, 18)
    period:SetPoint('RIGHT', classic, 'LEFT', -6, 0)
    local dim = fill(period, 1, 1, 1, .08)
    dim:SetAllPoints()
    local shine = fill(period, 1, 1, 1, .08, 'HIGHLIGHT')
    shine:SetAllPoints()
    period.label = text(period, 'GameFontHighlightSmall', 'CENTER')
    period.label:SetAllPoints()
    period:SetScript('OnClick', function()
        dash.db.period = dash.db.period % #PERIODS + 1
        dash.selected, dash.first_row = nil, 0
        ns.watch_refresh()
    end)
    frame.period = period
    -- the companion's words or its table (in the same place too)
    frame.learn_button = dash.new_learn_button(frame)

    -- the table: its headings, its rows
    local heads = CreateFrame('Frame', nil, frame)
    heads:SetHeight(20)
    heads:SetPoint('TOPLEFT', PAD, -(HEADER + 4))
    heads:SetPoint('TOPRIGHT', frame, 'TOPRIGHT', -(2 * PAD + DETAIL_WIDTH), -(HEADER + 4))
    dash.look.head_line(heads)
    frame.heads = heads
    local item = text(heads, 'GameFontDisable')
    item:SetPoint('LEFT', 28, 0)
    item:SetText(L.COL_ITEM)
    frame.item = item
    -- (the Deals tab's switch between its two lists, alone in the row over the headings: Gear.lua)
    frame.gear_switch = ns.gear_switch(frame, heads)
    -- (the Professions tab's sub-tabs in the same row, in the same look: CraftsTab.lua)
    frame.craft_switch = dash.craft_switch(frame, heads)
    -- the search's box, in the place of that heading
    local box = dash.look.edit_box(heads, 260, L.SEARCH_BOX)
    box:SetPoint('LEFT', 2, 1)
    box:SetScript('OnEnterPressed', function(self)
        self:ClearFocus()
        -- (a purchase is of the result shown until it is over)
        if ns.buying() then
            return
        end
        show_view('search')
        dash.seek.go(self:GetText() or '')
        ns.watch_refresh()
    end)
    box:Hide()
    frame.search = box
    frame.columns = place_cells(heads, function()
        return text(heads, 'GameFontDisable', 'RIGHT')
    end)
    -- (the deals' age, before their units: no column to order by; Fleeting.lua)
    frame.age_head = text(heads, 'GameFontDisable', 'RIGHT')
    frame.age_head:SetWidth(ns.AGE_WIDTH)
    frame.age_head:SetPoint('RIGHT', frame.columns[6], 'LEFT', -6, 0)
    frame.age_head:SetText(L.COL_AGE)
    -- (a click on a heading of the goods orders them by it: the most first, at the next the least,
    -- at the one after as they came)
    for i, heading in pairs(frame.columns) do
        local button = CreateFrame('Button', nil, heads)
        button:SetAllPoints(heading)
        button:SetScript('OnClick', function()
            dash.sort_click(i)
        end)
        heading.button = button
    end
    -- (and on the name's heading by the name; the search has its box there, and the heading after it)
    local by_name = CreateFrame('Button', nil, heads)
    by_name:SetAllPoints(item)
    by_name:SetScript('OnClick', function()
        dash.sort_click(0)
    end)
    item.button = by_name
    -- as many rows as the window's height has room for; made as it grows
    local built = {}
    local function fit_rows()
        dash.ROWS = max(1, floor(((frame:GetHeight() or HEIGHT) - TABLE_TOP - 8 - FOOTER) / ROW_HEIGHT + .01))
        for i = #built + 1, dash.ROWS do
            built[i] = new_row(frame, i)
        end
    end
    fit_rows()
    frame:SetScript('OnSizeChanged', function()
        fit_rows()
        ns.header_tabs(frame, frame.tab_list)
        ns.watch_refresh()
    end)
    frame.empty = text(frame, 'GameFontDisable', 'CENTER')
    frame.empty:SetPoint('CENTER', frame, 'CENTER', -(PAD + DETAIL_WIDTH) / 2, 0)
    local d = new_detail(frame)
    frame.market = dash.new_market(frame)
    frame.market:Hide()
    frame.charts = dash.new_charts(frame)
    frame.charts:Hide()
    frame.tiles = dash.new_tiles(frame)
    frame.tiles:Hide()
    frame.results = ns.results_new(frame)
    frame.results:Hide()
    frame.advisor = dash.new_advisor(frame)
    frame.advisor:Hide()
    local function again()
        if dash.detail and d.again then
            d.again()
        end
    end
    d.quantity:SetScript('OnTextChanged', again)
    for _, box in ipairs(d.price) do
        box:SetScript('OnTextChanged', again)
    end
    frame.hint = text(frame, 'GameFontDisableSmall')
    frame.hint:SetPoint('BOTTOMLEFT', PAD, 8)
    frame.count = text(frame, 'GameFontDisableSmall', 'RIGHT')
    frame.count:SetPoint('BOTTOMRIGHT', frame, 'BOTTOMRIGHT', -(2 * PAD + DETAIL_WIDTH), 8)
    -- a grip in the corner: held and dragged, the window is as large as the player wants it, down to
    -- its least size; the table takes the room (more rows, a longer name)
    local grip = CreateFrame('Button', nil, frame)
    grip:SetSize(14, 14)
    grip:SetPoint('BOTTOMRIGHT', -1, 1)
    grip:SetNormalTexture([[Interface\ChatFrame\UI-ChatIM-SizeGrabber-Up]])
    grip:SetHighlightTexture([[Interface\ChatFrame\UI-ChatIM-SizeGrabber-Highlight]])
    grip:SetScript('OnMouseDown', function()
        frame:StartSizing('BOTTOMRIGHT')
    end)
    grip:SetScript('OnMouseUp', function()
        frame:StopMovingOrSizing()
        local wide, tall = frame:GetWidth(), frame:GetHeight()
        if wide and tall then
            dash.db.size, dash.db.size_top = {wide, tall}, HEADER
        end
        local point, _, relative, x, y = frame:GetPoint(1)
        if point then
            dash.db.window = {point, relative, x, y}
        end
    end)
    grip:SetScript('OnEnter', function(self)
        GameTooltip:SetOwner(self, 'ANCHOR_TOPLEFT')
        GameTooltip:SetText(L.GRIP_TIP, 1, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    grip:SetScript('OnLeave', function()
        GameTooltip:Hide()
    end)
    frame.grip = grip

    -- the settings: a panel under the gear
    local panel = CreateFrame('Frame', nil, frame, 'BackdropTemplate')
    panel:SetSize(310, 274)
    panel:SetPoint('TOPRIGHT', -PAD, -HEADER)
    panel:SetFrameLevel((frame:GetFrameLevel() or 1) + 30)
    panel:SetBackdrop({bgFile = [[Interface\Buttons\WHITE8x8]], edgeFile = [[Interface\Buttons\WHITE8x8]], edgeSize = 1})
    panel:SetBackdropColor(.1, .1, .11, 1)
    panel:SetBackdropBorderColor(0, 0, 0, 1)
    panel:EnableMouse(true)
    panel:Hide()
    local heading = text(panel, 'GameFontNormalLarge')
    heading:SetPoint('TOPLEFT', 12, -10)
    heading:SetText(L.SETTINGS)
    local line_y = 44
    local function setting(name, tip)
        local label = text(panel)
        label:SetPoint('TOPLEFT', 12, -line_y)
        label:SetText(name)
        local button = CreateFrame('Button', nil, panel)
        -- (what it does, where its name does not say all: hovered)
        if tip then
            button:SetScript('OnEnter', function(self)
                GameTooltip:SetOwner(self, 'ANCHOR_RIGHT')
                GameTooltip:SetText(tip, 1, 1, 1, 1, true)
                GameTooltip:Show()
            end)
            button:SetScript('OnLeave', function()
                GameTooltip:Hide()
            end)
        end
        button:SetSize(40, 18)
        button:SetPoint('TOPRIGHT', -12, -line_y + 2)
        button.back = fill(button, 1, 1, 1, .1)
        button.back:SetAllPoints()
        local lit = fill(button, 1, 1, 1, .08, 'HIGHLIGHT')
        lit:SetAllPoints()
        button.label = text(button, 'GameFontHighlightSmall', 'CENTER')
        button.label:SetAllPoints()
        line_y = line_y + 28
        return button
    end
    -- how large the window is drawn
    local larger = setting(L.SET_SCALE)
    larger:SetWidth(22)
    larger.label:SetText('+')
    local scale_now = text(panel, nil, 'CENTER')
    scale_now:SetWidth(48)
    scale_now:SetPoint('RIGHT', larger, 'LEFT', -4, 0)
    local smaller = CreateFrame('Button', nil, panel)
    smaller:SetSize(22, 18)
    smaller:SetPoint('RIGHT', scale_now, 'LEFT', -4, 0)
    local dim_back = fill(smaller, 1, 1, 1, .1)
    dim_back:SetAllPoints()
    local dim_lit = fill(smaller, 1, 1, 1, .08, 'HIGHLIGHT')
    dim_lit:SetAllPoints()
    smaller.label = text(smaller, 'GameFontHighlightSmall', 'CENTER')
    smaller.label:SetAllPoints()
    smaller.label:SetText('-')
    local function scaled(by)
        local scale = max(LEAST_SCALE, min(MOST_SCALE, floor(((dash.db.scale or 1) + by) / SCALE_STEP + .5) * SCALE_STEP))
        dash.db.scale = scale
        frame:SetScale(scale)
        panel.fill()
    end
    larger:SetScript('OnClick', function()
        scaled(SCALE_STEP)
    end)
    smaller:SetScript('OnClick', function()
        scaled(-SCALE_STEP)
    end)
    -- what is on or off: {the button, whether it is on, what a click makes of it}
    local switches = {
        {setting(L.SET_ALARM), function() return dash.db.alarm ~= false end, function(on) dash.db.alarm = on end},
        {setting(L.SET_ROUNDS), function() return dash.db.rounds ~= false end, function(on) dash.db.rounds = on end},
        {setting(L.SET_RISKY), function() return dash.db.risky == true end, function(on) dash.db.risky = on or nil end},
        {setting(L.SET_AFFORD, L.SET_AFFORD_TIP), function() return dash.db.afford ~= false end, function(on) dash.db.afford = on end},
        {setting(L.SET_UNDERCUT), function() return dash.db.undercut ~= false end, function(on) dash.db.undercut = on end},
        {setting(L.SET_WARE_SAY), function() return dash.db.ware_say ~= false end, function(on) dash.db.ware_say = on end},
        {setting(L.SET_SNIPE_SOUND), function() return dash.db.snipe_sound ~= false end, function(on) dash.db.snipe_sound = on end},
    }
    function panel.fill()
        scale_now:SetText(floor((dash.db.scale or 1) * 100 + .5) .. '%')
        for _, switch in ipairs(switches) do
            local on = switch[2]()
            switch[1].label:SetText(on and L.SET_ON or L.SET_OFF)
            switch[1].back:SetColorTexture(on and 1 or 1, on and .82 or 1, on and 0 or 1, on and .35 or .1)
        end
    end
    for _, switch in ipairs(switches) do
        switch[1]:SetScript('OnClick', function()
            switch[3](not switch[2]())
            panel.fill()
            ns.watch_refresh()
        end)
    end
    gear:SetScript('OnClick', function()
        panel.fill()
        panel:SetShown(not panel:IsShown())
    end)
    frame.settings = {panel = panel, larger = larger, smaller = smaller, scale = scale_now,
        alarm = switches[1][1], rounds = switches[2][1], risky = switches[3][1], afford = switches[4][1], undercut = switches[5][1], ware_say = switches[6][1], snipe_sound = switches[7][1]}
    local version = text(frame, 'GameFontDisableSmall', 'RIGHT')
    version:SetPoint('BOTTOMRIGHT', -PAD - 8, 8)
    version:SetText('v' .. ns.VERSION)
    frame.version = version

    -- An item of the list the game had not loaded has come, the player's gold has changed (the deals are
    -- fitted to it) or their bags have: drawn again, once for a burst of them.
    local waiting
    frame:SetScript('OnEvent', function(_, event, id)
        local ours = event == 'PLAYER_MONEY' or event == 'BAG_UPDATE_DELAYED' and dash.view == 'bags'
        -- (of the rows shown only: many items load while the auction house is read)
        for _, row in ipairs(event == 'GET_ITEM_INFO_RECEIVED' and built or {}) do
            if row:IsShown() and row.key and row_item(row.key) == id then
                ours = true
                break
            end
        end
        if event == 'GET_ITEM_INFO_RECEIVED' and dash.selected and row_item(dash.selected) == id then
            ours = true
        end
        -- (the search: a result of gear with an ending whose key waits for a name of this item; Search.lua,
        -- ns.search_key)
        if event == 'GET_ITEM_INFO_RECEIVED' and dash.view == 'search' and ns.search_awaits(id) then
            ours = true
        end
        if ours and not waiting then
            waiting = true
            C_Timer.After(.2, function()
                waiting = false
                ns.watch_refresh()
            end)
        end
    end)
    frame:SetScript('OnShow', function(self)
        self:RegisterEvent('GET_ITEM_INFO_RECEIVED')
        self:RegisterEvent('PLAYER_MONEY')
        self:RegisterEvent('BAG_UPDATE_DELAYED')
        ns.live_window(true)
        ns.watch_refresh()
    end)
    -- (hidden under the mouse, the curve is not told the mouse has left)
    frame:SetScript('OnHide', function(self)
        self:UnregisterEvent('GET_ITEM_INFO_RECEIVED')
        self:UnregisterEvent('PLAYER_MONEY')
        self:UnregisterEvent('BAG_UPDATE_DELAYED')
        ns.live_window(false)
        -- (an item to choose among the search's results is let go with the window, and its dialog
        -- closed: Notice.lua)
        dash.pick = nil
        dash.notice_close()
        -- At the auction house the window stands for the game's own, which is parked out of sight
        -- (House.lua): closed, the visit ends with it, as the game's window ends it.
        if ns.at_house() and not leaving and not ns.blizzard_house() then
            -- (the game hides its own window when the visit ends; hiding it from here would run its code as ours)
            if C_AuctionHouse and C_AuctionHouse.CloseAuctionHouse then
                C_AuctionHouse.CloseAuctionHouse()
            end
        end
        -- (the side's curves read no more, their tooltip gone: Chart.lua)
        dash.let_go(d)
    end)
    -- (hidden until asked for; this is not the player closing it)
    leaving = true
    frame:Hide()
    leaving = false
    -- Escape closes it, as it does the game's own windows
    if UISpecialFrames then
        tinsert(UISpecialFrames, 'NyoTradesFrame')
    end
    return frame, built, d
end

local function built()
    if not dash.frame then
        local f, r, d = build()
        dash.frame, rows, dash.detail = f, r, d
    end
end

-- the window comes up at the auction house (Live.lua)
function ns.show_window(at_house)
    built()
    -- (one open already is drawn again: its tabs that live on the auction house come on)
    if dash.frame:IsShown() then
        ns.watch_refresh()
    else
        by_house = at_house == true
        dash.frame:Show()
    end
end

function ns.toggle_window()
    built()
    by_house = false
    dash.frame:SetShown(not dash.frame:IsShown())
end

-- hidden for the game's own window (House.lua): the visit goes on
function ns.hide_window()
    if dash.frame then
        leaving = true
        dash.frame:Hide()
        leaving = false
    end
end

-- the auction house has closed: a window that came up with it goes with it
function ns.house_closed()
    -- (the gear list's pieces read this visit, and the page more the wheel asked for: of this visit alone, Rows.lua)
    -- (and the rows as last drawn: the next visit's first drawing keeps no top row or choice by them)
    dash.gear_seen, dash.gear_target, dash.keys, dash.keys_view = {}, nil, nil, nil
    if dash.frame and by_house then
        by_house = false
        dash.frame:Hide()
    end
end

-- a tab shown with a row of it chosen (the snipes' button in the top: Snipes.lua)
function ns.window_show(name, key)
    built()
    if not dash.frame:IsShown() then
        dash.frame:Show()
    end
    show_view(name)
    dash.selected, dash.reveal = key, true
    ns.watch_refresh()
end

-- an item of the bags shown in the Sell tab (right-clicked in the bags at the auction house: House.lua)
function ns.show_bag_item(id)
    built()
    show_view('bags')
    dash.selected = tostring(id)
    for _, item in ipairs(ns.bag_items()) do
        if item.id == id then
            dash.selected = item.key
            break
        end
    end
    ns.watch_refresh()
end

-- Alt-click on an item anywhere, while the window is open, adds it (the game calls
-- HandleModifiedItemClick with an item's link for a click with a modifier key held)
local function secret(value)
    return issecretvalue ~= nil and issecretvalue(value) == true
end
if HandleModifiedItemClick then
    hooksecurefunc('HandleModifiedItemClick', function(link)
        if dash.frame and dash.frame:IsShown() and IsAltKeyDown() and type(link) == 'string' and not secret(link) then
            local key = watch_key(link)
            if key and dash.view == 'snipes' then
                ns.snipe_add_said(key, nil, 'hand')
            elseif key then
                ns.watch_add(key)
            end
        end
    end)
end

-- NyoTrades' entry in the game's addon menu at the minimap (the .toc's AddonCompartmentFunc)
function NyoTrades_OnAddonCompartmentClick()
    ns.toggle_window()
end

-- The key the player may bind (Bindings.xml): Buy, as a click on the button. Only buying: a key
-- pressed once too often should not post what is carried.
BINDING_HEADER_NYOTRADES = 'NyoTrades'
BINDING_NAME_NYOTRADES_BUY = L.BIND_BUY
function NyoTrades_Buy()
    if dash.frame and dash.frame:IsShown() and dash.detail:IsShown() and dash.detail.mode == 'buy' and dash.detail.buy:IsShown() then
        dash.detail.buy.click(dash.detail.buy)
    end
end

ns.watch_refresh = ns.timed('draw', ns.watch_refresh)
