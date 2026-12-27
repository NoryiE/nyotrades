-- The window: NyoTrades' look (NyoTrades' Window\Look.lua, nt.window_look; its measures and colors,
-- nt.window_dash), as wide as NyoTrades' window, three columns under a head:
--   head    the profession's name, its skill bar ("81/150", a bonus green: "15 (+25)/75") in the game's
--           own fill, animated where the client can (List.lua, ns.bar_art; Detail.lua; a calm blue
--           without it), the profession's chat link (Extras.lua), Classic (the game's window), close
--   left    the learned recipes, by the game's categories under heads that fold, the favourites first; on
--           the page "Learn" those not learned in their place, with where they are learned and what that costs,
--           a recommendation over them (Groups.lua, Learn.lua); a search box over them and our filters under
--           them (Extras.lua); per row a star, the name in the game's difficulty color (the skill points a making gives where more than
--           one), how often the bags make it (more with the bank grey: "1 +4 bank", as NyoTrades'
--           Professions tab), NyoTrades' profit (Crafts.lua; where materials are held, what making
--           brings over selling them: List.lua's rows)
--   middle  the recipe chosen: its icon and name, "Track recipe", its description, tools and cooldown
--           where it has them (Detail.lua), its materials (a line each under headings: "2x Copper Ore",
--           owned "3 +8 bank", the cost), the
--           amount (1 .. as often as the bags make it), Create and Create all: each one
--           C_TradeSkillUI.CraftRecipe(recipe, amount) in the player's own click (the game repeats it;
--           Create is Stop meanwhile: Detail.lua)
--           and under the materials NyoTrades' judgement of it: a word at the head's right, a few
--           sentences, the figures (Advice.lua); each material's cost beside it. The list's profit grey
--           where nothing shows the product sells well. Over the foot, where room is left, the recipe's
--           skill ranges as a bar (SkillPage.lua, ns.build_point_bar).
--   right   the market's column (Market.lua): the market of the recipe's product, or of a material of it
--           clicked, from NyoTrades' data: a few sentences, the price's curve with its level and a cost line,
--           the daily inflow and outflow, a few figures. A material line under the mouse is lit faintly, the
--           one whose market is shown a little more.
-- The head's row (Extras.lua, ns.build_rubrics) puts the page "Skill up" (SkillPage.lua), "Earn"
-- (EarnPage.lua) or "Balance" (BalancePage.lua) in the columns' place and back, and "Learn" the recipes not
-- learned in the learned ones' (state.rubric, ns.rubric_set).
-- The three columns are one part (frame.body); in their place the overview page (Overview.lua) when the
-- game's window stands for that (List.lua, ns.page), the head then saying "Professions" without a bar.
-- The profession tabs stand outside the right edge (Overview.lua).
-- Built when first shown; drawn anew once a burst of the game's events (ns.redraw_soon, as NyoTrades'
-- window), never while hidden: its events are listened to only while it is shown.
local _, ns = ...
-- (WoW Forever's window alone: on another game this file leaves at once, should a client load it despite
-- its .toc line; Retail\Probe.lua counts such loads)
if not (ns.nt and ns.nt.game and ns.nt.game.id == 'forever') then
    ns.forever_loaded = (ns.forever_loaded or 0) + 1
    return
end
local nt = ns.nt
local L = ns.L
local state = ns.state

local floor, max, min, type, tostring, tonumber, ipairs, pcall, format = floor, max, min, type, tostring, tonumber, ipairs, pcall, format

local look, dash = nt.window_look, nt.window_dash
local text, fill = dash.text, dash.fill
local WIDTH, HEIGHT, PAD, ROW_HEIGHT, FOOTER = dash.WIDTH, dash.HEIGHT, dash.PAD, dash.ROW_HEIGHT, dash.FOOTER
local GREEN, GRAY, RED, HEADING, QUESTION_MARK = dash.GREEN, dash.GRAY, dash.RED, dash.HEADING, dash.QUESTION_MARK

