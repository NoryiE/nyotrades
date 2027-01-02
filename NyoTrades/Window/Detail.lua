-- The window's side: the chosen item's title, words, curve and lines, and which of its buttons
-- it has. (Window\Core.lua says which file of the window holds what.)
local _, ns = ...
local L = ns.L
local dash = ns.window_dash

local floor, min, max, tonumber, tostring = floor, min, max, tonumber, tostring
local format, ipairs = format, ipairs
-- (the window's parts from its earlier files: Core.lua says which file holds what)
local PAD, HEADER, FOOTER, DETAIL_WIDTH, GUTTER = dash.PAD, dash.HEADER, dash.FOOTER, dash.DETAIL_WIDTH, dash.GUTTER
local CHART_HEIGHT, BODY_CHART, DURATIONS = dash.CHART_HEIGHT, dash.BODY_CHART, dash.DURATIONS
local LINE_HEIGHT, CUT, DETAIL_LINES, SUPPLY_HEIGHT = dash.LINE_HEIGHT, dash.CUT, dash.DETAIL_LINES, dash.SUPPLY_HEIGHT
local SUPPLY_GAP, RANGES, GREEN, GRAY, ORANGE = dash.SUPPLY_GAP, dash.RANGES, dash.GREEN, dash.GRAY, dash.ORANGE
local RED, HEADING, WARE_COLOR, VERDICT_COLOR = dash.RED, dash.HEADING, dash.WARE_COLOR, dash.VERDICT_COLOR
local VERDICT_WORD, trust_text, RISK_WORDS = dash.VERDICT_WORD, dash.trust_text, dash.RISK_WORDS
local MOST_RISKS, watched_ware, PERIODS, item_info = dash.MOST_RISKS, dash.watched_ware, dash.PERIODS, dash.item_info
local parts, colored_name, day_text, new_plot = dash.parts, dash.colored_name, dash.day_text, dash.new_plot
local draw, stretch, text, fill, price_now = dash.draw, dash.stretch, dash.text, dash.fill, dash.price_now
local signed, left_text, state_text = dash.signed, dash.left_text, dash.state_text
local DIFFICULTY_COLOR, span_text = dash.DIFFICULTY_COLOR, dash.span_text
local sell_forecast, forecast_text, undercut_advice = dash.sell_forecast, dash.forecast_text, dash.undercut_advice
local deal_result, fill_buy, fill_sell, fill_cancel = dash.deal_result, dash.fill_buy, dash.fill_sell, dash.fill_cancel
-- Seconds a "sells in about" is held against where no duration was chosen: an own auction whose time
-- left the game did not say, against the default duration (8 hours); what a recipe makes or a deal
-- buys, against the longest listing (24 hours): green when it sells within one auction.
local LEFT_UNKNOWN, LONGEST_LISTING = DURATIONS[2] * 3600, DURATIONS[#DURATIONS] * 3600
local draw_band = dash.draw_band
-- The fine history (Fine.lua): seconds after which its lists are old enough for a line saying that a reload
-- brings newer ones (the companion looks every 20 minutes); the height of that line; the colour of the
-- hours' button where the item has none
local RELOAD_AFTER, NOTE_HEIGHT, DISABLED = 2 * 3600, 14, '|cff5a5a5a'

-- The side's curves in the part that scrolls (body), as wide as the side (DETAIL_WIDTH): the price's in
-- its box with the level line and a second line (what was paid, what a making costs), the scale and the
-- days; under it what was listed day by day, or the daily curve in its place (Window\DailyChart.lua).
-- d: the side they belong to (its fields box, plot, supply, daily, ...); the hover reads d (Chart.lua).
-- The window's side builds them, and so does the market's column of NyoTrades Professions (dash.new_curves).
local function new_curves(d, body)
    local box = fill(body, 0, 0, 0, .35)
    d.box = box
    box:SetPoint('TOPLEFT', GUTTER, -BODY_CHART)
    box:SetSize(DETAIL_WIDTH - GUTTER - 8, CHART_HEIGHT)
    -- (the curve stays a few points inside the box, so its highest and lowest days are not on the edge)
    d.plot = new_plot(body, DETAIL_WIDTH - GUTTER - 16, CHART_HEIGHT - 12, 2)
    d.plot:SetPoint('BOTTOMLEFT', box, 'BOTTOMLEFT', 4, 6)
    -- TSM's long-run mean, a line across the box with its price at the right end
    d.plot.mean = fill(d.plot, 1, .82, 0, .45, 'BORDER')
    d.plot.mean:SetHeight(1)
    d.plot.mean_text = text(d.plot, 'GameFontDisableSmall', 'RIGHT')
    -- what the player paid for it, a line of its own with its price at the left end
    d.plot.paid = fill(d.plot, .5, .75, 1, .55, 'BORDER')
    d.plot.paid:SetHeight(1)
    d.plot.paid_text = text(d.plot, 'GameFontDisableSmall')
    d.plot.mark = fill(d.plot, 1, 1, 1, 1, 'OVERLAY')
    d.plot.mark:SetSize(6, 6)
    d.plot.mark:Hide()
    -- (one hover for it and the daily curve under it: Chart.lua, read_curve)
    d.plot:EnableMouse(true)
    d.plot:SetScript('OnEnter', dash.enter_curve)
    d.plot:SetScript('OnLeave', dash.leave_curve)
    d.high = text(body, 'GameFontDisableSmall', 'RIGHT')
    d.high:SetPoint('TOPRIGHT', box, 'TOPLEFT', -6, -2)
    d.low = text(body, 'GameFontDisableSmall', 'RIGHT')
    d.low:SetPoint('BOTTOMRIGHT', box, 'BOTTOMLEFT', -6, 2)
    d.from = text(body, 'GameFontDisableSmall')
    d.from:SetPoint('TOPLEFT', box, 'BOTTOMLEFT', 0, -3)
    d.to = text(body, 'GameFontDisableSmall', 'RIGHT')
    d.to:SetPoint('TOPRIGHT', box, 'BOTTOMRIGHT', 0, -3)
    d.note = text(body, 'GameFontDisableSmall', 'CENTER')
    d.note:SetPoint('CENTER', box)
    d.note:SetWidth(DETAIL_WIDTH - GUTTER - 16)
    d.note:SetWordWrap(true)

    -- under the price's curve what was listed of the item day by day, where the fetcher writes it
    d.supply_box = fill(body, 0, 0, 0, .35)
    d.supply_box:SetPoint('TOPLEFT', box, 'BOTTOMLEFT', 0, -SUPPLY_GAP)
    d.supply_box:SetSize(DETAIL_WIDTH - GUTTER - 8, SUPPLY_HEIGHT)
    d.supply = new_plot(body, DETAIL_WIDTH - GUTTER - 16, SUPPLY_HEIGHT - 10, 2)
    d.supply:SetPoint('BOTTOMLEFT', d.supply_box, 'BOTTOMLEFT', 4, 5)
    d.supply_head = text(body, 'GameFontDisableSmall', 'RIGHT')
    d.supply_head:SetPoint('RIGHT', d.supply_box, 'LEFT', -6, 0)
    d.supply_head:SetWidth(GUTTER - 10)
    d.supply_head:SetWordWrap(true)
    d.supply_high = text(body, 'GameFontDisableSmall', 'RIGHT')
    d.supply_high:SetPoint('TOPRIGHT', d.supply_box, 'TOPRIGHT', -4, -2)
    -- (in its place, for an item with daily figures, the daily curve: Window\DailyChart.lua)
    dash.new_daily(d, body)
end

-- The lines across the price's box (d.plot): the usual price or TSM's mean (held_against) at mean_y with its
-- price at the right end, and a second line (second = {value, label}) at paid_y with its price at the left
-- end; each hidden without its height
local function draw_levels(d, ware, held_against, mean_y, paid_y, second)
    local mean, mean_text = d.plot.mean, d.plot.mean_text
    mean:SetShown(mean_y ~= nil)
    mean_text:SetShown(mean_y ~= nil)
    if mean_y then
        mean:ClearAllPoints()
        mean:SetPoint('LEFT', d.plot, 'BOTTOMLEFT', 0, mean_y)
        mean:SetPoint('RIGHT', d.plot, 'BOTTOMRIGHT', 0, mean_y)
        -- (its price over the line, or under it where the line is in the upper half)
        local above = mean_y < d.plot.height / 2
        mean_text:ClearAllPoints()
        mean_text:SetPoint(above and 'BOTTOMRIGHT' or 'TOPRIGHT', mean, above and 'TOPRIGHT' or 'BOTTOMRIGHT', 0, above and 2 or -2)
        -- (a level still moving: its recent level, named for what it is; Level.lua)
        mean_text:SetText(format(ware and ware.usual and ((ware.moving or ware.on_recent) and L.CHART_LEVEL or L.CHART_USUAL) or L.CHART_TSM, ns.money(floor(held_against + .5))))
    end
    local paid, paid_text = d.plot.paid, d.plot.paid_text
    paid:SetShown(paid_y ~= nil)
    paid_text:SetShown(paid_y ~= nil)
    if paid_y then
        paid:ClearAllPoints()
        paid:SetPoint('LEFT', d.plot, 'BOTTOMLEFT', 0, paid_y)
        paid:SetPoint('RIGHT', d.plot, 'BOTTOMRIGHT', 0, paid_y)
        local above = paid_y < d.plot.height / 2
        paid_text:ClearAllPoints()
        paid_text:SetPoint(above and 'BOTTOMLEFT' or 'TOPLEFT', paid, above and 'TOPLEFT' or 'BOTTOMLEFT', 0, above and 2 or -2)
        paid_text:SetText(format(second.label, ns.money(floor(second.value + .5))))
    end
end

-- The side's curves for an item's fine history (fine = {kind = 'hours' or 'blocks', part (Fine.lua's), at
-- (when the companion's lists were made)}), in place of its days: the usual market of each hour or block as
-- the line, its lowest to highest market as a pale band under it, no band where it had no list; the usual
-- price's and the second line, and the price now read live, as with the days; under it the units listed per
-- hour or block (the daily curve, by days, hidden). The axis: the first hour or block at the left, at the
-- right when the lists were made ("As of 21:47"). Returns as fill_curves, and what the box says over it:
-- too little where fewer than two hours have a list (the blocks are drawn with two at least: Detail's caller).
-- Under the curves a grey line where the lists are more than RELOAD_AFTER old: when they were made (the right
-- end says "now" with a price read live) and that a reload brings newer ones; room kept for two lines of it.
local function fill_fine(d, key, ware, tsm, second, fine)
    local part, hourly = fine.part, fine.kind == 'hours'
    local now, pinned = ware and ware.live and ware.price or nil, nil
    if now then
        local top
        for i = 1, part.n do
            top = part.mid[i] and max(top or part.mid[i], part.mid[i]) or top
        end
        now = top and now or nil
        pinned = now and ware.lone and not ware.jump and now > 2 * top or nil
    end
    -- (the units listed per place: a curve with two places or more, as the days')
    local units = {}
    for i = 1, part.n do
        units[i] = part.units[i] or false
    end
    local wide = now and max(1, d.supply.width * (part.n - 1) / part.n) or d.supply.width
    local listed_points = ns.chart_points(units, 1, part.n, wide, d.supply.height)
    local curve = #listed_points >= 2
    d.supply_box:SetShown(curve)
    d.supply:SetShown(curve)
    d.supply_head:SetText(curve and L.D_SUPPLY_CURVE or '')
    d.supply_high:SetText(curve and ns.count_text(listed_points[#listed_points].value) or '')
    draw(d.supply, curve and listed_points or {})
    local below = curve and SUPPLY_GAP + SUPPLY_HEIGHT - 6 or 0
    local held_against = ware and ware.usual or tsm and tsm.mean or nil
    local points, low, high, mean_y, paid_y = ns.fine_points(part, d.plot.width, d.plot.height, held_against, second and second.value, now, pinned)
    d.from:SetText(ns.fine_label(part, hourly, 1))
    d.to:SetText(now and #points > 0 and L.CHART_NOW or ns.fine_stand(fine.at))
    d.plot.from, d.plot.now_from = nil, now and ns.price_from(ware) or nil
    draw(d.plot, points)
    draw_band(d.plot, points, d.plot.width / max(1, part.n - 1 + (now and 1 or 0)))
    draw_levels(d, ware, held_against, mean_y, paid_y, second)
    d.plot.points = points
    if d.plot.key ~= key or #points == 0 then
        d.plot.key, d.plot.read = key, nil
        d.plot.mark:Hide()
    end
    -- (the places the hover reads: an hour's or a block's name, the price now's none)
    local stops = {kind = fine.kind}
    for _, point in ipairs(points) do
        stops[#stops + 1] = {x = point.x, point = point, now = point.now, fine = not point.now and ns.fine_label(part, hourly, point.place) or nil}
    end
    dash.fill_daily(d, key, nil, nil, nil, nil, now, points, stops)
    d.high:SetText(high and ns.money(high) or '')
    d.low:SetText(low and high ~= low and ns.money(low) or '')
    -- (old lists: a grey line under the curves, the reload's own words)
    local note = d.fine_note
    if not note then
        note = text(d.body, 'GameFontDisableSmall')
        note:SetWidth(DETAIL_WIDTH - GUTTER - 8)
        note:SetWordWrap(true)
        d.fine_note = note
    end
    local old = ns.now() - fine.at > RELOAD_AFTER
    note:ClearAllPoints()
    note:SetPoint('TOPLEFT', curve and d.supply_box or d.box, 'BOTTOMLEFT', 0, curve and -3 or -16)
    note:SetText(old and format(L.FINE_RELOAD, ns.fine_time(fine.at)) or '')
    note:SetShown(old)
    -- (the line wraps at the side's width: two lines' room, as the daily curve's note has)
    below = below + (old and 2 * NOTE_HEIGHT + (curve and 0 or 14) or 0)
    return below, points, hourly and part.count < 2 and format(L.FINE_FEW_HOURS, part.count) or nil
end

-- The side's curves drawn for an item (key; nil: none) over the range of days chosen (dash.range): its
-- price's days (series: ns.series's) with the price now after them where the words judge one read live
-- (ware: the item as one of the goods, watched_ware; nil for none), held against its usual price as the
-- advice takes it, else TSM's long-run mean (tsm: ns.tsm's); a second line where second = {value, label}
-- (label: a format for the value in money: what was paid, what a making costs); under it the daily curve
-- or what was listed. Returns how much lower what follows the price's box starts (the curve under it),
-- and the price's points. Where the box stands is the caller's: nothing drawn here depends on it.
local function fill_curves(d, key, ware, series, tsm, second, fine)
    if fine then
        return fill_fine(d, key, ware, tsm, second, fine)
    end
    -- (the price now the words judge, where it was read live: one more point of the price's curve after
    -- its last day, the axis saying "now" there; the data's is no price now, the words say whose it is.
    -- One only asked and over twice the stretch's highest day would press the curve flat: the point at the
    -- top edge then, off the scale, the hover saying so.)
    local first, last, now, pinned
    if series then
        first, last = stretch(series, dash.range)
        now = ware and ware.live and ware.price or nil
        if now then
            local top
            for i = first, last do
                local value = series.values[i]
                if value then
                    top = max(top or value, value)
                end
            end
            -- (no day to go after: no curve, no point of it)
            now = top and now or nil
            pinned = now and ware.lone and not ware.jump and now > 2 * top or nil
        end
    end
    -- (what was listed of it day by day: a curve with two days or more. Its last day under the price's
    -- last day: with the point of the price now after that, a step short of the right edge. Not for an
    -- item with daily figures: the daily curve stands in its place, as tall as the price's.)
    local daily = key and ns.daily(key)
    local listed, listed_points = not daily and ware and ware.more and ware.more.units, {}
    if listed then
        local wide = now and max(1, d.supply.width * (last - first) / (last - first + 1)) or d.supply.width
        listed_points = ns.chart_points(listed, 1, listed.n, wide, d.supply.height)
    end
    local curve = #listed_points >= 2
    d.supply_box:SetShown(curve)
    d.supply:SetShown(curve)
    d.supply_head:SetText(curve and L.D_SUPPLY_CURVE or '')
    d.supply_high:SetText(curve and ns.count_text(listed_points[#listed_points].value) or '')
    draw(d.supply, curve and listed_points or {})
    local below = daily and dash.DAILY_DOWN or curve and SUPPLY_GAP + SUPPLY_HEIGHT - 6 or 0
    -- (the curve is held against the item's usual price as its advice takes it, else TSM's long-run mean)
    local held_against = ware and ware.usual or tsm and tsm.mean or nil
    local points, low, high, mean_y, paid_y = {}, nil, nil, nil, nil
    if series then
        points, low, high, mean_y, paid_y = ns.chart_points(series.values, first, last, d.plot.width, d.plot.height, held_against, second and second.value, now, pinned)
        d.from:SetText(day_text(series.from + first - 1))
        d.to:SetText(now and #points > 0 and L.CHART_NOW or day_text(series.from + last - 1))
        d.plot.from, d.plot.now_from = series.from, now and ns.price_from(ware) or nil
    else
        d.from:SetText('')
        d.to:SetText('')
    end
    draw(d.plot, points)
    -- (no band of the fine history under a curve of days: fill_fine)
    if d.plot.bars then
        draw_band(d.plot, {}, 0)
    end
    if d.fine_note then
        d.fine_note:Hide()
    end
    draw_levels(d, ware, held_against, mean_y, paid_y, second)
    d.plot.points = points
    if d.plot.key ~= key or #points == 0 then
        d.plot.key, d.plot.read = key, nil
        d.plot.mark:Hide()
    end
    -- (the daily curve, and the days the hover reads on both)
    dash.fill_daily(d, key, daily or nil, series, first, last, now, points)
    d.high:SetText(high and ns.money(high) or '')
    d.low:SetText(low and high ~= low and ns.money(low) or '')
    return below, points
end

local function new_detail(parent)
    local d = CreateFrame('Frame', nil, parent)
    -- (at the window's right, from under its top to over its foot)
    d:SetWidth(DETAIL_WIDTH)
    d:SetPoint('TOPRIGHT', -PAD, -(HEADER + 4))
    d:SetPoint('BOTTOMRIGHT', -PAD, FOOTER + 4)
    local back = fill(d, 1, 1, 1, .03)
    back:SetAllPoints()
    d.title = text(d, 'GameFontNormalLarge')
    d.title:SetPoint('TOPLEFT', 8, -8)
    d.title:SetWidth(DETAIL_WIDTH - 16)
    -- (beside it what the item's price speaks for, in a word: as in the goods' tab)
    d.advice = text(d, 'GameFontNormal', 'RIGHT')
    d.advice:SetPoint('TOPRIGHT', -8, -10)
    -- Under the title, what is done with the item (the price, how many, the button, what came of it:
    -- placed by layout, by what of it is shown); under that everything known of it, which scrolls.
    d.scroll = CreateFrame('ScrollFrame', nil, d)
    local body = CreateFrame('Frame', nil, d.scroll)
    body:SetSize(DETAIL_WIDTH - 6, 10)
    d.scroll:SetScrollChild(body)
    d.body = body
    d.thumb = fill(d, 1, 1, 1, .22, 'OVERLAY')
    d.thumb:SetWidth(3)
    d.scroll:EnableMouseWheel(true)
    d.scroll:SetScript('OnMouseWheel', function(_, delta)
        d.scroll_to((d.scroll:GetVerticalScroll() or 0) - delta * 2 * LINE_HEIGHT)
    end)
    -- the body moved to an offset, as far as there is more of it than is seen; the bar at the right says where
    d.scroll_to = function(offset)
        local seen, all = d.scroll:GetHeight() or 0, d.body.tall or 0
        offset = max(0, min(offset, all - seen))
        d.scroll:SetVerticalScroll(offset)
        d.thumb:SetShown(seen > 0 and all > seen)
        if seen > 0 and all > seen then
            d.thumb:SetHeight(max(12, seen * seen / all))
            d.thumb:ClearAllPoints()
            d.thumb:SetPoint('TOPRIGHT', d.scroll, 'TOPRIGHT', 5, -offset / all * seen)
        end
    end
    d.ranges = {}
    for i = #RANGES, 1, -1 do
        local button = CreateFrame('Button', nil, body)
        button:SetSize(34, 16)
        if i == #RANGES then
            button:SetPoint('TOPRIGHT', -8, -4)
            d.range_last = button
        else
            button:SetPoint('RIGHT', d.ranges[i + 1], 'LEFT', -2, 0)
        end
        button.label = text(button, 'GameFontHighlightSmall', 'CENTER')
        button.label:SetAllPoints()
        button.days = RANGES[i]
        button:SetScript('OnClick', function(self)
            dash.range, dash.fine = self.days, nil
            ns.watch_refresh()
        end)
        d.ranges[i] = button
    end
    -- (left of them the last 24 hours (Fine.lua): chosen it stays so (dash.fine) till a range of days is; grey,
    -- and saying why, for an item without them)
    local hours = CreateFrame('Button', nil, body)
    hours:SetSize(46, 16)
    hours:SetPoint('RIGHT', d.ranges[1], 'LEFT', -2, 0)
    hours.label = text(hours, 'GameFontHighlightSmall', 'CENTER')
    hours.label:SetAllPoints()
    if hours.SetMotionScriptsWhileDisabled then
        hours:SetMotionScriptsWhileDisabled(true)
    end
    hours:SetScript('OnClick', function(self)
        if not self.grey then
            dash.fine = 'hours'
            ns.watch_refresh()
        end
    end)
    hours:SetScript('OnEnter', function(self)
        if self.grey then
            GameTooltip:SetOwner(self, 'ANCHOR_TOP')
            GameTooltip:SetText(L.FINE_ONLY, 1, 1, 1, 1, true)
            GameTooltip:Show()
        end
    end)
    hours:SetScript('OnLeave', function()
        GameTooltip:Hide()
    end)
    d.hours = hours
    -- (the item chosen on the snipe list, on the Deals, Search and goods tabs: small, under the title; Snipes.lua)
    ns.snipe_detail_button(d)

    -- the item in a few sentences (ns.item_words), over its curve: fill_detail puts the curve and
    -- the lines under it, as high as it is
    d.words = text(body, 'GameFontHighlightSmall')
    d.words:SetPoint('TOPLEFT', 8, -4)
    d.words:SetWidth(DETAIL_WIDTH - 22)
    d.words:SetWordWrap(true)
    d.words:SetJustifyV('TOP')
    d.words:SetSpacing(2)
    -- ("More" under them: ItemText.lua)
    ns.item_fold(d, body)
    -- (an AI's recommendation on the item under the fold, over the curves: fill_detail, ai_item_draw)
    d.ai_item = text(body, 'GameFontHighlightSmall')
    d.ai_item:SetWidth(DETAIL_WIDTH - 22)
    d.ai_item:SetWordWrap(true)
    d.ai_item:SetJustifyV('TOP')
    d.ai_item:SetSpacing(2)
    d.ai_item:Hide()
    -- (the AI's research on the item before it, and the button that asks for one: research_draw, Research.lua)
    d.research = text(body, 'GameFontHighlightSmall')
    d.research:SetWidth(DETAIL_WIDTH - 22)
    d.research:SetWordWrap(true)
    d.research:SetJustifyV('TOP')
    d.research:SetSpacing(2)
    d.research:Hide()
    -- (in the fold button's look: ItemText.lua's ns.item_fold)
    d.research_ask = CreateFrame('Button', nil, body)
    d.research_ask:SetSize(180, 16)
    d.research_ask.label = d.research_ask:CreateFontString(nil, 'OVERLAY', 'GameFontNormalSmall')
    d.research_ask.label:SetPoint('LEFT', 0, 0)
    d.research_ask.label:SetJustifyH('LEFT')
    d.research_ask.label:SetText(L.RS_ASK)
    d.research_ask:SetScript('OnClick', function(self)
        local done, why = ns.research_ask(self.key)
        -- (5 asks wait already: said in a dialog, as a failed action is)
        if not done and why == 'full' and ns.notice then
            ns.notice(L.RS_FULL_TITLE, L.RS_FULL)
        end
        if ns.watch_refresh then
            ns.watch_refresh()
        end
    end)
    d.research_ask:Hide()
    -- (the curves under them: new_curves, above)
    new_curves(d, body)

    -- what is known of the item, a line each: what it is on the left, its value on the right
    d.lines = {}
    for i = 1, DETAIL_LINES do
        local y = -(BODY_CHART + CHART_HEIGHT + 28 + (i - 1) * LINE_HEIGHT)
        local label, value = text(body, 'GameFontDisable'), text(body, nil, 'RIGHT')
        label:SetPoint('TOPLEFT', 8, y)
        value:SetPoint('TOPRIGHT', -8, y)
        d.lines[i] = {label = label, value = value}
    end

    -- buying, for a result of the search: how many (a trade good), the button with what they cost, and
    -- under it what came of the last purchase
    d.message = text(d, 'GameFontHighlightSmall')
    d.message:SetJustifyV('TOP')
    d.message:SetSize(DETAIL_WIDTH - 16, 26)
    d.message:SetWordWrap(true)
    d.quantity = CreateFrame('EditBox', nil, d)
    d.quantity:SetSize(52, 26)
    d.quantity:SetFontObject('GameFontHighlight')
    d.quantity:SetJustifyH('CENTER')
    d.quantity:SetAutoFocus(false)
    d.quantity:SetNumeric(true)
    d.quantity:SetMaxLetters(5)
    local dark = fill(d.quantity, 0, 0, 0, .5)
    dark:SetAllPoints()
    d.quantity:SetScript('OnEscapePressed', d.quantity.ClearFocus)
    d.quantity:SetScript('OnEnterPressed', d.quantity.ClearFocus)
    d.buy = CreateFrame('Button', nil, d)
    d.buy:SetHeight(26)
    d.buy.back = fill(d.buy, .16, .45, .2, 1)
    d.buy.back:SetAllPoints()
    local lit = fill(d.buy, 1, 1, 1, .08, 'HIGHLIGHT')
    lit:SetAllPoints()
    d.buy.label = text(d.buy, 'GameFontHighlight', 'CENTER')
    d.buy.label:SetAllPoints()
    -- posting, for an item of the bags: its price for one in gold, silver and copper, and how long
    d.price = {}
    local x = 8
    for i = 1, 3 do
        local box = CreateFrame('EditBox', nil, d)
        box:SetSize(i == 1 and 48 or 30, 24)
        box:SetFontObject('GameFontHighlight')
        box:SetJustifyH('CENTER')
        box:SetAutoFocus(false)
        box:SetNumeric(true)
        box:SetMaxLetters(i == 1 and 6 or 2)
        local under = fill(box, 0, 0, 0, .5)
        under:SetAllPoints()
        box.coin = text(d)
        box.coin:SetPoint('LEFT', box, 'RIGHT', 2, 0)
        box.coin:SetText(ns.coins[i])
        box:SetScript('OnEscapePressed', box.ClearFocus)
        box:SetScript('OnEnterPressed', box.ClearFocus)
        d.price[i], x = box, x + (i == 1 and 48 or 30) + 22
    end
    -- (how long: a button for each of the game's durations in a row of their own, the one chosen lit;
    -- each says the chance to sell at the price for its hours where one is known: Window\SellTab.lua)
    d.durations = {}
    for i = 1, #DURATIONS do
        local button = CreateFrame('Button', nil, d)
        button:SetSize(102, 20)
        button.back = fill(button, 1, 1, 1, .08)
        button.back:SetAllPoints()
        local lit = fill(button, 1, 1, 1, .08, 'HIGHLIGHT')
        lit:SetAllPoints()
        button.label = text(button, 'GameFontHighlightSmall', 'CENTER')
        button.label:SetAllPoints()
        -- (the player's choice: it holds for the item shown (fill_sell's duration_for) and is his last
        -- choice for an item without a suggestion; the side drawn again, the hint on the hours with it)
        -- (while the game asks whether a post of the item shown is meant, another duration clicked here
        -- drops the question with the one it was about: fill_sell, by Sell.lua's ns.post_asked_for)
        button:SetScript('OnClick', function()
            dash.db.duration, d.duration_click = i, i
            if d.mode == 'sell' and dash.view == 'bags' then
                dash.fill_detail(dash.selected)
            else
                d.again()
            end
        end)
        button:Hide()
        d.durations[i] = button
    end
    -- (over them the chance to sell at the price for the hours chosen, and why, in a sentence or two)
    d.chance = text(d, 'GameFontDisableSmall')
    d.chance_value = text(d, 'GameFontHighlightSmall', 'RIGHT')
    d.chance_words = text(d, 'GameFontHighlightSmall')
    d.chance_words:SetWidth(DETAIL_WIDTH - 16)
    d.chance_words:SetWordWrap(true)
    d.chance_words:SetJustifyV('TOP')
    d.chance:SetText(L.CHANCE)
    d.chance:Hide()
    d.chance_value:Hide()
    d.chance_words:Hide()
    -- (beside it: the price from which the goods advise to sell, put into the boxes by a click)
    d.usual = CreateFrame('Button', nil, d)
    d.usual:SetSize(66, 24)
    local usual_back = fill(d.usual, 1, 1, 1, .08)
    usual_back:SetAllPoints()
    local usual_lit = fill(d.usual, 1, 1, 1, .08, 'HIGHLIGHT')
    usual_lit:SetAllPoints()
    d.usual.label = text(d.usual, 'GameFontHighlightSmall', 'CENTER')
    d.usual.label:SetAllPoints()
    d.usual.label:SetText(L.POST_USUAL)
    d.usual:SetScript('OnClick', function(self)
        local price = self.price
        if price then
            d.price[1]:SetText(tostring(floor(price / 10000)))
            d.price[2]:SetText(tostring(floor(price / 100) % 100))
            d.price[3]:SetText(tostring(price % 100))
            d.again()
        end
    end)
    d.usual:SetScript('OnEnter', function(self)
        GameTooltip:SetOwner(self, 'ANCHOR_TOPRIGHT')
        GameTooltip:SetText(self.tip or format(L.POST_USUAL_TIP, ns.money(self.price or 0)), 1, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    d.usual:SetScript('OnLeave', function()
        GameTooltip:Hide()
    end)
    d.usual:Hide()
    -- (under the price: three small buttons in a row that put the cheapest other price that is no bait
    -- into the boxes, a copper under it (Selling.lua, ns.sell_lowest), or a price near the usual one (at
    -- most a copper under the cheapest, where a usual price is known); they only fill the boxes, short
    -- labels, the full meaning in their tooltips. Shut, with why in their tooltip, without a fresh reading
    -- or with nobody else listing it.)
    for _, which in ipairs({'match', 'under', 'near'}) do
        local button = CreateFrame('Button', nil, d)
        button:SetSize(102, 20)
        local back = fill(button, 1, 1, 1, .08)
        back:SetAllPoints()
        local lit = fill(button, 1, 1, 1, .08, 'HIGHLIGHT')
        lit:SetAllPoints()
        button.label = text(button, 'GameFontHighlightSmall', 'CENTER')
        button.label:SetAllPoints()
        button.label:SetText(which == 'match' and L.PB_MATCH or which == 'under' and L.PB_UNDER or L.PB_USUAL)
        if button.SetMotionScriptsWhileDisabled then
            button:SetMotionScriptsWhileDisabled(true)
        end
        button:SetScript('OnClick', function(self)
            local price = self.price
            if price and d.mode == 'sell' then
                d.price[1]:SetText(tostring(floor(price / 10000)))
                d.price[2]:SetText(tostring(floor(price / 100) % 100))
                d.price[3]:SetText(tostring(price % 100))
                d.again()
            end
        end)
        button:SetScript('OnEnter', function(self)
            GameTooltip:SetOwner(self, 'ANCHOR_TOPRIGHT')
            GameTooltip:SetText(self.tip or '', 1, 1, 1, 1, true)
            GameTooltip:Show()
        end)
        button:SetScript('OnLeave', function()
            GameTooltip:Hide()
        end)
        button:Hide()
        d[which] = button
    end
    -- (and under the button what a post brings, a short line each: Selling.lua, ns.sell_breakdown)
    d.sum = {}
    for i = 1, 7 do
        local label, value = text(d, 'GameFontDisableSmall'), text(d, 'GameFontHighlightSmall', 'RIGHT')
        label:Hide()
        value:Hide()
        d.sum[i] = {label = label, value = value}
    end
    d.buy.click = function(self)
        if d.mode == 'cancel' then
            if self.can then
                ns.auction_cancel(self.auction)
            end
            return
        elseif d.mode == 'sell' then
            if self.can then
                -- (the player's yes where the side drawn last found the game's question to be about the
                -- post it shows (fill_sell, which drops any other) and it is still open for the item;
                -- a button that still says so with the question gone does nothing)
                if self.asked then
                    if ns.post_asked_for(self.item.key) then
                        ns.post_confirm()
                    end
                else
                    -- (with the chance to sell the side said for it, for the journal: fill_sell)
                    ns.post(self.item, self.n, self.unit, d.duration_now or dash.db.duration, self.chance, self.chance_by, self.chance_ahead,
                        self.chance_figures)
                end
            end
            return
        end
        -- (asked again here: a button shut may still be clicked by a macro or another addon)
        -- (and drawn anew first: a deal may have been fitted again since the button was drawn; what is
        -- bought is what the button then says, of the same item)
        local shown = d.bought
        ns.watch_refresh()
        if self.can and d.bought == shown then
            ns.buy(self.n)
        end
    end
    d.buy:SetScript('OnClick', d.buy.click)
    return d
end

-- what the deals bought of an item came to, in a line's words (Ledger.lua, ns.ledger_record); nil without any
local function record_text(id)
    local record = id and ns.ledger_record(id)
    if not record or record.sold + record.stale == 0 then
        return
    end
    local said = record.sold > 0 and format(L.RECORD_SOLD, record.sold, floor(record.got / record.promised * 100 + .5)) or nil
    local lies = record.stale > 0 and format(L.RECORD_STALE, record.stale) or nil
    return (record.factor < .95 and ORANGE or GREEN) .. (said and lies and said .. ', ' .. lies or said or lies) .. '|r'
end

-- The lines under the curve as {label, value}: for a deal what to do with it first, for an item of
-- the bags what it brings; then what is for sale, and what sold by TSM.
local MOST_USES = 3
local SLOT_HOURS = {'00-06', '06-12', '12-18', '18-24'}
local function detail_lines(key, e, tsm, result, shown)
    local lines = {}
    local function add(label, value)
        lines[#lines + 1] = {label, value}
    end
    local auction = dash.view == 'auctions' and dash.auction_of[shown]
    local line = dash.view == 'results' and dash.ledger_of[shown]
    if line and line.lot then
        -- (a purchase: its figures (Results.lua), then its item's in the period, as the table by item has them)
        for _, said in ipairs(ns.results_lot_lines(line)) do
            add(said[1], said[2])
        end
        local item
        for _, row in ipairs((ns.ledger_rows(PERIODS[dash.db.period] or nil))) do
            item = row.name == line.name and row or item
        end
        if not item then
            return lines
        end
        add(HEADING .. L.DL_ITEM .. '|r', '')
        line = item
    end
    if line then
        -- (the ledger's item: nothing but what was bought and sold of it)
        if line.bought > 0 then
            add(L.D_L_BOUGHT, tostring(line.bought))
            add(L.D_L_SPENT, ns.money(line.spent))
            add(L.D_L_EACH_BUY, ns.money(floor(line.spent / line.bought + .5)))
        end
        if line.sold > 0 then
            add(L.D_L_SOLD, tostring(line.sold))
            add(L.D_L_EARNED, ns.money(line.earned))
            add(L.D_L_EACH_SALE, ns.money(floor(line.earned / line.sold + .5)))
            add(L.D_L_PROFIT, signed(line.profit))
            if line.kind == 'mixed' then
                add(L.D_L_FLIP, signed(line.flip))
                add(L.D_L_OWN, signed(line.own))
            end
            if line.roi then
                add(L.D_L_ROI, (line.roi < 0 and RED or GREEN) .. format('%+d%%', line.roi) .. '|r')
            end
        end
        if line.lost > 0 then
            add(L.D_L_LOST, RED .. '-' .. ns.money(line.lost) .. '|r')
        end
        if line.bought > line.sold then
            add(L.D_L_HOLDING, tostring(line.bought - line.sold))
        end
        if record_text(line.id) then
            add(L.D_RECORD, record_text(line.id))
        end
        return lines
    elseif auction then
        local state, other = ns.auction_state(auction)
        add(L.D_A_UNITS, tostring(auction.count))
        add(L.D_A_PRICE, ns.money(auction.price))
        -- (a sold one's whole as the game says it, not its price for one times its units: Auctions.lua)
        add(L.D_A_TOTAL, ns.money(auction.total or auction.price * auction.count))
        if not auction.sold then
            add(L.D_A_LEFT, left_text(ns.auction_left(auction)))
        end
        add(L.D_A_STATE, state_text(auction))
        local off = not auction.sold and ns.auction_off(auction)
        if off then
            add(L.COL_USUAL, (off >= ns.rule.own_dear and ORANGE or '|cffffffff') .. format('%+d%%', off) .. '|r')
        end
        if other and state ~= 'sold' then
            add(L.D_A_OTHER, ns.money(other))
        end
        local ahead, advice, seconds = undercut_advice(auction)
        if ahead then
            -- (by how much, how many units are ahead, what to do, and what taking it down costs: Selling.lua)
            local facts = ns.undercut_facts(auction)
            if facts.under then
                add(L.D_A_UNDER, ORANGE .. format(L.D_A_UNDER_BY, ns.money(facts.under), facts.percent >= 1 and tostring(facts.percent) or '<1') .. '|r')
            end
            add(L.D_A_AHEAD, ns.count_text(ahead))
            if advice then
                -- (to wait without a time: only bait under it, or how long it has left not known)
                add(L.D_A_ADVICE, advice == 'wait' and GREEN .. (seconds and not facts.left_unknown and not facts.bait_only and format(L.A_WAIT, span_text(seconds)) or L.A_LEAVE) .. '|r'
                    or advice == 'keep' and GREEN .. L.A_KEEP .. '|r'
                    or advice == 'hold' and GREEN .. L.A_HOLD_LONG .. '|r'
                    or ORANGE .. format(L.A_TAKE_DOWN, span_text(seconds)) .. '|r')
            end
            -- (an exact deposit, of a posting seen made, is said as it is: Selling.lua)
            add(L.D_A_COST, facts.deposit and (facts.deposit_kind == 'exact' and ns.money(facts.deposit)
                or format(facts.deposit_kind == 'maybe' and L.D_A_COST_MAYBE or L.D_A_COST_ABOUT, ns.money(facts.deposit)))
                or GRAY .. L.D_A_COST_UNKNOWN .. '|r')
        elseif off and off >= ns.rule.own_far and state ~= 'undercut' then
            add(L.D_A_ADVICE, ORANGE .. L.A_DEAR_LONG .. '|r')
        end
        -- (and when the auction itself is guessed to have sold, against the time it has left)
        local reading = not auction.sold and ns.live(auction.live or auction.key)
        if reading then
            local _, sells = sell_forecast(auction.key, auction.item, auction.price, auction.count, reading.tiers)
            if sells then
                add(L.D_SELLS_IN, forecast_text(sells, ns.auction_left(auction) or LEFT_UNKNOWN))
            end
        end
    end
    local deal = dash.view == 'deals' and dash.deal_of[key]
    local carried = dash.view == 'bags' and dash.bag_of[key]
    local craft = dash.view == 'crafts' and dash.craft_of[shown]
    if craft then
        add(L.D_C_PROFESSION, craft.profession .. (craft.learned and '' or '  ' .. GRAY .. L.CRAFT_UNLEARNED .. '|r'))
        add(L.D_C_SKILL, (DIFFICULTY_COLOR[craft.difficulty] or '') .. L['CRAFT_SKILL_' .. craft.difficulty] .. '|r')
        -- (a line a material: how many of it, what they cost together, and grey what the player has of
        -- it against what one making needs: the bags', and the bank's apart (Crafts.lua, Bank.lua))
        for _, reagent in ipairs(craft.reagents) do
            local name = item_info(tostring(reagent[1]))
            local bank = reagent.bank or 0
            local have = '  ' .. GRAY .. (bank > 0 and format(L.CRAFT_HAVE_BANK, reagent.have or 0, bank, reagent[2])
                or format(L.CRAFT_HAVE, reagent.have or 0, reagent[2])) .. '|r'
            add(reagent[2] .. 'x ' .. (name or '#' .. reagent[1]), (reagent.price and ns.money(reagent.cost or reagent.price * reagent[2])
                .. (reagent.vendor and '  ' .. GRAY .. L.CRAFT_VENDOR .. '|r' or reagent.at_vendor and '  ' .. GRAY .. L.W_VENDOR .. '|r' or '') or GRAY .. L.WATCH_NO_PRICE .. '|r') .. have)
        end
        -- (where something is made instead of bought: the chain, a line a step, and what to buy; Chains.lua)
        for _, said in ipairs(ns.chain_lines and ns.chain_lines(craft) or {}) do
            add(said[1], said[2])
        end
        if craft.cost then
            add(L.D_C_COST, ns.money(craft.cost))
        end
        if craft.yield ~= 1 then
            add(L.D_C_YIELD, tostring(craft.yield))
        end
        if craft.sell then
            -- (at the price level where the price now stands over it, and that price on a line of its own;
            -- Crafts.lua. The product's level and weekly rhythm are in its own lines below.)
            add(L.D_C_SELL, ns.money(craft.sell) .. (craft.on_level and '  ' .. GRAY .. L.CRAFT_AT_LEVEL .. '|r'
                or craft.on_usual and '  ' .. GRAY .. L.CRAFT_ON_USUAL .. '|r' or ''))
            if craft.on_level and craft.sell_now then
                add(L.D_C_SELL_NOW, ns.money(craft.sell_now))
            end
            add(L.D_BRINGS, ns.money(craft.brings))
        end
        if craft.profit then
            add(L.D_C_PROFIT, signed(craft.profit))
        end
        add(L.D_C_CAN, tostring(craft.can))
        -- (more with what lies in the bank: fetched first, the game crafts from the bags alone)
        if (craft.can_all or 0) > craft.can then
            add(L.D_C_CAN_BANK, tostring(craft.can_all))
        end
        -- (how long what one making gives is guessed to take to sell)
        if craft.sell then
            local reading = ns.live(craft.item_key)
            local _, sells = sell_forecast(craft.item_key, craft.item, craft.sell + 1, craft.yield, reading and reading.tiers)
            if sells then
                add(L.D_SELLS_IN, forecast_text(sells, LONGEST_LISTING))
            end
        end
    elseif result then
        local reading, failed = ns.search_reading()
        if reading then
            add(L.S_CHEAPEST, reading.tiers[1] and ns.money(reading.tiers[1][1]) or GRAY .. L.WATCH_NO_PRICE .. '|r')
            add(L.S_LISTED_NOW, ns.count_text(reading.units))
        else
            add(L.S_CHEAPEST, GRAY .. (failed and L.READ_FAILED or L.READING) .. '|r')
        end
    elseif deal and deal.gear then
        -- (a gear deal: its own figures, Gear.lua)
        add(L.D_GRADE, trust_text(deal))
        for _, pair in ipairs(ns.gear_lines(deal)) do
            add(pair[1], pair[2])
        end
    elseif deal then
        add(L.D_GRADE, trust_text(deal))
        if #deal.risks > 0 then
            -- (what took something off it, on a line of its own)
            local words = {}
            for i = 1, min(#deal.risks, MOST_RISKS) do
                words[i] = L[RISK_WORDS[deal.risks[i]]]
            end
            add('', VERDICT_COLOR[deal.verdict] .. table.concat(words, ', ') .. (#deal.risks > MOST_RISKS and ', ...' or '') .. '|r')
        end
        -- the whole deal, under a heading of its own; what the player's gold buys of it is under the button
        local whole = deal
        add(HEADING .. format(L.D_G_DEAL, whole.units) .. '|r', '')
        add(L.COL_BUY, ns.money(floor(whole.cost / whole.units + .5)))
        add(deal.vendor and L.D_VENDOR_AT or L.COL_RESALE, ns.money(whole.sell))
        add(L.D_COST, ns.money(whole.cost))
        add(deal.vendor and L.D_VENDOR_PROFIT or L.D_PROFIT, GREEN .. '+' .. ns.money(whole.profit) .. '|r')
        add(L.D_EXPECTED, '+' .. ns.money(floor(whole.profit * deal.trust / 100 + .5)))
        -- (what the player's gold buys of it binds much of that gold: said, not hidden; Buyup.lua)
        local binds = ns.buyup_binds(deal.cost)
        if binds then
            add(L.D_BINDS, ORANGE .. format(L.D_BINDS_GOLD, binds) .. '|r')
        end
        -- (how long the lot is guessed to take to sell again at that price, once what is cheaper is gone)
        local reading = ns.live(key)
        local _, sells = sell_forecast(key, deal.id, whole.sell, whole.units, reading and reading.tiers, whole.units)
        if deal.vendor then
            sells = nil -- (a vendor buys at once)
        end
        if record_text(deal.id) then
            add(L.D_RECORD, record_text(deal.id))
        end
        if sells then
            add(L.D_SELLS_IN, forecast_text(sells, LONGEST_LISTING))
        end
    elseif carried then
        local price = price_now(key)
        -- (the units in the bank apart, with how old the bank's reading is: Bank.lua; what they bring
        -- with the bags')
        local bank = carried.bank or 0
        if carried.count > 0 or bank <= 0 then
            add(L.D_CARRIED, tostring(carried.count))
        end
        if bank > 0 then
            local age = ns.bank_age()
            add(L.D_BANK, bank .. (age and '  ' .. GRAY .. format(L.BANK_AS_OF, age) .. '|r' or ''))
        end
        if price then
            add(dash.db.undercut == false and L.D_LIST_AT or L.D_LIST_UNDER, ns.money(price))
            add(L.D_BRINGS, ns.money((carried.count + bank) * floor(price * (100 - CUT) / 100)))
        elseif carried.unpriced then
            add(L.D_NOW, GRAY .. L.BAG_NO_PRICE .. '|r')
        end
        -- (at the auction house what the price typed means stands under the price: the chance to sell,
        -- fill_sell)
    end
    -- then everything known of the item, in groups under their headings: only those with a line
    local id = key and parts(key)
    local ware = key and watched_ware(key) or nil
    local known = id and ns.known(id)
    local group
    local function head(title)
        group = title
    end
    local function say(label, value)
        if group then
            add(HEADING .. group .. '|r', '')
            group = nil
        end
        add(label, value)
    end
    head(L.D_G_PRICE)
    -- (the price now, read live where it was, against its usual one as the advice takes it: the
    -- item's one such figure; the data's market under it where it is another)
    if ware and ware.price then
        say(L.D_NOW, ns.money(ware.price) .. (ware.off and '  ' .. (ware.lone and not ware.jump and GRAY or ware.off >= ns.rule.sell_over and GREEN or ware.off <= ns.rule.hold_under and ORANGE or GRAY) .. format('%+d%%', ware.off) .. '|r' or ''))
    end
    if e and e.market and not (ware and ware.price == e.market) then
        local trend = not (ware and ware.price) and ns.trend(e, tsm)
        say(L.TT_MARKET, ns.money(e.market) .. (trend and '  ' .. trend or ''))
    end
    if ware and ware.usual then
        -- (where the level is still moving, or shifted within the usual price's days, the advice goes by
        -- its recent level, named so: Level.lua)
        say((ware.moving or ware.on_recent) and L.D_LEVEL_AT or L.D_USUAL, ns.money(floor(ware.usual + .5)))
        say(L.COL_SELL_AT, (ware.price >= ware.sell_at and GREEN or '') .. ns.money(ware.sell_at) .. '|r')
    end
    -- (what the item's day history shows of its level, in a few words: Level.lua)
    local level = key and ns.level_short(ns.level_of(key))
    if level then
        say(L.D_LEVEL, level)
    end
    -- (its cheap and dear weekday where they stand, or that the weeks are too few yet: Weekly.lua)
    local rhythm = key and ns.weekly_row(key)
    if rhythm then
        say(L.D_WEEKLY, rhythm)
    end
    if ware and ware.trend then
        say(L.D_TREND, (ware.trend == 'up' and GREEN or ware.trend == 'down' and ORANGE or '') .. L['D_TREND_' .. strupper(ware.trend)] .. '|r')
    end
    local series = key and ns.series(key)
    if series then
        local low, high
        for i = max(1, series.last - 29), series.last do
            local value = series.values[i]
            if value and value > 0 then
                low, high = min(low or value, value), max(high or value, value)
            end
        end
        if low and low ~= high then
            say(L.D_RANGE, ns.money(low) .. ' / ' .. ns.money(high))
        end
    end
    if tsm and tsm.paid then
        say(L.D_PAID, ns.money(tsm.paid))
    end
    -- (the neutral house's listed price; with the price here too, both aligned, each with what is known
    -- of it: Selling.lua, ns.house_compare)
    local blackwater = key and ns.price(key, true)
    if blackwater and blackwater.market then
        local compared = ns.house_compare(key, ware and ware.price or e and e.market)
        for _, pair in ipairs(compared and ns.house_lines(compared) or {{L.TT_BLACKWATER, ns.money(blackwater.market)}}) do
            say(pair[1], pair[2])
        end
    end
    if known and known.vendor > 0 then
        say(L.D_VENDOR, ns.money(known.vendor))
    end
    -- (buying up by what is listed now, its figures; the sentences stand over the curve: Buyup.lua)
    local buyup = key and ns.buyup(key)
    if buyup then
        head(L.D_G_BUY_UP)
        local up, reset = buyup.up, buyup.reset
        if up then
            say(L.D_BUY_UP_TO, format(L.D_BUY_UP_AT, ns.money(up.limit), ns.buyup_units(up.units)))
            say(L.D_BUY_UP_SELL, ns.money(up.price))
            say(L.D_BUY_UP_PROFIT, GREEN .. '+' .. ns.money(up.profit) .. '|r')
            if up.share then
                say(L.D_BINDS, (ns.buyup_binds(up.cost) and ORANGE or '') .. format(L.D_BINDS_GOLD, max(1, floor(up.share * 100 + .5))) .. '|r')
            end
            if up.wall then
                say(L.D_WALL, ORANGE .. format(L.D_WALL_AT, ns.buyup_units(up.wall.units), ns.money(up.wall.price)) .. '|r')
            end
        end
        if reset then
            say(L.D_RESET, format(L.D_RESET_AT, ns.money(reset.price)))
        end
    end
    -- (its price jumps, what buying it empty costs and its flip potential, an estimate: Jumps.lua)
    head(L.D_G_FLIP)
    for _, pair in ipairs(key and ns.jump_lines and ns.jump_lines(key, ware, buyup) or {}) do
        say(pair[1], pair[2])
    end
    -- (a change in percent, in the color of what it means for the price: less listed and more
    -- leaving speak for it)
    local function change(percent, good)
        return (percent == 0 and GRAY or (percent > 0) == good and GREEN or ORANGE) .. format('%+d%%', percent) .. '|r'
    end
    local flow = ns.flow(key)
    head(L.D_G_SUPPLY)
    if e and e.units then
        say(L.TT_LISTED, ns.count_text(e.units))
    end
    if ware and ware.supply_day then
        say(L.D_SUPPLY_DAY, change(ware.supply_day, false))
    end
    if ware and ware.supply_week then
        say(L.D_SUPPLY_WEEK, change(ware.supply_week, false))
    end
    -- (on the lists of trade goods and gear the side's first sentence says it: the line only on the plans)
    if deal and (deal.ahead or 0) > 0 and (ns.week_list_on() or ns.plan_list_on()) then
        say(L.D_AHEAD, ORANGE .. deal.ahead .. '|r')
    end
    if flow then
        say(L.D_POSTED, ns.sold_text(flow.posted))
        if e and e.units and flow.gone > 0 then
            local reach = e.units / flow.gone
            say(L.D_REACH, format(reach < 1 and L.D_REACH_SHORT or L.D_REACH_DAYS, floor(reach + .5)))
        end
    end
    head(L.D_G_DEMAND)
    if tsm and tsm.sold then
        say(L.TT_SOLD, ns.sold_text(tsm.sold) .. (tsm.rate and '  ' .. GRAY .. format(L.TT_SELL_RATE, floor(tsm.rate * 100 + .5)) .. '|r' or ''))
    elseif known and known.sold > 0 and not strfind(key, ':', 1, true) then
        say(L.TT_SOLD, ns.sold_text(known.sold))
    end
    if flow then
        say(L.D_GONE, ns.sold_text(flow.gone))
    end
    -- (the auctions of it the program saw probably bought, with the trust word: Lives.lua; not beside
    -- a gear deal whose words under "More" say the same)
    local observed, observed_trust = ns.lives_row(key)
    if observed and not (deal and not deal.vendor and deal.cands and deal.cands.learned and deal.cands.learned.sales) then
        say(L.D_LIVES, observed .. '  ' .. GRAY .. observed_trust .. '|r')
    end
    if ware and ware.gone_week then
        say(L.D_GONE_WEEK, change(ware.gone_week, true))
    end
    if ware and ware.balance then
        say(L.D_BALANCE, (ware.balance == 'demand' and GREEN or ware.balance == 'supply' and ORANGE or '') .. L['D_BALANCE_' .. strupper(ware.balance)] .. '|r')
    end
    -- (when in the week it is dearest and when most of it leaves, where the fetcher has read enough
    -- lists of it; said to be waited for where it writes more of the item but not that yet)
    local more = ware and ware.more
    if more then
        head(L.D_G_TIMES)
        local dear, busy
        for slot = 1, more.times and more.times.n or 0 do
            dear = more.times[slot] and (not dear or more.times[slot] > more.times[dear]) and slot or dear
            busy = more.busy and more.busy[slot] and (not busy or more.busy[slot] > more.busy[busy]) and slot or busy
        end
        local function slot_text(slot)
            return format(L.M_SLOT, L['WEEKDAY_' .. floor((slot - 1) / 4) + 1], SLOT_HOURS[(slot - 1) % 4 + 1])
        end
        if dear then
            say(L.D_T_DEAR, slot_text(dear) .. '  ' .. GRAY .. format('%+d%%', floor(more.times[dear] - 100 + .5)) .. '|r')
            if busy then
                say(L.D_T_BUSY, slot_text(busy))
            end
        else
            say(L.D_T_DEAR, GRAY .. L.M_FEW .. '|r')
        end
    end
    head(L.D_G_YOU)
    if ware and ware.held > 0 and not carried then
        say(L.D_HELD, tostring(ware.held))
    end
    if ware and ware.paid then
        say(L.D_YOUR_COST, ns.money(floor(ware.paid + .5)))
    end
    if ware and ware.net and (ware.held > 0 or ware.paid) then
        say(L.D_NET, (ware.paid and (ware.net >= ware.paid and GREEN or RED) or '') .. ns.money(ware.net) .. '|r')
    end
    for _, traded in ipairs(id and ns.ledger_rows(30) or {}) do
        if traded.id == id then
            say(L.D_TRADED, traded.bought .. ' / ' .. traded.sold)
            if traded.sold > 0 then
                say(L.D_YOUR_PROFIT, signed(traded.profit))
            end
            break
        end
    end
    -- (the recipes read that make it, and those it is a material of: the few that pay most, those
    -- the player knows first; a recipe a line, its name where the others say what they are)
    local function uses(title, made)
        head(title)
        local said = 0
        for pass = 1, 2 do
            for _, recipe in ipairs(id and not craft and (ns.crafts()) or {}) do
                local fits = made and recipe.item == id
                for _, reagent in ipairs(not made and recipe.reagents or {}) do
                    fits = fits or reagent[1] == id
                end
                if fits and said < MOST_USES and (pass == 1) == (recipe.learned and true or false) then
                    said = said + 1
                    say((pass == 1 and '|cffffffff' or GRAY) .. recipe.name .. '|r', recipe.profit and signed(recipe.profit) or '')
                end
            end
        end
    end
    uses(L.D_MADE_BY, true)
    uses(L.D_USED_IN, false)
    -- (TSM's figures from its public files, not from TSM in the game: their source named, as its terms ask)
    if tsm and tsm.files then
        add(GRAY .. L.D_TSM_FILES .. '|r', '')
    end
    return lines
end

-- The AI's recommendation on an item (its key; nil: none to show) drawn at `down` under the words and
-- the fold: its heading (marked as an AI's, with its date and age) and its words; the height it takes (0
-- without one). ware: the item's advice now (its verdict word: what the stance is held against).
local function ai_item_draw(d, key, ware, down)
    local block = d.ai_item
    local verdict = ware and (ware.jump and 'jump' or ware.lone and 'lone' or ware.verdict) or nil
    local head, words
    if key and ns.ai_item_words then
        head, words = ns.ai_item_words(key, verdict)
    end
    block:SetShown(head ~= nil)
    if not head then
        block:SetText('')
        return 0
    end
    block:SetText(HEADING .. head .. '|r\n' .. words)
    block:ClearAllPoints()
    block:SetPoint('TOPLEFT', 8, -(down + 2))
    return (tonumber((block:GetStringHeight())) or 44) + 10
end

-- The AI's research on the item (its key; nil: none to show) drawn at `down`, before the recommendation:
-- its sentences and when, or what stands of an ask and the button that asks (Research.lua); the height
-- it takes (0 without)
local function research_draw(d, key, down)
    local words, button
    if key and ns.research_block then
        words, button = ns.research_block(key)
    end
    -- (nil: nothing (a note, whose words are in the fold, or no gear); false: the button alone; a text: the
    -- state's sentence, and the button under it where it may be asked anew)
    d.research:SetShown(type(words) == 'string')
    d.research_ask:SetShown(words ~= nil and button == true)
    if words == nil or (not words and not button) then
        d.research:SetText('')
        return 0
    end
    local height = 0
    if words then
        d.research:SetText(words)
        d.research:ClearAllPoints()
        d.research:SetPoint('TOPLEFT', 8, -(down + 2))
        height = (tonumber((d.research:GetStringHeight())) or 30) + 6
    end
    if button then
        d.research_ask.key = key
        d.research_ask:ClearAllPoints()
        d.research_ask:SetPoint('TOPLEFT', 8, -(down + 2 + height))
        height = height + 22
    end
    return height + 4
end

local function fill_detail(shown, again)
    local d = dash.detail
    -- (set only around fill_sell below; cleared here too, should a drawing have broken off inside it)
    d.drawing = nil
    -- (a result of the search has prices in the data only when it is a plain item)
    local result = shown and dash.view == 'search' and dash.result_of[shown] or nil
    local key = shown
    local auction = shown and dash.view == 'auctions' and dash.auction_of[shown] or nil
    local line = shown and dash.view == 'results' and dash.ledger_of[shown] or nil
    if result then
        key = result.key
    elseif auction then
        key = auction.key
    elseif dash.view == 'results' then
        key = line and line.id and tostring(line.id) or nil
    elseif dash.view == 'today' then
        key = shown and dash.today_of[shown] and dash.today_of[shown].item or nil
    elseif dash.view == 'crafts' then
        key = shown and dash.craft_of[shown] and dash.craft_of[shown].item_key or nil
    elseif dash.view == 'learn' then
        key = nil
    end
    -- (a rule: its name, what it is for, and its figures)
    local rule_name, rule_why, rule_lines
    if dash.view == 'learn' and shown then
        rule_name, rule_why, rule_lines = ns.learn_side(shown)
    end
    -- (the fine history in place of the days: the hours where chosen and the item has them (too few said so: the
    -- player asked for them); the blocks for the 7 days where two of them have a list at least; else its days as ever)
    local fine = key and ns.fine_of(key)
    local fine_kind = fine and (dash.fine == 'hours' and 'hours' or dash.range == 7 and fine.blocks.count >= 2 and 'blocks') or nil
    for _, button in ipairs(d.ranges) do
        button.label:SetText((button.days == dash.range and fine_kind ~= 'hours' and '|cffffd100' or GRAY) .. format(L.RANGE, button.days) .. '|r')
    end
    d.hours.grey = not fine
    d.hours:SetEnabled(fine ~= nil)
    -- (another item under the mouse, the button active now: why it was grey no more)
    if fine and GameTooltip:GetOwner() == d.hours then
        GameTooltip:Hide()
    end
    d.hours.label:SetText((not fine and DISABLED or fine_kind == 'hours' and '|cffffd100' or GRAY) .. L.RANGE_HOURS .. '|r')
    local e, series = key and ns.price(key), key and ns.series(key)
    local tsm = key and ns.tsm(parts(key), key)
    -- (the item as one of the goods: what its price speaks for, in a word beside its name and in a
    -- few sentences over its curve; not for a line of the ledger, which looks back)
    local ware = key and not line and watched_ware(key) or nil
    local name = key and item_info(key)
    -- (a deal looked at to buy: the advice as it speaks to a buyer, Deals.lua's ns.deal_outlook; the
    -- word and the sentence of item_words by it. Elsewhere the item's advice as it is.)
    if ware and (dash.view == 'deals' and dash.deal_of[key] or dash.view == 'snipes') then
        ware.outlook = ns.deal_outlook(ware)
        -- (a snipe under its target that is no outlier: the market fell, Snipes.lua)
        -- ('nopay': too few over the target to call it a market, and no profit at the reference)
        local fell = dash.view == 'snipes' and ns.snipe_fell(key)
        if fell then
            ware.outlook = fell.j.why == 'ref' and 'nopay' or 'fell'
        end
    end
    d.advice:SetText(ware and ware.outlook and ((ware.outlook == 'buy' or ware.outlook == 'recover') and GREEN or ORANGE) .. L['W_DEAL_' .. strupper(ware.outlook)] .. '|r'
        or ware and ware.verdict and WARE_COLOR[ware.verdict] .. L['W_' .. strupper(ware.verdict)] .. '|r' or '')
    d.title:SetWidth(DETAIL_WIDTH - 16 - (ware and ware.verdict and 90 or 0))
    -- The side's few sentences (ItemText.lua): what the tab has of its own first, the item's situation
    -- and verdict, then one note of all the tab and the item have to say; the rest under "More".
    local parts = ware and name and ns.item_parts(ware, name) or {notes = {}, more = {}}
    -- (a gear deal, and any vendor's deal, in its own sentences: Gear.lua)
    local own_deal = dash.view == 'deals' and key and dash.deal_of[key]
    if own_deal and name and (own_deal.gear or own_deal.vendor) then
        parts = ns.gear_parts(own_deal, name)
        if own_deal.gear then
            d.advice:SetText(VERDICT_COLOR[own_deal.verdict] .. L[VERDICT_WORD[own_deal.verdict]] .. '|r')
        end
    end
    parts.lead = {}
    local function note(rank, text, more)
        if text and text ~= '' then
            parts.notes[#parts.notes + 1] = {rank = rank, text = text, more = more}
        end
    end
    -- (an auction others undercut: by how much, what to do and what that costs, first: Selling.lua)
    -- (two sentences and a warning first; the rest under "More")
    local undercut, undercut_more = nil, nil
    if auction then
        undercut, undercut_more = ns.undercut_words(auction, nil, true)
    end
    for _, sentence in ipairs(undercut or {}) do
        parts.lead[#parts.lead + 1] = sentence
    end
    for _, sentence in ipairs(undercut_more or {}) do
        parts.more[#parts.more + 1] = sentence
    end
    -- (a snipe: what is listened for and what it leaves, a hit there is now, first; its warnings and
    -- Fleeting's sentence as notes: Snipes.lua)
    do
        local lead, notes = nil, nil
        if dash.view == 'snipes' and key and name then
            -- (a figure the item's first sentence says already is not said again)
            lead, notes = ns.snipe_parts(key, name, parts.situation)
        end
        -- (two lead sentences at most; the rest under "More")
        for i, sentence in ipairs(lead or {}) do
            if i <= 2 then
                parts.lead[#parts.lead + 1] = sentence
            else
                parts.more[#parts.more + 1] = sentence
            end
        end
        for _, n in ipairs(notes or {}) do
            note(n.rank, n.text)
        end
    end
    -- (a deal of an item whose deals go fast, or mostly stay: a chance to note; Fleeting.lua)
    if dash.view == 'deals' and key and dash.deal_of[key] and name then
        note(2, ns.fleeting_words(key, name))
    end
    -- (a deal that leaves units listed under its price to sell at: they go first, said first, with the
    -- time they take at the item's sales a day where that is known, in the words the auctions' advice
    -- has (Selling.lua); a gear deal counts those at its price too, and says so without a time. Not of
    -- the plans: the price list under the table shows the same units, Window\SellTab.lua)
    if own_deal and (own_deal.ahead or 0) > 0 and not ns.week_list_on() and not ns.plan_list_on() then
        local count = ns.count_text(own_deal.ahead)
        local seconds = not own_deal.gear and select(2, sell_forecast(key, own_deal.id, own_deal.sell, own_deal.ahead))
        parts.lead[#parts.lead + 1] = own_deal.gear and format(L.DEAL_AHEAD_GEAR, count)
            or seconds and format(L.DEAL_AHEAD_FOR, count, seconds < 86400 and L.D_REACH_SHORT or ns.span_words(seconds))
            or format(L.DEAL_AHEAD, count)
    end
    -- (a recipe's cheapest way to its materials, what the tab is about: Chains.lua)
    -- (and what the price levels and weekdays say of it, as notes by rank: Crafts.lua's ns.craft_notes.
    -- Its warnings (rank 1) lead, before the way; MOST_LEAD sentences lead at most, the way's first two,
    -- only its first after a warning; the rest under "More". The others are notes as the item's, the
    -- recipe's first; the product's own weekday sentence (to buy it) gives way to the recipe's.)
    if dash.view == 'crafts' and shown and dash.craft_of[shown] then
        local MOST_LEAD = 3
        local craft = dash.craft_of[shown]
        local week = ware and ns.weekly_words(ware)
        for i = #parts.notes, 1, -1 do
            if week and parts.notes[i].text == week then
                table.remove(parts.notes, i)
            end
        end
        local warned, at = 0, 0
        for _, n in ipairs(ns.craft_notes and ns.craft_notes(craft, parts, name) or {}) do
            local into = n.rank == 1 and #parts.lead < MOST_LEAD and parts.lead or n.rank == 1 and parts.more
            if into then
                warned = warned + 1
                into[#into + 1] = n.text
                for _, line in ipairs(n.more or {}) do
                    parts.more[#parts.more + 1] = line
                end
            else
                at = at + 1
                table.insert(parts.notes, at, n)
            end
        end
        local chained = ns.chain_words and ns.chain_words(craft)
        for i, sentence in ipairs(chained or {}) do
            if i <= (warned > 0 and 1 or 2) and #parts.lead < MOST_LEAD then
                parts.lead[#parts.lead + 1] = sentence
            else
                parts.more[#parts.more + 1] = sentence
            end
        end
    end
    -- (what buying it up or resetting its market brings, by what is listed now: one sentence, its
    -- figures under "More"; Buyup.lua)
    local buyup = key and not line and ns.buyup(key)
    if buyup then
        note(2, ns.buyup_short(buyup), ns.buyup_more(buyup))
    end
    -- (the neutral house, only where its cut is known and it brings enough more there: Selling.lua)
    note(2, key and not line and ns.house_words(ns.house_compare(key, ware and ware.price or e and e.market)) or nil)
    -- (posting it: the duration in effect for the item on the Sell tab: the player's click, else as
    -- fill_sell last set it (the one suggested or his last choice: Window\SellTab.lua, duration_for); a
    -- new item has none yet: drawn again below once fill_sell has set it. d.hint_duration: what the hint
    -- went by, so that fill_sell draws the side again where typing moves it)
    local selling = dash.view == 'bags' and ns.at_house() and shown and dash.bag_of[shown] or nil
    local in_effect = selling and (d.bought == 's' .. selling.key and (d.duration_click or d.duration_now) or dash.db.duration) or nil
    d.hint_duration = in_effect
    -- (the hours of the day it sells best or is cheapest at, as the program counted them: Hours.lua.
    -- Posting it: whether now is such a time, and the duration chosen at the auction house; an auction
    -- up; buying it, a deal is shown all the same; else both. Not of a line of the ledger.)
    note(2, key and not line and name and ns.hours_words(key, dash.view == 'bags' and 'sell' or dash.view == 'auctions' and 'up'
        or (dash.view == 'deals' or dash.view == 'search' or dash.view == 'snipes') and 'buy' or dash.view == 'crafts' and 'sell' or 'item', name,
        dash.view == 'bags' and ns.at_house() and DURATIONS[in_effect] or nil) or nil)
    local short, more = ns.item_text(parts)
    -- (a note of the AI's research: one line of its own above the fold, as the recommendation's place is)
    local first = short ~= '' and short or rule_why or ''
    if key and not line and not rule_why and ns.research_compose then
        -- (a note: its line above the fold, its sentences and when the fold's last paragraph: Research.lua)
        first, more = ns.research_compose(key, first, more)
    end
    d.words:SetText(first)
    local said = d.words:GetText()
    local down = said and said ~= '' and (tonumber((d.words:GetStringHeight())) or 44) + 10 or 0
    -- ("More" under the words, and its text while open: the curve and what follows move down)
    down = down + ns.item_fold_draw(d, not rule_why and more or nil, said and said ~= '' and (tonumber((d.words:GetStringHeight())) or 44) or 0)
    -- (an AI's recommendation on the item at this house, under the fold: its own lines, what is in memory
    -- only; not of a line of the ledger, nor of a rule; Advisor.lua's ns.ai_item_words)
    down = down + research_draw(d, key and not line and not rule_why and key or nil, down)
    down = down + ai_item_draw(d, key and not line and not rule_why and key or nil, ware, down)
    -- (the curves: the price's with its lines, the daily curve or what was listed under it; fill_curves.
    -- Drawn before the box is put in its place: nothing they draw depends on where it stands)
    local below, points, fine_said = fill_curves(d, key, ware, series, tsm, ware and ware.paid and {value = ware.paid, label = L.CHART_PAID} or nil,
        fine_kind and {kind = fine_kind, part = fine[fine_kind], at = fine.at} or nil)
    down = down + below
    local words_down = down - below
    if d.down ~= down or d.words_down ~= words_down then
        d.down, d.words_down = down, words_down
        d.range_last:ClearAllPoints()
        d.range_last:SetPoint('TOPRIGHT', -8, -4 - words_down)
        d.box:ClearAllPoints()
        d.box:SetPoint('TOPLEFT', GUTTER, -BODY_CHART - words_down)
        for i, shown_line in ipairs(d.lines) do
            local y = -(BODY_CHART + down + CHART_HEIGHT + 28 + (i - 1) * LINE_HEIGHT)
            shown_line.label:ClearAllPoints()
            shown_line.label:SetPoint('TOPLEFT', 8, y)
            shown_line.value:ClearAllPoints()
            shown_line.value:SetPoint('TOPRIGHT', -8, y)
        end
    end
    d.note:SetText((not shown or (line and not key) or rule_lines) and '' or fine_kind and (fine_said or '') or not e and L.CHART_NO_DATA or #points < 2 and L.CHART_COLLECTING or '')
    local lines = rule_lines or shown and detail_lines(key, e, tsm, result, shown) or {}
    for i, line in ipairs(d.lines) do
        line.label:SetText(lines[i] and lines[i][1] or '')
        line.value:SetText(lines[i] and lines[i][2] or '')
        -- (a long name ends where its value starts)
        line.label:SetWidth(max(80, DETAIL_WIDTH - 30 - (tonumber((line.value:GetStringWidth())) or 0)))
    end
    -- (as long as what is said in it; another item is read from its top)
    d.body.tall = BODY_CHART + down + CHART_HEIGHT + 28 + min(#lines, #d.lines) * LINE_HEIGHT + 8
    d.body:SetHeight(d.body.tall)
    if d.scrolled ~= shown then
        d.scrolled = shown
        d.scroll:SetVerticalScroll(0)
    end
    if result then
        local info = ns.search_info(result)
        d.title:SetText(colored_name(info and info.name, info and info.quality, tostring(result.id)))
    elseif key then
        local name, _, quality = item_info(key)
        d.title:SetText(colored_name(name, quality, key))
    elseif line then
        d.title:SetText(line.name)
    else
        d.title:SetText(rule_name or '')
    end
    local carried = dash.view == 'bags' and shown and dash.bag_of[shown] or nil
    ns.snipe_detail_draw(d, dash.view, key)
    if auction then
        fill_cancel(auction)
    elseif dash.view == 'snipes' and shown then
        dash.fill_snipe(shown)
    elseif carried and ns.at_house() then
        d.drawing = true
        fill_sell(carried)
        d.drawing = nil
        -- (the words went by another duration than the one now in effect (a new item, its suggestion
        -- worked out just now): once again, with it; fill_sell then keeps it, nothing being anew)
        if in_effect ~= d.duration_now and not again then
            return fill_detail(shown, true)
        end
    else
        local deal = not result and dash.view == 'deals' and shown and dash.deal_of[shown] or nil
        fill_buy(result or deal_result(deal), deal)
    end
end

-- (what the window's other files use of this one; the curves also the market's column of NyoTrades
-- Professions, through NyoTrades' table)
dash.new_detail, dash.fill_detail = new_detail, fill_detail
dash.new_curves, dash.fill_curves = new_curves, fill_curves
