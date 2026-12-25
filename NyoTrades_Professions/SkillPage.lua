-- "Skill up", the page of a profession that takes the room of the three columns (Frame.lua; state.rubric, the
-- row in the head: Extras.lua), drawn from the way Skill.lua works out:
--   left      the next step: what to make, how often, from which skill to which, what must be learned for it
--             first, what a skill point costs and what is to be spent on it now, one sentence, "Show recipe"
--             (the recipe chosen in "Craft", or in "Learn") and "Create (n)" (its makings, as many as the bags allow, crafted
--             in the click; "Stop (n)" while any craft runs: Detail.lua, ns.craft_click); under it the
--             shopping for it: each material, what is held, how many are to be bought and what those cost,
--             and what the material held counts for and the sales bring
--   right     the way to the maximum, a row a step (a click: its recipe, as above), as many as fit, scrolled by
--             rows with the list's mark; under it what all of it costs, where nothing gives skill any more, and
--             how many recipes not learned could not be counted
--   instead   one sentence where there is no way to show
-- The left side's material moves with the bags, "Create (n)" with them and the craft running, the trainer named
-- with the zone; everything else is drawn anew only with another way. No text of ours is put in a tooltip:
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

local ipairs, tostring, format, min, max, floor, select, concat = ipairs, tostring, format, min, max, floor, select, table.concat

local look, dash = nt.window_look, nt.window_dash
local text, fill = dash.text, dash.fill
local PAD, QUESTION_MARK = dash.PAD, dash.QUESTION_MARK

-- the two sides: where each starts, its width; the headings' top (under the head's 40)
local LEFT_WIDTH, RIGHT, RIGHT_WIDTH, HEADS = 480, 504, 644, 44
-- the materials' rows and the way's: their first one's top, their height, how many
local SHOP_TOP, SHOP_TALL, SHOP_ROWS = 270, 22, 8
local WAY_TOP, WAY_TALL, WAY_ROWS = 70, 24, 16
-- a material's cells at its right, the last first: what those to be bought cost, how many they are, what is held;
-- the way's cells: the skills, the recipe, how often, the cost, the note
local SHOP_CELLS = {{'price', 100}, {'buy', 60}, {'have', 90}}
local CELLS = {{'range', 76}, {'name', 200}, {'makings', 44, 'RIGHT'}, {'cost', 96, 'RIGHT'}, {'note', 190}}
local LEARN = {trainer = {'SK_LEARN_TRAINER', 'SK_N_TRAINER'}, ah = {'SK_LEARN_AH', 'SK_N_AH'}, bags = {'SK_LEARN_BAGS', 'SK_N_BAGS'}}

-- a cost in coins; one below 0, a gain, as a gain is written
local function cost_text(copper)
    return copper < -.5 and dash.signed(-copper) or nt.money(copper)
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

local function step_click(self)
    ns.to_recipe(self.recipe)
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

-- a label at a side's left and a value at its right end
local function pair(side, top, words)
    local one = {label = text(side, 'GameFontDisable'), value = text(side, nil, 'RIGHT')}
    one.label:SetPoint('TOPLEFT', PAD + 2, -top)
    one.label:SetText(words)
    one.value:SetPoint('TOPRIGHT', side, 'TOPLEFT', PAD + LEFT_WIDTH - 4, -top)
    return one
end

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

