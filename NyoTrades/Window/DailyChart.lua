-- The side's daily curve (Daily.lua), where the item has one: under the price's curve and as tall, what
-- was listed anew of it and what went a day, two lines on one scale, on the price curve's day axis (a
-- day at the same x in both); today pale, an estimate. And the side's stops: the days the mouse reads on
-- both curves (Chart.lua, read_curve), made when the side is drawn. (Window\Core.lua says which file of
-- the window holds what.)
local _, ns = ...
local L = ns.L
local dash = ns.window_dash

local floor, min, max, format, tostring = floor, min, max, format, tostring
local ipairs, sort, concat = ipairs, sort, table.concat
-- (the window's parts from its earlier files: Core.lua says which file holds what)
local DETAIL_WIDTH, GUTTER, CHART_HEIGHT, SUPPLY_GAP = dash.DETAIL_WIDTH, dash.GUTTER, dash.CHART_HEIGHT, dash.SUPPLY_GAP
local new_plot, draw, text, fill = dash.new_plot, dash.draw, dash.text, dash.fill
local enter_curve, leave_curve, let_go, DAY = dash.enter_curve, dash.leave_curve, dash.let_go, dash.DAY

-- the two lines' colors, and the same as the start of a text in them
local POSTED, GONE = {.4, .8, .4}, {1, .6, .2}
local POSTED_TEXT, GONE_TEXT = '|cff66cc66', '|cffff9933'
-- the note under the curve's box, and how much lower what follows the curves starts with it shown
-- (as the supply's small curve, which it stands in for: its gap over it, its height, its note)
local NOTE_HEIGHT = 14
-- where the note starts from the side's left (as the lines under the curves, Detail.lua)
local NOTE_LEFT = 8
local DAILY_DOWN = SUPPLY_GAP + CHART_HEIGHT + NOTE_HEIGHT - 6
-- an estimate over this many times the highest whole day would press the curve flat: at the top edge then
local PINNED = 2

-- hours measured as said: "7,5", "12"
local function hours_text(hours)
    local tenths = floor(hours * 10 + .5)
    local said = tenths % 10 == 0 and tostring(tenths / 10) or format('%.1f', tenths / 10)
    return (said:gsub('%.', L.GEAR_DECIMAL))
end

-- the curve's box, its two lines and their words; the side's curves the mouse reads, and their marks
local function new_daily(d, body)
    local daily = {}
    d.daily = daily
    daily.box = fill(body, 0, 0, 0, .35)
    daily.box:SetPoint('TOPLEFT', d.box, 'BOTTOMLEFT', 0, -SUPPLY_GAP)
    daily.box:SetSize(DETAIL_WIDTH - GUTTER - 8, CHART_HEIGHT)
    -- (as the price's curve: as wide, as far in from the box; the mouse is read on the frame under the lines)
    local width, height = DETAIL_WIDTH - GUTTER - 16, CHART_HEIGHT - 12
    daily.plot = new_plot(body, width, height, 2)
    daily.plot:SetPoint('BOTTOMLEFT', daily.box, 'BOTTOMLEFT', 4, 6)
    daily.posted = new_plot(daily.plot, width, height, 2)
    daily.posted:SetPoint('BOTTOMLEFT', daily.plot, 'BOTTOMLEFT', 0, 0)
    daily.posted.color = POSTED
    daily.gone = new_plot(daily.plot, width, height, 2)
    daily.gone:SetPoint('BOTTOMLEFT', daily.plot, 'BOTTOMLEFT', 0, 0)
    daily.gone.color = GONE
    -- (the scale's figures at the left, as the price's; the lines' words between them)
    daily.high = text(body, 'GameFontDisableSmall', 'RIGHT')
    daily.high:SetPoint('TOPRIGHT', daily.box, 'TOPLEFT', -6, -2)
    daily.low = text(body, 'GameFontDisableSmall', 'RIGHT')
    daily.low:SetPoint('BOTTOMRIGHT', daily.box, 'BOTTOMLEFT', -6, 2)
    daily.low:SetText('0')
    daily.posted_word = text(body, 'GameFontHighlightSmall', 'RIGHT')
    daily.posted_word:SetPoint('RIGHT', daily.box, 'LEFT', -6, 8)
    daily.posted_word:SetText(POSTED_TEXT .. L.DAILY_POSTED .. '|r')
    daily.gone_word = text(body, 'GameFontHighlightSmall', 'RIGHT')
    daily.gone_word:SetPoint('RIGHT', daily.box, 'LEFT', -6, -8)
    daily.gone_word:SetText(GONE_TEXT .. L.DAILY_GONE .. '|r')
    -- (the note from the side's left edge, under the words, to the box's right edge, wrapped: the side
    -- clips a line that runs past it. Room for two lines: what follows starts NOTE_HEIGHT - 6 + 28 = 36
    -- under the box (Detail.lua's lines), two small lines end some 27 under it; the note is one sentence)
    daily.note = text(body, 'GameFontDisableSmall')
    daily.note:SetPoint('TOPLEFT', daily.box, 'BOTTOMLEFT', NOTE_LEFT - GUTTER, -3)
    daily.note:SetWidth(DETAIL_WIDTH - 8 - NOTE_LEFT)
    daily.note:SetWordWrap(true)
    daily.note:SetText(L.DAILY_NOTE)
    -- the side's curves the mouse reads, one hover for both, and the vertical mark on each
    d.plot.side, daily.plot.side = d, d
    d.curves = {d.plot, daily.plot}
    d.rules = {}
    for i, plot in ipairs({d.plot, daily.gone}) do
        local rule = fill(plot, 1, 1, 1, .35, 'OVERLAY')
        rule:SetWidth(1)
        rule.plot = d.curves[i]
        rule:Hide()
        d.rules[i] = rule
    end
    daily.plot:EnableMouse(true)
    daily.plot:SetScript('OnEnter', enter_curve)
    daily.plot:SetScript('OnLeave', leave_curve)
    d.stops = {}
end

-- The daily curve drawn for an item's days (days: ns.daily's, nil: none, the curve hidden), on the
-- price's day axis (series, first, last, now: as the price's curve is drawn; without a series the range
-- up to today), and the side's stops made from the price's points and those days: {x, day (nil for the
-- price now), now, point (the price's), flow ({posted, gone, units, hours, estimate, today (the estimate's
-- day is today's UTC day)}), sig}, by x. given: the stops as the caller made them (the fine history's hours
-- or blocks, Detail.lua; days nil then, the curve hidden), taken as they are.
local function fill_daily(d, key, days, series, first, last, now, points, given)
    local daily = d.daily
    local width, height = daily.plot.width, daily.plot.height
    local from, steps, span
    if series then
        from, steps, span = series.from + first - 1, max(1, last - first + (now and 1 or 0)), last - first
    elseif days then
        from, steps, span = days.today - dash.range + 1, max(1, dash.range - 1), dash.range - 1
    end
    local stops, by_day = given or {}, {}
    for _, point in ipairs(given and {} or points) do
        local stop = {x = point.x, point = point, now = point.now, day = not point.now and series.from + point.place - 1 or nil}
        stops[#stops + 1] = stop
        if stop.day then
            by_day[stop.day] = stop
        end
    end
    -- (the days in the axis' stretch; the scale from 0 to the highest whole day, today's estimate on it
    -- unless it would press the whole days flat)
    local posted, gone, high, guess = {}, {}, 0, 0
    for place = 1, days and days.n or 0 do
        local day = days.from + place - 1
        local p, g, units = days.posted[place], days.gone[place], days.units[place]
        -- (the last day also where it has no figures yet: the hover says how long it was measured)
        if day >= from and day <= from + span and (p or g or units or days.estimate == place) then
            local x = (day - from) / steps * width
            local estimate = days.estimate == place or nil
            if p then
                posted[#posted + 1] = {place = day, value = p, x = x, estimate = estimate}
            end
            if g then
                gone[#gone + 1] = {place = day, value = g, x = x, estimate = estimate}
            end
            if estimate then
                guess = max(p or 0, g or 0)
            else
                high = max(high, p or 0, g or 0)
            end
            local stop = by_day[day]
            if not stop then
                stop = {x = x, day = day}
                stops[#stops + 1] = stop
            end
            stop.flow = {posted = p, gone = g, units = units, hours = days.hours[place], estimate = estimate,
                today = estimate and days.today == floor(ns.now() / DAY) or nil}
        end
    end
    if high == 0 or guess <= PINNED * high then
        high = max(high, guess)
    end
    for _, line in ipairs({posted, gone}) do
        for _, point in ipairs(line) do
            point.y = high > 0 and min(1, point.value / high) * height or 0
        end
    end
    sort(stops, function(a, b)
        return a.x < b.x
    end)
    for _, stop in ipairs(stops) do
        local flow, point = stop.flow or {}, stop.point or {}
        stop.sig = concat({stop.x, tostring(stop.day), tostring(point.value), tostring(point.y), tostring(flow.posted),
            tostring(flow.gone), tostring(flow.units), tostring(flow.hours), tostring(flow.today), tostring(stop.fine)}, '|')
    end
    d.stops = stops
    local shown = days ~= nil
    for _, part in ipairs({daily.box, daily.plot, daily.posted, daily.gone, daily.high, daily.low, daily.posted_word, daily.gone_word, daily.note}) do
        part:SetShown(shown)
    end
    daily.posted.points, daily.gone.points = shown and posted or {}, shown and gone or {}
    draw(daily.posted, daily.posted.points)
    draw(daily.gone, daily.gone.points)
    -- (the top of the scale; none where it is 0, which the bottom says already)
    daily.high:SetText(shown and high > 0 and ns.count_text(floor(high + .5)) or '')
    -- (the vertical marks only where there are two curves to join)
    d.rules_on = shown
    -- Another item, tab or range under the mouse: no OnLeave comes, so the reading ends here (Chart.lua),
    -- the tooltip with it. The daily curve hidden under the mouse: its own reading ends.
    local seen = tostring(key) .. '|' .. tostring(dash.view) .. '|' .. tostring(dash.range) .. '|' .. tostring(given and given.kind)
    if d.stops_seen ~= seen then
        d.stops_seen = seen
        let_go(d)
    elseif not shown then
        daily.plot:SetScript('OnUpdate', nil)
        daily.plot.read = nil
        for _, rule in ipairs(d.rules) do
            rule:Hide()
        end
        if GameTooltip:GetOwner() == daily.plot then
            GameTooltip:Hide()
        end
    end
end

-- (what the window's other files use of this one)
dash.new_daily, dash.fill_daily, dash.hours_text, dash.DAILY_DOWN = new_daily, fill_daily, hours_text, DAILY_DOWN
