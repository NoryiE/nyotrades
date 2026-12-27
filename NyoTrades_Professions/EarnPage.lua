-- "Earn", the page of a profession that takes the room of the three columns (Frame.lua; state.rubric, the row in
-- the head: Extras.lua), drawn from what Earn.lua works out, built of the parts "Skill up" has (SkillPage.lua):
--   left      one recipe: the one suggested, or the one clicked at the right ("Selection", state.earn_pick): how
--             many to make, what the materials cost, what the sale brings, the profit, what is really to be spent,
--             the trust that they sell (the deals' word and color for it), at most MOST_SENTENCES sentences (how much sells a day or how long the offer lasts, the
--             gold missing, what the player's own sales of it brought, what making the materials oneself adds),
--             "Show recipe" and "Create (n)", the shopping. Without a suggestion one sentence that says so
--   right     the recipes in their groups: how many, what sells a day, the profit of a
--             piece and of all, a note; scrolled by rows
--   instead   one sentence where there is nothing to list
-- Drawn anew only with other figures or another recipe; the gold and "Create (n)" each time. No text of ours is
-- put in a tooltip: hovered, an item shows the game's own.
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

local ipairs, format, min, max, concat = ipairs, format, min, max, table.concat

local look, dash = nt.window_look, nt.window_dash
local text = dash.text
local PAD, RED, HEADING = dash.PAD, dash.RED, dash.HEADING

-- the two sides, as "Skill up" has them
local LEFT_WIDTH, RIGHT, RIGHT_WIDTH, HEADS = 480, 504, 644, 44
-- the left side's tops: the figures (a line each LINE), the sentences, the buttons, the shopping, its foot
local FIGURES_TOP, LINE, WORDS_TOP, BUTTONS_TOP, SHOP_TOP, FOOT_TOP = 130, 14, 204, 288, 318, 516
local WORDS_LINES, SHOP_ROWS, MOST_SENTENCES = 6, 7, 3
local ROWS_TOP, ROW_TALL, ROWS = 70, 24, 18
-- (the two profits as wide as their German headings need; a group's head runs on over the empty cells: HEAD_WIDTH)
local CELLS = {{'name', 172}, {'count', 44, 'RIGHT'}, {'sold', 46, 'RIGHT'}, {'piece', 104, 'RIGHT'}, {'total', 102, 'RIGHT'}, {'note', 124}}
local HEAD_WIDTH = 300
local MESSAGES = {no_data = 'EA_NO_DATA', empty = 'EA_EMPTY'}

local function row_click(self)
    if self.recipe then
        state.earn_pick = self.recipe
        ns.draw()
    end
end

local function build_left(page)
    page.head = ns.page_heading(page, PAD, HEADS, LEFT_WIDTH, L.EA_SUGGESTION)
    page.none = text(page, 'GameFontHighlight')
    page.none:SetPoint('TOPLEFT', PAD + 2, -74)
    page.none:SetWidth(LEFT_WIDTH - 4)
    page.none:SetWordWrap(true)
    page.none:SetText(L.EA_S_NOTHING)
    local side = CreateFrame('Frame', nil, page)
    side:SetAllPoints()
    ns.build_page_item(side)
    side.make = text(side, 'GameFontHighlight')
    side.make:SetPoint('TOPLEFT', PAD + 2, -112)
    side.make:SetWidth(LEFT_WIDTH - 4)
    for i, one in ipairs({{'material', 'EA_MATERIAL'}, {'brings', 'EA_BRINGS'}, {'profit', 'EA_PROFIT'}, {'spend', 'SK_SPEND'}}) do
        side[one[1]] = ns.page_pair(side, FIGURES_TOP + (i - 1) * LINE, L[one[2]])
    end
    side.trust = ns.page_pair(side, FIGURES_TOP + 4 * LINE, nt.L.COL_TRUST)
    side.words = text(side, 'GameFontHighlightSmall')
    side.words:SetPoint('TOPLEFT', PAD + 2, -WORDS_TOP)
    side.words:SetWidth(LEFT_WIDTH - 4)
    side.words:SetWordWrap(true)
    side.words:SetMaxLines(WORDS_LINES)
    ns.build_page_buttons(side, BUTTONS_TOP)
    -- (a craft begun picks its recipe: what is made counts as stock, and the suggestion may be another meanwhile)
    side.create:SetScript('OnClick', function(self)
        if not self.stop and not self.off and self.recipe then
            state.earn_pick = self.recipe
        end
        ns.craft_click(self, self.recipe, self.amount)
    end)
    ns.build_shopping(side, SHOP_TOP, L.EA_SHOPPING, SHOP_ROWS)
    side.own = ns.page_pair(side, FOOT_TOP, L.SK_OWN)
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
    side.heads.count:SetText(L.EA_COUNT)
    side.heads.sold:SetText(L.EA_SOLD)
    side.heads.piece:SetText(L.EA_PIECE)
    side.heads.total:SetText(L.EA_TOTAL)
    -- (as the list's: what the mark asks for, Extras.lua, ns.build_mark)
    side.body, side.rows = side, {}
    for i = 1, ROWS do
        local row = CreateFrame('Button', nil, side)
        row:SetHeight(ROW_TALL)
        row:SetWidth(RIGHT_WIDTH)
        row:SetPoint('TOPLEFT', RIGHT, -(ROWS_TOP + (i - 1) * ROW_TALL))
        look.row_ground(row, i)
        cells_of(row)
        ns.item_hover(row, 'line')
        row:SetScript('OnClick', row_click)
        side.rows[i] = row
    end
    ns.build_mark(side, ROWS_TOP, RIGHT + RIGHT_WIDTH - PAD, ROW_TALL)
    page.right = side
end

-- the page, built with the window (Frame.lua), hidden till its tab is chosen
function ns.build_earn(frame)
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
    frame.earn = page
end

-- the list's rows, from the first one shown (a scroll step draws them alone)
local function draw_rows(page)
    local side, lines = page.right, page.book.lines
    page.first = max(0, min(page.first, #lines - #side.rows))
    ns.draw_mark(side, #lines, page.first)
    for i, row in ipairs(side.rows) do
        local one = lines[page.first + i]
        local recipe = one and one.recipe
        row.recipe = recipe and recipe.id or nil
        ns.hover_item(row, recipe and one.craft.item)
        if one then
            row.name:SetWidth(recipe and CELLS[1][2] or HEAD_WIDTH)
            row.name:SetText(recipe and '   ' .. ns.title_color(recipe) .. recipe.name .. '|r' or HEADING .. one.head .. '|r')
            row.count:SetText(recipe and one.count > 0 and one.count .. ' \195\151' or '')
            row.sold:SetText(recipe and one.craft.sold and nt.sold_text(one.craft.sold) or '')
            row.piece:SetText(recipe and one.piece and dash.signed(one.piece) or '')
            row.total:SetText(recipe and one.total and dash.signed(one.total) or '')
            row.note:SetText(recipe and one.note or '')
        end
        row.chosen:SetShown(recipe ~= nil and one == page.row)
        row:SetShown(one ~= nil)
    end
end

-- (the wheel over the page: Frame.lua)
function ns.earn_scroll(frame, delta)
    local page = frame.earn
    if page.book and not page.book.state then
        page.first = page.first - delta * 3
        draw_rows(page)
    end
end

-- the recipe looked at, as far as neither the gold nor a craft running moves it
local function draw_left(page, row)
    local side, craft, judge = page.left, row.craft, row.judge
    -- (none to make: the figures of a single making, said so)
    local n = max(1, row.count)
    ns.draw_page_item(side, row.recipe, craft.item)
    side.make:SetText(row.count > 0 and format(L.EA_MAKE, n) or L.EA_ONE)
    local cost, profit = ns.earn_figures(row, n)
    side.material.label:SetText(not row.held and L.EA_MATERIAL or judge.buy_cost > 0 and L.MATERIALS or L.ADVICE_F_HELD)
    side.material.value:SetText(cost and nt.money(cost) or '')
    side.brings.value:SetText(craft.brings and nt.money(n * craft.brings) or '')
    side.profit.label:SetText(row.held and L.ADVICE_F_VS_SELL or L.EA_PROFIT)
    side.profit.value:SetText(profit and dash.signed(profit) or '')
    side.trust.label:SetShown(row.trust ~= nil)
    side.trust.value:SetShown(row.trust ~= nil)
    side.trust.value:SetText(row.trust and dash.trust_text(row) or '')
    -- (a material without a price: listed all the same, with no offer)
    local materials, priced = row.materials, true
    if not materials then
        materials = {}
        for i, reagent in ipairs(craft.reagents) do
            materials[i] = {reagent[1], reagent[2], unit = reagent.unit or 0, unsold = not reagent.cost or nil}
        end
    end
    for _, material in ipairs(materials) do
        priced = priced and not material.unsold
    end
    local shopping = ns.skill_shopping({one = {materials = materials}, makings = n}, ns.counter())
    ns.draw_shopping(side, shopping)
    side.own.value:SetText(priced and nt.money(shopping.own) or '')
    side.to_spend, side.said = shopping.spend, ns.earn_said(row)
    -- (a material to buy that nobody offers: what is to be spent is not known)
    side.open = false
    for _, material in ipairs(shopping) do
        side.open = side.open or material.buy > 0 and not material.price
    end
    side.added = row.added and (shopping.spend > 0 or side.open) and format(L.EA_S_CHAIN, nt.money(row.added)) or nil
    side.button.recipe = row.recipe.id
end

-- the sentences and what is to be spent (red where the gold is short), by the gold now: how much sells, the gold
-- missing, the player's own sales, the materials made oneself; one that MOST_SENTENCES leaves no room for whole is
-- left out (never the gold)
local function draw_words(side)
    local short = side.to_spend - (GetMoney and GetMoney() or side.to_spend)
    side.spend.value:SetText(side.open and '' or (short > 0 and RED or '') .. nt.money(side.to_spend) .. (short > 0 and '|r' or ''))
    local said, used = {}, 0
    for _, one in ipairs({side.said[1] or false, short > 0 and format(L.LE_S_SHORT, nt.money(short)) or false, side.said[2] or false, side.added or false}) do
        local more = one and ns.sentences(one)
        if one and used + more <= MOST_SENTENCES then
            said[#said + 1], used = one, used + more
        end
    end
    side.words:SetText(concat(said, ' '))
end

-- The page drawn: the figures worked out where something moved, the left side where they or the choice did
function ns.draw_earn(frame)
    local page, book = frame.earn, ns.earn_book()
    local shown = not book.state
    page.left:SetShown(shown)
    page.right:SetShown(shown)
    page.head:SetShown(shown)
    page.message:SetShown(not shown)
    local _, made_at = nt.price_from({})
    page.age:SetText(made_at and format(nt.L.MORE_DATA, made_at) or '')
    if not shown then
        page.none:Hide()
        page.book, page.row = book, nil
        page.message:SetText(MESSAGES[book.state] and L[MESSAGES[book.state]] or '')
        return
    end
    -- (another profession's list is read from its top; the same one's stays where it is scrolled to)
    if page.of ~= ns.profession_kept() then
        page.of, page.first = ns.profession_kept(), 0
    end
    local row = book.of[state.earn_pick] or book.best
    page.left:SetShown(row ~= nil)
    page.none:SetShown(row == nil)
    page.head.words:SetText((row == nil or row == book.best) and L.EA_SUGGESTION or L.EA_SELECTION)
    if page.book ~= book or page.row ~= row then
        page.book, page.row = book, row
        draw_rows(page)
        if row then
            draw_left(page, row)
        end
    end
    if row then
        draw_words(page.left)
        local materials = ns.materials(row.recipe.id)
        -- (while its cooldown runs: off)
        ns.draw_page_create(page.left.create, row.recipe.id, row.cooling and 0 or min(row.count, row.entry.can or 0), not materials.plain and not materials.unknown)
    end
end