local function build_left(page)
    local side = CreateFrame('Frame', nil, page)
    side:SetAllPoints()
    heading(side, PAD, HEADS, LEFT_WIDTH, L.SK_NEXT)
    side.icon = side:CreateTexture(nil, 'ARTWORK')
    side.icon:SetSize(36, 36)
    side.icon:SetPoint('TOPLEFT', PAD, -70)
    side.icon:SetTexCoord(.08, .92, .08, .92)
    side.title = text(side, 'GameFontNormalLarge')
    side.title:SetPoint('TOPLEFT', side.icon, 'TOPRIGHT', 8, -10)
    side.title:SetWidth(LEFT_WIDTH - 44)
    side.icon_hover = ns.item_cover(side, side.icon, 'head')
    side.title_hover = ns.item_cover(side, side.title, 'head', true)
    side.learn = text(side, 'GameFontHighlight')
    side.learn:SetPoint('TOPLEFT', PAD + 2, -110)
    side.learn:SetWidth(LEFT_WIDTH - 4)
    side.learn_fits = ns.text_fits(side, 'GameFontHighlight', LEFT_WIDTH - 4)
    side.make = text(side, 'GameFontHighlight')
    side.make:SetPoint('TOPLEFT', PAD + 2, -126)
    side.make:SetWidth(LEFT_WIDTH - 4)
    side.per_point = pair(side, 144, L.SK_PER_POINT)
    side.spend = pair(side, 158, L.SK_SPEND)
    side.words = text(side, 'GameFontHighlightSmall')
    side.words:SetPoint('TOPLEFT', PAD + 2, -176)
    side.words:SetWidth(LEFT_WIDTH - 4)
    side.words:SetWordWrap(true)
    side.words:SetMaxLines(2)
    side.button = look.flat_button(side, 140, 20, L.SK_TO_RECIPE)
    side.button:SetPoint('TOPLEFT', PAD, -210)
    side.button:SetScript('OnClick', step_click)
    side.create = look.flat_button(side, 140, 20, L.CREATE)
    side.create:SetPoint('TOPLEFT', PAD + 148, -210)
    side.create:SetScript('OnClick', function(self)
        ns.craft_click(self, self.recipe, self.amount)
    end)
    -- the shopping: its heading names the three cells, the first one the materials
    local heads = heading(side, PAD, 246, LEFT_WIDTH, L.SK_SHOPPING)
    shop_cells(heads, 'GameFontDisable')
    heads.have:SetText(L.MATERIAL_HAVE)
    heads.buy:SetText(L.SK_BUY)
    heads.price:SetText(L.SK_PRICE)
    side.shop_heads = heads
    side.lines = {}
    for i = 1, SHOP_ROWS do
        local line = CreateFrame('Button', nil, side)
        line:SetHeight(SHOP_TALL)
        line:SetWidth(LEFT_WIDTH)
        line:SetPoint('TOPLEFT', PAD, -(SHOP_TOP + (i - 1) * SHOP_TALL))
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
    side.more:SetPoint('TOPLEFT', PAD + 26, -(SHOP_TOP + SHOP_ROWS * SHOP_TALL))
    side.own = pair(side, 464, L.SK_OWN)
    side.proceeds = pair(side, 478, L.SK_PROCEEDS)
    page.left = side
end

