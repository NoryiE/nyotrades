-- "Skill up", the page of a profession that takes the room of the three columns (Frame.lua; state.rubric, the
-- row in the head: Extras.lua), drawn from the way Skill.lua works out:
--   left      the next step, or the one clicked at the right (state.skill_pick; "Step 3 of 6", its bar at the skill
--             it begins at, what is held less what the steps before it use up, "Create" off): what to make, how
--             often, from which skill to which, what must be learned for it first, the bar of its skill ranges
--             (ns.build_point_bar, the recipe's column's too), what the step costs (and between which two
--             costs it mostly lies, where a point is not sure: ns.skill_cost_range), what is to be spent on it now,
--             what selling gives back and how many sell a day, how far that is to be trusted (as the deals say it),
--             the advice what to do with the pieces (ns.skill_advice: list, try, vendor; none: no line), the
--             sentences (what the sale does, what speaks against it, the safer or the cheaper but uncertain other
--             one), "Show recipe" (the recipe chosen in "Craft", or in "Learn") and "Create (n)" (its makings, as many
--             as the bags allow, crafted in the click; "Stop (n)" while any craft runs: Detail.lua, ns.craft_click); under it the
--             shopping for it: each material, what is held, how many are to be bought and what those cost,
--             and what the material held counts for
--   right     the way to the maximum, a row a step (a click: shown at the left; the one shown is marked, and under it
--             stand the other recipes for its points, set in: ns.skill_others; a click takes one for the step, the
--             way is worked out around it, and a click on the one replaced takes that back: ns.skill_take), as many
--             as fit, scrolled by rows with the list's mark; under it what all of it costs, where nothing gives skill any more, and
--             how many recipes not learned could not be counted
--   instead   one sentence where there is no way to show
--   the foot  "Tracker": NyoTrades' small box with the next step on or off (NyoTrades\Tracker.lua), which is handed
--             each way drawn here while it is on
-- The left side's material moves with the bags, "Create (n)" with them and the craft running, the trainer named
-- with the zone; everything else is drawn anew only with another way or another step chosen. No text of ours is put in a tooltip:
-- hovered, an item shows the game's own.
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

local ipairs, tostring, tonumber, format, min, max, floor, select, concat = ipairs, tostring, tonumber, format, min, max, floor, select, table.concat

local look, dash = nt.window_look, nt.window_dash
local text, fill = dash.text, dash.fill
local PAD, QUESTION_MARK, GRAY = dash.PAD, dash.QUESTION_MARK, dash.GRAY