-- the head's height, and where the list's rows start under the headings
local TOP = 40
local LIST_TOP = TOP + 30
-- the columns' widths: the list, the market's (as wide as NyoTrades' side, so its curves are the same:
-- Market.lua); the recipe's what is left (378: its foot, the amount and both Create, needs 360)
local LIST_WIDTH, MARKET_WIDTH = 400, dash.DETAIL_WIDTH
local RECIPE_WIDTH = WIDTH - 4 * PAD - LIST_WIDTH - MARKET_WIDTH
local RECIPE_LEFT = 2 * PAD + LIST_WIDTH
local MARKET_LEFT = RECIPE_LEFT + RECIPE_WIDTH + PAD
local ROWS = floor((HEIGHT - LIST_TOP - 8 - FOOTER) / ROW_HEIGHT)
-- the rows whose place the recommendation of "Learn" takes at the list's top (Learn.lua)
local ADVICE_ROWS = 2
-- the list's two number cells: how often, the profit (NyoTrades' widths for them)
local CAN_WIDTH, PROFIT_WIDTH = 64, 96
-- the materials shown at most (more are said in one line after them: "+2 more"), and their lines' height
local MATERIALS, LINE = 10, 22
-- where the materials start under the recipe's head, without lines between them (Detail.lua)
local MATERIALS_TOP = 48
-- a material line's cells at its right: what is held of it ("120 +200 bank"), what the making's units
-- cost; the recipe column's height, and what its foot (the amount, Create) keeps free under NyoTrades'
-- judgement (Advice.lua)
local HAVE_WIDTH, COST_WIDTH = 96, 72
local RECIPE_HEIGHT, FOOT = HEIGHT - TOP - 8 - FOOTER, 30
local BAR_WIDTH, BAR_HEIGHT = 240, 16
-- the head's row of pages: where it starts, its height; the profession's name no wider than leaves the bar
-- its place before it
local RUBRICS_LEFT, RUBRICS_HEIGHT, NAME_WIDTH = 400, 30, 120
-- the bar's fill without the game's art: a calm blue
local BLUE = {.25, .5, .85}
local function head_y()
    return -(TOP - 4) / 2 - 1
end

-- "81/150", "15 (+25)/75"
function ns.skill_text(level, most, bonus)
    return level .. ((bonus or 0) > 0 and ' ' .. GREEN .. '(+' .. bonus .. ')|r' or '') .. '/' .. most
end

-- how often the bags make it, and grey how many more with the bank ("1 +4 bank"; "+4 bank" alone)
-- (empty for a recipe ours does not make: no count of it would be right; List.lua, ns.makeable)
function ns.can_text(can, all)
    if not can then
        return ''
    end
    local more = (all or 0) - (can or 0)
    return (can > 0 and tostring(can) or '') .. (more > 0 and (can > 0 and ' ' or '') .. GRAY .. format(nt.L.BANK_CELL, more) .. '|r' or '')
end

-- a material's stock: what the bags hold, the bank's grey after it ("3", "3 +8 bank", as the list's cell);
-- the bags' count grey while a making needs the bank for it, red while both together lack it
function ns.have_text(bags, bank, need)
    local color = bags >= need and '' or bags + bank >= need and GRAY or RED
    return color .. bags .. (color ~= '' and '|r' or '') .. (bank > 0 and ' ' .. GRAY .. format(nt.L.BANK_CELL, bank) .. '|r' or '')
end

-- the amount kept within 1 .. as often as the bags make it (1 where they make none: the buttons say why)
local function bounded(amount)
    return max(1, min(floor(tonumber(amount) or 1), max(1, state.can or 0)))
end

-- the list's rows drawn from a list (below; a scroll step draws them alone)
local draw_list

local waiting = false
-- drawn anew once for a burst of events; nothing while hidden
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

-- a button that does nothing now, with its reason on hover (off) or its words plain again
local function set_off(button, why)
    button.off = why
    button.label:SetFontObject(why and 'GameFontDisableSmall' or 'GameFontHighlightSmall')
end
local function off_tip(self)
    if self.off then
        GameTooltip:SetOwner(self, 'ANCHOR_TOPRIGHT')
        GameTooltip:SetText(self.off, 1, 1, 1, 1, true)
        GameTooltip:Show()
    end
end
local function hide_tip()
    GameTooltip:Hide()
end

-- A skill bar (the head's, the overview's): a dark ground, the fill, the words over it ("81/150")
function ns.skill_bar(parent, width, height)
    local bar = CreateFrame('Frame', nil, parent)
    bar:SetSize(width, height)
    bar.most_width = width
    local back = fill(bar, 0, 0, 0, .5)
    back:SetAllPoints()
    bar.fill = bar:CreateTexture(nil, 'ARTWORK')
    bar.fill:SetPoint('TOPLEFT')
    bar.fill:SetPoint('BOTTOMLEFT')
    bar.text = text(bar, 'GameFontHighlightSmall', 'CENTER')
    bar.text:SetAllPoints()
    return bar
end

-- and filled as far as the skill is, in the game's own fill for the profession (info: the game's table of
-- it; List.lua, ns.bar_art), a calm blue without it
function ns.fill_bar(bar, level, most, bonus, info)
    bar.text:SetText(ns.skill_text(level, most, bonus))
    local file, corners, sheet = ns.bar_art(info)
    if file then
        -- (the still picture, unless its animation plays: Detail.lua)
        if not ns.bar_flipbook(bar, file, corners, sheet, most > 0 and level / most or 0) then
            bar.fill:SetTexture(file)
            bar.fill:SetTexCoord(corners[1], corners[2], corners[3], corners[4])
            bar.fill:SetVertexColor(1, 1, 1)
        end
    else
        bar.fill:SetColorTexture(BLUE[1], BLUE[2], BLUE[3], 1)
    end
    bar.fill:SetWidth(max(1, bar.most_width * min(1, most > 0 and level / most or 0)))
