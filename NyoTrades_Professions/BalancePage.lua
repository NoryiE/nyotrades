-- "Balance", the page of a profession that takes the room of the three columns (Frame.lua; state.rubric, the row
-- in the head: Extras.lua), drawn from what Balance.lua sums up, built of the parts "Skill up" has (SkillPage.lua):
--   left      the period (a button, the next one a click), what was made, sold, brought and cost in it, the
--             recipes that brought and lost most, whose figures these are (what is unsold: of all
--             ever made, whatever the period); under it what a skill point cost this character
--   right     the recipes, a row each, by profit; a click shows it in "Craft"; scrolled by rows
-- Drawn anew only with other figures. No text of ours is put in a tooltip: hovered, an item shows the game's own.
local _, ns = ...
-- (WoW Forever's window alone: on another game this file leaves at once, should a client load it despite
-- its .toc line; Retail\Probe.lua counts such loads)
if not (ns.nt and ns.nt.game and ns.nt.game.id == 'forever') then
    ns.forever_loaded = (ns.forever_loaded or 0) + 1
    return
end
local nt = ns.nt
local L = ns.L

local ipairs, format, min, max, floor, concat = ipairs, format, min, max, floor, table.concat

local look, dash = nt.window_look, nt.window_dash
local text = dash.text
local PAD, GRAY = dash.PAD, dash.GRAY

-- the two sides, as "Skill up" has them
local LEFT_WIDTH, RIGHT, RIGHT_WIDTH, HEADS = 480, 504, 644, 44
-- the left side's tops: the button, the figures (a line each LINE), the sentences, the grey lines, the skill's cost
local BUTTON_TOP, FIGURES_TOP, LINE, WORDS_TOP, ALL_TOP, OTHERS_TOP, SKILL_TOP = 72, 104, 16, 226, 302, 318, 350
local WORDS_LINES = 5
local ROWS_TOP, ROW_TALL, ROWS = 70, 24, 18
-- (as wide as the German headings and a gold figure of three places need)
local CELLS = {{'name', 150}, {'units', 78, 'RIGHT'}, {'sold', 56, 'RIGHT'}, {'got', 84, 'RIGHT'}, {'profit', 90, 'RIGHT'}, {'note', 134}}
local FIGURES = {{'made', 'BA_MADE'}, {'sold', 'BA_SOLD'}, {'got', 'BA_GOT'}, {'cost', 'BA_MATERIAL'}, {'profit', 'EA_PROFIT'}, {'left', 'BA_LEFT'}, {'worth', 'BA_WORTH'}}
local SKILL = {{'points', 'BA_POINTS'}, {'paid', 'BA_PAID'}, {'usual', 'BA_USUAL'}, {'back', 'BA_BACK'}}

local function row_click(self)
    ns.to_recipe(self.recipe)
end

local function small(side, top, font)
    local words = text(side, font)
    words:SetPoint('TOPLEFT', PAD + 2, -top)
    words:SetWidth(LEFT_WIDTH - 4)
    words:SetWordWrap(true)
    return words
end