-- the two sides: where each starts, its width; the headings' top (under the head's 40)
local LEFT_WIDTH, RIGHT, RIGHT_WIDTH, HEADS = 480, 504, 644, 44
-- the materials' rows and the way's: their first one's top, their height, how many; how far under the top of
-- their heading the materials' start
local SHOP_TOP, SHOP_TALL, SHOP_ROWS, SHOP_HEAD = 288, 22, 7, 24
-- how far the parts under the bar move down for it, the lines of the sentences, how much of these words fill before
-- they wrap (an estimate, as Learn.lua's)
local BAR_ROOM, WORDS_LINES, FILLED = 60, 3, .9
-- the advice over the sentences: its lines at most, a line's height; of the four lines both have then, one is new:
-- the parts below move down for it, and TIGHT less at each of the three gaps under the buttons, so that all of it
-- ends above the page's foot under the bar too
local ADVICE_LINES, WORDS_LINE, TIGHT = 2, 12, 2
local WAY_TOP, WAY_TALL, WAY_ROWS = 70, 24, 16
-- a material's cells at its right, the last first: what those to be bought cost, how many they are, what is held;
-- the way's cells, one line each: the skills, the recipe (its icon before it), how often, the cost, the trust (small)
local SHOP_CELLS = {{'price', 100}, {'buy', 60}, {'have', 90}}
local CELLS = {{'range', 72}, {'name', 264}, {'makings', 48, 'RIGHT'}, {'cost', 112, 'RIGHT'}, {'trust', 92, 'RIGHT'}}
-- a row's icon, how far an alternative's cells are set in
local ICON, SET_IN = 16, 12
local LEARN = {trainer = 'SK_LEARN_TRAINER', ah = 'SK_LEARN_AH', vendor = 'SK_LEARN_VENDOR', bags = 'SK_LEARN_BAGS'}

-- a cost in coins as what it does to the purse: red with a minus, and one below 0, a gain, green with a plus
-- (neither where it rounds to nothing)
local function cost_text(copper)
    return (copper >= .5 or copper <= -.5) and dash.signed(-copper) or nt.money(0)
end

-- (a name asked of the game that has none yet: drawn anew once it comes; Skill.lua, ns.skill_news. One the
-- game cannot load is not asked for again)
local function item_info(id)
    if ns.skill_failed(id) then
        return nil
    end
    local name, _, quality, icon = nt.item_info(tostring(id))
    if not name then
        ns.skill_missing(id)
    end
    return name, quality, icon
end

-- The recipe shown in "Craft", one not learned in "Learn": chosen, search and filters cleared, and scrolled to
-- (one in a group that is folded is chosen alone: unfolding it would be saved)
function ns.to_recipe(id)
    local _, known = ns.recipes()
    if not (id and known[id]) then
        return
    end
    ns.rubric_set(known[id].learned and 'craft' or 'learn')
    ns.filters_reset()
    -- (the box after the state: its own change then finds nothing to draw)
    state.search = ''
    ns.frame.search:SetText('')
    state.selected, state.amount, state.first_row = id, 1, 0
    for i, entry in ipairs((ns.list(''))) do
        if entry.recipe and entry.recipe.id == id then
            state.first_row = max(0, i - 1 - floor(#ns.frame.rows / 2))
            break
        end
    end
    ns.draw()
end

local function recipe_click(self)
    ns.to_recipe(self.recipe)
end

-- a row of the way: its step at the left; an alternative's: taken for the step, which stays the one shown
local function step_click(self)
    local other = self.other
    local recipe, from = self.recipe, self.from
    if other then
        local step = ns.frame.skill.plan.steps[ns.frame.skill.at]
        ns.skill_take(step, other)
        ns.frame.skill.taken = true
        -- (the choice taken back: the first of the way's own steps for these points is shown, whichever of them
        -- was clicked)
        for _, its in ipairs(other.best and step.others or {}) do
            if its.best == 'first' then
                recipe, from = its.one.recipe.id, its.from
            end
        end
    end
    state.skill_pick = {recipe = recipe, from = from}
    ns.draw()
end

local function heading(page, left, top, width, words)
    local heads = CreateFrame('Frame', nil, page)
    heads:SetHeight(20)
    heads:SetWidth(width)
    heads:SetPoint('TOPLEFT', left, -top)
    look.head_line(heads)
    heads.words = text(heads, 'GameFontNormal')
    heads.words:SetPoint('LEFT', 2, 0)
    heads.words:SetText(words)
    return heads
end
ns.page_heading = heading

-- The bar of a recipe's skill ranges (ns.skill_ranges), on this page and in the recipe's column (Frame.lua): a
-- heading, the character's skill and the chance that a making gives a point, in the color its name has; under
-- them the skills in orange, yellow, green and a short grey end, where each begins said under it, a white tick
-- at the character's. BAR_TALL high; hidden till drawn. No mouse, no tooltip
ns.BAR_TALL = 58
local BAR_TOP, BAR_HEIGHT, NUMBERS_TOP, TICK_WIDTH = 36, 8, 46, 2
-- (the least from one number's middle to the next, so that none lies on another)
local NUMBER_GAP = 24
function ns.build_point_bar(parent, left, top, width)
    local bar = CreateFrame('Frame', nil, parent)
    bar:SetPoint('TOPLEFT', left, -top)
    bar:SetWidth(width)
    bar:SetHeight(ns.BAR_TALL)
    bar.wide = width
    bar.head = heading(bar, 0, 0, width, L.SK_B_HEAD)
    bar.skill = text(bar, 'GameFontHighlightSmall')
    bar.skill:SetPoint('TOPLEFT', 2, -22)
    bar.chance = text(bar, 'GameFontHighlightSmall', 'RIGHT')
    bar.chance:SetPoint('TOPRIGHT', -2, -22)
    bar.parts, bar.numbers = {}, {}
    for i = 0, 3 do
        local hex = (dash.DIFFICULTY_COLOR or {})[i] or ''
        local r, g, b = hex:match('^|c%x%x(%x%x)(%x%x)(%x%x)')
        local part = fill(bar, tonumber(r or 'ff', 16) / 255, tonumber(g or 'ff', 16) / 255, tonumber(b or 'ff', 16) / 255, .85, 'ARTWORK')
        part:SetHeight(BAR_HEIGHT)
        bar.parts[i] = part
        if i > 0 then
            bar.numbers[i] = text(bar, 'GameFontDisableSmall', 'CENTER')
            bar.numbers[i]:SetWidth(NUMBER_GAP)
        end
    end
    bar.tick = fill(bar, 1, 1, 1, 1, 'OVERLAY')
    bar.tick:SetWidth(TICK_WIDTH)
    bar.tick:SetHeight(BAR_HEIGHT + 4)
    bar:Hide()
    return bar
end

-- the chance as words: never a sure or a lost one where it is neither
local function chance_text(chance)
    if chance >= 1 then
        return L.SK_B_SURE
    elseif chance <= 0 then
        return L.SK_B_NONE
    end
    return format(L.SK_B_CHANCE, max(1, min(99, floor(chance * 100 + .5))))
end

-- and drawn for a recipe at the character's skill; whether there is one (nothing where its thresholds are not
-- known). Drawn again for the same (the recipes are read anew where the game says they changed) nothing is
-- worked out; shown or not is left to whoever draws it. ahead: at a skill the way leads to (ns.skill_ranges)
function ns.draw_point_bar(bar, recipe, skill, ahead)
    -- (a trainer visited may name another skill to learn it at)
    local told = ns.trainer_stamp()
    if bar.told == told and bar.recipe == recipe and bar.at == skill and bar.ahead == ahead then
        return bar.has
    end
    local ranges = recipe and ns.skill_ranges(recipe, skill, ahead) or nil
    bar.recipe, bar.at, bar.ahead, bar.told, bar.has = recipe, skill, ahead, told, ranges ~= nil
    if not ranges then
        return false
    end
    local function x_of(at)
        return (at - ranges.left) / (ranges.right - ranges.left) * bar.wide
    end
    bar.skill:SetText(format(L.SK_B_SKILL, skill))
    bar.chance:SetText(((dash.DIFFICULTY_COLOR or {})[ranges.color] or '') .. chance_text(ranges.chance) .. '|r')
    local from = {[0] = ranges.left, ranges.yellow, ranges.green, ranges.grey, ranges.right}
    for i = 0, 3 do
        local part, x = bar.parts[i], x_of(from[i])
        local width = x_of(from[i + 1]) - x
        part:SetShown(width > 0)
        if width > 0 then
            part:SetPoint('TOPLEFT', x, -BAR_TOP)
            part:SetWidth(width)
        end
    end
    -- (the numbers' middles under the borders, moved apart where those lie too close, the last within the bar)
    local middle, most = {}, bar.wide - NUMBER_GAP / 2
    for i = 1, 3 do
        middle[i] = max(x_of(from[i]), i > 1 and middle[i - 1] + NUMBER_GAP or NUMBER_GAP / 2)
    end
    for i = 3, 1, -1 do
        middle[i] = min(middle[i], most - (3 - i) * NUMBER_GAP)
        bar.numbers[i]:SetPoint('TOPLEFT', middle[i] - NUMBER_GAP / 2, -NUMBERS_TOP)
        bar.numbers[i]:SetText(tostring(from[i]))
    end
    -- (no green where grey begins with it)
    bar.numbers[2]:SetShown(ranges.green < ranges.grey)
    bar.tick:SetPoint('TOPLEFT', max(0, min(bar.wide - TICK_WIDTH, x_of(skill) - TICK_WIDTH / 2)), -(BAR_TOP - 2))
    return true
end

-- a label at a side's left and a value at its right end
local function pair(side, top, words)
    local one = {label = text(side, 'GameFontDisable'), value = text(side, nil, 'RIGHT')}
    one.label:SetPoint('TOPLEFT', PAD + 2, -top)
    one.label:SetText(words)
    one.value:SetPoint('TOPRIGHT', side, 'TOPLEFT', PAD + LEFT_WIDTH - 4, -top)
    return one
end
ns.page_pair = pair

-- a material's cells, on its row or in the heading
local function shop_cells(line, font)
    local right
    for _, cell in ipairs(SHOP_CELLS) do
        local words = text(line, font, 'RIGHT')
        words:SetWidth(cell[2])
        if right then
            words:SetPoint('RIGHT', right, 'LEFT', -8, 0)
        else
            words:SetPoint('RIGHT', -4, 0)
        end
        line[cell[1]], right = words, words
    end
end

-- The parts of a left side that "Skill up" and "Earn" (EarnPage.lua) share: the item's icon and name with the
-- game's tooltip, the two buttons, the shopping
function ns.build_page_item(side)
    side.icon = side:CreateTexture(nil, 'ARTWORK')
    side.icon:SetSize(36, 36)
    side.icon:SetPoint('TOPLEFT', PAD, -70)
    side.icon:SetTexCoord(.08, .92, .08, .92)
    side.title = text(side, 'GameFontNormalLarge')
    side.title:SetPoint('TOPLEFT', side.icon, 'TOPRIGHT', 8, -10)
    side.title:SetWidth(LEFT_WIDTH - 44)
    side.icon_hover = ns.item_cover(side, side.icon, 'head')
    side.title_hover = ns.item_cover(side, side.title, 'head', true)
end
function ns.draw_page_item(side, recipe, item)
    local icon = item and select(3, item_info(item))
    side.icon:SetTexture(icon or recipe.icon or QUESTION_MARK)
    side.title:SetText(ns.title_color(recipe) .. recipe.name .. '|r')
    ns.hover_item(side.icon_hover, item)
    ns.hover_item(side.title_hover, item)
end

function ns.build_page_buttons(side, top)
    side.button = look.flat_button(side, 140, 20, L.SK_TO_RECIPE)
    side.button:SetPoint('TOPLEFT', PAD, -top)
    side.button:SetScript('OnClick', recipe_click)
    side.create = look.flat_button(side, 140, 20, L.CREATE)
    side.create:SetPoint('TOPLEFT', PAD + 148, -top)
    side.create:SetScript('OnClick', function(self)
        ns.craft_click(self, self.recipe, self.amount)
    end)
end

-- the shopping: its heading names the three cells, the first one the materials; rows of them, and how many more
function ns.build_shopping(side, top, words, rows)
    local heads = heading(side, PAD, top, LEFT_WIDTH, words)
    shop_cells(heads, 'GameFontDisable')
    heads.have:SetText(L.MATERIAL_HAVE)
    heads.buy:SetText(L.SK_BUY)
    heads.price:SetText(L.SK_PRICE)
    side.shop_heads = heads
    top = top + SHOP_HEAD
    side.lines = {}
    for i = 1, rows do
        local line = CreateFrame('Button', nil, side)
        line:SetHeight(SHOP_TALL)
        line:SetWidth(LEFT_WIDTH)
        line:SetPoint('TOPLEFT', PAD, -(top + (i - 1) * SHOP_TALL))
        ns.item_hover(line, 'line')
        local hover = fill(line, 1, 1, 1, .05, 'HIGHLIGHT')
        hover:SetAllPoints()
        line.icon = line:CreateTexture(nil, 'ARTWORK')
        line.icon:SetSize(18, 18)
        line.icon:SetPoint('LEFT', 2, 0)
        line.icon:SetTexCoord(.08, .92, .08, .92)
        shop_cells(line)
        line.name = text(line)
        line.name:SetPoint('LEFT', line.icon, 'RIGHT', 6, 0)
        line.name:SetPoint('RIGHT', line.have, 'LEFT', -6, 0)
        side.lines[i] = line
    end
    side.more = text(side, 'GameFontDisable')
    side.more:SetPoint('TOPLEFT', PAD + 26, -(top + rows * SHOP_TALL))
end
-- and drawn (shopping: ns.skill_shopping's)
function ns.draw_shopping(side, shopping)
    for i, line in ipairs(side.lines) do
        local material = shopping[i]
        ns.hover_item(line, material and material.item)
        if material then
            local name, quality, icon = item_info(material.item)
            line.icon:SetTexture(icon or QUESTION_MARK)
            -- (what a vendor has for less than the auction house, or alone: said after the name)
            line.name:SetText(material.need .. 'x ' .. dash.colored_name(name, quality, tostring(material.item)) .. (material.vendor and '  ' .. GRAY .. nt.L.W_VENDOR .. '|r' or ''))
            line.have:SetText(ns.have_text(material.bags, material.bank, material.need))
            line.buy:SetText(material.buy > 0 and tostring(material.buy) or '')
            line.price:SetText(material.buy > 0 and (material.price and nt.money(material.price) or L.SK_NO_OFFER) or '')
        end
        line:SetShown(material ~= nil)
    end
    side.more:SetText(#shopping > #side.lines and format(L.SK_MORE, #shopping - #side.lines) or '')
end

local function build_left(page)
    local side = CreateFrame('Frame', nil, page)
    side:SetAllPoints()
    side.heads = heading(side, PAD, HEADS, LEFT_WIDTH, L.SK_NEXT)
    ns.build_page_item(side)
    side.learn = text(side, 'GameFontHighlight')
    side.learn:SetPoint('TOPLEFT', PAD + 2, -110)
    side.learn:SetWidth(LEFT_WIDTH - 4)
    side.learn_fits = ns.text_fits(side, 'GameFontHighlight', LEFT_WIDTH - 4)
    side.make = text(side, 'GameFontHighlight')
    side.make:SetPoint('TOPLEFT', PAD + 2, -126)
    side.make:SetWidth(LEFT_WIDTH - 4)
    side.bar = ns.build_point_bar(side, PAD, 142, LEFT_WIDTH)
    side.step_cost = pair(side, 144, L.SK_COST)
    side.spend = pair(side, 158, L.SK_SPEND)
    side.proceeds = pair(side, 172, L.SK_PROCEEDS)
    side.trust = pair(side, 186, nt.L.COL_TRUST)
    side.advice = text(side, 'GameFontHighlightSmall')
    side.advice:SetPoint('TOPLEFT', PAD + 2, -202)
    side.advice:SetWidth(LEFT_WIDTH - 4)
    side.advice:SetWordWrap(true)
    side.advice:SetMaxLines(ADVICE_LINES)
    side.advice_fits = ns.text_fits(side, 'GameFontHighlightSmall', LEFT_WIDTH - 4)
    side.words = text(side, 'GameFontHighlightSmall')
    side.words:SetPoint('TOPLEFT', PAD + 2, -202)
    side.words:SetWidth(LEFT_WIDTH - 4)
    side.words:SetWordWrap(true)
    side.words:SetMaxLines(WORDS_LINES)
    side.words_fits = ns.text_fits(side, 'GameFontHighlightSmall', WORDS_LINES * FILLED * (LEFT_WIDTH - 4))
    side.words_fit_less = ns.text_fits(side, 'GameFontHighlightSmall', (WORDS_LINES - 1) * FILLED * (LEFT_WIDTH - 4))
    ns.build_page_buttons(side, 240)
    ns.build_shopping(side, SHOP_TOP - SHOP_HEAD, L.SK_SHOPPING, SHOP_ROWS)
    side.own = pair(side, 458, L.SK_OWN)
    page.left = side
end

-- The bar under the step's line, or none (its thresholds not known): what is under it moves down for it; all of it
-- ends above the page's foot. lines: the advice's (0: none, all stands as without it); the sentences follow under it,
-- one line fewer where it takes two
local function place_left(side, shown, lines)
    side.bar:SetShown(shown)
    if side.moved == shown and side.advised == lines then
        return
    end
    side.moved, side.advised = shown, lines
    local by = shown and BAR_ROOM or 0
    local new, tight = lines > 0 and WORDS_LINE or 0, lines > 0 and TIGHT or 0
    local function down(part, x, top)
        part:SetPoint('TOPLEFT', x, -(top + by))
    end
    local function down_pair(one, top)
        down(one.label, PAD + 2, top)
        one.value:SetPoint('TOPRIGHT', side, 'TOPLEFT', PAD + LEFT_WIDTH - 4, -(top + by))
    end
    down_pair(side.step_cost, 144)
    down_pair(side.spend, 158)
    down_pair(side.proceeds, 172)
    down_pair(side.trust, 186)
    down(side.advice, PAD + 2, 202)
    down(side.words, PAD + 2, 202 + lines * WORDS_LINE)
    side.words:SetMaxLines(lines < ADVICE_LINES and WORDS_LINES or WORDS_LINES - 1)
    down(side.button, PAD, 240 + new)
    down(side.create, PAD + 148, 240 + new)
    down(side.shop_heads, PAD, SHOP_TOP - SHOP_HEAD + new - tight)
    local top = SHOP_TOP + new - 2 * tight
    for i, line in ipairs(side.lines) do
        down(line, PAD, top + (i - 1) * SHOP_TALL)
    end
    down(side.more, PAD + 26, top + SHOP_ROWS * SHOP_TALL)
    down_pair(side.own, 458 + new - 3 * tight)
end

local function build_right(page)
    local side = CreateFrame('Frame', nil, page)
    side:SetAllPoints()
    side.heads = heading(side, RIGHT, HEADS, RIGHT_WIDTH, '')
    side.cost_head, side.trust_head = text(side.heads, 'GameFontDisable', 'RIGHT'), text(side.heads, 'GameFontDisable', 'RIGHT')
    side.cost_head:SetText(L.SK_COST)
    side.trust_head:SetText(nt.L.COL_TRUST)
    local over = {cost = side.cost_head, trust = side.trust_head}
    -- (as the list's: what the mark asks for, Extras.lua, ns.build_mark)
    side.body, side.rows = side, {}
    for i = 1, WAY_ROWS do
        local row = CreateFrame('Button', nil, side)
        row:SetHeight(WAY_TALL)
        row:SetWidth(RIGHT_WIDTH)
        row:SetPoint('TOPLEFT', RIGHT, -(WAY_TOP + (i - 1) * WAY_TALL))
        look.row_ground(row, i)
        row.chosen:Hide()
        -- (an alternative's ground, set in)
        row.nest = fill(row, .45, .65, 1, .09, 'BORDER')
        row.nest:SetPoint('TOPLEFT', SET_IN, 0)
        row.nest:SetPoint('BOTTOMRIGHT')
        row.nest:Hide()
        row.icon = row:CreateTexture(nil, 'ARTWORK')
        row.icon:SetSize(ICON, ICON)
        row.icon:SetTexCoord(.08, .92, .08, .92)
        local x = 4
        row.at = {}
        for _, cell in ipairs(CELLS) do
            local words = text(row, cell[1] == 'trust' and 'GameFontDisableSmall' or nil, cell[3])
            local before = cell[1] == 'name' and ICON + 4 or 0
            words:SetWidth(cell[2] - before)
            words:SetPoint('LEFT', x + before, 0)
            if over[cell[1]] and i == 1 then
                over[cell[1]]:SetPoint('RIGHT', side.heads, 'LEFT', x + cell[2], 0)
            end
            row[cell[1]], row.at[cell[1]], x = words, x, x + cell[2] + 8
        end
        ns.item_hover(row, 'line')
        row:SetScript('OnClick', step_click)
        side.rows[i] = row
    end
    ns.build_mark(side, WAY_TOP, RIGHT + RIGHT_WIDTH - PAD, WAY_TALL)
    side.total = text(side)
    side.total:SetPoint('TOPLEFT', RIGHT + 4, -460)
    side.sum = text(side, nil, 'RIGHT')
    side.sum:SetPoint('TOPRIGHT', side, 'TOPLEFT', RIGHT + RIGHT_WIDTH - 4, -460)
    side.note = text(side, 'GameFontDisableSmall')
    side.note:SetPoint('TOPLEFT', RIGHT + 4, -480)
    side.note:SetWidth(RIGHT_WIDTH - 8)
    side.note:SetWordWrap(true)
    page.right = side
end

-- the page, built with the window (Frame.lua), hidden till its tab is chosen
function ns.build_skill(frame)
    local page = CreateFrame('Frame', nil, frame)
    page:SetAllPoints()
    page:Hide()
    build_left(page)
    build_right(page)
    page.message = text(page, 'GameFontHighlight')
    page.message:SetPoint('TOPLEFT', PAD + 2, -(HEADS + 6))
    page.message:SetWidth(LEFT_WIDTH + RIGHT_WIDTH)
    page.message:SetWordWrap(true)
    page.age = text(page, 'GameFontDisableSmall')
    page.age:SetPoint('BOTTOMLEFT', PAD, 8)
    -- (the tracker on or off, left of the version; on the page itself, so there without a way too. Drawn: a way is
    -- handed over at once)
    local track = look.flat_button(page, 76, 18, L.SK_TRACKER)
    track:SetPoint('BOTTOMRIGHT', -PAD - 70, 5)
    track.on = fill(track, 1, .82, 0, .22)
    track.on:SetAllPoints()
    track:SetScript('OnClick', function()
        nt.tracker_toggle()
        page.tracked = nil
        ns.draw()
    end)
    page.track = track
    page.first = 0
    frame.skill = page
end

-- What the sales do for a step (an enchantment leaves no piece to sell; one that sells
-- without a price to count has too little data, as one without sales figures). What they bring back stands in the
-- pair above the sentences: only that the point is the cheapest, then
local function sales_words(step)
    local one = step.one
    if step.cost <= 0 then
        return L.SK_S_FREE
    elseif not one.item then
        return L.SK_S_ENCHANT
    elseif step.limited then
        return format(L.SK_S_LIMIT, floor(one.sold))
    elseif one.sale then
        return L.SK_S_CHEAPEST
    end
    return (one.sold == nil or one.craft.sells) and not one.bound and L.SK_S_FEW or L.SK_S_VENDOR
end

-- The sentences of a step, given the other recipes for its points (ns.skill_others): what the sales do for it (not
-- said to be the cheapest where another is on paper, or the player chose); what speaks against its sale, in the
-- main addon's words for a deal's doubts, the two that took most. A risky one: that it costs least all the same
-- (where the way was chosen without its sale), the safer one. Else the one cheaper on paper alone. Where not all of
-- it has room (fits: whether words have), what matters most stays: the other recipe's sentence, then the doubts
-- (one of them where two are too long), then the rest
local function sentence(step, others, fits)
    local risky, sales, doubt, one_doubt, still, other = step.verdict == 'skip', nil, nil, nil, nil, nil
    local left = not step.own and others.left or nil
    if not risky then
        local words = sales_words(step)
        if (step.own or left) and words:sub(1, #L.SK_S_CHEAPEST) == L.SK_S_CHEAPEST then
            words = words:sub(#L.SK_S_CHEAPEST + 2)
        end
        sales = words ~= '' and words or nil
    end
    if step.risks and step.verdict ~= 'good' and #step.risks > 0 then
        local doubts = {}
        for i = 1, min(#step.risks, dash.MOST_RISKS) do
            doubts[i] = nt.L[dash.RISK_WORDS[step.risks[i]]]
        end
        doubt, one_doubt = format(L.SK_S_DOUBTS, concat(doubts, ', ')), format(L.SK_S_DOUBTS, doubts[1])
    end
    if risky then
        still = not step.own and step.one.weight == 0 and L.SK_S_STILL or nil
        local safer = others.safer
        if safer then
            other = safer.saves > -1 and format(L.SK_S_SAFER_CHEAPER, safer.one.recipe.name) or format(L.SK_S_SAFER, safer.one.recipe.name, nt.money(-safer.saves))
        end
    elseif left then
        other = format(L.SK_S_PAPER, left.one.recipe.name)
    end
    -- (in the order they are read; added in the order they matter, each only while all has room)
    local kept = {}
    local function said()
        local out = {}
        for i = 1, 4 do
            out[#out + 1] = kept[i]
        end
        return concat(out, ' ')
    end
    for _, part in ipairs({{4, other}, {2, doubt, one_doubt}, {1, sales}, {3, still}}) do
        local at, before = part[1], said()
        kept[at] = part[2]
        if before ~= '' and part[2] and not fits(said()) then
            kept[at] = part[3]
            if part[3] and not fits(said()) then
                kept[at] = nil
            end
        end
    end
    return said()
end

-- what must be learned first, '' for nothing. A trainer the character's side has visited
-- is named, with his place (Trainer.lua, ns.trainer_words), and as many more places as the whole sentence has
-- room for (fits)
local function learn_text(step, fits)
    local learn = step.learn
    local function sentence_of(who)
        return format(L.SK_LEARN_WHO, nt.money(learn.cost), who)
    end
    local who = learn and ns.trainer_words(learn.trained, function(words)
        return fits(sentence_of(words))
    end)
    if who then
        return sentence_of(who)
    end
    return learn and format(L[LEARN[learn.how]], nt.money(learn.cost)) or ''
end

-- The advice of a step as a sentence, '' for none; what the auction house may bring over the vendor in a second one
local function advice_text(advice)
    if not advice then
        return ''
    end
    local kind, units, hours, part = advice.kind, advice.units, advice.hours, (advice.rest or 0) > 0
    local price = advice.price and nt.money(advice.price)
    local words
    if kind == 'vendor' then
        words = L.SK_A_VENDOR
    elseif kind == 'try' then
        words = part and format(L.SK_A_TRY_PART, units, hours, price) or format(L.SK_A_TRY, hours, price)
    elseif hours then
        words = part and format(L.SK_A_PART, units, hours, price) or format(L.SK_A_LIST, hours, price)
    else
        words = part and format(L.SK_A_PART_PRICE, units, price) or format(L.SK_A_LIST_PRICE, price)
    end
    local chance = advice.chance
    return words .. (chance and ' ' .. format(L.SK_A_CHANCE, dash.signed(chance.gain), dash.VERDICT_COLOR[chance.verdict] .. chance.trust .. '|r') or '')
end

-- the step chosen, the at-th of the way (the first: the next one), as far as the bags do not move it
local function draw_step(side, plan, at)
    local step, later = plan.steps[at], at > 1
    local one = step.one
    local low, high = plan.low, plan.high
    if later then
        -- (worked out as it is chosen first, kept with the way)
        step.spread = step.spread or {ns.skill_spread(step, plan.level)}
        low, high = step.spread[1], step.spread[2]
    end
    side.heads.words:SetText((later and format(L.SK_STEP, at, #plan.steps) or L.SK_NEXT) .. (step.own and GRAY .. ', ' .. L.SK_CHOSEN .. '|r' or ''))
    -- (worked out as it is chosen first, kept with the way; false: none)
    if step.advice == nil then
        step.advice = ns.skill_advice(step) or false
    end
    local advice = advice_text(step.advice)
    local lines = advice == '' and 0 or side.advice_fits(advice) and 1 or ADVICE_LINES
    side.advice:SetText(advice)
    place_left(side, ns.draw_point_bar(side.bar, one.recipe, later and step.from or plan.level, later or nil), lines)
    ns.draw_page_item(side, one.recipe, one.item)
    side.make:SetText(low and format(L.SK_MAKE_MOSTLY, step.makings, low, high, step.from, step.to) or format(L.SK_MAKE, step.makings, step.from, step.to))
    -- (what the step costs, the figure of its row in the way; where a point of it is not sure, the two costs it
    -- mostly lies between, from the fewest to the most makings it mostly takes: ns.skill_cost_range, so the step's
    -- own cost always lies within. A step that gains reads the same way)
    local cost = cost_text(step.cost)
    local least, most
    if low then
        least, most = ns.skill_cost_range(step, low, high)
    end
    side.step_cost.value:SetText(low and format(L.SK_COST_MOSTLY, cost, cost_text(least), cost_text(most)) or cost)
    local sells = (step.sold or 0) > 0
    side.proceeds.value:SetText(sells and format(L.SK_BACK, nt.money(step.returned), nt.sold_text(one.sold)) or nt.money(step.returned))
    side.trust.value:SetText(step.trust and dash.trust_text(step) or GRAY .. L.SK_NO_SALE .. '|r')
    -- (worked out as it is chosen first, kept with the way)
    if not step.others then
        step.others = ns.skill_others(plan, at)
        for _, other in ipairs(step.others) do
            other.color = ns.title_color(other.one.recipe)
        end
    end
    side.words:SetText(sentence(step, step.others, lines < ADVICE_LINES and side.words_fits or side.words_fit_less))
    side.button.recipe = one.recipe.id
end

-- The button that crafts n makings of a recipe ("Earn"'s too), as many of the step's as the bags allow; off
-- without any or before its recipe is learned; Stop while any craft runs (Detail.lua); none for one ours does not
-- make (unmade; an enchantment: "Craft" says where it is made) but to stop
function ns.draw_page_create(button, id, n, unmade)
    local runs = ns.stop_button(button)
    button:SetShown(runs or not unmade)
    if runs then
        return
    end
    button.recipe, button.amount, button.off = id, n, n < 1 or nil
    button.label:SetFontObject(button.off and 'GameFontDisableSmall' or 'GameFontHighlightSmall')
    button.label:SetText(button.off and L.CREATE or format(L.SK_CREATE, n))
end

-- What the bags and the bank move: the shopping, what is to be spent, and how often the bags make it (as
-- "Create all" has it: List.lua, ns.makeable; a later step is not made yet). Returns whether the game still owes
-- what the recipe needs
function ns.draw_skill_stock(side, steps, at)
    local step, count = steps[at], ns.skill_counter(steps, at, ns.counter())
    local recipe = step.one.recipe
    local materials = recipe.learned and ns.materials(recipe.id) or {}
    side.can = at == 1 and ns.makeable(materials, count) or 0
    -- (a learned one our buttons do not make, List.lua, ns.materials)
    side.unmade = recipe.learned and not materials.plain and not materials.unknown or nil
    local shopping = ns.skill_shopping(step, count)
    side.spend.value:SetText(nt.money(shopping.spend))
    side.own.value:SetText(nt.money(shopping.own))
    ns.draw_shopping(side, shopping)
    return materials.unknown
end

-- a row's cells moved where a step's stand or, set in, an alternative's
local function set_in(row, nested)
    if row.nested == nested then
        return
    end
    row.nested = nested
    local by = nested and SET_IN or 0
    row.nest:SetShown(nested)
    -- (as wide as a step's: the name is set in as far, and "am besten" was cut short in less)
    row.range:SetPoint('LEFT', row.at.range + by, 0)
    row.icon:SetPoint('LEFT', row.at.name + by, 0)
    row.name:SetPoint('LEFT', row.at.name + by + ICON + 4, 0)
    row.name:SetWidth(CELLS[2][2] - by - ICON - 4)
end

-- the way's rows, from the first one shown (a scroll step draws them alone): the steps, those of the chosen one's
-- alternatives under it. The cost of both is of the same points, so that they can be held against each other: the
-- materials less what comes back, learning it where it is still to be paid
local function draw_way(page)
    local side, steps, lines = page.right, page.plan.steps, {}
    for i, step in ipairs(steps) do
        lines[#lines + 1] = step
        for _, other in ipairs(i == page.at and step.others or {}) do
            lines[#lines + 1] = other
        end
    end
    page.first = max(0, min(page.first, #lines - #side.rows))
    ns.draw_mark(side, #lines, page.first)
    local chosen = steps[page.at]
    for i, row in ipairs(side.rows) do
        local line = lines[page.first + i]
        local other = line and line.per and line or nil
        row.recipe, row.from, row.other = line and line.one.recipe.id or nil, line and line.from or nil, other
        row.chosen:SetShown(line ~= nil and line == chosen)
        ns.hover_item(row, line and line.one.item)
        if line then
            set_in(row, other ~= nil)
            row.icon:SetTexture(line.one.recipe.icon or QUESTION_MARK)
            row.name:SetText(line.color .. line.one.recipe.name .. '|r')
            row.makings:SetText(line.makings .. ' \195\151')
            row.trust:SetText(line.trust and dash.VERDICT_COLOR[line.verdict] .. line.trust .. '|r' or L.SK_N_NO_SALE)
        end
        if other then
            -- (what the way itself would take, under a step the player chose: named as that before all else, and
            -- the steps it would go on with for these points)
            row.range:SetText(other.best == 'next' and L.SK_THEN or other.best and L.SK_BEST or other.to < chosen.to and format(L.SK_ALSO_TO, other.to)
                or other.verdict == 'skip' and L.SK_ALSO_RISKY or L.SK_ALSO)
            row.cost:SetText(cost_text(other.total))
        elseif line then
            row.range:SetText(line.from .. ' \226\128\147 ' .. line.to)
            row.cost:SetText(cost_text(line.cost))
        end
        row:SetShown(line ~= nil)
    end
end

-- another step chosen, its alternatives open and the former's closed: the rows stay where they are as far as they
-- can, and the step is in view with its own
local function in_view(page, steps, before)
    local open = steps[page.at].others and #steps[page.at].others or 0
    if before and before < page.at and steps[before] and steps[before].others then
        page.first = page.first - #steps[before].others
    end
    page.first = max(min(page.first, page.at - 1), page.at + open - #page.right.rows)
end

-- (the wheel over the page: Frame.lua)
function ns.skill_scroll(frame, delta)
    local page = frame.skill
    if page.plan and not page.plan.state then
        page.first = page.first - delta * 3
        draw_way(page)
    end
end

-- how many recipes not learned are not counted, and that a trainer would name more
local function left_out(plan)
    return plan.left_out > 0 and (plan.left_out == 1 and L.SK_LEFT_OUT_ONE or format(L.SK_LEFT_OUT, plan.left_out)) .. (plan.visit and ' ' .. L.SK_VISIT or '') or nil
end

local MESSAGES = {max = 'SK_MAX', no_data = 'SK_NO_DATA', none = 'SK_NONE', gap = 'SK_GAP'}

-- another way than the one drawn: all of the page but what the bags move. moved: the open step is brought into view
local function draw_plan(page, plan, moved)
    local shown = not plan.state
    page.left:SetShown(shown)
    page.right:SetShown(shown)
    page.message:SetShown(not shown)
    if not shown then
        local words = MESSAGES[plan.state]
        page.message:SetText(words and concat({format(L[words], plan.gap or 0), (plan.state == 'none' or plan.state == 'gap') and left_out(plan) or nil}, '\n\n') or '')
        return
    end
    local side = page.right
    -- (the colors of those not learned, which else only the list of "Learn" sets: Groups.lua)
    ns.shade_unlearned((ns.recipes()))
    for _, step in ipairs(plan.steps) do
        step.color = ns.title_color(step.one.recipe)
    end
    draw_step(page.left, plan, page.at)
    side.heads.words:SetText(format(L.SK_PATH, plan.reach))
    side.total:SetText(format(L.SK_TOTAL, plan.reach))
    side.sum:SetText(cost_text(plan.total))
    -- (the gap first, where there is one)
    local notes = {}
    notes[1] = plan.gap and format(L.SK_GAP, plan.gap) or nil
    notes[#notes + 1] = left_out(plan)
    side.note:SetText(concat(notes, '\n'))
    if moved then
        in_view(page, plan.steps)
    end
    draw_way(page)
end

-- which step of the way is shown at the left: the one clicked while the way has it (the same recipe at the skill it
-- began at), else the first, and the click is forgotten (not while there is no way yet)
local function step_at(plan)
    local pick = state.skill_pick
    if not pick or plan.state then
        return 1
    end
    for i, step in ipairs(plan.steps) do
        if step.one.recipe.id == pick.recipe and step.from <= pick.from and pick.from < step.to then
            return i
        end
    end
    state.skill_pick = nil
    return 1
end

-- The way as NyoTrades' tracker keeps it (NyoTrades\Tracker.lua says its shape), each step with the sentence of
-- what must be learned first as it stands at the left
local function tracked(plan, fits)
    local steps = {}
    for i, step in ipairs(plan.steps) do
        local one, parts = step.one, {}
        for n, material in ipairs(one.materials) do
            parts[n] = material[1] .. ':' .. material[2]
        end
        steps[i] = {recipe = one.recipe.id, name = one.recipe.name, item = one.item, from = step.from, to = step.to, yellow = one.yellow, grey = one.grey,
            ups = one.ups, parts = concat(parts, ','), learn = step.learn and learn_text(step, fits) or nil}
    end
    return {line = ns.open_line(), name = ns.profession().name or '', made = nt.now(), level = plan.level, now = plan.steps[1].one.now, steps = steps}
end

-- In the player's click on the tracker: this page of the profession of a skill line. The window open: turned to it;
-- else the profession opened as a tab of ours opens it, and the window comes up on this page (Frame.lua). In combat
-- the game's window, which ours stands in for, may not be shown from here: nothing then
function nt.tracker_open(line)
    if ns.frame and ns.frame:IsShown() then
        ns.rubric_set('skill')
        ns.open_profession(line)
        -- (another profession: drawn as it opens)
        if ns.open_line() == line then
            ns.draw()
        end
    elseif not ns.in_combat() then
        state.open_on, state.skill_pick = {'skill', GetTime()}, nil
        ns.open_profession(line)
    else
        -- (said by the tracker: Tracker.lua)
        return false
    end
end

-- The page drawn: the way worked out where something moved, the left side where another step is chosen, its
-- material where the bags moved
function ns.draw_skill(frame)
    local page, plan = frame.skill, ns.skill_plan()
    local at = step_at(plan)
    local before = page.at
    page.at = at
    if page.plan == plan and before ~= at and not plan.state then
        page.stock = nil
        draw_step(page.left, plan, at)
        in_view(page, plan.steps, before)
        draw_way(page)
    elseif page.plan ~= plan then
        -- (another profession's way is read from its top; the same one's stays where it is scrolled to)
        if page.of ~= ns.profession_kept() then
            page.of, page.first = ns.profession_kept(), 0
        end
        page.plan, page.stock = plan, nil
        draw_plan(page, plan, before ~= at or page.taken)
        page.taken = nil
    end
    local stock = ns.skill_stamp() .. ':' .. tostring(nt.bank_version and nt.bank_version())
    if not plan.state and page.stock ~= stock then
        -- (materials the game has not given yet: asked again at the next drawing)
        page.stock = not ns.draw_skill_stock(page.left, plan.steps, at) and stock or nil
    end
    if not plan.state then
        -- (each time: which trainer is named first goes by the zone the character is in)
        local step = plan.steps[at]
        page.left.learn:SetText(learn_text(step, page.left.learn_fits))
        ns.draw_page_create(page.left.create, step.one.recipe.id, min(step.makings, page.left.can), page.left.unmade)
    end
    local _, made_at = nt.price_from({})
    page.age:SetText(made_at and format(nt.L.MORE_DATA, made_at) or '')
    -- (the tracker: each other way handed over once, while it is on)
    local on = nt.tracker_on()
    page.track.on:SetShown(on)
    if on and not plan.state and page.tracked ~= plan then
        page.tracked = plan
        nt.tracker_set(tracked(plan, page.left.learn_fits))
    end
end
