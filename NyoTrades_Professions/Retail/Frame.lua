-- WoW Retail's window (on Forever not loaded; its first line leaves at once should a client load it all
-- the same), in the place of the game's (Park.lua parks the game's and shows this one, as on Forever):
-- NyoTrades' look (nt.window_look, nt.window_dash), as wide as NyoTrades' window, three columns under a head.
--   head    the profession's name, the skill of the expansion shown (a calm blue bar, "81/100"), the
--           expansion (a click the next, a right click the one before; shown where there are several),
--           "Specializations & orders" (the game's window for this visit: its own tabs for them),
--           the profession's chat link (Extras.lua), Classic (the game's window), close; the player's
--           professions as tabs outside the right edge (a click opens one: OpenTradeSkill)
--   left    the learned recipes and gathering entries of the expansion by the game's categories, favourites
--           first, groups that fold, a search over them (Groups.lua, Extras.lua); a button under them puts
--           those not learned in their place, with the skill they need (Trainer.lua)
--   middle  a recipe chosen: its materials, then a line per tier of them (Retail\Worth.lua): the tier, the
--           cost, the quality the game predicts, the proceeds, the profit. A gathering entry chosen: its
--           skill against its difficulty, whether it still gives skill, the game's gathering figures, then
--           a line per tier of its finds: the price and how many sell a day (Retail\Gather.lua)
--   right   NyoTrades' judgement: its word, its sentences, the concentration of the expansion; for a
--           gathering entry what is worth gathering; under them the source of one not learned
-- Of the game's window nothing is touched here but its OnHide, hooked (HookScript) to end a visit of
-- "Specializations & orders" (so too the click of Park.lua's button back on it): parking and that button
-- are Park.lua's. The one write to the game's professions state is the player's own click on a star of
-- the list (Extras.lua, Groups.lua: SetRecipeFavorite), as on Forever; no filter, page or tab is set.
-- Built when first shown; drawn anew once a burst of the game's events (ns.redraw_soon), never while
-- hidden: its events are listened to only while it is shown, the list's and the item names' and the
-- currencies' (which come in bursts) drawn at most once a second. Where the game still owes an answer
-- (a prediction, the items of a quality), drawn again a few times, a second apart (RETRIES), saying
-- meanwhile that it loads.
-- Building and drawing are protected: should either fail in the game (nobody has seen this window in a
-- real Retail client yet), ours is gone for the session (ns.retail_error, which /nyo beruf says by file and
-- line), the game's window is brought back (Park.lua, by Retail\List.lua's ns.own_view) and a small dialog
-- of ours says so once. (Not Dialog.lua's: that one hangs from our window, which is hidden then.)
local _, ns = ...
if not (ns.nt and ns.nt.game and ns.nt.game.id == 'retail') then
    return
end
local nt = ns.nt
local L = ns.L
local state = ns.state

local floor, max, min, type, tostring, ipairs, pcall, format, concat = math.floor, math.max, math.min, type, tostring, ipairs, pcall, format, table.concat

local look, dash = nt.window_look, nt.window_dash
local text, fill = dash.text, dash.fill
local WIDTH, HEIGHT, PAD, ROW_HEIGHT, FOOTER = dash.WIDTH, dash.HEIGHT, dash.PAD, dash.ROW_HEIGHT, dash.FOOTER
local GREEN, GRAY, RED, ORANGE, HEADING, QUESTION_MARK = dash.GREEN, dash.GRAY, dash.RED, dash.ORANGE, dash.HEADING, dash.QUESTION_MARK

local TOP = 40
local LIST_TOP = TOP + 30
local LIST_WIDTH, ADVICE_WIDTH = 400, dash.DETAIL_WIDTH
local RECIPE_WIDTH = WIDTH - 4 * PAD - LIST_WIDTH - ADVICE_WIDTH
local RECIPE_LEFT = 2 * PAD + LIST_WIDTH
local ADVICE_LEFT = RECIPE_LEFT + RECIPE_WIDTH + PAD
local ROWS = floor((HEIGHT - LIST_TOP - 8 - FOOTER) / ROW_HEIGHT)
-- the material lines shown at most, a line's height; the tiers' lines at most, and their cells' widths
-- (the tier, cost, quality, proceeds, profit; a gathering entry's: the tier, the price, -, the sales)
local MATERIALS, LINE, TIERS = 8, 20, 5
local CELLS = {66, 72, 50, 90, 90}
local BAR_WIDTH, BAR_HEIGHT, TAB, TAB_GAP = 200, 16, 36, 4
-- the list's cell of what one not learned needs; the rows a line of its source has at most
local LEARN_WIDTH, SOURCE_LINES = 72, 12
local BLUE = {.25, .5, .85}
local COLOR = {pays = GREEN, unsold = ORANGE, sell_mats = ORANGE, skill = ORANGE, loses = RED, noprice = GRAY}
local WORD = {pays = 'ADVICE_PAYS', unsold = 'ADVICE_UNSOLD', sell_mats = 'ADVICE_SELL_MATS', skill = 'ADVICE_SKILL', loses = 'ADVICE_LOSES',
    noprice = 'ADVICE_NOPRICE'}
-- how long the game's window may be hidden before a visit is over (a profession switched hides and
-- shows it again at once; an estimate)
local VISIT_GRACE = 1
-- how often, and how many seconds apart, a drawing is planned while the game still owes an answer
local RETRIES, RETRY_SECONDS = 3, 1

local function head_y()
    return -(TOP - 4) / 2 - 1
end
local function money(copper)
    return ns.retail_money(copper)
end
local function hide_tip()
    GameTooltip:Hide()
end
local function tip(button, title, words)
    button:SetScript('OnEnter', function(self)
        GameTooltip:SetOwner(self, 'ANCHOR_BOTTOMRIGHT')
        GameTooltip:SetText(title, 1, .82, 0)
        GameTooltip:AddLine(words, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    button:SetScript('OnLeave', hide_tip)
end

-- drawn anew once a burst of events (soon: .2 s; later: 1 s, for events that come in long bursts)
local waiting, waiting_long = false, false
function ns.redraw_soon()
    if waiting or not (ns.frame and ns.frame:IsShown()) then
        return
    end
    waiting = true
    C_Timer.After(.2, function()
        waiting = false
        ns.draw()
    end)
end
local function redraw_later()
    if waiting_long or not (ns.frame and ns.frame:IsShown()) then
        return
    end
    waiting_long = true
    C_Timer.After(1, function()
        waiting_long = false
        ns.draw()
    end)
end
-- (Park.lua asks after settling: only one page here)
function ns.page_check() end

-- Where the game still owes an answer for the entry chosen (id): a drawing planned RETRY_SECONDS later,
-- RETRIES times at most for it, none while ours is hidden. Whether one was planned (the page says then that
-- the game is loading).
local owed_id, owed_tries = nil, 0
-- (new tries for every entry: ours shown anew, the game's predictions let go; Retail\Quality.lua)
function ns.retry_reset()
    owed_id, owed_tries = nil, 0
end
local function retry(id, owed)
    -- (another entry chosen: its own tries)
    if id ~= owed_id then
        owed_id, owed_tries = id, 0
    end
    if not owed or owed_tries >= RETRIES then
        return false
    end
    owed_tries = owed_tries + 1
    C_Timer.After(RETRY_SECONDS, function()
        if ns.frame and ns.frame:IsShown() then
            ns.draw()
        end
    end)
    return true
end

-- Our small dialog when ours failed: over the screen's middle, in the look of Dialog.lua's, "Got it"
local failure
local function show_failure()
    if not failure then
        failure = CreateFrame('Frame', nil, UIParent, 'BackdropTemplate')
        failure:SetSize(360, 140)
        failure:SetPoint('CENTER', UIParent, 'CENTER', 0, 0)
        look.backdrop(failure)
        failure:SetBackdropBorderColor(1, .82, 0, .6)
        failure:SetFrameStrata('DIALOG')
        failure:SetToplevel(true)
        failure:EnableMouse(true)
        failure.title = text(failure, 'GameFontNormal', 'CENTER')
        failure.title:SetPoint('TOP', 0, -14)
        failure.sentence = text(failure, 'GameFontHighlight', 'CENTER')
        failure.sentence:SetWidth(320)
        failure.sentence:SetWordWrap(true)
        failure.sentence:SetPoint('TOP', failure.title, 'BOTTOM', 0, -12)
        local ok = look.flat_button(failure, 120, 22, nt.L.NOTICE_OK)
        ok:SetPoint('BOTTOM', 0, 14)
        ok:SetScript('OnClick', function()
            failure:Hide()
        end)
        failure.ok = ok
    end
    failure.title:SetText(L.R_FAILED_TITLE)
    failure.sentence:SetText(L.R_FAILED)
    failure:Show()
    ns.failure = failure
end

-- The dialog is shown only once the game's window is really back: not while it is still parked (in
-- combat its unparking is owed till the fight ends, Park.lua), then as combat ends, after Park.lua's own
-- handler of that event has run. Its own failure changes nothing of the windows.
local waiter = CreateFrame('Frame')
local function tell_when_back()
    local window = ProfessionsFrame
    if type(window) == 'table' and window:IsShown() and nt.frame_parked(window) then
        pcall(waiter.RegisterEvent, waiter, 'PLAYER_REGEN_ENABLED')
        return
    end
    pcall(show_failure)
end
waiter:SetScript('OnEvent', function(self)
    self:UnregisterEvent('PLAYER_REGEN_ENABLED')
    C_Timer.After(0, tell_when_back)
end)

-- ours failed (err: what Lua said): gone for the session (ns.retail_error: every handler of ours does
-- nothing from now on), the game's window back first, then said once
local function fail(err)
    if ns.retail_error then
        return
    end
    ns.retail_error = tostring(err):match('([%w_]+%.lua:%d+)') or '?'
    C_Timer.After(0, function()
        if ns.settle then
            pcall(ns.settle)
        end
        tell_when_back()
    end)
    if ns.frame and ns.frame:IsShown() and ns.quiet_hide then
        pcall(ns.quiet_hide)
    end
end
-- (Park.lua hands an error of its own call of ns.list_changed here)
ns.retail_fail = fail

-- A handler of ours (a script of the window or of its buttons) run protected: an error gives our window up
-- for the session as a failed drawing does; after that it does nothing. keep: still run after a failure
-- (OnHide, which lets the game's events go).
local function guarded(f, keep)
    return function(...)
        if ns.retail_error and not keep then
            return
        end
        local ok, err = pcall(f, ...)
        if not ok then
            fail(err)
        end
    end
end

-- "Specializations & orders": the game's window for one visit (NyoTradesDB.craft_visit, beside the
-- player's choice of it, blizzard_craft). The visit is over when the game's window is closed: hidden and
-- still hidden VISIT_GRACE seconds later (a profession switched shows it again at once). Classic chooses
-- it for good and ends the visit, and so does Park.lua's button back on the game's window; one left open
-- by a reload or a lost connection is over as this addon loads (once a session, before any profession is
-- shown in it). In combat the game's window cannot be shown from here: the click then only says so.
local function end_visit()
    if type(NyoTradesDB) == 'table' and NyoTradesDB.craft_visit then
        NyoTradesDB.craft_visit, NyoTradesDB.blizzard_craft = nil, nil
    end
end
end_visit()
local watching, watching_back = false, false
local function watch_visit(window)
    if not watching then
        watching = true
        window:HookScript('OnHide', function()
            C_Timer.After(VISIT_GRACE, function()
                if not window:IsShown() then
                    end_visit()
                end
            end)
        end)
    end
    -- (the button back, ours on the game's window, made by Park.lua as it first settles)
    local back = ns.back
    if not watching_back and type(back) == 'table' and type(back.HookScript) == 'function' then
        watching_back = true
        back:HookScript('OnClick', function()
            if type(NyoTradesDB) == 'table' then
                NyoTradesDB.craft_visit = nil
            end
        end)
    end
end
local function visit_click()
    if ns.in_combat() then
        ns.notice(L.R_PAGES, L.R_PAGES_COMBAT)
        return
    end
    local window = ProfessionsFrame
    if not (type(window) == 'table' and type(window.HookScript) == 'function') then
        -- (no window of the game's to show: no visit begins, none is left open)
        end_visit()
        return
    end
    watch_visit(window)
    if type(NyoTradesDB) == 'table' then
        NyoTradesDB.craft_visit = true
    end
    ns.use_classic(true)
end

local function build_head(frame)
    look.top(frame, TOP)
    frame.profession = text(frame, 'GameFontNormal')
    frame.profession:SetPoint('LEFT', frame, 'TOPLEFT', PAD, head_y())
    local bar = CreateFrame('Frame', nil, frame)
    bar:SetSize(BAR_WIDTH, BAR_HEIGHT)
    bar:SetPoint('LEFT', frame.profession, 'RIGHT', 12, 0)
    local ground = fill(bar, 0, 0, 0, .5)
    ground:SetAllPoints()
    bar.fill = fill(bar, BLUE[1], BLUE[2], BLUE[3], 1, 'ARTWORK')
    bar.fill:SetPoint('TOPLEFT')
    bar.fill:SetPoint('BOTTOMLEFT')
    bar.text = text(bar, 'GameFontHighlightSmall', 'CENTER')
    bar.text:SetAllPoints()
    frame.bar = bar
    local expansion = look.flat_button(frame, 170, 18, '')
    expansion:SetPoint('LEFT', bar, 'RIGHT', 12, 0)
    expansion:RegisterForClicks('LeftButtonUp', 'RightButtonUp')
    expansion:SetScript('OnClick', guarded(function(_, button)
        ns.expansion_step(button == 'RightButton')
        ns.draw()
    end))
    frame.expansion = expansion
    local close = look.head_button(frame, [[Interface\Buttons\UI-StopButton]], -12, CLOSE or 'Close', head_y())
    close:SetScript('OnClick', function()
        frame:Hide()
    end)
    local classic = look.flat_button(frame, 110, 18, L.CLASSIC)
    classic:SetPoint('RIGHT', frame, 'TOPRIGHT', -36, head_y())
    classic:SetScript('OnClick', guarded(function()
        if type(NyoTradesDB) == 'table' then
            NyoTradesDB.craft_visit = nil
        end
        ns.use_classic(true)
    end))
    tip(classic, L.CLASSIC, L.CLASSIC_TIP)
    frame.classic = classic
    ns.build_link_button(frame, head_y())
    local pages = look.flat_button(frame, 170, 18, L.R_PAGES)
    pages:SetPoint('RIGHT', frame, 'TOPRIGHT', -180, head_y())
    pages:SetScript('OnClick', guarded(visit_click))
    tip(pages, L.R_PAGES, L.R_PAGES_TIP)
    frame.pages = pages
end

local draw_list
local function build_list(frame)
    local heads = CreateFrame('Frame', nil, frame.body)
    heads:SetHeight(20)
    heads:SetPoint('TOPLEFT', PAD, -(TOP + 4))
    heads:SetWidth(LIST_WIDTH)
    look.head_line(heads)
    frame.search = look.edit_box(heads, 200, nt.L.SEARCH_BOX, guarded(function(self)
        local words = self:GetText() or ''
        if words ~= state.search then
            state.search, state.first_row = words, 0
            ns.draw()
        end
    end))
    frame.search:SetPoint('LEFT', 2, 1)
    frame.rows = {}
    for i = 1, ROWS do
        local row = CreateFrame('Button', nil, frame.body)
        row:SetHeight(ROW_HEIGHT)
        row:SetWidth(LIST_WIDTH)
        row:SetPoint('TOPLEFT', PAD, -(LIST_TOP + (i - 1) * ROW_HEIGHT))
        look.row_ground(row, i)
        row.name = text(row)
        row.name:SetPoint('LEFT', 22, 0)
        row.name:SetPoint('RIGHT', row, 'RIGHT', -24, 0)
        -- (of one not learned, what it needs)
        row.learn = text(row, nil, 'RIGHT')
        row.learn:SetWidth(LEARN_WIDTH)
        row.learn:SetPoint('RIGHT', row, 'RIGHT', -4, 0)
        ns.build_row_extras(row)
        row:SetScript('OnClick', guarded(function(self)
            ns.row_click(self)
        end))
        frame.rows[i] = row
    end
    ns.build_mark(frame, LIST_TOP, LIST_WIDTH, ROW_HEIGHT)
    frame.empty = text(frame.body, 'GameFontDisable')
    frame.empty:SetPoint('TOPLEFT', PAD + 6, -(LIST_TOP + 6))
    ns.build_view_button(frame, guarded)
    frame:EnableMouseWheel(true)
    frame:SetScript('OnMouseWheel', guarded(function(_, delta)
        state.first_row = state.first_row - delta * 3
        if frame.list then
            draw_list(frame, frame.list)
        end
    end))
end

-- a line of cells at the widths of CELLS
local function cells_line(parent)
    local line = CreateFrame('Frame', nil, parent)
    line:SetHeight(LINE)
    line.cells = {}
    local x = 0
    for i, width in ipairs(CELLS) do
        local cell = text(line, 'GameFontHighlightSmall', i == 1 and 'LEFT' or 'RIGHT')
        cell:SetWidth(width)
        cell:SetPoint('LEFT', line, 'LEFT', x, 0)
        x = x + width
        line.cells[i] = cell
    end
    return line
end

local function build_recipe(frame)
    local recipe = CreateFrame('Frame', nil, frame.body)
    recipe:SetPoint('TOPLEFT', RECIPE_LEFT, -(TOP + 4))
    recipe:SetSize(RECIPE_WIDTH, HEIGHT - TOP - 8 - FOOTER)
    recipe.icon = recipe:CreateTexture(nil, 'ARTWORK')
    recipe.icon:SetSize(36, 36)
    recipe.icon:SetPoint('TOPLEFT', 0, -2)
    recipe.icon:SetTexCoord(.08, .92, .08, .92)
    recipe.title = text(recipe, 'GameFontNormalLarge')
    recipe.title:SetPoint('TOPLEFT', recipe.icon, 'TOPRIGHT', 8, -1)
    recipe.title:SetPoint('RIGHT', recipe, 'RIGHT', 0, 0)
    -- (the item's tooltip over both: Extras.lua)
    recipe.icon_hover = ns.item_cover(recipe, recipe.icon, 'head')
    recipe.title_hover = ns.item_cover(recipe, recipe.title, 'head', true)
    recipe.pick = text(recipe, 'GameFontDisable')
    recipe.pick:SetPoint('TOPLEFT', 0, -8)
    recipe.pick:SetText(L.PICK)
    recipe.heads = CreateFrame('Frame', nil, recipe)
    recipe.heads:SetHeight(20)
    recipe.heads:SetPoint('TOPLEFT', 0, -48)
    recipe.heads:SetPoint('TOPRIGHT', 0, -48)
    look.head_line(recipe.heads)
    recipe.head = text(recipe.heads, 'GameFontDisable')
    recipe.head:SetPoint('LEFT', 2, 0)
    recipe.lines = {}
    for i = 1, MATERIALS do
        local line = CreateFrame('Frame', nil, recipe)
        line:SetHeight(LINE)
        line:SetPoint('TOPLEFT', 0, -(70 + (i - 1) * LINE))
        line:SetPoint('TOPRIGHT', 0, -(70 + (i - 1) * LINE))
        line.icon = line:CreateTexture(nil, 'ARTWORK')
        line.icon:SetSize(16, 16)
        line.icon:SetPoint('LEFT', 2, 0)
        line.icon:SetTexCoord(.08, .92, .08, .92)
        line.name = text(line)
        line.name:SetPoint('LEFT', 24, 0)
        line.name:SetPoint('RIGHT', line, 'RIGHT', -2, 0)
        ns.item_hover(line, 'line', true)
        recipe.lines[i] = line
    end
    -- (more materials than lines: "+2 more" under them; so too more tiers than lines)
    recipe.rest = text(recipe, 'GameFontDisable')
    recipe.tier_heads = cells_line(recipe)
    look.head_line(recipe.tier_heads)
    for _, cell in ipairs(recipe.tier_heads.cells) do
        cell:SetFontObject('GameFontDisable')
    end
    recipe.tiers = {}
    for i = 1, TIERS do
        local line = cells_line(recipe)
        -- (a find's whole line stands for its item; of a recipe's line only the quality, for the item made
        -- at it: the whole cell, a digit alone is hard to hit)
        ns.item_hover(line, 'line', true)
        line.quality_hover = ns.item_cover(line, line.cells[3], 'line')
        recipe.tiers[i] = line
    end
    recipe.tier_rest = text(recipe, 'GameFontDisable')
    frame.recipe = recipe
end

local function build_advice(frame)
    local side = CreateFrame('Frame', nil, frame.body)
    side:SetPoint('TOPLEFT', ADVICE_LEFT, -(TOP + 4))
    side:SetSize(ADVICE_WIDTH, HEIGHT - TOP - 8 - FOOTER)
    side.verdict = text(side, 'GameFontNormalLarge')
    side.verdict:SetPoint('TOPLEFT', 2, -4)
    side.words = text(side, 'GameFontHighlightSmall')
    side.words:SetPoint('TOPLEFT', 2, -30)
    side.words:SetWidth(ADVICE_WIDTH - 8)
    side.words:SetWordWrap(true)
    -- (under the sentences, at the top without any: draw_source)
    ns.build_source(side, SOURCE_LINES, ADVICE_WIDTH - 8)
    for _, line in ipairs(side.source) do
        line.words:SetWidth(ADVICE_WIDTH - 8)
    end
    side.pool_label = text(side, 'GameFontDisableSmall')
    side.pool_label:SetPoint('BOTTOMLEFT', 2, 6)
    side.pool = text(side, 'GameFontHighlightSmall', 'RIGHT')
    side.pool:SetPoint('BOTTOMRIGHT', -6, 6)
    frame.advice = side
end

-- The player's professions as tabs: the two primary ones, fishing, cooking (GetProfessions; the skill
-- line each opens is GetProfessionInfo's seventh value). Archaeology is left out: it opens no profession
-- window of the game's, but its own.
local function professions()
    local out = {}
    if type(GetProfessions) ~= 'function' or type(GetProfessionInfo) ~= 'function' or not ns.api('OpenTradeSkill') then
        return out
    end
    local got = {pcall(GetProfessions)}
    if not got[1] then
        return out
    end
    for _, at in ipairs({2, 3, 5, 6}) do
        local index = got[at]
        if index then
            local ok, name, icon, _, _, _, _, line = pcall(GetProfessionInfo, index)
            if ok and type(line) == 'number' then
                out[#out + 1] = {name = name, icon = icon, line = line}
            end
        end
    end
    return out
end
ns.retail_professions = professions

local function tab_click(self)
    ns.dialog_close()
    local line = self.profession and self.profession.line
    local open = ns.api('OpenTradeSkill')
    if line and open and line ~= ns.open_line() then
        pcall(open, line)
    end
end

local function draw_tabs(frame)
    local list = professions()
    local open = ns.open_line()
    for i = 1, max(#list, #frame.tabs) do
        local tab = frame.tabs[i]
        if i <= #list then
            if not tab then
                tab = CreateFrame('Button', nil, frame, 'BackdropTemplate')
                tab:SetSize(TAB, TAB)
                tab:SetPoint('TOPLEFT', frame, 'TOPRIGHT', 2, -(8 + (i - 1) * (TAB + TAB_GAP)))
                look.backdrop(tab)
                tab.icon = tab:CreateTexture(nil, 'ARTWORK')
                tab.icon:SetPoint('TOPLEFT', 3, -3)
                tab.icon:SetPoint('BOTTOMRIGHT', -3, 3)
                tab.icon:SetTexCoord(.08, .92, .08, .92)
                local lit = fill(tab, 1, 1, 1, .15, 'HIGHLIGHT')
                lit:SetAllPoints()
                tab:SetScript('OnClick', guarded(tab_click))
                tab:SetScript('OnEnter', function(self)
                    GameTooltip:SetOwner(self, 'ANCHOR_RIGHT')
                    GameTooltip:SetText(self.profession and self.profession.name or '', 1, .82, 0)
                    GameTooltip:Show()
                end)
                tab:SetScript('OnLeave', hide_tip)
                frame.tabs[i] = tab
            end
            tab.profession = list[i]
            tab.icon:SetTexture(list[i].icon or QUESTION_MARK)
            tab.marked = list[i].line == open
            tab:SetBackdropBorderColor(tab.marked and 1 or 0, tab.marked and .82 or 0, 0, 1)
            tab:Show()
        elseif tab then
            tab.profession = nil
            tab:Hide()
        end
    end
end

-- what draws anew while the window is shown: the game's lists, names, skill, concentration; equipment and
-- specialization points move the game's predictions (Retail\Quality.lua); a level what can be learned now
local EVENTS = {'TRADE_SKILL_LIST_UPDATE', 'TRADE_SKILL_DATA_SOURCE_CHANGED', 'NEW_RECIPE_LEARNED', 'GET_ITEM_INFO_RECEIVED',
    'SKILL_LINES_CHANGED', 'CURRENCY_DISPLAY_UPDATE', 'PLAYER_EQUIPMENT_CHANGED', 'TRAIT_CONFIG_UPDATED', 'PLAYER_LEVEL_UP'}
local LIST_EVENTS = {TRADE_SKILL_DATA_SOURCE_CHANGED = true, NEW_RECIPE_LEARNED = true}
local SKILL_EVENTS = {PLAYER_EQUIPMENT_CHANGED = true, TRAIT_CONFIG_UPDATED = true}
local LATER_EVENTS = {TRADE_SKILL_LIST_UPDATE = true, GET_ITEM_INFO_RECEIVED = true, CURRENCY_DISPLAY_UPDATE = true}
-- (NyoTrades' prices as drawn: looked at once a second, a change draws anew)
local drawn_prices

local function build_all()
    local frame = CreateFrame('Frame', 'NyoTradesProfessionsFrame', UIParent, 'BackdropTemplate')
    frame:Hide()
    frame:SetSize(WIDTH, HEIGHT)
    look.backdrop(frame)
    frame:SetFrameStrata('HIGH')
    frame:SetToplevel(true)
    frame:SetClampedToScreen(true)
    local db = type(NyoTradesDB) == 'table' and NyoTradesDB or {}
    local at = db.craft_window
    if not (type(at) == 'table' and type(at[1]) == 'string' and type(at[2]) == 'string' and type(at[3]) == 'number' and type(at[4]) == 'number') then
        at = {'CENTER', 'CENTER', 0, 0}
    end
    frame:SetPoint(at[1], UIParent, at[2], at[3], at[4])
    if type(db.scale) == 'number' then
        frame:SetScale(max(dash.LEAST_SCALE, min(dash.MOST_SCALE, db.scale)))
    end
    frame:EnableMouse(true)
    frame:SetMovable(true)
    frame:RegisterForDrag('LeftButton')
    frame:SetScript('OnDragStart', frame.StartMoving)
    frame:SetScript('OnDragStop', function(self)
        self:StopMovingOrSizing()
        local point, _, relative, x, y = self:GetPoint(1)
        if type(NyoTradesDB) == 'table' then
            NyoTradesDB.craft_window = {point, relative, x, y}
        end
    end)
    frame.body = CreateFrame('Frame', nil, frame)
    frame.body:SetAllPoints()
    frame.tabs = {}
    build_head(frame)
    build_list(frame)
    build_recipe(frame)
    build_advice(frame)
    local version = text(frame, 'GameFontDisableSmall', 'RIGHT')
    version:SetPoint('BOTTOMRIGHT', -PAD - 8, 8)
    version:SetText('v' .. tostring(nt.VERSION))
    -- (the window's handlers protected: an error in any gives ours up for the session; guarded)
    frame:SetScript('OnEvent', guarded(function(_, event)
        if LIST_EVENTS[event] then
            ns.list_changed()
        elseif event == 'TRADE_SKILL_LIST_UPDATE' then
            -- (the parked game's window fires it in bursts: read again only where the list's signature moved)
            ns.list_touched()
        elseif SKILL_EVENTS[event] then
            ns.skill_moved()
        elseif event == 'GET_ITEM_INFO_RECEIVED' then
            ns.names_moved()
        end
        if LATER_EVENTS[event] then
            redraw_later()
        else
            ns.redraw_soon()
        end
    end))
    local since = 0
    frame:SetScript('OnUpdate', guarded(function(_, elapsed)
        since = since + (elapsed or 0)
        if since >= 1 then
            since = 0
            if ns.prices_stamp() ~= drawn_prices then
                ns.redraw_soon()
            end
        end
    end))
    frame:SetScript('OnShow', guarded(function(self)
        for _, event in ipairs(EVENTS) do
            pcall(self.RegisterEvent, self, event)
        end
        -- (shown anew: an entry whose answer the game still owes gets its tries again)
        ns.retry_reset()
        -- (and the learned recipes' list)
        ns.view_reset()
        ns.list_changed()
        ns.draw()
    end))
    frame:SetScript('OnHide', guarded(function(self)
        for _, event in ipairs(EVENTS) do
            pcall(self.UnregisterEvent, self, event)
        end
        GameTooltip:Hide()
        frame.search:ClearFocus()
        ns.dialog_close()
        ns.closed()
    end, true))
    ns.frame = frame
    if UISpecialFrames then
        tinsert(UISpecialFrames, 'NyoTradesProfessionsFrame')
    end
    return frame
end

-- ours, built once (Park.lua asks for it); nil where building failed (then never again this session)
function ns.build()
    if ns.frame or ns.retail_error then
        return ns.frame
    end
    local ok, err = pcall(build_all)
    if not ok then
        ns.frame = nil
        fail(err)
    end
    return ns.frame
end

local function draw_head(frame)
    local profession = ns.profession()
    frame.profession:SetText(profession.name or '')
    local bar = frame.bar
    if profession.most then
        local bonus = profession.bonus or 0
        bar.text:SetText(tostring(profession.level) .. (bonus > 0 and ' ' .. GREEN .. '(+' .. bonus .. ')|r' or '') .. '/' .. tostring(profession.most))
        bar.fill:SetWidth(max(1, BAR_WIDTH * min(1, profession.most > 0 and profession.level / profession.most or 0)))
        bar:Show()
    else
        bar:Hide()
    end
    local list, shown = ns.expansions(), ns.expansion()
    local name = shown and type(shown.name) == 'string' and shown.name or nil
    frame.expansion:SetShown(#list > 1 and name ~= nil)
    frame.expansion.label:SetText(name and '< ' .. name .. ' >' or '')
    frame.link:SetShown(ns.api('GetTradeSkillListLink') ~= nil)
end

function draw_list(frame, list)
    state.first_row = max(0, min(state.first_row, #list - ROWS))
    ns.draw_mark(frame, #list, state.first_row)
    local indent = list[1] and list[1].head and '   ' or ''
    for i, row in ipairs(frame.rows) do
        local entry = list[state.first_row + i]
        row.recipe = entry and entry.recipe and entry.recipe.id or nil
        ns.draw_row_extras(row, entry)
        local cell = row.recipe and not entry.recipe.learned and ns.learn_cell(entry.learn) or ''
        row.learn:SetText(cell)
        row.name:SetPoint('RIGHT', row, 'RIGHT', cell ~= '' and -(LEARN_WIDTH + 10) or -24, 0)
        if not entry then
            row:Hide()
        elseif entry.head then
            row.name:SetText(HEADING .. entry.head .. '|r')
            row.chosen:Hide()
            row:Show()
        else
            local recipe = entry.recipe
            row.name:SetText(indent .. ns.name_color(recipe, entry.learn) .. recipe.name .. ns.ups_text(recipe) .. '|r')
            row.chosen:SetShown(recipe.id == state.selected)
            row:Show()
        end
    end
end

-- the material lines (or a gathering entry's lines of words): {icon or false, words, the item its tooltip
-- is of (words: none)} each, the rest said
local function draw_lines(side, lines)
    for i, line in ipairs(side.lines) do
        local one = lines[i]
        ns.hover_item(line, one and one[3])
        if one then
            line.icon:SetShown(one[1] ~= false)
            if one[1] then
                line.icon:SetTexture(one[1])
            end
            line.name:SetText(one[2])
            line:Show()
        else
            line:Hide()
        end
    end
    local more = #lines - MATERIALS
    side.rest:SetText(more > 0 and format(L.MORE_MATERIALS, more) or '')
    side.rest:SetShown(more > 0)
    side.rest:ClearAllPoints()
    side.rest:SetPoint('TOPLEFT', side, 'TOPLEFT', 24, -(70 + MATERIALS * LINE))
    return 70 + min(#lines, MATERIALS) * LINE + (more > 0 and LINE or 0) + 8
end

-- the tier lines under the lines: heads (nil: none shown, a cell's head '' hidden) and rows of cells; with
-- a row, the item its line's tooltip is of (item) and the one its quality cell's is of (made), if any
local function draw_tiers(side, top, heads, rows)
    side.tier_heads:SetShown(heads ~= nil and #rows > 0)
    side.tier_heads:ClearAllPoints()
    side.tier_heads:SetPoint('TOPLEFT', side, 'TOPLEFT', 0, -top)
    side.tier_heads:SetPoint('TOPRIGHT', side, 'TOPRIGHT', 0, -top)
    for c, cell in ipairs(side.tier_heads.cells) do
        cell:SetText(heads and heads[c] or '')
        cell:SetShown(heads ~= nil and heads[c] ~= '')
    end
    for i, line in ipairs(side.tiers) do
        local cells = rows[i]
        ns.hover_item(line, cells and cells.item)
        ns.hover_item(line.quality_hover, cells and cells.made)
        if cells then
            for c, cell in ipairs(line.cells) do
                cell:SetText(cells[c] or '')
            end
            line:ClearAllPoints()
            line:SetPoint('TOPLEFT', side, 'TOPLEFT', 0, -(top + i * LINE))
            line:SetPoint('TOPRIGHT', side, 'TOPRIGHT', 0, -(top + i * LINE))
            line:Show()
        else
            line:Hide()
        end
    end
    local more = #rows - TIERS
    side.tier_rest:SetText(more > 0 and format(L.MORE_MATERIALS, more) or '')
    side.tier_rest:SetShown(more > 0)
    side.tier_rest:ClearAllPoints()
    side.tier_rest:SetPoint('TOPLEFT', side, 'TOPLEFT', 2, -(top + (TIERS + 1) * LINE))
end

-- a recipe's tier cells: the tier (one tier: "Materials"), the cost ("no price" grey where a material has
-- none), the quality, the proceeds, the profit (only where the recipe is judged)
local function tier_cells(w, t)
    local cost = t.cost and money(t.cost) or GRAY .. L.R_NO_PRICE .. '|r'
    local proceeds = ''
    if w.case ~= 'gear' and w.case ~= 'none' then
        proceeds = t.brings and money(t.brings) or GRAY .. L.R_NO_PRICE .. '|r'
    end
    local profit = w.case == 'priced' and t.profit and dash.signed(t.profit) or ''
    return {w.many and format(L.R_TIER, t.tier) or L.MATERIALS, cost, t.quality and tostring(t.quality) or '', proceeds, profit}
end

local function draw_crafting(frame, recipe)
    local side, advice = frame.recipe, frame.advice
    local s = ns.schematic(recipe.id)
    local w = ns.worth(recipe)
    side.head:SetText(L.MATERIALS)
    local lines = {}
    for _, slot in ipairs(s and s.slots or {}) do
        local id = slot.items[1]
        local name, _, quality, icon = nt.item_info(tostring(id))
        lines[#lines + 1] = {icon or QUESTION_MARK, slot.units .. 'x ' .. dash.colored_name(name, quality, tostring(id)), id}
    end
    local top = draw_lines(side, lines)
    local rows = {}
    local quality_shown = false
    -- (asked once for all lines: an answer of none is not kept)
    local made
    for i, t in ipairs(w and w.case ~= 'nomaterials' and w.tiers or {}) do
        rows[i] = tier_cells(w, t)
        quality_shown = quality_shown or rows[i][3] ~= ''
        -- (only an item the game names for that quality, never the recipe's one item in its place)
        if t.quality and made == nil then
            made = ns.quality_items(recipe.id) or false
        end
        rows[i].made = t.quality and made and made[t.quality]
    end
    local proceeds_shown = w ~= nil and w.case ~= 'gear' and w.case ~= 'none'
    draw_tiers(side, top, {L.MATERIALS, L.R_COST, quality_shown and L.R_QUALITY or '', proceeds_shown and L.R_PROCEEDS or '',
        w and w.case == 'priced' and L.R_PROFIT or ''}, rows)
    local kind = w and w.case == 'priced' and w.kind or nil
    advice.verdict:SetText(kind and COLOR[kind] .. L[WORD[kind]] .. '|r' or '')
    advice.verdict:SetShown(kind ~= nil)
    -- (the game still owes an answer, its schematic or a prediction: asked again a few times, meanwhile
    -- "loading" in the place of a sentence that says it has none; of one not learned nothing is waited for)
    local loading = retry(recipe.id, recipe.learned and (w == nil or w.owed))
    local said = w and w.said or not recipe.learned and {L.R_UNLEARNED} or {}
    if loading and (w == nil or w.case == 'noforecast') then
        said = {L.R_LOADING}
    end
    local words = concat(said, ' ')
    advice.words:SetText(words)
    advice.words:SetShown(words ~= '')
    local pool = recipe.learned and recipe.qualities and ns.pool() or nil
    advice.pool_label:SetText(pool and L.R_CONCENTRATION or '')
    advice.pool:SetText(pool and (pool.now .. ' / ' .. pool.most) or '')
    advice.pool_label:SetShown(pool ~= nil)
    advice.pool:SetShown(pool ~= nil)
end

-- A gathering entry: its skill against its difficulty and whether it still gives skill, the game's own
-- gathering figures (GetGatheringOperationInfo), its finds per tier (Retail\Gather.lua); at the right what
-- is worth gathering of all the expansion's entries
local function draw_gathering(frame, recipe)
    local side, advice = frame.recipe, frame.advice
    side.head:SetText(L.R_G_HEAD)
    local lines = {}
    local op = ns.gathering(recipe.id)
    if op and op.skill and op.difficulty then
        lines[#lines + 1] = {false, format(L.R_G_SKILL_LINE, op.skill + (op.bonus or 0), op.difficulty)}
    end
    -- (of one not learned neither: "no more" would be wrong beside the color of its name)
    if recipe.learned then
        lines[#lines + 1] = {false, recipe.skill and (recipe.ups > 1 and format(L.R_G_GIVES_UPS, recipe.ups) or L.R_G_GIVES) or GRAY .. L.R_G_GIVES_NOT .. '|r'}
    end
    for _, stat in ipairs(op and op.stats or {}) do
        lines[#lines + 1] = {false, stat.name .. ': ' .. tostring(stat.value or '') .. (stat.percent and format(' (%.1f%%)', stat.percent) or '')}
    end
    local top = draw_lines(side, lines)
    local rows = {}
    local finds = ns.finds(recipe)
    for i, find in ipairs(finds) do
        local sold = find.sold and nt.sold_text(find.sold) or GRAY .. L.R_FEW_DATA .. '|r'
        rows[i] = {#finds > 1 and format(L.R_TIER, find.tier) or L.R_G_FIND, find.sell and money(find.sell) or GRAY .. L.R_NO_PRICE .. '|r', '',
            find.sell and sold or '', '', item = find.item}
    end
    draw_tiers(side, top, {L.R_G_FIND, L.R_PRICE, '', L.ADVICE_HEAD_SALES, ''}, rows)
    advice.verdict:Hide()
    local said, owed = ns.gather_words()
    retry(recipe.id, recipe.learned and owed)
    local words = concat(said or {}, ' ')
    advice.words:SetText(words)
    advice.words:SetShown(words ~= '')
    advice.pool_label:Hide()
    advice.pool:Hide()
end

-- where one not learned comes from, under the sentences drawn (Trainer.lua, ns.source_words)
local function draw_source(advice, recipe)
    local above, gap = advice.words:IsShown() and advice.words or nil, -12
    ns.draw_source(advice, recipe, function(line, words)
        line:SetText(words or '')
        line:SetShown(words ~= nil)
        if not words then
            return
        end
        line:ClearAllPoints()
        if above then
            line:SetPoint('TOPLEFT', above, 'BOTTOMLEFT', 0, gap)
        else
            line:SetPoint('TOPLEFT', advice, 'TOPLEFT', 2, -30)
        end
        above, gap = line, -4
    end)
end

local function draw_recipe(frame, recipe)
    local side, advice = frame.recipe, frame.advice
    side.pick:SetShown(not recipe)
    side.icon:SetShown(recipe ~= nil)
    side.title:SetShown(recipe ~= nil)
    side.heads:SetShown(recipe ~= nil)
    if not recipe then
        ns.hover_item(side.icon_hover, nil)
        ns.hover_item(side.title_hover, nil)
        draw_lines(side, {})
        draw_tiers(side, 70, nil, {})
        advice.verdict:Hide()
        advice.words:Hide()
        advice.pool_label:Hide()
        advice.pool:Hide()
        draw_source(advice, nil)
        return
    end
    local s = not recipe.gathering and ns.schematic(recipe.id) or nil
    local item = s and s.item
    local icon = item and select(4, nt.item_info(tostring(item))) or nil
    side.icon:SetTexture(icon or recipe.icon or QUESTION_MARK)
    side.title:SetText(ns.title_color(recipe) .. recipe.name .. '|r')
    -- (a gathering entry is a place, no item: none)
    ns.hover_item(side.icon_hover, item)
    ns.hover_item(side.title_hover, item)
    if recipe.gathering then
        draw_gathering(frame, recipe)
    else
        draw_crafting(frame, recipe)
    end
    draw_source(advice, recipe)
end

-- everything drawn anew; nothing while the window is hidden (draw, below, protected)
local function draw_all()
    local frame = ns.frame
    if not (frame and frame:IsShown()) then
        return
    end
    ns.draw_turn = (ns.draw_turn or 0) + 1
    drawn_prices = ns.prices_stamp()
    frame.page = 'profession'
    draw_head(frame)
    draw_tabs(frame)
    local list, known, any = ns.list(state.search)
    ns.draw_view_button(frame)
    -- (one of the list shown stays chosen, the search aside; else the first)
    if not ns.in_view(known[state.selected]) then
        state.selected, state.amount = nil, 1
        for _, entry in ipairs(list) do
            if entry.recipe then
                state.selected = entry.recipe.id
                break
            end
        end
    end
    frame.list = list
    draw_list(frame, list)
    frame.empty:SetText(not any and (state.unlearned and L.U_NONE or L.LIST_EMPTY) or #list == 0 and L.LIST_NONE_FOUND or '')
    frame.empty:SetShown(#list == 0)
    draw_recipe(frame, known[state.selected])
end
function ns.draw()
    if ns.retail_error then
        return
    end
    local ok, err = pcall(draw_all)
    if not ok then
        fail(err)
    end
end