local function build_right(page)
    local side = CreateFrame('Frame', nil, page)
    side:SetAllPoints()
    side.heads = heading(side, RIGHT, HEADS, RIGHT_WIDTH, '')
    -- (as the list's: what the mark asks for, Extras.lua, ns.build_mark)
    side.body, side.rows = side, {}
    for i = 1, WAY_ROWS do
        local row = CreateFrame('Button', nil, side)
        row:SetHeight(WAY_TALL)
        row:SetWidth(RIGHT_WIDTH)
        row:SetPoint('TOPLEFT', RIGHT, -(WAY_TOP + (i - 1) * WAY_TALL))
        look.row_ground(row, i)
        row.chosen:Hide()
        local x = 4
        for _, cell in ipairs(CELLS) do
            local words = text(row, cell[1] == 'note' and 'GameFontDisableSmall' or nil, cell[3])
            words:SetWidth(cell[2])
            words:SetPoint('LEFT', x, 0)
            row[cell[1]], x = words, x + cell[2] + 8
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
    page.first = 0
    frame.skill = page
end

-- The one sentence of a step: what the sales do for it (an enchantment leaves no piece to sell; one that sells
-- without a price to count has too little data, as one without sales figures)
local function sentence(step)
    local one = step.one
    if step.cost <= 0 then
        return L.SK_S_FREE
    elseif not one.item then
        return L.SK_S_ENCHANT
    elseif step.limited then
        return format(L.SK_S_LIMIT, floor(one.sold))
    elseif one.sale then
        return format(L.SK_S_SELLS, nt.money(step.returned))
    end
    return (one.sold == nil or one.craft.sells) and not one.bound and L.SK_S_FEW or L.SK_S_VENDOR
end

-- what must be learned first, '' for nothing; short: the way's note. A trainer the character's side has visited
-- is named, with his place (Trainer.lua, ns.trainer_words), and as many more places as the whole sentence has
-- room for (fits)
local function learn_text(step, short, fits)
    local learn = step.learn
    local function sentence_of(who)
        return format(L.SK_LEARN_WHO, nt.money(learn.cost), who)
    end
    local who = learn and not short and ns.trainer_words(learn.trained, function(words)
        return fits(sentence_of(words))
    end)
    if who then
        return sentence_of(who)
    end
    return learn and format(L[LEARN[learn.how][short and 2 or 1]], nt.money(learn.cost)) or ''
end

-- the next step, as far as the bags do not move it
local function draw_next(side, step)
    local one = step.one
    local icon = one.item and select(3, item_info(one.item))
    side.icon:SetTexture(icon or one.recipe.icon or QUESTION_MARK)
    side.title:SetText(ns.title_color(one.recipe) .. one.recipe.name .. '|r')
    ns.hover_item(side.icon_hover, one.item)
    ns.hover_item(side.title_hover, one.item)
    side.make:SetText(format(L.SK_MAKE, step.makings, step.from, step.to))
    side.per_point.value:SetText(cost_text(step.cost / step.points))
    side.proceeds.value:SetText(nt.money(step.returned))
    side.words:SetText(sentence(step))
    side.button.recipe = one.recipe.id
end

-- The button that crafts the step: as many of its makings as the bags allow; off without any or before its
-- recipe is learned; Stop while any craft runs (Detail.lua); none for a step ours does not make (an
-- enchantment: "Craft" says where it is made) but to stop
local function draw_create(side, step)
    local button = side.create
    local runs = ns.stop_button(button)
    button:SetShown(runs or not side.unmade)
    if runs then
        return
    end
    local n = min(step.makings, side.can)
    button.recipe, button.amount, button.off = step.one.recipe.id, n, n < 1 or nil
    button.label:SetFontObject(button.off and 'GameFontDisableSmall' or 'GameFontHighlightSmall')
    button.label:SetText(button.off and L.CREATE or format(L.SK_CREATE, n))
end

-- What the bags and the bank move: the shopping, what is to be spent, and how often the bags make it (as
-- "Create all" has it: List.lua, ns.makeable). Returns whether the game still owes what the recipe needs
function ns.draw_skill_stock(side, step)
    local count = ns.counter()
    local recipe = step.one.recipe
    local materials = recipe.learned and ns.materials(recipe.id) or {}
    side.can = ns.makeable(materials, count) or 0
    -- (a learned one our buttons do not make, List.lua, ns.materials)
    side.unmade = recipe.learned and not materials.plain and not materials.unknown or nil
    local shopping = ns.skill_shopping(step, count)
    side.spend.value:SetText(nt.money(shopping.spend))
    side.own.value:SetText(nt.money(shopping.own))
    for i, line in ipairs(side.lines) do
        local material = shopping[i]
        ns.hover_item(line, material and material.item)
        if material then
            local name, quality, icon = item_info(material.item)
            line.icon:SetTexture(icon or QUESTION_MARK)
            line.name:SetText(material.need .. 'x ' .. dash.colored_name(name, quality, tostring(material.item)))
            line.have:SetText(ns.have_text(material.bags, material.bank, material.need))
            line.buy:SetText(material.buy > 0 and tostring(material.buy) or '')
            line.price:SetText(material.buy > 0 and (material.price and nt.money(material.price) or L.SK_NO_OFFER) or '')
        end
        line:SetShown(material ~= nil)
    end
    side.more:SetText(#shopping > SHOP_ROWS and format(L.SK_MORE, #shopping - SHOP_ROWS) or '')
    return materials.unknown
end

-- the way's rows, from the first one shown (a scroll step draws them alone)
local function draw_way(page)
    local side, steps = page.right, page.plan.steps
    page.first = max(0, min(page.first, #steps - #side.rows))
    ns.draw_mark(side, #steps, page.first)
    for i, row in ipairs(side.rows) do
        local step = steps[page.first + i]
        row.recipe = step and step.one.recipe.id or nil
        ns.hover_item(row, step and step.one.item)
        if step then
            row.range:SetText(step.from .. ' \226\128\147 ' .. step.to)
            row.name:SetText(step.color .. step.one.recipe.name .. '|r')
            row.makings:SetText(step.makings .. ' \195\151')
            row.cost:SetText(cost_text(step.cost))
            row.note:SetText(learn_text(step, true))
        end
        row:SetShown(step ~= nil)
    end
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

-- another way than the one drawn: all of the page but what the bags move
local function draw_plan(page, plan)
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
    for _, step in ipairs(plan.steps) do
        step.color = ns.title_color(step.one.recipe)
    end
    draw_next(page.left, plan.steps[1])
    side.heads.words:SetText(format(L.SK_PATH, plan.reach))
    side.total:SetText(format(L.SK_TOTAL, plan.reach))
    side.sum:SetText(cost_text(plan.total))
    -- (the gap first, where there is one)
    local notes = {}
    notes[1] = plan.gap and format(L.SK_GAP, plan.gap) or nil
    notes[#notes + 1] = left_out(plan)
    side.note:SetText(concat(notes, '\n'))
    draw_way(page)
end

-- The page drawn: the way worked out where something moved, the left side's material where the bags did
function ns.draw_skill(frame)
    local page, plan = frame.skill, ns.skill_plan()
    if page.plan ~= plan then
        -- (another profession's way is read from its top; the same one's stays where it is scrolled to)
        if page.of ~= ns.profession_kept() then
            page.of, page.first = ns.profession_kept(), 0
        end
        page.plan, page.stock = plan, nil
        draw_plan(page, plan)
    end
    local stock = ns.skill_stamp() .. ':' .. tostring(nt.bank_version and nt.bank_version())
    if not plan.state and page.stock ~= stock then
        -- (materials the game has not given yet: asked again at the next drawing)
        page.stock = not ns.draw_skill_stock(page.left, plan.steps[1]) and stock or nil
    end
    if not plan.state then
        -- (each time: which trainer is named first goes by the zone the character is in)
        page.left.learn:SetText(learn_text(plan.steps[1], false, page.left.learn_fits))
        draw_create(page.left, plan.steps[1])
    end
    local _, made_at = nt.price_from({})
    page.age:SetText(made_at and format(nt.L.MORE_DATA, made_at) or '')
end
