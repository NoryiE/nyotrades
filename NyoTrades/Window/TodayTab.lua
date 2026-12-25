-- The start page: its rows of things to do, its figures over them, the market at its right and
-- its curves under them. (Window\Core.lua says which file of the window holds what.)
local _, ns = ...
local L = ns.L
local dash = ns.window_dash

local floor, ceil, min, max, type, tonumber, tostring = floor, ceil, min, max, type, tonumber, tostring
local format, ipairs, pairs, sort, tinsert = format, ipairs, pairs, sort, tinsert
-- (the window's parts from its earlier files: Core.lua says which file holds what)
local DAY, WIDTH, PAD, HEADER, FOOTER = dash.DAY, dash.WIDTH, dash.PAD, dash.HEADER, dash.FOOTER
local ROW_HEIGHT, DETAIL_WIDTH, TABLE_TOP, HEIGHT = dash.ROW_HEIGHT, dash.DETAIL_WIDTH, dash.TABLE_TOP, dash.HEIGHT
local CUT, QUESTION_MARK, GREEN, GRAY, ORANGE = dash.CUT, dash.QUESTION_MARK, dash.GREEN, dash.GRAY, dash.ORANGE
local RED, HEADING, my_wares, TILE_ROWS = dash.RED, dash.HEADING, dash.my_wares, dash.TILE_ROWS
local today_skip, shown_rows, show_view, item_info = dash.today_skip, dash.shown_rows, dash.show_view, dash.item_info
local colored_name, day_text, new_plot, draw = dash.colored_name, dash.day_text, dash.new_plot, dash.draw
local text, fill, price_now, signed, span_text = dash.text, dash.fill, dash.price_now, dash.signed, dash.span_text
local undercut_advice = dash.undercut_advice

-- the start page's figures over its list, as today_list made them: {label, value, note, view}
local today_tiles = {}
-- what the first curve under the start page's list shows: nil how all prices stood, 'supply' what
-- was listed, 'flow' what left the lists against what came, or a profession's word how the prices
-- of its goods stood
local chart_mode
local today_list

-- a row of the start page: what to do, of which item, and what it is worth
local VERB_COLOR = {T_BUY = GREEN, T_POST = '|cffffd100', T_MAIL = '|cffffd100', T_CANCEL = ORANGE, T_CRAFT = '|cff80c0ff',
    T_WEEK_BUY = GREEN, T_WEEK_SELL = '|cffffd100', T_JUMP = GREEN}
local function fill_today(row, key, action)
    local cells = row.cells
    row.plot:Hide()
    row.grade:Hide()
    if action.info then
        -- (a figure of the overview: what it is, what it is made of, and its sum)
        row.key, row.link = key, nil
        row.icon:SetTexture(action.icon)
        row.chosen:Hide()
        cells[1]:SetText('')
        cells[2]:SetText('')
        cells[3]:SetText(action.value or '')
        cells[4]:SetText('')
        cells[5]:SetText(GRAY .. L['TAB_' .. strupper(action.view)] .. '|r')
        row.name:SetText(HEADING .. action.info .. '|r' .. (action.note and '  ' .. GRAY .. action.note .. '|r' or ''))
        row:SetAlpha(1)
        row:Show()
        return
    end
    local name, link, quality, icon = item_info(action.item)
    row.key, row.link = key, link
    row.icon:SetTexture(icon or QUESTION_MARK)
    row.chosen:SetShown(key == dash.selected)
    cells[1]:SetText('')
    cells[2]:SetText('')
    cells[3]:SetText(action.value or '')
    cells[4]:SetText('')
    cells[5]:SetText(GRAY .. L['TAB_' .. strupper(action.view)] .. '|r')
    -- (a verb of its own where the row says it: the weekly plan's "until 01:00", Window\WeekTab.lua)
    row.name:SetText(VERB_COLOR[action.verb] .. (action.say or L[action.verb]) .. '|r  ' .. (action.units and action.units .. 'x ' or '')
        .. colored_name(name, quality, action.item) .. (action.note and '  ' .. GRAY .. action.note .. '|r' or ''))
    row:SetAlpha(1)
    row:Show()
end

-- The start page. First an overview, a figure a row (action.info): what the player has (gold, what is
-- up at the auction house or sold and waiting, what the bags would bring), what their trades made in
-- the last day and week (Ledger.lua), how right the deals bought were, and how many good deals there
-- are now for their gold. Then the few things worth doing now, the most pressing first. Gold waiting in
-- the mailbox; auctions better taken down; the shopping plan's lots; what is in the bags to post; what the
-- bags' materials make at a profit. Each goes, at a click, to the tab where it is done.
local MOST_EACH = 3
local TODAY_DEALS = 3
local today_deals, today_money, today_deals_at
-- the days the share of the player's auctions that sold is taken over
local SALES_DAYS = 30
-- What the character has (gold, auctions, bags) is written down a day, for the start page's curve:
-- NyoTradesDB.worth[character][day number] = copper, the most seen that day (away from the auction
-- house the auctions are not all known, and the sum runs low), kept for KEEP_WORTH days.
local KEEP_WORTH = 60
local function who()
    return (UnitName and UnitName('player') or '?') .. '-' .. (GetRealmName and GetRealmName() or '?')
end
local function note_worth(copper)
    if type(dash.db.worth) ~= 'table' then
        dash.db.worth = {}
    end
    local name = who()
    if type(dash.db.worth[name]) ~= 'table' then
        dash.db.worth[name] = {}
    end
    local days, today = dash.db.worth[name], floor(ns.now() / DAY)
    if type(days[today]) ~= 'number' or days[today] < copper then
        days[today] = copper
    end
    for day in pairs(days) do
        if type(day) ~= 'number' or day < today - KEEP_WORTH then
            days[day] = nil
        end
    end
end

function today_list()
    local keys = {}
    dash.today_of = {}
    local function put(action)
        local key = 't' .. #keys + 1
        keys[#keys + 1], dash.today_of[key] = key, action
    end
    local waiting, sold, first = 0, 0, nil
    local down, up = 0, 0
    local auctions = ns.own_auctions()
    for _, auction in ipairs(auctions) do
        if auction.sold then
            -- (the sale's whole as the game says it, the cut taken off that: Auctions.lua)
            waiting, sold, first = waiting + floor((auction.total or auction.price * auction.count) * (100 - CUT) / 100), sold + 1, first or auction
        else
            up = up + auction.price * auction.count
        end
    end
    -- (what the bags bring, a row to post each; the bank's goods as remembered count to what the
    -- character has, not to the rows: they cannot be posted from there; Bank.lua)
    local held, carried = {}, 0
    local holds = ns.held_items()
    for _, item in ipairs(holds) do
        local price = price_now(item.key)
        if price then
            local net = floor(price * (100 - CUT) / 100)
            if item.count > 0 then
                held[#held + 1] = {item = item, brings = item.count * net}
            end
            carried = carried + (item.count + item.bank) * net
        end
    end
    -- (the shopping plan for the page's few buy rows may be TODAY_DEALS seconds old: the deals worked
    -- out anew at every reading of a round cost more than the page is worth; Plan.lua)
    local now = GetTime()
    if not today_deals or today_money ~= GetMoney() or now - today_deals_at >= TODAY_DEALS or now < today_deals_at then
        today_deals, today_money, today_deals_at = ns.shopping_plan(), GetMoney(), now
    end
    -- the overview
    local gold = GetMoney()
    note_worth(gold + up + waiting + carried)
    -- (what the character has and how much of it is free gold; what the trades made; how right the
    -- deals bought were; and how much of what was posted sold)
    local total = gold + up + waiting + carried
    local _, day = ns.ledger_rows(1)
    local _, week = ns.ledger_rows(7)
    local hits = ns.ledger_hits()
    local sales = ns.ledger_sales(SALES_DAYS)
    today_tiles = {
        {label = L.T_WORTH, view = 'auctions', value = ns.money(total), note = total > 0 and format(L.T_FREE, floor(gold / total * 100 + .5)) or ''},
        {label = L.T_PROFIT, view = 'results', value = week and (week.spent > 0 or week.earned > 0) and signed(week.profit) or '-',
            note = format(L.T_PROFIT_NOTE, signed(day and day.profit or 0))},
        {label = L.T_HITS, view = 'results', value = hits and hits.percent and hits.percent .. '%' or '-',
            note = hits and hits.percent and format(L.T_HITS_SHORT, hits.sold) .. (hits.stale > 0 and format(L.TODAY_STALE, hits.stale) or '') or L.T_NONE_YET},
        {label = L.T_SALES, view = 'results', value = sales.sold + sales.back > 0 and floor(sales.sold / (sales.sold + sales.back) * 100 + .5) .. '%' or '-',
            note = sales.sold + sales.back > 0 and format(L.T_SALES_NOTE, sales.sold, sales.back) or L.T_NONE_YET},
    }
    -- (what the character holds while its price jumps now, first of all: to sell into it; Jumps.lua. The
    -- bank's units too, said so: fetched first. Those of most worth; an item with such a row has no other
    -- row to sell it: jumped)
    local jumps, jumped = {}, {}
    for _, item in ipairs(ns.jump_now and holds or {}) do
        local jump = ns.jump_now(item.key)
        if jump then
            jumps[#jumps + 1] = {item = item, jump = jump, brings = (item.count + item.bank) * floor(jump.post * (100 - CUT) / 100)}
        end
    end
    sort(jumps, function(a, b)
        if a.brings ~= b.brings then
            return a.brings > b.brings
        end
        return a.item.key < b.item.key
    end)
    for i = 1, min(#jumps, MOST_EACH) do
        local item, jump = jumps[i].item, jumps[i].jump
        jumped[item.key] = true
        put({verb = 'T_JUMP', item = item.key, units = item.count + item.bank, note = format(item.count > 0 and L.T_JUMP_NOTE or L.T_JUMP_BANK, jump.factor),
            value = ns.money(jumps[i].brings), view = 'bags', select = item.key})
    end
    if first then
        put({verb = 'T_MAIL', item = first.key, note = format(L.T_MAIL_NOTE, sold), value = ns.money(waiting), view = 'auctions', select = 'a' .. first.id})
    end
    for _, auction in ipairs(auctions) do
        local ahead, advice, seconds = undercut_advice(auction)
        if advice == 'cancel' and down < MOST_EACH then
            down = down + 1
            put({verb = 'T_CANCEL', item = auction.key, units = auction.count, note = format(L.A_TAKE_DOWN, span_text(seconds)),
                view = 'auctions', select = 'a' .. auction.id})
        end
    end
    -- (today's buy and sell days of the weekly plan, under the mailbox and what to take down: Window\WeekTab.lua)
    dash.week_today(function(action)
        if not (action.verb == 'T_WEEK_SELL' and jumped[action.item]) then
            put(action)
        end
    end)
    -- (what to buy: the shopping plan's first lots, so that the rows together fit the gold;
    -- Window\PlanTab.lua)
    dash.plan_today(put, today_deals)
    sort(held, function(a, b)
        if a.brings ~= b.brings then
            return a.brings > b.brings
        end
        return a.item.key < b.item.key
    end)
    local posts = 0
    for i = 1, #held do
        if posts < MOST_EACH and not jumped[held[i].item.key] then
            posts = posts + 1
            put({verb = 'T_POST', item = held[i].item.key, units = held[i].item.count, value = ns.money(held[i].brings), view = 'bags', select = held[i].item.key})
        end
    end
    -- (what the bags can make that pays by the judgement NyoTrades Professions says too (Crafts.lua,
    -- ns.craft_verdict); the bags holding a whole making, its gap is what its materials held give up, the
    -- profession window's figure, and every making counted comes from the bags alike)
    local made = 0
    for _, craft in ipairs((ns.crafts())) do
        if made >= MOST_EACH then
            break
        end
        local judge = craft.learned and craft.can > 0 and ns.craft_judge(craft)
        if judge and ns.craft_verdict(judge) == 'pays' then
            made = made + 1
            put({verb = 'T_CRAFT', item = craft.item_key, units = craft.can, note = craft.name ~= (item_info(craft.item_key)) and craft.name or nil,
                value = GREEN .. '+' .. ns.money(judge.gap * craft.can) .. '|r', view = 'crafts', select = craft.key})
        end
    end
    -- (the player's own goods are looked at with the page, so that what is advised is written down each day)
    my_wares()
    return keys
end

-- The start page's parts beside its list (a block of their own: a file has room for 200 names): made
-- with dash.new_market, new_charts and new_tiles, drawn with dash.fill_market, fill_charts and fill_tiles.
do
-- The start page's right side, in the place of the chosen item: the market as a whole (Prices.lua,
-- ns.outlook). First in words: how prices stand against the week before and yesterday, whether more
-- is listed than leaves, and what that speaks for. It is a reading of what is, said as an estimate.
-- Then what moved most, what is cheap against its own past, and the house in figures.
-- (under so many percent a change is none; one side of the flow weighs so much more than the other
-- to count; so many earlier picks judged before their record is said)
local CALM_WEEK, CALM_DAY, FLOW_TILT, PICKS_JUDGED = 3, 2, 1.1, 5
-- (so many items held against yesterday before it is said how many of them rose and fell)
local BREADTH_LEAST = 200
local MARKET_LINE, MOST_MOVED, MOST_PICKED = 17, 3, 5
local function big(n)
    return BreakUpLargeNumbers and BreakUpLargeNumbers(n) or tostring(n)
end
local function whole(n)
    return floor((n < 0 and -n or n) + .5)
end
-- The goods that turn over most (ns.outlook().trade), by the profession they come from: the game knows
-- each item's kind (its class 7 is trade goods, the kind under it herbs, ore, leather and so on).
-- Per profession what its goods turn over a day (price times what leaves the lists a day), the middle
-- change of their prices against the week before (with so many that have one) and the few that turn
-- over most. The most turnover first. A measure of where gold moves, not of what a character earns.
local PROFESSIONS = {[9] = 'P_HERB', [7] = 'P_MINE', [6] = 'P_SKIN', [5] = 'P_CLOTH', [8] = 'P_COOK', [12] = 'P_ENCHANT', [10] = 'P_ELEMENTAL', [4] = 'P_JEWEL'}
local TRADE_GOODS, GROUP_CHANGES, GROUP_TOP, MOST_GROUPS, GROUP_UP = 7, 3, 3, 6, 5
-- what the first curve under the start page's list shows: nil how all prices stood, 'supply' what
-- was listed, 'flow' what left the lists against what came, or a profession's word how the prices of
-- its goods stood (chart_mode, named further up)
local function professions(o)
    if o.groups then
        return o.groups
    end
    local instant = C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant
    local groups, by = {}, {}
    for _, line in ipairs(instant and o.trade or {}) do
        local _, _, _, _, _, class, kind = instant(tonumber(line.key) or 0)
        local word = class == TRADE_GOODS and PROFESSIONS[kind]
        if word then
            local group = by[word]
            if not group then
                group = {word = word, turnover = 0, changes = {}, top = {}, keys = {}}
                by[word], groups[#groups + 1] = group, group
            end
            group.turnover = group.turnover + line.market * line.sold
            group.keys[#group.keys + 1] = line.key
            if line.change then
                group.changes[#group.changes + 1] = line.change
            end
            if #group.top < GROUP_TOP then
                group.top[#group.top + 1] = line
            end
        end
    end
    for _, group in ipairs(groups) do
        sort(group.changes)
        group.change = #group.changes >= GROUP_CHANGES and group.changes[ceil(#group.changes / 2)] or nil
    end
    sort(groups, function(a, b)
        if a.turnover ~= b.turnover then
            return a.turnover > b.turnover
        end
        return a.word < b.word
    end)
    o.groups = groups
    return groups
end

-- The week's best times (ns.outlook().times and busy, a value per slot of the week): the slot prices
-- are lowest in, the one they are highest in, and the one most leaves the lists in; nil until
-- SLOTS_LEAST of the week's slots have a value. {buy, sell, busy = {slot, percent off the mean}}
local SLOTS_LEAST = 14
local DAY_PARTS = {'00-06', '06-12', '12-18', '18-24'}
local function slot_text(slot)
    return format(L.M_SLOT, L['WEEKDAY_' .. floor((slot - 1) / 4) + 1], DAY_PARTS[(slot - 1) % 4 + 1])
end
local function best_times(o)
    local filled, buy, sell, busy = 0, nil, nil, nil
    for slot = 1, o.times.n do
        local price, left = o.times[slot], o.busy[slot]
        if price then
            filled = filled + 1
            buy = (not buy or price < o.times[buy]) and slot or buy
            sell = (not sell or price > o.times[sell]) and slot or sell
        end
        if left then
            busy = (not busy or left > o.busy[busy]) and slot or busy
        end
    end
    if filled < SLOTS_LEAST then
        return
    end
    return {buy = {buy, o.times[buy] - 100}, sell = {sell, o.times[sell] - 100}, busy = busy and {busy, o.busy[busy] - 100}}
end

local function market_words(o)
    local said = {}
    local week, day = o.index7, o.index1
    if week then
        said[#said + 1] = whole(week) < CALM_WEEK and L.M_WEEK_FLAT or format(week > 0 and L.M_WEEK_UP or L.M_WEEK_DOWN, whole(week))
    end
    if day then
        said[#said + 1] = whole(day) < CALM_DAY and L.M_DAY_FLAT or format(day > 0 and L.M_DAY_UP or L.M_DAY_DOWN, whole(day))
    end
    if o.compared >= BREADTH_LEAST then
        said[#said + 1] = format(L.M_BREADTH, floor(o.rising / o.compared * 100 + .5), floor(o.falling / o.compared * 100 + .5))
    end
    if not week then
        said[#said + 1] = L.M_WEEK_NONE
    end
    local lean, known = 0, week or day
    for _, change in ipairs({week and whole(week) >= CALM_WEEK and week or 0, day and whole(day) >= CALM_DAY and day or 0}) do
        lean = lean + (change > 0 and 1 or change < 0 and -1 or 0)
    end
    if o.posted and o.gone and o.posted + o.gone > 0 then
        local tilt = o.posted > o.gone * FLOW_TILT and -1 or o.gone > o.posted * FLOW_TILT and 1 or 0
        said[#said + 1] = format(tilt < 0 and L.M_FLOW_MORE or tilt > 0 and L.M_FLOW_LESS or L.M_FLOW_EVEN, big(o.posted), big(o.gone))
        lean, known = lean + tilt, true
    end
    if known then
        said[#said + 1] = '|cffffffff' .. (lean < 0 and L.M_LEAN_BUY or lean > 0 and L.M_LEAN_SELL or L.M_LEAN_CALM) .. '|r'
    end
    if #o.picks > 0 then
        said[#said + 1] = #o.picks == 1 and L.M_PICK_ONE or format(L.M_PICKS, #o.picks)
    end
    if o.judged >= PICKS_JUDGED then
        said[#said + 1] = format(L.M_PICKS_RECORD, o.judged, o.rose)
    end
    local best = best_times(o)
    if best then
        said[#said + 1] = format(L.M_TIMES_SAID, slot_text(best.buy[1]), slot_text(best.sell[1]))
    end
    -- (the hours of the day most is bought and posted in the house, as the program counted them: Hours.lua)
    said[#said + 1] = ns.hours_house_words(true)
    -- (the professions: where most gold moves, and whose goods rose most)
    local groups = professions(o)
    if groups[2] then
        said[#said + 1] = format(L.M_PROF, L[groups[1].word], L[groups[2].word])
    end
    local risen
    for _, group in ipairs(groups) do
        if group.change and group.change >= GROUP_UP and (not risen or group.change > risen.change) then
            risen = group
        end
    end
    if risen then
        said[#said + 1] = format(L.M_PROF_UP, L[risen.word], whole(risen.change))
    end
    return table.concat(said, ' ')
end

local function new_market(parent)
    local m = CreateFrame('Frame', nil, parent)
    m:SetWidth(DETAIL_WIDTH)
    m:SetPoint('TOPRIGHT', -PAD, -(HEADER + 4))
    m:SetPoint('BOTTOMRIGHT', -PAD, FOOTER + 4)
    local back = fill(m, 1, 1, 1, .03)
    back:SetAllPoints()
    m.scroll = CreateFrame('ScrollFrame', nil, m)
    m.scroll:SetPoint('TOPLEFT', 0, -6)
    m.scroll:SetPoint('BOTTOMRIGHT', 0, 6)
    m.body = CreateFrame('Frame', nil, m.scroll)
    m.body:SetSize(DETAIL_WIDTH, 10)
    m.scroll:SetScrollChild(m.body)
    m.scroll:EnableMouseWheel(true)
    -- (a bar at the right says that there is more than is seen, and where of it one is)
    m.thumb = fill(m, 1, 1, 1, .22, 'OVERLAY')
    m.thumb:SetWidth(3)
    m.scroll_to = function(offset)
        local seen, all = tonumber((m.scroll:GetHeight())) or 0, m.tall or 0
        offset = max(0, min(offset, all - seen))
        m.scroll:SetVerticalScroll(offset)
        m.thumb:SetShown(seen > 0 and all > seen)
        if seen > 0 and all > seen then
            m.thumb:SetHeight(max(12, seen * seen / all))
            m.thumb:ClearAllPoints()
            m.thumb:SetPoint('TOPRIGHT', m.scroll, 'TOPRIGHT', -2, -offset / all * seen)
        end
    end
    m.scroll:SetScript('OnMouseWheel', function(self, delta)
        m.scroll_to((tonumber((self:GetVerticalScroll())) or 0) - delta * 2 * MARKET_LINE)
    end)
    m.heading = text(m.body, 'GameFontNormalLarge')
    m.heading:SetPoint('TOPLEFT', 8, -4)
    m.heading:SetText(L.M_TITLE)
    m.words = text(m.body)
    m.words:SetPoint('TOPLEFT', 8, -28)
    m.words:SetWidth(DETAIL_WIDTH - 22)
    m.words:SetWordWrap(true)
    m.words:SetJustifyV('TOP')
    m.words:SetSpacing(3)
    m.note = text(m.body, 'GameFontDisableSmall')
    m.note:SetWidth(DETAIL_WIDTH - 22)
    m.note:SetWordWrap(true)
    m.entries = {}
    return m
end

-- a line of the market's side: a heading, a figure, or an item (hovered: its tooltip; a click
-- searches it, a right click watches it)
local function market_line(m, index)
    local line = m.entries[index]
    if line then
        return line
    end
    line = CreateFrame('Button', nil, m.body)
    line:SetSize(DETAIL_WIDTH - 22, MARKET_LINE)
    line:RegisterForClicks('LeftButtonUp', 'RightButtonUp')
    line.hover = fill(line, 1, 1, 1, .06, 'HIGHLIGHT')
    line.hover:SetAllPoints()
    line.value = text(line, nil, 'RIGHT')
    line.value:SetPoint('RIGHT', 0, 0)
    line.label = text(line)
    line.label:SetPoint('LEFT', 0, 0)
    line.label:SetPoint('RIGHT', line.value, 'LEFT', -6, 0)
    line:SetScript('OnEnter', function(self)
        if self.group then
            -- (a profession: the goods of it that turn over most, with their price)
            GameTooltip:SetOwner(self, 'ANCHOR_LEFT')
            GameTooltip:AddLine(L[self.group.word])
            for _, line in ipairs(self.group.top) do
                local name, _, quality = item_info(line.key)
                GameTooltip:AddDoubleLine(colored_name(name, quality, line.key), ns.money(line.market), 1, 1, 1, 1, 1, 1)
            end
            GameTooltip:AddLine(L.M_PROF_HINT, .6, .6, .6, true)
            GameTooltip:AddLine(L.M_PROF_CLICK, .6, .6, .6, true)
            GameTooltip:Show()
        elseif self.words then
            GameTooltip:SetOwner(self, 'ANCHOR_LEFT')
            GameTooltip:AddLine(self.words, 1, 1, 1, true)
            GameTooltip:Show()
        elseif self.item then
            local _, link = item_info(self.item)
            GameTooltip:SetOwner(self, 'ANCHOR_LEFT')
            GameTooltip:SetHyperlink(link)
            if self.tip then
                GameTooltip:AddLine(self.tip, 1, 1, 1, true)
            end
            GameTooltip:AddLine(L.M_ITEM_HINT, .6, .6, .6, true)
            GameTooltip:Show()
        end
    end)
    line:SetScript('OnLeave', function()
        GameTooltip:Hide()
    end)
    line:SetScript('OnClick', function(self, button)
        local name = self.item and item_info(self.item)
        if self.group then
            -- (a profession: the first curve shows its prices, or all again)
            chart_mode = chart_mode ~= self.group.word and self.group.word or nil
            ns.watch_refresh()
        elseif not self.item then
            return
        elseif button == 'RightButton' then
            ns.say(format(ns.watch_add(self.item, true) and L.ADDED or L.ALREADY_ADDED, name or self.item))
        elseif name and ns.at_house() then
            -- (the search is the auction house's: away from it a click does nothing)
            show_view('search')
            dash.frame.search:SetText(name)
            -- (by its name alone: a category or filter chosen before could leave it out)
            dash.seek.clear()
            dash.seek.go(name)
            ns.watch_refresh()
        end
    end)
    m.entries[index] = line
    return line
end

local function fill_market()
    local m = dash.frame.market
    local o = ns.outlook()
    m.words:SetText(o and market_words(o) or L.M_NONE)
    local y = 28 + (tonumber((m.words:GetStringHeight())) or 130) + 6
    m.note:ClearAllPoints()
    m.note:SetPoint('TOPLEFT', 8, -y)
    m.note:SetText(o and L.M_NOTE or '')
    y = y + (o and 16 or 0)
    local used = 0
    local function put(label, value, item, tip, group, words)
        used = used + 1
        local line = market_line(m, used)
        -- (a heading stands off from what is over it)
        y = y + (value == nil and 10 or 0)
        line:ClearAllPoints()
        line:SetPoint('TOPLEFT', 8, -y)
        line.label:SetText(value == nil and HEADING .. label .. '|r' or label)
        line.value:SetText(value or '')
        line.item, line.tip, line.group, line.words = item, tip, group, words
        line.hover:SetShown(item ~= nil or group ~= nil or words ~= nil)
        line:Show()
        y = y + MARKET_LINE
    end
    local function item_line(moved, color)
        local name, _, quality = item_info(moved.key)
        local change = (moved.change < 0 and '-' or '+') .. whole(moved.change) .. '%'
        put(colored_name(name, quality, moved.key), (color and color .. change .. '|r' or change) .. '  ' .. ns.money(moved.market), moved.key,
            moved.past and format(L.M_PICK_TIP, ns.money(moved.market), ns.money(moved.past), whole(moved.sold)) or nil)
    end
    if o then
        if #o.up + #o.down > 0 then
            put(L.M_MOVED)
            for i = 1, min(#o.up, MOST_MOVED) do
                item_line(o.up[i], GREEN)
            end
            for i = 1, min(#o.down, MOST_MOVED) do
                item_line(o.down[i], RED)
            end
        end
        if #o.picks > 0 then
            put(L.M_PICKED)
            for i = 1, min(#o.picks, MOST_PICKED) do
                item_line(o.picks[i])
            end
        end
        local groups = professions(o)
        if #groups > 0 then
            put(L.M_PROFS)
            for i = 1, min(#groups, MOST_GROUPS) do
                local group = groups[i]
                -- (to the gold: the copper of such a sum says nothing)
                local turned = group.turnover >= 10000 and floor(group.turnover / 10000) * 10000 or floor(group.turnover)
                put((chart_mode == group.word and '|cffffffff> ' or '') .. L[group.word] .. (chart_mode == group.word and '|r' or ''), (group.change and (group.change < 0 and RED .. '-' or GREEN .. '+') .. whole(group.change) .. '%|r  ' or '') .. ns.money(turned),
                    nil, nil, group)
            end
        end
        -- (the week's best times; hovered they say what they are, or that there is too little yet)
        local best = best_times(o)
        local function time_line(label, found, tip)
            local off = found and (found[2] < 0 and '-' or '+') .. whole(found[2]) .. '%'
            put(label, found and slot_text(found[1]) .. '  ' .. off or GRAY .. L.M_FEW .. '|r', nil, nil, nil, found and tip or L.M_TIMES_WAIT)
        end
        put(L.M_TIMES)
        time_line(L.M_T_BUY, best and best.buy, L.M_T_BUY_TIP)
        time_line(L.M_T_SELL, best and best.sell, L.M_T_SELL_TIP)
        time_line(L.M_T_BUSY, best and best.busy, L.M_T_BUSY_TIP)
        -- (the UTC weekdays the market was cheapest and dearest on, where the weekly plans have them: Weekly.lua)
        local weekdays = ns.weekly_market()
        if weekdays then
            put(L.WK_M_DAYS, weekdays, nil, nil, nil, L.WK_M_TIP)
        end
        put(L.M_STATS)
        put(L.M_S_AUCTIONS, big(o.auctions))
        put(L.M_S_ITEMS, big(o.items))
        put(L.M_S_POSTED, o.posted and big(o.posted) or GRAY .. L.M_S_UNMEASURED .. '|r', nil, nil, nil, not o.posted and L.M_FLOW_WAIT or nil)
        put(L.M_S_GONE, o.gone and big(o.gone) or GRAY .. L.M_S_UNMEASURED .. '|r', nil, nil, nil, not o.gone and L.M_FLOW_WAIT or nil)
        if o.judged > 0 then
            put(L.M_S_PICKS, format(L.M_S_PICKS_VALUE, o.rose, o.judged))
        end
    end
    for i = used + 1, #m.entries do
        m.entries[i]:Hide()
    end
    m.tall = y + 8
    m.body:SetHeight(m.tall)
    m.scroll_to(tonumber((m.scroll:GetVerticalScroll())) or 0)
end

-- Over the start page's list its figures, a tile each (today_list makes them: today_tiles): what it
-- is, its sum, and a word to it. A click goes to the tab it comes from.
local TILE_GAP = 8
local function new_tiles(parent)
    local t = CreateFrame('Frame', nil, parent)
    t.tiles = {}
    for i = 1, 4 do
        local tile = CreateFrame('Button', nil, t)
        local back = fill(tile, 1, 1, 1, .03)
        back:SetAllPoints()
        local hover = fill(tile, 1, 1, 1, .04, 'HIGHLIGHT')
        hover:SetAllPoints()
        tile.label = text(tile)
        tile.label:SetPoint('TOPLEFT', 8, -6)
        tile.value = text(tile, nil, 'RIGHT')
        tile.value:SetPoint('TOPRIGHT', -8, -6)
        tile.note = text(tile, 'GameFontDisableSmall')
        tile.note:SetPoint('BOTTOMLEFT', 8, 6)
        tile.note:SetPoint('BOTTOMRIGHT', -8, 6)
        tile:SetScript('OnClick', function(self)
            if self.view then
                show_view(self.view)
                ns.watch_refresh()
            end
        end)
        t.tiles[i] = tile
    end
    return t
end

local function fill_tiles()
    local t = dash.frame.tiles
    local width = (tonumber((dash.frame:GetWidth())) or WIDTH) - 3 * PAD - DETAIL_WIDTH
    local height = TILE_ROWS * ROW_HEIGHT - 4
    t:ClearAllPoints()
    t:SetPoint('TOPLEFT', PAD, -TABLE_TOP)
    t:SetSize(width, height)
    local each = (width - 3 * TILE_GAP) / 4
    for i, tile in ipairs(t.tiles) do
        local says = today_tiles[i] or {}
        tile:ClearAllPoints()
        tile:SetPoint('TOPLEFT', (i - 1) * (each + TILE_GAP), 0)
        tile:SetSize(each, height)
        tile.label:SetText(HEADING .. (says.label or '') .. '|r')
        tile.value:SetText(says.value or '')
        tile.note:SetText(says.note or '')
        tile.view = says.view
    end
end

-- Under the start page's list, three curves over the last CHART_DAYS days, a point a day: how prices
-- stood against their usual (ns.outlook().level), what the character had (note_worth), and what the
-- trades made, summed up from the first of those days (Ledger.lua). Each with its figure of now, its
-- highest and lowest at the left, and the first and last day under it.
local CHART_DAYS, CHART_GAP, CHART_GUTTER = 30, 8, 74
local function new_charts(parent)
    local c = CreateFrame('Frame', nil, parent)
    c.boxes = {}
    for i = 1, 3 do
        local box = CreateFrame('Button', nil, c)
        local back = fill(box, 1, 1, 1, .03)
        back:SetAllPoints()
        if i == 1 then
            -- (the first shows prices or what is listed: a click changes it)
            local hover = fill(box, 1, 1, 1, .03, 'HIGHLIGHT')
            hover:SetAllPoints()
            box:SetScript('OnClick', function()
                chart_mode = chart_mode == nil and 'supply' or chart_mode == 'supply' and 'flow' or nil
                ns.watch_refresh()
            end)
        end
        -- (hovered: what the curve is, and that it has too few days yet where it has)
        box:SetScript('OnEnter', function(self)
            GameTooltip:SetOwner(self, 'ANCHOR_TOP')
            GameTooltip:AddLine(self.tip or '', 1, 1, 1, true)
            if self.few then
                GameTooltip:AddLine(L.C_FEW, 1, .6, .2, true)
            end
            if i == 1 then
                GameTooltip:AddLine(L.C_HINT, .6, .6, .6, true)
            end
            GameTooltip:Show()
        end)
        box:SetScript('OnLeave', function()
            GameTooltip:Hide()
        end)
        box.heading = text(box)
        box.heading:SetPoint('TOPLEFT', 8, -7)
        box.value = text(box, nil, 'RIGHT')
        box.value:SetPoint('TOPRIGHT', -8, -7)
        box.plot = new_plot(box, 10, 10, 2)
        box.plot:SetPoint('BOTTOMLEFT', CHART_GUTTER, 24)
        box.high = text(box, 'GameFontDisableSmall')
        box.high:SetPoint('TOPLEFT', box.plot, 'TOPLEFT', -CHART_GUTTER + 8, 0)
        box.low = text(box, 'GameFontDisableSmall')
        box.low:SetPoint('BOTTOMLEFT', box.plot, 'BOTTOMLEFT', -CHART_GUTTER + 8, 0)
        box.from = text(box, 'GameFontDisableSmall')
        box.from:SetPoint('TOPLEFT', box.plot, 'BOTTOMLEFT', 0, -5)
        box.to = text(box, 'GameFontDisableSmall', 'RIGHT')
        box.to:SetPoint('TOPRIGHT', box.plot, 'BOTTOMRIGHT', 0, -5)
        box.note = text(box, 'GameFontDisableSmall', 'CENTER')
        box.note:SetPoint('CENTER', box.plot, 'CENTER', 0, 0)
        c.boxes[i] = box
    end
    return c
end

-- How the prices of a profession's goods stood on each of the last CHART_DAYS days, in percent over or
-- under their usual: each item's price of a day (the data's history, ns.series) against the middle of
-- its own in those days, and of those the middle one, with GROUP_LEAST items or more that day.
local GROUP_LEAST = 3
local function middle(sorted)
    local n = #sorted
    return n % 2 == 1 and sorted[(n + 1) / 2] or (sorted[n / 2] + sorted[n / 2 + 1]) / 2
end
local function group_level(group, today)
    if group.level and group.level_day == today then
        return group.level
    end
    local ratios = {}
    for _, key in ipairs(group.keys) do
        local series = ns.series(key)
        local seen, prices = {}, {}
        for i = 1, series and CHART_DAYS or 0 do
            local place = today - CHART_DAYS + i - series.from + 1
            local value = place >= 1 and series.values[place]
            if value and value > 0 then
                seen[#seen + 1], prices[#prices + 1] = i, value
            end
        end
        if #seen >= 2 then
            local sorted = {}
            for j, value in ipairs(prices) do
                sorted[j] = value
            end
            sort(sorted)
            local usual = middle(sorted)
            for j, i in ipairs(seen) do
                ratios[i] = ratios[i] or {}
                tinsert(ratios[i], prices[j] / usual)
            end
        end
    end
    local values = {}
    for i = 1, CHART_DAYS do
        if ratios[i] and #ratios[i] >= GROUP_LEAST then
            sort(ratios[i])
            values[i] = middle(ratios[i]) * 100 - 100
        end
    end
    group.level, group.level_day = values, today
    return values
end

-- what the trades of the last CHART_DAYS days made up to each of them (worked out anew when the ledger
-- changed, and once an hour); empty without a trade
local profit_kept, profit_key
local function profit_days()
    local key = tostring(ns.ledger_version()) .. ':' .. floor(ns.now() / 3600)
    if profit_key ~= key then
        local values = {}
        local _, all = ns.ledger_rows(CHART_DAYS)
        if all and (all.spent > 0 or all.earned > 0) then
            for i = 1, CHART_DAYS do
                -- (today's is all of it)
                local _, after = ns.ledger_rows(CHART_DAYS - i)
                values[i] = all.profit - (i < CHART_DAYS and after and after.profit or 0)
            end
        end
        profit_kept, profit_key = values, key
    end
    return profit_kept
end

local function fill_charts()
    local c = dash.frame.charts
    local top = TABLE_TOP + (today_skip() + shown_rows()) * ROW_HEIGHT + 10
    local width = (tonumber((dash.frame:GetWidth())) or WIDTH) - 3 * PAD - DETAIL_WIDTH
    local height = max(60, (tonumber((dash.frame:GetHeight())) or HEIGHT) - top - FOOTER - 4)
    c:ClearAllPoints()
    c:SetPoint('TOPLEFT', PAD, -top)
    c:SetSize(width, height)
    local today = floor(ns.now() / DAY)
    local o = ns.outlook()
    local level = {}
    for i = 1, o and o.level.n or 0 do
        local place = CHART_DAYS - o.level.n + i
        if place >= 1 and o.level[i] then
            level[place] = o.level[i] - 100
        end
    end
    local worth, had = {}, type(dash.db.worth) == 'table' and dash.db.worth[who()] or {}
    for i = 1, CHART_DAYS do
        worth[i] = type(had[today - CHART_DAYS + i]) == 'number' and had[today - CHART_DAYS + i] or nil
    end
    local function percent(value)
        return format('%s%d%%', value < 0 and '-' or '+', whole(value))
    end
    local first = {heading = L.C_LEVEL, values = level, say = percent, tip = L.C_TIP_LEVEL}
    if chart_mode == 'flow' then
        -- (what left the lists a day in percent over or under what was listed anew)
        local flow = {}
        for i = 1, o and o.gone_days.n or 0 do
            local place = CHART_DAYS - o.gone_days.n + i
            local posted, gone = o.posted_days[i], o.gone_days[i]
            if place >= 1 and posted and gone and posted > 0 then
                flow[place] = gone / posted * 100 - 100
            end
        end
        first = {heading = L.C_FLOW, values = flow, say = percent, tip = L.C_TIP_FLOW}
    elseif chart_mode == 'supply' then
        local supply = {}
        for i = 1, o and o.supply.n or 0 do
            local place = CHART_DAYS - o.supply.n + i
            if place >= 1 and o.supply[i] then
                supply[place] = o.supply[i]
            end
        end
        first = {heading = L.C_SUPPLY, values = supply, say = big, tip = L.C_TIP_SUPPLY}
    elseif chart_mode then
        local chosen
        for _, group in ipairs(o and professions(o) or {}) do
            chosen = group.word == chart_mode and group or chosen
        end
        if chosen then
            first = {heading = L.C_LEVEL .. ': ' .. L[chart_mode], values = group_level(chosen, today), say = percent, tip = L.C_TIP_GROUP}
        else
            chart_mode = nil
        end
    end
    local series = {
        first,
        {heading = L.C_WORTH, values = worth, say = ns.money, tip = L.C_TIP_WORTH},
        {heading = L.C_PROFIT, values = profit_days(), say = signed, tip = L.C_TIP_PROFIT},
    }
    local each = (width - 2 * CHART_GAP) / 3
    for i, box in ipairs(c.boxes) do
        local s, plot = series[i], box.plot
        box:ClearAllPoints()
        box:SetPoint('TOPLEFT', (i - 1) * (each + CHART_GAP), 0)
        box:SetSize(each, height)
        plot.width, plot.height = each - CHART_GUTTER - 12, max(10, height - 60)
        plot:SetSize(plot.width, plot.height)
        local points, low, high = ns.chart_points(s.values, 1, CHART_DAYS, plot.width, plot.height)
        draw(plot, points)
        local last = points[#points]
        box.heading:SetText(HEADING .. s.heading .. '|r  ' .. GRAY .. format(L.RANGE, CHART_DAYS) .. '|r')
        box.value:SetText(last and s.say(last.value) or '')
        box.high:SetText(high and high ~= low and s.say(high) or '')
        box.low:SetText(low and high ~= low and s.say(low) or '')
        box.from:SetText(day_text(today - CHART_DAYS + 1))
        box.to:SetText(day_text(today))
        box.note:SetText(#points < 2 and L.C_COLLECTING or '')
        box.tip, box.few = s.tip, #points < 2
    end
end

dash.new_market, dash.new_charts, dash.new_tiles = new_market, new_charts, new_tiles
dash.fill_market, dash.fill_charts, dash.fill_tiles = ns.timed('market', fill_market), ns.timed('charts', fill_charts), fill_tiles
end

today_list = ns.timed('today', today_list)

-- (what the window's other files use of this one)
dash.today_list, dash.fill_today = today_list, fill_today