end

local function build_head(frame)
    look.top(frame, TOP)
    frame.profession = text(frame, 'GameFontNormal')
    frame.profession:SetPoint('LEFT', frame, 'TOPLEFT', PAD, head_y())
    local bar = ns.skill_bar(frame, BAR_WIDTH, BAR_HEIGHT)
    bar:SetPoint('LEFT', frame.profession, 'RIGHT', 12, 0)
    frame.bar = bar
    local close = look.head_button(frame, [[Interface\Buttons\UI-StopButton]], -12, CLOSE or 'Close', head_y())
    close:SetScript('OnClick', function()
        frame:Hide()
    end)
    frame.close = close
    -- to the game's own profession window (Park.lua)
    local classic = look.flat_button(frame, 110, 18, L.CLASSIC)
    classic:SetPoint('RIGHT', frame, 'TOPRIGHT', -36, head_y())
    classic:SetScript('OnClick', function()
        ns.use_classic(true)
    end)
    classic:SetScript('OnEnter', function(self)
        GameTooltip:SetOwner(self, 'ANCHOR_BOTTOMRIGHT')
        GameTooltip:SetText(L.CLASSIC, 1, .82, 0)
        GameTooltip:AddLine(L.CLASSIC_TIP, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    classic:SetScript('OnLeave', hide_tip)
    frame.classic = classic
    ns.build_link_button(frame, head_y())
    ns.build_rubrics(frame, RUBRICS_LEFT, head_y(), RUBRICS_HEIGHT)
end

-- (as wide as its words, to NAME_WIDTH: a longer name is cut)
local function draw_name(frame, name)
    frame.profession:SetText(name)
    frame.profession:SetWidth(0)
    if (tonumber((frame.profession:GetStringWidth())) or 0) > NAME_WIDTH then
        frame.profession:SetWidth(NAME_WIDTH)
    end
end

local function build_list(frame)
    local heads = CreateFrame('Frame', nil, frame.body)
    heads:SetHeight(20)
    heads:SetPoint('TOPLEFT', PAD, -(TOP + 4))
    heads:SetWidth(LIST_WIDTH)
    look.head_line(heads)
    -- the search, our own filter over the names (no game filter is set)
    frame.search = look.edit_box(heads, 200, nt.L.SEARCH_BOX, function(self)
        local words = self:GetText() or ''
        if words ~= state.search then
            state.search, state.first_row = words, 0
            ns.draw()
        end
    end)
    frame.search:SetPoint('LEFT', 2, 1)
    frame.profit_head = text(heads, 'GameFontDisable', 'RIGHT')
    frame.profit_head:SetWidth(PROFIT_WIDTH)
    frame.profit_head:SetPoint('RIGHT', heads, 'RIGHT', -4, 0)
    frame.can_head = text(heads, 'GameFontDisable', 'RIGHT')
    frame.can_head:SetWidth(CAN_WIDTH)
    frame.can_head:SetPoint('RIGHT', frame.profit_head, 'LEFT', -6, 0)
    frame.rows = {}
    for i = 1, ROWS do
        local row = CreateFrame('Button', nil, frame.body)
        row:SetHeight(ROW_HEIGHT)
        row:SetWidth(LIST_WIDTH)
        row:SetPoint('TOPLEFT', PAD, -(LIST_TOP + (i - 1) * ROW_HEIGHT))
        look.row_ground(row, i)
        row.profit = text(row, nil, 'RIGHT')
        row.profit:SetWidth(PROFIT_WIDTH)
        row.profit:SetPoint('RIGHT', row, 'RIGHT', -4, 0)
        row.can = text(row, nil, 'RIGHT')
        row.can:SetWidth(CAN_WIDTH)
        row.can:SetPoint('RIGHT', row.profit, 'LEFT', -6, 0)
        -- (after the star at its left: Extras.lua)
        row.name = text(row)
        row.name:SetPoint('LEFT', 22, 0)
        row.name:SetPoint('RIGHT', row.can, 'LEFT', -8, 0)
        ns.build_row_extras(row)
        row:SetScript('OnClick', ns.row_click)
        frame.rows[i] = row
    end
    ns.build_mark(frame, LIST_TOP, LIST_WIDTH, ROW_HEIGHT)
    ns.build_learn(frame, PAD, LIST_TOP, LIST_WIDTH, ADVICE_ROWS * ROW_HEIGHT)
    -- (placed as it is drawn: under the recommendation on "Learn")
    frame.empty = text(frame.body, 'GameFontDisable')
    ns.build_filters(frame)
    frame:EnableMouseWheel(true)
    -- (a scroll step: the rows alone, from the list drawn last; nothing asked of the game, nothing else
    -- drawn)
    frame:SetScript('OnMouseWheel', function(_, delta)
        if frame.page == 'overview' then
            return
        elseif state.rubric == 'skill' then
            ns.skill_scroll(frame, delta)
            return
        elseif state.rubric == 'earn' then
            ns.earn_scroll(frame, delta)
            return
        elseif state.rubric == 'balance' then
            ns.balance_scroll(frame, delta)
            return
        end
        state.first_row = state.first_row - delta * 3
        if frame.list then
            draw_list(frame, frame.list)
        else
            ns.draw()
        end
    end)
end

local function build_recipe(frame)
    local recipe = CreateFrame('Frame', nil, frame.body)
    recipe:SetPoint('TOPLEFT', RECIPE_LEFT, -(TOP + 4))
    recipe:SetSize(RECIPE_WIDTH, RECIPE_HEIGHT)
    recipe.icon = recipe:CreateTexture(nil, 'ARTWORK')
    recipe.icon:SetSize(36, 36)
    recipe.icon:SetPoint('TOPLEFT', 0, -2)
    recipe.icon:SetTexCoord(.08, .92, .08, .92)
    -- (the name at the icon's top, "Track recipe" under it: Detail.lua)
    recipe.title = text(recipe, 'GameFontNormalLarge')
    recipe.title:SetPoint('TOPLEFT', recipe.icon, 'TOPRIGHT', 8, -1)
    recipe.title:SetPoint('RIGHT', recipe, 'RIGHT', 0, 0)
    -- (the item's tooltip over its name too, as over its icon: Extras.lua, Detail.lua)
    recipe.title_hover = ns.item_cover(recipe, recipe.title, 'head', true)
    recipe.pick = text(recipe, 'GameFontDisable')
    recipe.pick:SetPoint('TOPLEFT', 0, -8)
    recipe.pick:SetText(L.PICK)
    ns.build_detail(recipe, RECIPE_WIDTH)
    -- (the materials in one part, as far down as the lines over them reach: Detail.lua)
    local body = CreateFrame('Frame', nil, recipe)
    body:SetPoint('TOPLEFT', 0, -MATERIALS_TOP)
    body:SetPoint('TOPRIGHT', 0, -MATERIALS_TOP)
    body:SetHeight(26 + (MATERIALS + 1) * LINE)
    recipe.body = body
    local heads = CreateFrame('Frame', nil, body)
    heads:SetHeight(20)
    heads:SetPoint('TOPLEFT', 0, 0)
    heads:SetPoint('TOPRIGHT', 0, 0)
    look.head_line(heads)
    recipe.heads = heads
    local head = text(heads, 'GameFontDisable')
    head:SetPoint('LEFT', 2, 0)
    head:SetText(L.MATERIALS)
    -- (the lines' two cells named over them; shown with what they name: ns.draw)
    recipe.cost_head = text(heads, 'GameFontDisable', 'RIGHT')
    recipe.cost_head:SetWidth(COST_WIDTH)
    recipe.cost_head:SetPoint('RIGHT', -2, 0)
    recipe.cost_head:SetText(L.MATERIAL_COST)
    recipe.have_head = text(heads, 'GameFontDisable', 'RIGHT')
    recipe.have_head:SetWidth(HAVE_WIDTH)
    recipe.have_head:SetPoint('RIGHT', recipe.cost_head, 'LEFT', -8, 0)
    recipe.have_head:SetText(L.MATERIAL_HAVE)
    recipe.none = text(body, 'GameFontDisable')
    recipe.none:SetPoint('TOPLEFT', 2, -26)
    recipe.none:SetText(L.NO_MATERIALS)
    recipe.lines = {}
    for i = 1, MATERIALS do
        -- (a shift-click on one links the material: Detail.lua)
        local line = CreateFrame('Button', nil, body)
        line:SetHeight(LINE)
        line:SetPoint('TOPLEFT', 0, -(22 + (i - 1) * LINE))
        line:SetPoint('TOPRIGHT', 0, -(22 + (i - 1) * LINE))
        line:SetScript('OnClick', ns.material_click)
        ns.item_hover(line, 'line')
        -- (lit faintly under the mouse; a little more while its market is shown at the right: Market.lua)
        local hover = fill(line, 1, 1, 1, .05, 'HIGHLIGHT')
        hover:SetAllPoints()
        line.marked = fill(line, 1, .82, 0, .10, 'BORDER')
        line.marked:SetAllPoints()
        line.marked:Hide()
        line.icon = line:CreateTexture(nil, 'ARTWORK')
        line.icon:SetSize(18, 18)
        line.icon:SetPoint('LEFT', 2, 0)
        line.icon:SetTexCoord(.08, .92, .08, .92)
        -- (what the making's units of it cost, NyoTrades' figure: Advice.lua)
        line.cost = text(line, 'GameFontHighlightSmall', 'RIGHT')
        line.cost:SetWidth(COST_WIDTH)
        line.cost:SetPoint('RIGHT', -2, 0)
        -- (what is held of it, under its heading: ns.have_text)
        line.have = text(line, nil, 'RIGHT')
        line.have:SetWidth(HAVE_WIDTH)
        line.have:SetPoint('RIGHT', line.cost, 'LEFT', -8, 0)
        -- (how many a making needs, then the name: "2x Copper Ore")
        line.name = text(line)
        line.name:SetPoint('LEFT', line.icon, 'RIGHT', 6, 0)
        line.name:SetPoint('RIGHT', line.have, 'LEFT', -6, 0)
        recipe.lines[i] = line
    end
    recipe.rest = text(body, 'GameFontDisable')
    recipe.rest:SetPoint('TOPLEFT', 28, -(22 + MATERIALS * LINE) - 4)
    -- (NyoTrades' judgement of it under the materials, its word at the head's right: Advice.lua)
    ns.build_advice(recipe, RECIPE_WIDTH)
    -- (the bar of its skill ranges, always at the same place over the foot: SkillPage.lua)
    recipe.bar = ns.build_point_bar(recipe, 0, RECIPE_HEIGHT - FOOT - ns.BAR_TALL, RECIPE_WIDTH)
    -- at its foot: the amount (-, the box, +), Create, Create all
    local less = look.flat_button(recipe, 20, 20, '-')
    less:SetPoint('BOTTOMLEFT', 0, 4)
    local amount = look.edit_box(recipe, 44, '', function(self, by_hand)
        if by_hand and tonumber(self:GetText()) then
            state.amount = bounded(self:GetText())
        end
    end)
    amount:SetPoint('LEFT', less, 'RIGHT', 4, 0)
    amount:SetJustifyH('CENTER')
    amount:SetMaxLetters(4)
    local function settle_box(self)
        self:SetText(tostring(state.amount))
        self:ClearFocus()
    end
    amount:SetScript('OnEnterPressed', settle_box)
    amount:SetScript('OnEditFocusLost', function(self)
        self:SetText(tostring(state.amount))
    end)
    local more = look.flat_button(recipe, 20, 20, '+')
    more:SetPoint('LEFT', amount, 'RIGHT', 4, 0)
    local function step(by)
        state.amount = bounded(state.amount + by)
        amount:SetText(tostring(state.amount))
    end
    less:SetScript('OnClick', function()
        step(-1)
    end)
    more:SetScript('OnClick', function()
        step(1)
    end)
    -- (each one CraftRecipe of the player's click, the number of casts the game's own repeat; Create is
    -- Stop while a craft of more than one runs: Detail.lua)
    local create = look.flat_button(recipe, 110, 20, L.CREATE)
    create:SetPoint('LEFT', more, 'RIGHT', 12, 0)
    create:SetScript('OnClick', function(self)
        ns.create_click(self, bounded(state.amount))
    end)
    local all = look.flat_button(recipe, 140, 20, '')
    all:SetPoint('LEFT', create, 'RIGHT', 6, 0)
    all:SetScript('OnClick', function(self)
        ns.create_click(self, state.can or 0)
    end)
    for _, button in ipairs({create, all}) do
        button:SetScript('OnEnter', off_tip)
        button:SetScript('OnLeave', hide_tip)
    end
    recipe.less, recipe.amount, recipe.more, recipe.create, recipe.all = less, amount, more, create, all
    frame.recipe = recipe
end

-- (what was drawn of NyoTrades' recipes, bank and vendors: a change of one draws anew, looked at once a second;
-- so too the market's words whose time is past: another day, another minute where they say an age)
local drawn_crafts, drawn_bank, drawn_vendors
-- (SKILL_LINES_CHANGED: a profession learned, unlearned or its skill moved; the tabs and the overview.
-- TRACKED_RECIPE_UPDATE: "Track recipe" as the game has it. PLAYER_LEVEL_UP: what can be learned now.
-- PLAYER_MONEY: the gold short on "Learn" and "Earn", drawn for there alone)
local EVENTS = {'TRADE_SKILL_LIST_UPDATE', 'TRADE_SKILL_DATA_SOURCE_CHANGED', 'BAG_UPDATE_DELAYED', 'NEW_RECIPE_LEARNED', 'GET_ITEM_INFO_RECEIVED',
    'SKILL_LINES_CHANGED', 'TRACKED_RECIPE_UPDATE', 'PLAYER_LEVEL_UP', 'PLAYER_MONEY'}
local LIST_EVENTS = {TRADE_SKILL_LIST_UPDATE = true, TRADE_SKILL_DATA_SOURCE_CHANGED = true, NEW_RECIPE_LEARNED = true}

-- whether something of the page shown is past its time with no event that says so
local function page_due()
    if state.rubric == 'skill' then
        return false
    elseif state.rubric == 'earn' then
        return ns.earn_due()
    elseif state.rubric == 'balance' then
        return ns.balance_due()
    end
    return ns.market_stale()
end

function ns.build()
    if ns.frame then
        return ns.frame
    end
    local frame = CreateFrame('Frame', 'NyoTradesProfessionsFrame', UIParent, 'BackdropTemplate')
    -- (hidden until the game's window asks for it: Park.lua; so too if building it fails on the way)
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
    -- (as large as NyoTrades' window is drawn: its setting)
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
    -- (the three columns in one part, hidden while the overview page is shown in their place)
    frame.body = CreateFrame('Frame', nil, frame)
    frame.body:SetAllPoints()
    build_head(frame)
    build_list(frame)
    build_recipe(frame)
    ns.build_market(frame, MARKET_LEFT, TOP + 4, RECIPE_HEIGHT)
    ns.build_skill(frame)
    ns.build_earn(frame)
    ns.build_balance(frame)
    ns.build_overview(frame)
    ns.build_tabs(frame)
    local version = text(frame, 'GameFontDisableSmall', 'RIGHT')
    version:SetPoint('BOTTOMRIGHT', -PAD - 8, 8)
    version:SetText('v' .. tostring(nt.VERSION))
    frame:SetScript('OnEvent', function(_, event, id, success)
        if LIST_EVENTS[event] then
            ns.list_changed()
        elseif event == 'BAG_UPDATE_DELAYED' then
            ns.counts_changed()
            ns.skill_news(event)
        elseif event == 'GET_ITEM_INFO_RECEIVED' then
            ns.skill_news(event, id, success)
            ns.learn_news(id, success)
        elseif event == 'PLAYER_MONEY' and state.rubric ~= 'learn' and state.rubric ~= 'earn' then
            return
        elseif event == 'SKILL_LINES_CHANGED' then
            -- (the spells may have moved under the secure button: Spells.lua)
            ns.spell_button_hide()
        end
        ns.redraw_soon()
    end)
    local since = 0
    frame:SetScript('OnUpdate', function(_, elapsed)
        since = since + (elapsed or 0)
        if since >= 1 then
            since = 0
            if (nt.crafts_version and nt.crafts_version()) ~= drawn_crafts or (nt.bank_version and nt.bank_version()) ~= drawn_bank
                or (nt.vendor_version and nt.vendor_version()) ~= drawn_vendors or frame.page ~= 'overview' and page_due() then
                ns.redraw_soon()
            end
        end
    end)
    frame:SetScript('OnShow', function(self)
        for _, event in ipairs(EVENTS) do
            -- (an event this client does not know raises an error when asked for)
            pcall(self.RegisterEvent, self, event)
        end
        -- (the bags may have moved while it was hidden)
        ns.skill_news()
        ns.list_changed()
        ns.draw()
    end)
    frame:SetScript('OnHide', function(self)
        for _, event in ipairs(EVENTS) do
            pcall(self.UnregisterEvent, self, event)
        end
        GameTooltip:Hide()
        frame.search:ClearFocus()
        frame.page = nil
        -- (the profession left: a craft's count forgotten)
        ns.craft_reset()
        ns.dialog_close()
        ns.spell_button_hide()
        ns.market_let_go(frame)
        ns.closed()
    end)
    -- (ours only once all of it is built: Park.lua's ours)
    ns.frame = frame
    -- Escape closes it, as it does the game's own windows
    if UISpecialFrames then
        tinsert(UISpecialFrames, 'NyoTradesProfessionsFrame')
    end
    return frame
end

local function draw_head(frame)
    local profession = ns.profession()
    draw_name(frame, profession.name or '')
    -- (the character's skill, for the recipe's bar)
    frame.level = profession.level
    local bar = frame.bar
    if profession.most then
        bar:Show()
        ns.fill_bar(bar, profession.level, profession.most, profession.bonus, profession.info)
    else
        bar:Hide()
    end
    frame.link:SetShown(ns.api('GetTradeSkillListLink') ~= nil)
end

function draw_list(frame, list)
    -- (on "Learn" the list begins under the recommendation)
    local skip = state.unlearned and ADVICE_ROWS or 0
    state.first_row = max(0, min(state.first_row, #list - (ROWS - skip)))
    ns.draw_mark(frame, #list, state.first_row, skip)
    -- (a recipe under a head stands in from it; a list without heads does not)
    local indent = list[1] and list[1].head and '   ' or ''
    for i, row in ipairs(frame.rows) do
        local entry = i > skip and list[state.first_row + i - skip] or nil
        row.recipe = entry and entry.recipe and entry.recipe.id or nil
        ns.draw_row_extras(row, entry)
        if not entry then
            row:Hide()
        elseif entry.head then
            row.name:SetText(HEADING .. entry.head .. '|r')
            row.can:SetText('')
            row.profit:SetText('')
            row.chosen:Hide()
            row:Show()
        else
            local recipe = entry.recipe
            row.name:SetText(indent .. ns.name_color(recipe, entry.learn) .. recipe.name .. ns.ups_text(recipe) .. '|r')
            -- (one not learned: where it is learned, and what that costs; Learn.lua)
            row.can:SetText(recipe.learned and ns.can_text(entry.can, entry.all) or entry.offer.source)
            -- (a profit grey where nothing shows the product sells well: on paper only; Advice.lua says
            -- why. A loss stays red)
            row.profit:SetText(not recipe.learned and entry.offer.price or entry.profit and (entry.sells or entry.profit <= 0) and dash.signed(entry.profit)
                or entry.profit and GRAY .. '+' .. nt.money(entry.profit) .. '|r' or '')
            row.chosen:SetShown(recipe.id == state.selected)
            row:Show()
        end
    end
end

local function draw_recipe(frame, recipe)
    local side = frame.recipe
    side.pick:SetShown(not recipe)
    side.icon:SetShown(recipe ~= nil)
    side.title:SetShown(recipe ~= nil)
    side.heads:SetShown(recipe ~= nil)
    local materials = recipe and ns.materials(recipe.id) or {}
    local count = ns.counter()
    state.can, state.all = ns.makeable(materials, count)
    if recipe then
        local icon = materials.item and select(4, nt.item_info(tostring(materials.item))) or nil
        side.icon:SetTexture(icon or recipe.icon or QUESTION_MARK)
        side.title:SetText(ns.title_color(recipe) .. recipe.name .. '|r')
    end
    ns.hover_item(side.product, materials.item)
    ns.hover_item(side.title_hover, materials.item)
    -- (the lines between the head and the materials push these down: Detail.lua)
    local lines, cooling = ns.draw_detail(side, recipe, materials)
    side.body:SetPoint('TOPLEFT', 0, -(MATERIALS_TOP + lines))
    side.body:SetPoint('TOPRIGHT', 0, -(MATERIALS_TOP + lines))
    side.none:SetShown(recipe ~= nil and #materials == 0)
    side.rest:SetText(#materials > MATERIALS and format(L.MORE_MATERIALS, #materials - MATERIALS) or '')
    side.rest:SetShown(#materials > MATERIALS)
    -- (what the market's column shows, worked out first from the item alone: Market.lua)
    local market = ns.market_data(recipe, materials)
    -- (NyoTrades' row of the recipe: what the materials cost; Advice.lua)
    local craft = recipe and ns.craft_row(recipe.id)
    -- (a heading only over cells that say something: no cost where NyoTrades' row names none)
    local costed = false
    for i, line in ipairs(side.lines) do
        local material = materials[i]
        line.item = material and material[1]
        ns.hover_item(line, line.item)
        if material then
            local name, _, quality, icon = nt.item_info(tostring(material[1]))
            local bags, bank = count(material[1])
            local cost, each = ns.material_cost(craft, material[1], material[2])
            line.icon:SetTexture(icon or QUESTION_MARK)
            line.name:SetText(material[2] .. 'x ' .. dash.colored_name(name, quality, tostring(material[1])) .. each)
            line.cost:SetText(cost)
            costed = costed or cost ~= ''
            line.have:SetText(ns.have_text(bags, bank, material[2]))
            line.marked:SetShown(market ~= nil and not market.none and not market.product and market.id == material[1])
            line:Show()
        else
            line:Hide()
        end
    end
    side.have_head:SetShown(#materials > 0)
    side.cost_head:SetShown(costed)
    -- (NyoTrades' judgement under the last material line shown, down to the column's foot)
    local shown = math.min(#materials, MATERIALS)
    local under = #materials == 0 and 26 + LINE or 22 + shown * LINE + (#materials > MATERIALS and LINE or 0)
    -- (its note leaves out what the market's words say of the product, while they are shown)
    -- (its skill ranges over the column's foot, before the figures of the lowest rank, where the materials and
    -- the sentences leave them room)
    local ranged = ns.draw_point_bar(side.bar, recipe, frame.level)
    side.bar:SetShown(ns.draw_advice(side, recipe, MATERIALS_TOP + lines + under + 6, RECIPE_HEIGHT - FOOT, count, market and market.told, ranged and ns.BAR_TALL or nil))
    -- (the market's column, without a sentence the judgement says)
    ns.draw_market(frame, market, side.said)
    state.amount = bounded(state.amount)
    if not side.amount:HasFocus() then
        side.amount:SetText(tostring(state.amount))
    end
    -- (none for one not learned; but Create is Stop while a craft runs, whatever is chosen)
    local makes = recipe ~= nil and recipe.learned
    for _, part in ipairs({side.less, side.amount, side.more, side.all}) do
        part:SetShown(makes)
    end
    side.create:SetShown(makes or recipe ~= nil and ns.craft_left() ~= nil)
    -- (an enchantment, a salvage, a recraft: left to the game's window, which chooses its target; List.lua)
    state.can, state.all = state.can or 0, state.all or 0
    local why = not materials.plain and L.CREATE_CLASSIC or cooling and L.CREATE_COOLDOWN
        or state.can <= 0 and (state.all > 0 and L.CREATE_BANK or L.CREATE_NONE) or nil
    set_off(side.create, why)
    set_off(side.all, why)
    side.all.label:SetText(format(L.CREATE_ALL, state.can))
    ns.draw_stop(side)
end

-- drawn anew where the page the game's window stands for is no longer the one drawn (Park.lua, as it
-- settles); nothing while hidden
function ns.page_check()
    if ns.frame and ns.frame:IsShown() and ns.frame.page ~= ns.page() then
        ns.draw()
    end
end

-- everything drawn anew; nothing while the window is hidden
function ns.draw()
    local frame = ns.frame
    if not (frame and frame:IsShown()) then
        return
    end
    -- (which drawing this is: what is kept for one drawing alone goes by it, List.lua's rows)
    ns.draw_turn = (ns.draw_turn or 0) + 1
    drawn_crafts = nt.crafts_version and nt.crafts_version()
    drawn_bank = nt.bank_version and nt.bank_version()
    drawn_vendors = nt.vendor_version and nt.vendor_version()
    -- (the page the game's window stands for now: the profession's columns, or the overview in their place)
    local page = ns.page()
    -- (the window opened: "Craft" first, or the page a click just asked it for (state.open_on: SkillPage.lua); the
    -- overview between two professions leaves the choice as it is)
    if not frame.page then
        local asked = state.open_on
        state.rubric, state.open_on = asked and GetTime() - asked[2] < 5 and asked[1] or 'craft', nil
    end
    -- (another page, or the window opened: our dialog (a question about the page left) and the secure spell
    -- button go, the list is the one of the head's row again)
    if page ~= frame.page then
        ns.view_reset()
        ns.dialog_close()
        ns.spell_button_hide()
    end
    frame.page = page
    local skill, earn = page ~= 'overview' and state.rubric == 'skill', page ~= 'overview' and state.rubric == 'earn'
    local balance = page ~= 'overview' and state.rubric == 'balance'
    frame.body:SetShown(page ~= 'overview' and not skill and not earn and not balance)
    frame.skill:SetShown(skill)
    frame.earn:SetShown(earn)
    frame.balance:SetShown(balance)
    frame.book:SetShown(page == 'overview')
    ns.draw_tabs(frame)
    ns.draw_rubrics(frame, page ~= 'overview')
    if page == 'overview' then
        draw_name(frame, L.OVERVIEW)
        frame.bar:Hide()
        frame.link:Hide()
        -- (the columns hidden: nothing reads the market's curves under the mouse any more)
        ns.market_let_go(frame)
        ns.draw_overview(frame)
        ns.spell_button_check()
        return
    end
    draw_head(frame)
    if skill or earn or balance then
        ns.market_let_go(frame)
        if skill then
            ns.draw_skill(frame)
        elseif earn then
            ns.draw_earn(frame)
        else
            ns.draw_balance(frame)
        end
        return
    end
    ns.draw_filters(frame)
    local list, known, any = ns.list(state.search)
    -- (the two cells: how often the bags make it and the profit; of one not learned, its source and its price)
    frame.can_head:SetText(state.unlearned and L.U_SOURCE or nt.L.COL_CAN)
    frame.profit_head:SetText(state.unlearned and L.LE_PRICE or nt.L.COL_PROFIT)
    ns.draw_learn(frame)
    -- (the recipe chosen stays chosen while the profession has it in the list shown, learned or not, the
    -- search aside; else the first)
    if not ns.in_view(known[state.selected]) then
        state.selected, state.amount = nil, 1
        for _, entry in ipairs(list) do
            if entry.recipe then
                state.selected = entry.recipe.id
                break
            end
        end
    end
    -- (another recipe: the market's column shows its product again)
    if state.market_recipe ~= state.selected then
        state.market_recipe, state.market_item = state.selected, nil
    end
    -- (kept for a scroll step, which draws the rows alone)
    frame.list = list
    draw_list(frame, list)
    frame.empty:SetText(not any and (state.unlearned and L.U_NONE or L.LIST_EMPTY) or #list == 0 and (ns.filters_on() and L.LIST_NONE_FILTERED or L.LIST_NONE_FOUND) or '')
    frame.empty:SetPoint('TOPLEFT', PAD + 6, -(LIST_TOP + 6 + (state.unlearned and ADVICE_ROWS * ROW_HEIGHT or 0)))
    frame.empty:SetShown(#list == 0)
    -- (nothing left by the search and filters: a button clears them; Extras.lua)
    frame.reset:SetShown(any and #list == 0)
    draw_recipe(frame, known[state.selected])
end
