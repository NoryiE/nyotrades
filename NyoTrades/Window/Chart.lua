-- The window's curves: one drawn (and the fine history's band under it), the stretch of days it shows, and the day under the mouse on the
-- side's large curves (the price's, and the daily one under it: Window\DailyChart.lua). (Window\Core.lua
-- says which file of the window holds what.)
local _, ns = ...
local L = ns.L
local dash = ns.window_dash

local floor, min, max, abs = floor, min, max, abs
local format, ipairs = format, ipairs
-- (the window's parts from its earlier files: Core.lua says which file holds what)
local CURVE, day_text = dash.CURVE, dash.day_text
-- how strong an estimate is drawn (a day not over yet: the daily curve's today), against 1
local PALE = .45
-- how strong the fine history's band is drawn, against 1
local BAND = .22
-- (no vertical marks: one table for every frame the mouse reads a side without the daily curve)
local NO_RULES = {}

---------------------------------------------------------------------------------------------------
-- a curve: lines from day to day, a dot for a day that stands alone. In the plot's color (plot.color,
-- else CURVE); a point that is an estimate (point.estimate) pale, with a dot of its own and the line to
-- it pale too. Days nothing is known of (the companion did not run, nothing was listed) leave no hole:
-- the line goes on over them, pale as an estimate, for nothing was measured there.

local function new_plot(parent, width, height, thickness)
    local plot = CreateFrame('Frame', nil, parent)
    plot:SetSize(width, height)
    plot.width, plot.height, plot.thickness = width, height, thickness
    plot.lines, plot.dots = {}, {}
    return plot
end

local function draw(plot, points)
    local lines, dots, used_lines, used_dots = plot.lines, plot.dots, 0, 0
    local color = plot.color or CURVE
    for i, point in ipairs(points) do
        local before, after = points[i - 1], points[i + 1]
        local joined = after and after.place == point.place + 1
        if after then
            used_lines = used_lines + 1
            local line = lines[used_lines]
            if not line then
                line = plot:CreateLine(nil, 'ARTWORK')
                line:SetThickness(plot.thickness)
                lines[used_lines] = line
            end
            line:SetColorTexture(color[1], color[2], color[3], (after.estimate or not joined) and PALE or 1)
            line:SetStartPoint('BOTTOMLEFT', plot, point.x, point.y)
            line:SetEndPoint('BOTTOMLEFT', plot, after.x, after.y)
            line:Show()
        end
        if point.estimate or not joined and not (before and before.place == point.place - 1) then
            used_dots = used_dots + 1
            local dot = dots[used_dots]
            if not dot then
                dot = plot:CreateTexture(nil, 'ARTWORK')
                dots[used_dots] = dot
            end
            local size = plot.thickness + (point.estimate and 4 or 2)
            dot:SetSize(size, size)
            dot:SetColorTexture(color[1], color[2], color[3], point.estimate and PALE or 1)
            dot:ClearAllPoints()
            dot:SetPoint('CENTER', plot, 'BOTTOMLEFT', point.x, point.y)
            dot:Show()
        end
    end
    for i = used_lines + 1, #lines do
        lines[i]:Hide()
    end
    for i = used_dots + 1, #dots do
        dots[i]:Hide()
    end
end

-- the band of the fine history's curve (Fine.lua: an hour's or a block's lowest to highest market): a pale bar
-- a point, from its lo_y to its hi_y, `wide` across and inside the plot (a gap stays a gap); none without
-- points (the bars kept are hidden)
local function draw_band(plot, points, wide)
    local bars, used = plot.bars or {}, 0
    plot.bars = bars
    local color = plot.color or CURVE
    for _, point in ipairs(points) do
        if point.lo_y then
            used = used + 1
            local bar = bars[used]
            if not bar then
                bar = plot:CreateTexture(nil, 'BORDER')
                bars[used] = bar
            end
            local left, right = max(0, point.x - wide / 2), min(plot.width, point.x + wide / 2)
            bar:SetColorTexture(color[1], color[2], color[3], BAND)
            bar:ClearAllPoints()
            bar:SetPoint('BOTTOMLEFT', plot, 'BOTTOMLEFT', left, point.lo_y)
            bar:SetSize(max(1, right - left), max(1, point.hi_y - point.lo_y))
            bar:Show()
        end
    end
    for i = used + 1, #bars do
        bars[i]:Hide()
    end
end

-- the stretch of a series a range of days shows: its first and last place
local function stretch(series, days)
    return max(1, series.last - days + 1), series.last
end

-- The day under the mouse on the side's curves (plot.side: the side), one for both: the nearest of the
-- side's stops (side.stops, made when the side is drawn: Window\DailyChart.lua), its price marked on the
-- price's curve, a vertical mark on both where the daily curve is shown (side.rules), and one tooltip:
-- the date, the price, what was listed anew and gone a day, and what was listed. Both curves are as wide
-- and start at the same x: the mouse's x is the same day in both.
local function read_curve(plot)
    local side = plot.side
    local stops = side and side.stops
    if not stops or #stops == 0 then
        return
    end
    local x = GetCursorPosition() / plot:GetEffectiveScale() - plot:GetLeft()
    local nearest
    for _, stop in ipairs(stops) do
        if not nearest or abs(stop.x - x) < abs(nearest.x - x) then
            nearest = stop
        end
    end
    -- (a redraw makes the stops anew: the same day with the same figures in the same place is not read again)
    local read = plot.read
    if read and read.sig == nearest.sig then
        return
    end
    plot.read = nearest
    local point, mark = nearest.point, side.plot.mark
    mark:ClearAllPoints()
    if point then
        mark:SetPoint('CENTER', side.plot, 'BOTTOMLEFT', point.x, point.y)
    end
    mark:SetShown(point ~= nil)
    for _, rule in ipairs(side.rules_on and side.rules or NO_RULES) do
        rule:ClearAllPoints()
        rule:SetPoint('TOP', rule.plot, 'TOPLEFT', nearest.x, 0)
        rule:SetPoint('BOTTOM', rule.plot, 'BOTTOMLEFT', nearest.x, 0)
        rule.x = nearest.x
        rule:Show()
    end
    GameTooltip:SetOwner(plot, 'ANCHOR_TOP')
    -- (the price now after the last day: named, with where it is from (plot.now_from), and whether it
    -- lies over the scale; a day by its date)
    if nearest.now then
        GameTooltip:SetText(L.CHART_NOW, 1, 1, 1)
        GameTooltip:AddLine(ns.money(point.value) .. (side.plot.now_from and ' (' .. side.plot.now_from .. ')' or ''), 1, 1, 1)
        if point.above then
            GameTooltip:AddLine(L.CHART_NOW_ABOVE, .6, .6, .6, true)
        end
    elseif nearest.fine then
        -- (an hour or a block of the fine history: its time, the usual price of its lists, their lowest to highest)
        GameTooltip:SetText(nearest.fine, 1, 1, 1)
        GameTooltip:AddLine(ns.money(point.value), 1, 1, 1)
        GameTooltip:AddLine(format(L.FINE_SPAN, ns.money(point.lo), ns.money(point.hi)), 1, 1, 1)
    else
        GameTooltip:SetText(day_text(nearest.day), 1, 1, 1)
        if point then
            GameTooltip:AddLine(ns.money(point.value), 1, 1, 1)
        end
        -- (what the day lacks is left out. The data's last day is measured in part: its figures named an
        -- estimate, with its hours; "today so far" only while it is today's UTC day; under the hours its
        -- figures need (Daily.lua) no figures, only how long it was measured)
        local day = nearest.flow
        if day then
            if day.posted then
                GameTooltip:AddLine(format(L.DAILY_TIP_POSTED, ns.count_text(floor(day.posted + .5))), 1, 1, 1)
            end
            if day.gone then
                GameTooltip:AddLine(format(L.DAILY_TIP_GONE, ns.count_text(floor(day.gone + .5))), 1, 1, 1)
            end
            if day.units then
                GameTooltip:AddLine(format(L.DAILY_TIP_LISTED, ns.count_text(floor(day.units + .5))), 1, 1, 1)
            end
            if day.estimate then
                local figures = day.posted or day.gone
                local said = day.today and (figures and L.DAILY_TIP_ESTIMATE or L.DAILY_TIP_SO_FAR)
                    or (figures and L.DAILY_TIP_PART or L.DAILY_TIP_FEW)
                GameTooltip:AddLine(format(said, dash.hours_text(day.hours)), .6, .6, .6, true)
            end
        end
    end
    GameTooltip:Show()
end

-- the side's curves read no more: nothing runs each frame, nothing is marked (the tooltip is the caller's)
local function unread(side)
    for _, plot in ipairs(side.curves or {side.plot}) do
        plot:SetScript('OnUpdate', nil)
        plot.read = nil
    end
    for _, rule in ipairs(side.rules or {}) do
        rule:Hide()
    end
    side.plot.mark:Hide()
end

-- The side's curves read no more, and the tooltip gone where it is one of theirs: for a curve hidden or
-- drawn for something else under the mouse, and the window closed (no OnLeave comes then).
local function let_go(side)
    unread(side)
    local owner = GameTooltip:GetOwner()
    for _, plot in ipairs(side.curves or {side.plot}) do
        if owner ~= nil and owner == plot then
            GameTooltip:Hide()
        end
    end
end

-- the mouse on one of the side's curves, and off it again
local function enter_curve(plot)
    plot:SetScript('OnUpdate', read_curve)
end
local function leave_curve(plot)
    unread(plot.side)
    GameTooltip:Hide()
end

-- (what the window's other files use of this one)
dash.new_plot, dash.draw, dash.stretch, dash.read_curve, dash.draw_band = new_plot, draw, stretch, read_curve, draw_band
dash.unread, dash.let_go, dash.enter_curve, dash.leave_curve = unread, let_go, enter_curve, leave_curve
