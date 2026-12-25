-- The window: tabs along the top, the tab's items as a table on the left, the selected item on the
-- right with its price curve and everything known of it. The tabs:
--   deals   what is worth buying now for the player's gold (Deals.lua): how many, what that costs
--           and what it makes
--   bags    (Sell) what the player carries that the auction house lists, and what it brings now; with
--           it what the bank holds as last read there (Bank.lua, outside this folder: read while the
--           bank is open, remembered by character)
--   watch   the items the player chose, each with a small curve of its days. Saved for the account
--           (NyoTradesDB.watch, price keys in the player's order).
-- Nothing is built until the window is first opened, and nothing runs while it is closed.
--
-- The window is in this folder, a file a part, loaded in this order (NyoTrades.toc):
--   Core.lua         the measures, colors, tabs and columns; the state the files share (dash, below);
--                    an item's name, link and price now; the settings at login; which tab is shown
--   Look.lua         the window's look in parts (ground, top, buttons, text box, a row's ground), which
--                    the professions' window of NyoTrades Professions builds its own with too
--   Chart.lua        a curve: drawn, the stretch of days it shows, a day read under the mouse (one
--                    hover for the side's two curves)
--   DailyChart.lua   the side's daily curve (Daily.lua: listed anew and gone a day) under the price's,
--                    on its day axis; the days the hover reads on both (dash.stops of the side)
--   Trade.lua        what is done with an item at the side: the buy button, the posting's boxes laid
--                    out; how long a sale is guessed to take
--   AuctionsTab.lua  the player's auctions: their rows, the advice on them, taking one down
--   SearchTab.lua    the search: its rows, its categories and filters
--   ResultsTab.lua   the ledger's rows (the rest of the tab: Results.lua)
--   CraftsTab.lua    the recipes' rows; the sub-tabs of the professions and the switch "Learned" /
--                    "All recipes" over them, and the list as they filter it
--   GoodsTab.lua     the player's goods and the watched items: the list, its rows, the advice on each
--   TodayTab.lua     the start page: what to do now, its figures, the market and its curves
--   DealsTab.lua     which deals are shown, and what a deal or a snipe hit bought does (and where it is
--                    journaled to have come from: Journal.lua's o, r, g, x)
--   WeekTab.lua      the Deals tab's weekly plan (Weekly.lua): its rows, their order and empty texts,
--                    and the start page's rows of today's buy and sell days (dash.week_of: its rows)
--   PlanTab.lua      the Deals tab's shopping plan (Plan.lua): its lots as deal rows (in dash.deal_of,
--                    each a deal of the units planned), their time cell, its empty texts and line, and
--                    the start page's buy rows
--   SellTab.lua      the price to post at, the posting at the side, the others' prices under the list
--   SnipesTab.lua    a snipe at the side
--   AdvisorTab.lua   the companion's tab: its table of the rules, and its page (after its words the buy
--                    verdicts' block: Verdicts.lua)
--   Rows.lua         the table: the keys of the tab shown, its rows and cells, their order
--   Detail.lua       the side: the chosen item's words, curve and lines (among them its observed sales:
--                    Lives.lua); its curves built and drawn in parts of their own (dash.new_curves,
--                    dash.fill_curves), which the market's column of NyoTrades Professions uses too
--   Frame.lua        the frame built, drawn anew (ns.watch_refresh), shown and hidden; the status line
--   Notice.lua       a small dialog over the window: a title, a sentence or two, a button that closes
--                    it (a click on Buy that did not buy: Search.lua)
-- (Outside this folder, after Search.lua: BuyTrace.lua, a tool for development removed before the addon
-- is shared, the timeline of each purchase, /nyo buy; the window does not use it.)
-- (Rows.lua's listed and fill_row, Detail.lua's detail_lines and fill_detail and Frame.lua's
-- ns.watch_refresh still go by the tab shown themselves: what a tab file holds is the tab's own.)
-- A file's own names are its locals. What the files share is in dash (ns.window_dash): what changes
-- while the window is used (dash.view, dash.selected, dash.first_row, dash.frame, dash.db and the
-- tabs' rows by their keys) is read and written there everywhere; a part that does not change once
-- its file is loaded (a function, a measure) is put there at the end of its file and taken into a
-- local at the top of each later file that uses it; a later file's part an earlier one uses is
-- called as dash.<name>. ns.window_kit is what the files outside the window use of it.
local _, ns = ...
local L = ns.L
-- The window's shared state and parts, by name (its files share them here, ns.window_dash): what
-- is drawn and chosen now, the frame and its side, the settings.
local dash = {}
ns.window_dash = dash

local floor, max, type, tonumber = floor, max, type, tonumber
local strmatch, gsub, format, ipairs, pairs = strmatch, gsub, format, ipairs, pairs

local DAY = 86400
local WIDTH, PAD = 1160, 12
-- (the top: two rows, the status and the window's buttons over the tabs: Header.lua)
local HEADER, FOOTER = 66, 26
dash.ROWS = 18
local ROW_HEIGHT = 24
local TABLE_WIDTH = 790
local DETAIL_WIDTH = WIDTH - 3 * PAD - TABLE_WIDTH
local TABLE_TOP = HEADER + 26
local HEIGHT = TABLE_TOP + dash.ROWS * ROW_HEIGHT + 8 + FOOTER
-- The window is no smaller than WIDTH (the deals' cells and the side need it) by LEAST_HEIGHT, and no
-- larger than MOST_WIDTH by MOST_HEIGHT; ROWS is how many rows its height has room for (18 as it comes).
local LEAST_HEIGHT = TABLE_TOP + 10 * ROW_HEIGHT + 8 + FOOTER
local MOST_WIDTH, MOST_HEIGHT = 1900, 1300
-- the widths of a row's cells after its name: five, and two more before them (6 and 7) that only the
-- deals use, which have their own widths
local CELLS = {64, 96, 104, 64, 76, 1, 1}
-- (the goods, in their order on the row: held, price, against usual, sell from, paid, where it tends, advice)
local WARE_CELLS = {64, 88, 80, 76, 88, 52, 84}
local DEAL_CELLS = {84, 84, 56, 60, 64, 52, 84}
-- (the start page: a sum and where it is done, the rest of the row for what is said)
local TODAY_CELLS = {1, 1, 104, 1, 96, 1, 1}
-- the cells from the right end of a row to its name
local CELL_ORDER = {5, 4, 3, 2, 1, 7, 6}
-- (the search has no first cell: its name takes the room, the categories stand at its left)
local SEEK_CELLS = {1, 96, 104, 64, 76, 1, 1}
-- how small and how large the window can be drawn (the settings), and by how much a click changes it
local LEAST_SCALE, MOST_SCALE, SCALE_STEP = .7, 1.5, .05
local SPARK_HEIGHT = 14
local GUTTER, CHART_HEIGHT = 78, 110
-- where the curve's box starts in the part of the side that scrolls (the ranges are over it)
local BODY_CHART = 26
-- how long an auction runs, in hours, by the number the game knows it under (Sell.lua's one table)
local DURATIONS = ns.DURATION_HOURS
local LINE_HEIGHT = 20
-- percent: what a faction's auction house keeps of a sale (Game.lua)
local CUT = ns.game.cut
local DETAIL_LINES = 60
-- the curve of what was listed, under the price's: its height, and the room over it for the days
local SUPPLY_HEIGHT, SUPPLY_GAP = 44, 22
local RANGES = {7, 30}
local CURVE = {.45, .75, 1}
local QUESTION_MARK = [[Interface\Icons\INV_Misc_QuestionMark]]
local GREEN, GRAY, ORANGE, RED = '|cff40c040', '|cff9d9d9d', '|cffff9933', '|cffe05050'
local HEADING = '|cffffd100'
local WARE_COLOR = {sell = GREEN, fair = '|cffffffff', hold = ORANGE, buy = '|cff80c0ff'}
-- a deal's trust as it is said: its kind in the kind's color, then the figure (Deals.lua)
local VERDICT_COLOR = {good = GREEN, maybe = ORANGE, skip = RED}
local VERDICT_WORD = {good = 'TRUST_GOOD', maybe = 'TRUST_MAYBE', skip = 'TRUST_SKIP'}
local VERDICT_EDGE = {good = {.25, .75, .25}, maybe = {1, .6, .2}, skip = {.88, .31, .31}}
local function trust_text(deal)
    return VERDICT_COLOR[deal.verdict] .. L[VERDICT_WORD[deal.verdict]] .. ' ' .. deal.trust .. '|r'
end
-- the words for what speaks against a deal (Deals.lua), and how many of them a line under the curve has room for
local RISK_WORDS = {unknown = 'RISK_UNKNOWN', slow = 'RISK_SLOW', one = 'RISK_ONE', swing = 'RISK_SWING', falling = 'RISK_FALLING', crowded = 'RISK_CROWDED', stale = 'RISK_STALE', missed = 'RISK_MISSED', sitting = 'RISK_SITTING', unheld = 'RISK_UNHELD', ahead = 'RISK_AHEAD', rising = 'RISK_RISING', level = 'RISK_LEVEL'}
local MOST_RISKS = 2
-- a dot before an item's name: green when it was read at the auction house just now, dim otherwise
local LIVE_MARK, DATA_MARK = '|cff40c040\226\128\162|r ', '|cff4d4d4d\226\128\162|r '

-- the tabs in their order, and what their tables' cells are headed
local VIEWS = {'today', 'search', 'deals', 'snipes', 'bags', 'auctions', 'watch', 'crafts', 'results', 'learn'}
local ICONS = {
    search = [[Interface\Icons\INV_Misc_Spyglass_03]],
    deals = [[Interface\Icons\INV_Misc_Coin_01]],
    snipes = [[Interface\Icons\Ability_Hunter_SniperShot]],
    bags = [[Interface\Icons\INV_Misc_Bag_08]],
    auctions = [[Interface\Icons\INV_Hammer_20]],
    watch = [[Interface\Icons\INV_Crate_01]],
    results = [[Interface\Icons\INV_Misc_Note_01]],
    crafts = [[Interface\Icons\Trade_BlackSmithing]],
    today = [[Interface\Icons\INV_Misc_PocketWatch_01]],
    learn = [[Interface\Icons\INV_Misc_Book_09]],
}
-- the tabs that live on the auction house: dim away from it
local NEEDS_HOUSE = {search = true, auctions = true}
-- (a tab without columns is not built yet: it says so)
local COLUMNS = {
    -- (in their order on the row: units, buy, resale, profit, return, sold a day, trust)
    deals = {'COL_RESALE', 'COL_PROFIT', 'COL_RETURN', 'COL_SOLD', 'COL_TRUST', 'COL_UNITS', 'COL_BUY'},
    -- (the Deals tab's lists: listed() puts the one shown in deals' place. Gear, left to right: buy,
    -- resale, profit, return, the wait in days, trust; no units: Gear.lua. Its resale wider: the German
    -- heading "Wiederverkauf")
    mass = {'COL_RESALE', 'COL_PROFIT', 'COL_RETURN', 'COL_SOLD', 'COL_TRUST', 'COL_UNITS', 'COL_BUY'},
    gear = {'COL_GEAR_RESALE', 'COL_PROFIT', 'COL_RETURN', 'COL_WAIT', 'COL_TRUST', false, 'COL_BUY', widths = {100, 84, 56, 64, 64, 1, 84}},
    -- (the third, the weekly plan, left to right: buy day, sell day, cycles made, middle gain, price now,
    -- what today is for it; Window\WeekTab.lua)
    week = {'COL_WK_SELL', 'COL_WK_CYCLES', 'COL_WK_GAIN', 'COL_NOW', 'COL_WK_STATE', false, 'COL_WK_BUY', widths = {84, 52, 64, 84, 110, 1, 84}},
    -- (the fourth, the shopping plan: the mass goods' columns, the units the planned ones, and the guess
    -- till a lot is sold in the place of sold a day; Plan.lua, Window\PlanTab.lua)
    plan = {'COL_RESALE', 'COL_PROFIT', 'COL_RETURN', 'COL_PLAN_TIME', 'COL_TRUST', 'COL_UNITS', 'COL_BUY'},
    -- (left to right: by how much others undercut it, how many, the price of one, against usual, how
    -- long, units cheaper before it, what to do)
    auctions = {'COL_PRICE', 'COL_USUAL', 'COL_LEFT', 'COL_BEFORE', 'COL_ADVICE', 'COL_UNDER', 'COL_UNITS',
        widths = {96, 76, 64, 60, 96, 64, 56}},
    results = {'COL_BOUGHT', 'COL_SPENT', 'COL_SOLD_N', 'COL_EARNED', 'COL_PROFIT'},
    -- (the snipes, left to right: (their age), the price to buy at or under, the cheapest now, the units
    -- at that cheapest price, the units at or under the target, what one makes, sold a day, where it
    -- stands; Snipes.lua)
    snipes = {'COL_UNITS', 'COL_UNDER_TARGET', 'COL_UNIT_PROFIT', 'COL_SOLD', 'COL_SNIPE_STATE', 'COL_TARGET', 'COL_NOW',
        widths = {52, 60, 76, 56, 104, 80, 80}},
    -- (the Results tab's two tables, by item and by purchase: listed() puts the one shown in results'
    -- place. By purchase, left to right: bought on, units sold of bought, paid and got for one, profit,
    -- what the deal promised, its state now; Results.lua)
    items = {'COL_BOUGHT', 'COL_SPENT', 'COL_SOLD_N', 'COL_EARNED', 'COL_PROFIT'},
    lots = {'COL_PAID', 'COL_GOT', 'COL_PROFIT', 'COL_PROMISED', 'COL_STATE', 'COL_BOUGHT_ON', 'COL_SOLD_N',
        widths = {68, 68, 72, 72, 120, 60, 48}},
    learn = {false, 'COL_RULE_NOW', 'COL_RULE_BASE', 'COL_RULE_RANGE', 'COL_RULE_WHOSE', widths = {1, 76, 76, 120, 96, 1, 1}},
    -- (Sell: the third what selling them at the price the side starts with brings against their cost.
    -- Left to right: the units in the bags (cell 7), in the bank (cell 1), price, profit, usual, advice)
    bags = {'COL_BANK', 'COL_PRICE', 'COL_PROFIT', 'COL_USUAL', 'COL_ADVICE', false, 'COL_BAG', widths = {52, 96, 104, 64, 76, 1, 52}},
    search = {false, 'COL_PRICE', 'COL_USUAL', 'COL_LISTED', 'COL_SOLD'},
    -- (the player's own goods, and under them what they watch)
    watch = {'COL_USUAL', 'COL_SELL_AT', 'COL_PAID', 'COL_TENDS', 'COL_ADVICE', 'COL_HELD', 'COL_PRICE'},
    crafts = {'COL_CAN', 'COL_PRICE', 'COL_PROFIT', 'COL_RETURN', 'COL_SOLD'},
    today = {false, false, false, false, false},
}

dash.db = nil
-- The gold the deals are held against: the player's, or nil with that setting off. With it a deal whose
-- whole cost is more is not shown (Deals.lua: a deal is never cut down to the gold); without it every
-- deal is, and the buy button says when one cannot be paid.
function ns.budget()
    if not (dash.db and dash.db.afford == false) then
        return GetMoney()
    end
end
dash.frame, dash.detail = nil, nil
dash.first_row, dash.selected, dash.range = 0, nil, 30
-- (the side's last 24 hours chosen: 'hours', else nil; Detail.lua, Fine.lua)
dash.fine = nil
-- which tab is shown, and the deals (or the shopping plan's lots, each a deal of the units planned) and
-- the bags' items of the last drawing by their key
dash.view, dash.deal_of, dash.bag_of = 'deals', {}, {}
-- the player's auctions and the ledger's rows of the last drawing, by their row's key (Auctions.lua, Ledger.lua)
dash.auction_of, dash.ledger_of, dash.ledger_totals = {}, {}, nil
-- the recipes of the last drawing, by their row's key (Crafts.lua)
-- and the rows of the goods' tab by their key: one of the player's own goods or a watched item
-- (my_wares, watched_ware), or {head, note} for a heading over them
dash.craft_of, dash.ware_by = {}, {}
-- what the start page says to do, by its row's key: {verb, item (a price key), units, note, value, view, select}
dash.today_of = {}
-- the days the ledger is shown over (false: all that is kept, which is 90 days: Ledger.lua)
local PERIODS = {7, 30, false}
-- the search's results of the last drawing by their row's key ("r1", "r2": a result is no price key)
dash.result_of = {}
-- the deals bought this session: passed over when the next one is chosen, and shown dim
local bought_deals, bought_units = {}, {}
-- What a deal that was bought said to list its item at is the Sell tab's price to start with: the
-- deal's profit was counted at it. Kept with the settings (db.deal_sell, by the item's key: {price,
-- at}) for DEAL_SELL_DAYS, so that it is there after a /reload or the next day.
local DEAL_SELL_DAYS = 7
local function deal_price(key)
    local kept = type(dash.db.deal_sell) == 'table' and dash.db.deal_sell[key]
    -- (the saved file may have been edited by hand: a whole price of a copper or more, written before now)
    if type(kept) == 'table' and type(kept.price) == 'number' and kept.price >= 1 and kept.price % 1 == 0
        and type(kept.at) == 'number' and kept.at <= ns.now() and ns.now() - kept.at < DEAL_SELL_DAYS * 86400 then
        return kept.price
    end
end

ns.on_login(function()
    NyoTradesDB = type(NyoTradesDB) == 'table' and NyoTradesDB or {}
    dash.db = NyoTradesDB
    dash.db.period = PERIODS[dash.db.period] ~= nil and dash.db.period or 2
    for key in pairs(type(dash.db.deal_sell) == 'table' and dash.db.deal_sell or {}) do
        if not deal_price(key) then
            dash.db.deal_sell[key] = nil
        end
    end
    -- (a saved file may have been edited by hand: only what reads as a price key is kept)
    local watch = {}
    for _, key in ipairs(type(dash.db.watch) == 'table' and dash.db.watch or {}) do
        if type(key) == 'string' and strmatch(key, '^%d+$') or type(key) == 'string' and strmatch(key, '^%d+:[%d:]*%d$') then
            watch[#watch + 1] = key
        end
    end
    dash.db.watch = watch
    -- (the player's own goods are looked at a little after login, so that a change of advice is said)
    C_Timer.After(10, function()
        if dash.db.ware_say ~= false then
            dash.my_wares()
        end
        -- (and what the companion brought of an AI since it was last said, a line each: Advisor.lua)
        for _, line in ipairs(ns.ai_news(dash.db)) do
            ns.say(line)
        end
    end)
    -- (the start page is shown once to who had a tab remembered before there was one)
    if not dash.db.today_seen then
        dash.db.today_seen, dash.db.view = true, nil
    end
    dash.view = COLUMNS[dash.db.view] and dash.db.view or 'today'
    dash.db.duration = DURATIONS[dash.db.duration] and dash.db.duration or 2
end)

-- which tab is shown (Live.lua: the rounds leaf through the house only for the deals)
function ns.window_view()
    return dash.view
end

-- (the start page's list starts under its figures, TILE_ROWS rows high, and ends at half the window:
-- under it are its curves)
local TILE_ROWS = 2
-- (the Results tab's list starts under its sentences, figures and goal, and has its curve and lists
-- under it: Results.lua)
local function today_skip()
    return dash.view == 'today' and TILE_ROWS or dash.view == 'results' and ns.results_skip() or 0
end
local function shown_rows()
    -- (the Sell tab at the auction house has the others' prices of the item chosen under its list)
    -- (and the player's auctions those of the auction chosen)
    if (dash.view == 'bags' or dash.view == 'auctions') and ns.at_house() then
        return max(4, dash.ROWS - 6)
    elseif dash.view == 'deals' and dash.deal_panel then
        -- (the Deals tab those of the deal chosen, while there is one to show: Window\SellTab.lua;
        -- a row fewer for its switch, as below)
        return max(3, dash.ROWS - 7)
    elseif dash.view == 'results' then
        return ns.results_rows(dash.ROWS)
    end
    -- (the Deals and the Professions tab: a row for their switch over the headings)
    return dash.view == 'today' and max(3, floor(dash.ROWS / 2) - TILE_ROWS) or (dash.view == 'deals' or dash.view == 'crafts') and max(1, dash.ROWS - 1) or dash.ROWS
end

local function show_view(name)
    dash.view, dash.db.view = name, name
    ns.view_away = nil
    -- (a tab shown: what a recipe shown from elsewhere opened of the professions' filter is let go;
    -- Window\CraftsTab.lua)
    dash.craft_peek = nil
    dash.selected, dash.first_row = nil, 0
    if name == 'auctions' then
        ns.auctions_ask()
    end
    -- (the companion's tab opens on its words, said anew; its table is behind a button)
    if name == 'learn' and ns.learn then
        ns.learn.details, ns.learn.page_at = nil, nil
    end
end
local item_info

-- a price key as its item ID and its bonus IDs ("12726", '' for a plain item)
local function parts(key)
    local id, bonus = strmatch(key, '^(%d+):?([%d:]*)$')
    return tonumber(id), bonus or ''
end

-- the item ID of a row of the list shown, by the row's key (an auction's and the ledger's are their own)
local function row_item(key)
    if dash.view == 'auctions' then
        return dash.auction_of[key] and dash.auction_of[key].item
    elseif dash.view == 'results' then
        return dash.ledger_of[key] and dash.ledger_of[key].id
    elseif dash.view == 'crafts' then
        return dash.craft_of[key] and dash.craft_of[key].item
    elseif dash.view == 'today' then
        return dash.today_of[key] and dash.today_of[key].item and (parts(dash.today_of[key].item))
    end
    return (parts(key))
end

-- A link the game reads for a price key: the item, and for gear with an ending its bonus IDs in their
-- place (after the ID and eleven empty fields, their count first: Prices.lua, link_key).
local function key_link(key)
    local id, bonus = parts(key)
    if bonus ~= '' then
        local _, count = gsub(bonus, '%d+', '')
        return 'item:' .. id .. '::::::::::::' .. count .. ':' .. bonus
    end
    return 'item:' .. id
end

-- An item's name, link, quality and icon. The game may not have an item yet: then the name is nil, the
-- item is asked for, and GET_ITEM_INFO_RECEIVED draws the window again when it comes.
-- (an item is asked for once: one the game cannot load would be asked for at every drawing)
local asked = {}
function item_info(key)
    local link = key_link(key)
    local get = C_Item and C_Item.GetItemInfo or GetItemInfo
    local name, full, quality, _, _, _, _, _, _, icon = get(link)
    if not name then
        local id = parts(key)
        if not asked[id] and C_Item and C_Item.RequestLoadItemDataByID then
            asked[id] = true
            C_Item.RequestLoadItemDataByID(id)
        end
        if C_Item and C_Item.GetItemInfoInstant then
            icon = select(5, C_Item.GetItemInfoInstant(id))
        end
    end
    return name, full or link, quality, icon
end
ns.item_info = item_info

local function colored_name(name, quality, key)
    if not name then
        return '|cff9d9d9d' .. format(L.WATCH_LOADING, key) .. '|r'
    end
    local color = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
    return color and color.hex and (color.hex .. name .. '|r') or name
end

-- "Dec 05", by the language's own order (L.DATE)
local function day_text(day)
    return date(L.DATE, day * DAY + DAY / 2)
end

---------------------------------------------------------------------------------------------------
-- the window

local function text(parent, font, justify)
    local s = parent:CreateFontString(nil, 'OVERLAY', font or 'GameFontHighlight')
    s:SetJustifyH(justify or 'LEFT')
    s:SetWordWrap(false)
    return s
end

local function fill(parent, r, g, b, a, layer)
    local t = parent:CreateTexture(nil, layer or 'BACKGROUND')
    t:SetColorTexture(r, g, b, a)
    return t
end

-- what one of an item brings now: the cheapest listed as read live (second value true), else the
-- data's market; nil when neither has it listed
local function price_now(key)
    local reading = ns.live(key)
    if reading and reading.tiers[1] then
        return reading.tiers[1][1], true
    end
    local e = ns.price(key)
    return e and e.market, false
end

-- gold with its sign: a gain green, a loss red
local function signed(amount)
    return amount < 0 and RED .. '-' .. ns.money(-amount) .. '|r' or GREEN .. '+' .. ns.money(amount) .. '|r'
end

-- "5 h", "40 min"
local function left_text(seconds)
    if not seconds then
        return ''
    end
    return seconds >= 3600 and format(L.TIME_H, floor(seconds / 3600)) or format(L.TIME_M, max(1, floor(seconds / 60)))
end

local function sold_cell(tsm)
    return tsm and tsm.sold and ns.sold_text(tsm.sold) or ''
end

-- "40 min", "5 h", "3 days": how long something is guessed to take
local function span_text(seconds)
    return seconds >= 2 * 86400 and format(L.TIME_D, floor(seconds / 86400 + .5)) or left_text(seconds)
end

-- (what the window's other files use of this one)
dash.DAY, dash.WIDTH, dash.PAD, dash.HEADER, dash.FOOTER, dash.ROW_HEIGHT = DAY, WIDTH, PAD, HEADER, FOOTER, ROW_HEIGHT
dash.TABLE_WIDTH, dash.DETAIL_WIDTH, dash.TABLE_TOP, dash.HEIGHT = TABLE_WIDTH, DETAIL_WIDTH, TABLE_TOP, HEIGHT
dash.LEAST_HEIGHT, dash.MOST_WIDTH, dash.MOST_HEIGHT, dash.CELLS = LEAST_HEIGHT, MOST_WIDTH, MOST_HEIGHT, CELLS
dash.WARE_CELLS, dash.DEAL_CELLS, dash.TODAY_CELLS, dash.CELL_ORDER = WARE_CELLS, DEAL_CELLS, TODAY_CELLS, CELL_ORDER
dash.SEEK_CELLS, dash.LEAST_SCALE, dash.MOST_SCALE, dash.SCALE_STEP = SEEK_CELLS, LEAST_SCALE, MOST_SCALE, SCALE_STEP
dash.SPARK_HEIGHT, dash.GUTTER, dash.CHART_HEIGHT, dash.BODY_CHART = SPARK_HEIGHT, GUTTER, CHART_HEIGHT, BODY_CHART
dash.DURATIONS, dash.LINE_HEIGHT, dash.CUT, dash.DETAIL_LINES = DURATIONS, LINE_HEIGHT, CUT, DETAIL_LINES
dash.SUPPLY_HEIGHT, dash.SUPPLY_GAP, dash.RANGES, dash.CURVE = SUPPLY_HEIGHT, SUPPLY_GAP, RANGES, CURVE
dash.QUESTION_MARK, dash.GREEN, dash.GRAY, dash.ORANGE, dash.RED = QUESTION_MARK, GREEN, GRAY, ORANGE, RED
dash.HEADING, dash.WARE_COLOR, dash.VERDICT_COLOR, dash.VERDICT_WORD = HEADING, WARE_COLOR, VERDICT_COLOR, VERDICT_WORD
dash.VERDICT_EDGE, dash.trust_text, dash.RISK_WORDS, dash.MOST_RISKS = VERDICT_EDGE, trust_text, RISK_WORDS, MOST_RISKS
dash.LIVE_MARK, dash.DATA_MARK, dash.VIEWS, dash.ICONS = LIVE_MARK, DATA_MARK, VIEWS, ICONS
dash.NEEDS_HOUSE, dash.COLUMNS, dash.PERIODS, dash.bought_deals = NEEDS_HOUSE, COLUMNS, PERIODS, bought_deals
dash.bought_units, dash.deal_price, dash.TILE_ROWS, dash.today_skip = bought_units, deal_price, TILE_ROWS, today_skip
dash.shown_rows, dash.show_view, dash.item_info, dash.parts = shown_rows, show_view, item_info, parts
dash.row_item, dash.colored_name, dash.day_text, dash.text, dash.fill = row_item, colored_name, day_text, text, fill
dash.price_now, dash.signed, dash.left_text, dash.sold_cell = price_now, signed, left_text, sold_cell
dash.span_text = span_text