local function build_left(page)
    ns.page_heading(page, PAD, HEADS, LEFT_WIDTH, L.BA_HEAD)
    local side = CreateFrame('Frame', nil, page)
    side:SetAllPoints()
    side.period = look.flat_button(side, 200, 20, '')
    side.period:SetPoint('TOPLEFT', PAD, -BUTTON_TOP)
    side.period:SetScript('OnClick', function()
        ns.balance_next()
        page.first = 0
        ns.draw()
    end)
    for i, one in ipairs(FIGURES) do
        side[one[1]] = ns.page_pair(side, FIGURES_TOP + (i - 1) * LINE, L[one[2]])
    end
    side.words = small(side, WORDS_TOP, 'GameFontHighlightSmall')
    side.words:SetMaxLines(WORDS_LINES)
    side.all = small(side, ALL_TOP, 'GameFontDisableSmall')
    side.all:SetText(L.BA_ALL)
    side.others = small(side, OTHERS_TOP, 'GameFontDisableSmall')
    side.skill_head = ns.page_heading(side, PAD, SKILL_TOP, LEFT_WIDTH, L.BA_SKILL)
    for i, one in ipairs(SKILL) do
        side[one[1]] = ns.page_pair(side, SKILL_TOP + 26 + (i - 1) * LINE, L[one[2]])
    end
    side.skill_words = small(side, SKILL_TOP + 26 + #SKILL * LINE + 6, 'GameFontHighlightSmall')
    side.few = small(side, SKILL_TOP + 26, 'GameFontDisable')
    side.few:SetText(L.EA_G_FEW)
    page.left = side
end

-- a row's cells, or the heading's
local function cells_of(row, font)
    local x = 4
    for _, cell in ipairs(CELLS) do
        local words = text(row, font or cell[1] == 'note' and 'GameFontDisableSmall' or nil, cell[3])
        words:SetWidth(cell[2])
        words:SetPoint('LEFT', x, 0)
        row[cell[1]], x = words, x + cell[2] + 8
    end
end

local function build_right(page)
    local side = CreateFrame('Frame', nil, page)
    side:SetAllPoints()
    side.heads = ns.page_heading(side, RIGHT, HEADS, RIGHT_WIDTH, '')
    cells_of(side.heads, 'GameFontDisable')
    side.heads.units:SetText(L.BA_MADE)
    side.heads.sold:SetText(L.BA_SOLD)
    side.heads.got:SetText(L.BA_GOT)
    side.heads.profit:SetText(L.EA_PROFIT)
    -- (as the list's: what the mark asks for, Extras.lua, ns.build_mark)
    side.body, side.rows = side, {}
    for i = 1, ROWS do
        local row = CreateFrame('Button', nil, side)
        row:SetHeight(ROW_TALL)
        row:SetWidth(RIGHT_WIDTH)
        row:SetPoint('TOPLEFT', RIGHT, -(ROWS_TOP + (i - 1) * ROW_TALL))
        look.row_ground(row, i)
        row.chosen:Hide()
        cells_of(row)
        ns.item_hover(row, 'line')
        row:SetScript('OnClick', row_click)
        side.rows[i] = row
    end
    ns.build_mark(side, ROWS_TOP, RIGHT + RIGHT_WIDTH - PAD, ROW_TALL)
    side.empty = text(side, 'GameFontHighlight')
    side.empty:SetPoint('TOPLEFT', RIGHT + 4, -(ROWS_TOP + 4))
    side.empty:SetWidth(RIGHT_WIDTH - 8)
    side.empty:SetWordWrap(true)
    side.empty:SetText(L.BA_EMPTY)
    page.right = side
end

-- the page, built with the window (Frame.lua), hidden till its tab is chosen
function ns.build_balance(frame)
    local page = CreateFrame('Frame', nil, frame)
    page:SetAllPoints()
    page:Hide()
    page.first = 0
    build_left(page)
    build_right(page)
    frame.balance = page
end

-- the list's rows, from the first one shown (a scroll step draws them alone)
local function draw_rows(page)
    local side, rows = page.right, page.book.rows
    page.first = max(0, min(page.first, #rows - #side.rows))
    ns.draw_mark(side, #rows, page.first)
    for i, row in ipairs(side.rows) do
        local one = rows[page.first + i]
        row.recipe = one and one.recipe.id or nil
        ns.hover_item(row, one and one.item)
        if one then
            row.name:SetText(ns.title_color(one.recipe) .. one.recipe.name .. '|r')
            row.units:SetText(one.units > 0 and one.units or '')
            row.sold:SetText(one.sold > 0 and one.sold or '')
            row.got:SetText(one.sold > 0 and nt.money(one.got) or '')
            row.profit:SetText((one.sold > 0 or one.lost > 0) and dash.signed(one.profit) or '')
            row.note:SetText(one.note or '')
        end
        row:SetShown(one ~= nil)
    end
end

-- (the wheel over the page: Frame.lua)
function ns.balance_scroll(frame, delta)
    local page = frame.balance
    if page.book then
        page.first = page.first - delta * 3
        draw_rows(page)
    end
end

local function draw_left(page, book)
    local side, sum, skill = page.left, book.sum, book.skill
    local days = ns.balance_days()
    side.period.label:SetText(days and format(nt.L.PERIOD_DAYS, days) or nt.L.PERIOD_ALL)
    side.made.value:SetText(sum.units)
    side.sold.value:SetText(sum.sold)
    side.got.value:SetText(nt.money(sum.got))
    side.cost.value:SetText(nt.money(sum.cost))
    side.profit.value:SetText(sum.profit == 0 and nt.money(0) or dash.signed(sum.profit))
    side.left.value:SetText(sum.left .. (sum.left > 0 and ' (' .. nt.money(floor(sum.left_cost + .5)) .. ')' or ''))
    -- (only where some of what sold was made of materials without a cost)
    side.worth.label:SetShown(sum.bare > 0)
    side.worth.value:SetShown(sum.bare > 0)
    side.worth.value:SetText(sum.worth and nt.money(floor(sum.worth + .5)) or GRAY .. L.EA_UNKNOWN .. '|r')
    side.words:SetText(concat(ns.balance_said(book), ' '))
    side.others:SetText(book.others > 0 and format(L.BA_OTHERS, book.others) or '')
    side.few:SetShown(skill == nil)
    side.skill_words:SetShown(skill ~= nil)
    for _, one in ipairs(SKILL) do
        side[one[1]].label:SetShown(skill ~= nil)
        side[one[1]].value:SetShown(skill ~= nil)
    end
    if skill then
        side.points.value:SetText(format('%d (%d - %d)', skill.points, skill.from, skill.to))
        side.paid.value:SetText(nt.money(skill.paid))
        side.usual.value:SetText(skill.usual and nt.money(skill.usual) or GRAY .. L.EA_UNKNOWN .. '|r')
        side.back.value:SetText(nt.money(skill.back))
        side.skill_words:SetText(ns.balance_skill_said(skill))
    end
end

-- The page drawn: only where the figures are others than those drawn
function ns.draw_balance(frame)
    local page, book = frame.balance, ns.balance_book()
    -- (another profession's list is read from its top; the same one's stays where it is scrolled to)
    if page.of ~= ns.profession_kept() then
        page.of, page.first = ns.profession_kept(), 0
    end
    if page.book ~= book then
        page.book = book
        page.right.empty:SetShown(#book.rows == 0)
        draw_rows(page)
        draw_left(page, book)
    end
end
