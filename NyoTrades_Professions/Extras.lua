-- The list's parts beyond its rows' cells, built with the window (Frame.lua, ns.build) and drawn by its
-- ns.draw; what they show is worked out in Groups.lua.
--   a row     a star at its left (a favourite of the game's: a click sets or clears it, SetRecipeFavorite),
--             the skill points a making gives after the name where more than one; a group's head a
--             plus or minus at its right end, and a click on it folds or unfolds the group
--   the mark  right of the rows, while the list is longer than they show: how long it is, where one is
--   the pages in the head: "Craft" (the three columns), "Skill up" (SkillPage.lua), "Learn" (the three columns
--             with the recipes not learned: Learn.lua), "Earn" (EarnPage.lua), "Balance" (BalancePage.lua);
--             Forever's window alone
--   the foot  under the list: "Makeable", "Gives skill" (on: gold), the slot choice (a click the next slot, a
--             right click all slots; shown where the profession makes things worn; on "Learn" it alone).
--             Retail's foot: "Unlearned" alone, at its right end: a click swaps the
--             list for the recipes not learned (gold then), another swaps it back
--   names     a recipe's name in its difficulty's color, learned or not (ns.name_color)
--   empty     where the search and filters leave nothing, a button that clears them all
--   links     shift-click on a row: the recipe's link into the chat box open (the recipe's own where the
--             client has GetRecipeLink, else what it makes); the head's link button: the whole
--             profession (GetTradeSkillListLink). Into the open box as Book.lua's ns.link_spell puts a
--             spell's; with no box open nothing happens.
--   items     wherever the window shows one item (the recipe's columns, the market's head, Retail's
--             finds): the game's own tooltip of it while the mouse is there (ns.item_hover, ns.hover_item)
-- Everything the game is asked to do here is done in the player's own click.
local _, ns = ...
local nt = ns.nt
local L = ns.L
local state = ns.state

local type, pcall, ipairs, format, tostring, tonumber, select, min, max, floor = type, pcall, ipairs, format, tostring, tonumber, select, math.min, math.max, math.floor
local gmatch, gsub, concat = string.gmatch, string.gsub, table.concat

local look, dash = nt.window_look, nt.window_dash
local text, fill = dash.text, dash.fill
local PAD = dash.PAD

-- the star: the game's favourite icon where the client has its atlas, else the raid target star
local STAR_ATLAS, STAR_FILE = 'auctionhouse-icon-favorite', [[Interface\TargetingFrame\UI-RaidTargetingIcon_1]]
local PLUS, MINUS = [[Interface\Buttons\UI-PlusButton-Up]], [[Interface\Buttons\UI-MinusButton-Up]]
-- the link button's icon (the game's own for linking a profession)
local LINK_ICON = [[Interface\Buttons\UI-LinkProfession-Up]]
-- the foot's buttons under the list (400 wide): where each starts, its width
local FOOT_HEIGHT = 18
local FOOT = {makeable = {0, 76}, skill = {82, 92}, slot = {180, 142}, view = {328, 72}}
-- (a letter's width guessed, as NyoTrades' Professions tab does)
local LETTER_WIDTH = 6
local WHITE = '|cffffffff'
-- the most lines a source has: the game's text, the trainer's, two items with their prices, "+2 more"
local SOURCE_LINES = 7
-- the rows a trainer's line may need: what he asks (two where it wraps), who he is, that it can be learned now
local TRAINER_ROWS = 4
-- the mark beside the list: its width, the gap between the rows and it (12 are free there), its least height
local MARK_WIDTH, MARK_GAP, MARK_LEAST = 3, 4, 12

-- a function of the game's professions called under pcall; its first value, nil without it
local function call(name, ...)
    local f = ns.api(name)
    if f then
        local ok, got = pcall(f, ...)
        if ok then
            return got
        end
    end
end

-- The game's own tooltip of an item, nothing of ours in it. A line's opens to the left, over the list: at
-- the right it would lie on the column that says something of that very line.
local HOVER_ANCHOR = {line = 'ANCHOR_LEFT', head = 'ANCHOR_RIGHT'}

local function owns_tip(frame)
    return GameTooltip.IsOwned and GameTooltip:IsOwned(frame) or GameTooltip.GetOwner and GameTooltip:GetOwner() == frame or false
end
-- (hidden only where it is this frame's: another's stays)
local function hover_end(frame)
    if owns_tip(frame) then
        GameTooltip:Hide()
    end
end
local function hover_show(frame)
    local id = frame.hover_id
    local by_id = type(GameTooltip.SetItemByID) == 'function'
    if not id or not by_id and type(GameTooltip.SetHyperlink) ~= 'function' then
        return
    end
    -- (protected: a tooltip that fails is no reason to give our window up, as Retail's does on an error)
    local ok = pcall(function()
        GameTooltip:SetOwner(frame, HOVER_ANCHOR[frame.hover_kind])
        if by_id then
            GameTooltip:SetItemByID(id)
        else
            GameTooltip:SetHyperlink('item:' .. id)
        end
        GameTooltip:Show()
    end)
    if not ok then
        hover_end(frame)
    end
end
local function hover_enter(self)
    self.hover_over = true
    hover_show(self)
end
local function hover_leave(self)
    self.hover_over = nil
    hover_end(self)
end

-- A frame made to show the tooltip of the item it stands for (ns.hover_item says which). kind: 'line' or
-- 'head' (HOVER_ANCHOR). through: the frame is no button, only the mouse's motion is taken, and clicks and
-- drags reach what is under it (the window is dragged by its ground); a client that cannot let them
-- through gets no tooltip there. (The buttons given have no such scripts of their own.)
function ns.item_hover(frame, kind, through)
    frame.hover_kind = kind
    if through and not (type(frame.SetMouseMotionEnabled) == 'function' and type(frame.SetMouseClickEnabled) == 'function') then
        return frame
    end
    frame:SetScript('OnEnter', hover_enter)
    frame:SetScript('OnLeave', hover_leave)
    frame:SetScript('OnHide', hover_leave)
    if through then
        -- (after the scripts: setting those may turn the mouse on)
        frame:SetMouseMotionEnabled(true)
        frame:SetMouseClickEnabled(false)
    end
    return frame
end

-- A frame over an icon or a name, which have no mouse of their own; hidden while there is no item. Over a
-- name it is as wide as the words drawn (fitted by ns.hover_item).
function ns.item_cover(parent, over, kind, is_name)
    local cover = CreateFrame('Frame', nil, parent)
    if is_name then
        cover:SetPoint('TOPLEFT', over, 'TOPLEFT', 0, 0)
        cover:SetPoint('BOTTOMLEFT', over, 'BOTTOMLEFT', 0, 0)
        cover.words = over
    else
        cover:SetAllPoints(over)
    end
    cover.is_cover = true
    cover:Hide()
    return ns.item_hover(cover, kind, true)
end

-- The item a frame stands for now, said at every drawing after its words are set (anything but a number
-- above 0: none). A tooltip up for the item before gives way to the new one's, or goes.
function ns.hover_item(frame, id)
    id = type(id) == 'number' and id > 0 and id or nil
    local was = frame.hover_id
    frame.hover_id = id
    if frame.is_cover then
        local width = 1
        if id and frame.words then
            -- (never wider than the room the name has: a longer one is cut short)
            width = tonumber((frame.words:GetStringWidth())) or 0
            local room = tonumber((frame.words:GetWidth())) or 0
            width = room > 0 and min(width, room) or width
            if width > 0 then
                frame:SetWidth(width)
            end
        end
        frame:SetShown(id ~= nil and width > 0)
    end
    if id == was then
        return
    elseif not id then
        hover_end(frame)
    elseif frame.hover_over and (was == nil or owns_tip(frame)) then
        hover_show(frame)
    end
end

-- Whether words in a font stand in one row of a width: a function of the words, which measures them by a text
-- never shown
function ns.text_fits(side, font, width)
    local measure = text(side, font)
    measure:Hide()
    return function(words)
        measure:SetText(words)
        local wide = measure:GetStringWidth()
        return type(wide) ~= 'number' or wide <= width
    end
end

-- The lines of where a recipe not learned comes from (Trainer.lua, ns.source_words), built with the
-- recipe's column (Detail.lua) or the judgement's (Retail\Frame.lua): side.source, each {words (its text),
-- hover (over it: the item it names)}, at most rows rows of words each, a trainer's TRAINER_ROWS at least;
-- width: how wide they are (a trainer's name and places are kept to one row)
function ns.build_source(side, rows, width)
    side.source, side.source_rows = {}, rows
    side.source_fits = ns.text_fits(side, 'GameFontHighlightSmall', width)
    for i = 1, SOURCE_LINES do
        local words = text(side, 'GameFontHighlightSmall')
        words:SetWordWrap(true)
        words:SetMaxLines(rows)
        side.source[i] = {words = words, hover = ns.item_cover(side, words, 'line', true)}
    end
end
-- and drawn: place(words, said, rows) puts a line's text where it belongs, under those before (said nil: no
-- such line, hidden; rows: the most it may have)
function ns.draw_source(side, recipe, place)
    local lines = ns.source_words(recipe, side.source_fits)
    for i, line in ipairs(side.source) do
        local one = lines[i]
        local rows = one and one.trainer and max(side.source_rows, TRAINER_ROWS) or side.source_rows
        line.words:SetMaxLines(rows)
        place(line.words, one and one.text, rows)
        ns.hover_item(line.hover, one and one.item)
    end
end

-- The mark right of the list (both windows): how much of it the rows show, and where in it they are; the look
-- of NyoTrades' own (its Window\TodayTab.lua, m.thumb). A picture in the gap beside the rows, MARK_GAP from
-- them: no mouse. top, width: where the first row starts, how wide the rows are; tall: a row's height
function ns.build_mark(frame, top, width, tall)
    local mark = fill(frame.body, 1, 1, 1, .22, 'OVERLAY')
    mark:SetWidth(MARK_WIDTH)
    mark:Hide()
    mark.top, mark.left, mark.tall = top, PAD + width + MARK_GAP, tall
    frame.mark = mark
end
-- and drawn with the rows: all, the list's rows (heads too); first, how many are above those shown; skip, how
-- many of the rows at the top the list does not use (nil: none). At the
-- last row it ends exactly where the rows do, at its least height too
function ns.draw_mark(frame, all, first, skip)
    skip = skip or 0
    local mark, rows = frame.mark, #frame.rows - skip
    mark:SetShown(all > rows)
    if all > rows then
        local seen = rows * mark.tall
        local height = max(MARK_LEAST, seen * rows / all)
        mark:SetHeight(height)
        mark:SetPoint('TOPLEFT', mark.left, -(mark.top + skip * mark.tall + first / (all - rows) * (seen - height)))
    end
end

-- The row of the window's pages in its head (Forever's: Frame.lua), in the look of NyoTrades' own tabs (its
-- Window\Frame.lua): icon and name, gold with a gold line under the one shown (state.rubric). left, y: where
-- it starts from the head's left end, its middle; height: a tab's. (A page: its key, its name's text, its icon,
-- one of NyoTrades' by its name or a file)
local RUBRICS = {{'craft', 'TAB_CRAFT', 'crafts'}, {'skill', 'TAB_SKILL', 'learn'}, {'learn', 'TAB_LEARN', [[Interface\Icons\INV_Scroll_03]]},
    {'earn', 'TAB_EARN', [[Interface\Icons\INV_Misc_Coin_02]]}, {'balance', 'TAB_BALANCE', [[Interface\Icons\INV_Misc_Note_01]]}}
function ns.build_rubrics(frame, left, y, height)
    frame.rubrics = {}
    for i, one in ipairs(RUBRICS) do
        local tab = CreateFrame('Button', nil, frame)
        tab.icon = tab:CreateTexture(nil, 'ARTWORK')
        tab.icon:SetSize(16, 16)
        tab.icon:SetPoint('LEFT', 8, 0)
        tab.icon:SetTexture(dash.ICONS[one[3]] or one[3])
        tab.icon:SetTexCoord(.08, .92, .08, .92)
        tab.key, tab.name = one[1], L[one[2]]
        tab.label = text(tab, 'GameFontNormal')
        tab.label:SetPoint('LEFT', tab.icon, 'RIGHT', 6, 0)
        tab.label:SetText(tab.name)
        tab:SetSize(8 + 16 + 6 + (tonumber((tab.label:GetStringWidth())) or 60) + 8, height)
        if i > 1 then
            tab:SetPoint('LEFT', frame.rubrics[i - 1], 'RIGHT', 2, 0)
        else
            tab:SetPoint('LEFT', frame, 'TOPLEFT', left, y)
        end
        tab.under = fill(tab, 1, .82, 0, 1, 'ARTWORK')
        tab.under:SetPoint('BOTTOMLEFT', 6, 0)
        tab.under:SetPoint('BOTTOMRIGHT', -6, 0)
        tab.under:SetHeight(2)
        local hover = fill(tab, 1, 1, 1, .05, 'HIGHLIGHT')
        hover:SetAllPoints()
        tab:SetScript('OnClick', function(self)
            if state.rubric ~= self.key then
                ns.rubric_set(self.key)
                ns.draw()
            end
        end)
        frame.rubrics[i] = tab
    end
end
-- and drawn (shown: not over the overview page)
function ns.draw_rubrics(frame, shown)
    for _, tab in ipairs(frame.rubrics) do
        local on = tab.key == state.rubric
        tab.label:SetText((on and '|cffffd100' or '|cffc0c0c0') .. tab.name .. '|r')
        tab.icon:SetDesaturated(not on)
        tab.icon:SetAlpha(on and 1 or .75)
        tab.under:SetShown(on)
        tab:SetShown(shown)
    end
end

-- whether shift is held (the player's click is a link then)
function ns.shift_down()
    return IsShiftKeyDown ~= nil and IsShiftKeyDown() and true or false
end

-- A link into the chat box open (ChatFrameUtil.InsertLink, else ChatEdit_InsertLink, as ns.link_spell);
-- whether it went in. Nothing without a box open (the game's InsertLink says so).
function ns.chat_link(link)
    if type(link) ~= 'string' or link == '' then
        return false
    end
    local util = type(ChatFrameUtil) == 'table' and ChatFrameUtil or nil
    local insert = util and type(util.InsertLink) == 'function' and util.InsertLink or (type(ChatEdit_InsertLink) == 'function' and ChatEdit_InsertLink)
    if not insert then
        return false
    end
    local ok, done = pcall(insert, link)
    return ok and done and true or false
end

-- a recipe's link: its own (GetRecipeLink) where the client has it, else what it makes (GetRecipeItemLink,
-- GetRecipeOutputItemData's link); nil without any
function ns.recipe_link(id)
    local link = call('GetRecipeLink', id)
    if type(link) ~= 'string' or link == '' then
        link = call('GetRecipeItemLink', id)
    end
    if type(link) ~= 'string' or link == '' then
        local output = call('GetRecipeOutputItemData', id)
        link = type(output) == 'table' and output.hyperlink or nil
    end
    return type(link) == 'string' and link ~= '' and link or nil
end

-- (a row clicked: a head folds, a shift-click links, else the recipe is chosen)
function ns.row_click(row)
    if row.head_key then
        ns.fold_toggle(row.head_key)
        ns.draw()
    elseif row.recipe and ns.shift_down() then
        ns.chat_link(ns.recipe_link(row.recipe))
    elseif row.recipe then
        state.selected, state.amount = row.recipe, 1
        ns.draw()
    end
end

local function star_click(self)
    local _, known = ns.recipes()
    if self.recipe and ns.favourite_toggle(known[self.recipe]) then
        ns.draw()
    end
end

-- a row's star and its fold sign (Frame.lua, build_list)
function ns.build_row_extras(row)
    local star = CreateFrame('Button', nil, row)
    star:SetSize(14, 14)
    star:SetPoint('LEFT', 4, 0)
    star.icon = star:CreateTexture(nil, 'ARTWORK')
    star.icon:SetAllPoints()
    local atlas = type(C_Texture) == 'table' and type(C_Texture.GetAtlasInfo) == 'function' and select(2, pcall(C_Texture.GetAtlasInfo, STAR_ATLAS))
    if type(atlas) == 'table' and star.icon.SetAtlas then
        star.icon:SetAtlas(STAR_ATLAS)
    else
        star.icon:SetTexture(STAR_FILE)
    end
    star:SetScript('OnClick', star_click)
    row.star = star
    row.fold = row:CreateTexture(nil, 'ARTWORK')
    row.fold:SetSize(14, 14)
    row.fold:SetPoint('RIGHT', -6, 0)
end

-- a row's extras drawn: a head's fold sign, a recipe's star (none without SetRecipeFavorite, nor on one
-- not learned, as the game)
function ns.draw_row_extras(row, entry)
    row.head_key = entry and entry.head and entry.key or nil
    row.fold:SetShown(row.head_key ~= nil)
    if row.head_key then
        row.fold:SetTexture(entry.folded and PLUS or MINUS)
    end
    local recipe = entry and entry.recipe
    row.star.recipe = recipe and recipe.id or nil
    row.star:SetShown(recipe ~= nil and recipe.learned ~= false and ns.api('SetRecipeFavorite') ~= nil)
    if recipe then
        row.star.icon:SetDesaturated(not recipe.favorite)
        row.star.icon:SetAlpha(recipe.favorite and 1 or .25)
    end
end

-- the skill points a making gives, or would give once learned, after the name where more than one (in the
-- name's color, and from whichever source that is: ns.name_color)
function ns.ups_text(recipe)
    local ups
    if not recipe.learned and recipe.shade then
        ups = recipe.shade_ups
    elseif recipe.skill or recipe.would then
        ups = recipe.ups
    end
    return (ups or 1) > 1 and '  +' .. tostring(ups) or ''
end

-- A recipe's name in the color of its difficulty (NyoTrades' Professions tab's colors). fact: what a trainer
-- says of one not learned (Trainer.lua), nil without. One not learned has the color of the game's tables
-- where those decide it (.shade: Trainer.lua, ns.shade_unlearned); else the game's difficulty counts only
-- where its word means anything (.told: Groups.lua, ns.rate_unlearned), white where it gives none: grey
-- would say "trivial". Where it tells nothing at all, white too, but orange where the trainer asks a higher
-- skill than the character has. That is an inference, no word of the game's: a recipe is as a rule orange at
-- the very skill it is learned at, so one still out of reach will be when it is learned.
function ns.name_color(recipe, fact)
    local colors = dash.DIFFICULTY_COLOR or {}
    if recipe.learned then
        return colors[recipe.difficulty] or colors[3] or ''
    elseif recipe.shade then
        return colors[recipe.shade] or WHITE
    elseif recipe.told then
        return recipe.rated and colors[recipe.difficulty] or WHITE
    end
    return fact and fact.above and colors[0] or WHITE
end
-- (the recipe's column: what a trainer says looked up)
function ns.title_color(recipe)
    return ns.name_color(recipe, not recipe.learned and ns.trainer_finder()(recipe) or nil)
end

-- a toggle of the foot (FOOT's key): its words, a gold ground while on
local function foot_button(frame, key, words)
    local button = look.flat_button(frame.body, FOOT[key][2], FOOT_HEIGHT, words)
    button:SetPoint('BOTTOMLEFT', PAD + FOOT[key][1], 5)
    button.on = fill(button, 1, .82, 0, .22)
    button.on:SetAllPoints()
    button.on:Hide()
    return button
end
local function slot_tip(self)
    GameTooltip:SetOwner(self, 'ANCHOR_TOPRIGHT')
    GameTooltip:SetText(L.SLOT_TIP, 1, 1, 1, 1, true)
    GameTooltip:Show()
end

-- The words on the slot button, never cut by it: "Slot: Head", the slot's name alone where that is too
-- long, and its first letters with an ellipsis where even the name is (by LETTER_WIDTH; a letter may be
-- several bytes)
local function slot_words(name)
    local most = floor(FOOT.slot[2] / LETTER_WIDTH)
    for _, words in ipairs({format(L.SLOT, name), name}) do
        local _, letters = gsub(words, '[^\128-\191]', '')
        if letters <= most then
            return words
        end
    end
    local cut = {}
    for letter in gmatch(name, '[^\128-\191][\128-\191]*') do
        if #cut < most - 1 then
            cut[#cut + 1] = letter
        end
    end
    return (gsub(concat(cut), '%s+$', '')) .. '\226\128\166'
end

-- Retail's button at the foot's right end: the recipes not learned in the list's place, and back (Groups.lua,
-- ns.view_toggle). guard: what makes a handler a protected one (Retail\Frame.lua), nil for none
function ns.build_view_button(frame, guard)
    local button = foot_button(frame, 'view', L.U_BUTTON)
    local function click()
        ns.view_toggle()
        ns.draw()
    end
    button:SetScript('OnClick', guard and guard(click) or click)
    frame.view_button = button
end
function ns.draw_view_button(frame)
    frame.view_button.on:SetShown(state.unlearned == true)
end

-- the filters in the foot under the list (Frame.lua, build_list)
function ns.build_filters(frame)
    local filters = {}
    for _, field in ipairs({'makeable', 'skill'}) do
        local button = foot_button(frame, field, field == 'makeable' and L.FILTER_MAKEABLE or L.FILTER_SKILL)
        button:SetScript('OnClick', function()
            state[field], state.first_row = not state[field] or nil, 0
            ns.draw()
        end)
        filters[field] = button
    end
    local slot = foot_button(frame, 'slot', L.SLOT_ALL)
    slot:RegisterForClicks('LeftButtonUp', 'RightButtonUp')
    slot:SetScript('OnClick', function(_, button)
        ns.slot_step(button == 'RightButton')
        state.first_row = 0
        ns.draw()
    end)
    slot:SetScript('OnEnter', slot_tip)
    slot:SetScript('OnLeave', function()
        GameTooltip:Hide()
    end)
    filters.slot = slot
    frame.filters = filters
    -- where nothing is left: all cleared at once
    local reset = look.flat_button(frame.body, 140, 20, L.RESET_FILTERS)
    reset:SetPoint('TOPLEFT', frame.empty, 'BOTTOMLEFT', 0, -10)
    reset:SetScript('OnClick', function()
        ns.filters_reset()
        state.search, state.first_row = '', 0
        frame.search:SetText('')
        ns.draw()
    end)
    reset:Hide()
    frame.reset = reset
end

-- the filters drawn (before the list: a slot the list shown does not offer is let go). Over those not learned
-- the slot alone, at the foot's start; the other two keep their state for the learned ones
function ns.draw_filters(frame)
    local filters = frame.filters
    -- (first: it reads the recipes, and another profession than before puts the view back; List.lua)
    local choices, asked = ns.slot_choices()
    for _, field in ipairs({'makeable', 'skill'}) do
        filters[field].on:SetShown(state[field] == true)
        filters[field]:SetShown(not state.unlearned)
    end
    filters.slot:SetPoint('BOTTOMLEFT', PAD + (state.unlearned and 0 or FOOT.slot[1]), 5)
    local known = false
    for _, name in ipairs(choices) do
        known = known or name == state.slot
    end
    if not known then
        state.slot = nil
    end
    -- (over those not learned there till a click has asked whether they have any, and the game answered)
    filters.slot:SetShown(#choices > 0 or not asked)
    filters.slot.label:SetText(state.slot and slot_words(state.slot) or L.SLOT_ALL)
    filters.slot.on:SetShown(state.slot ~= nil)
end

-- the head's button that links the whole profession (Frame.lua, build_head), left of Classic
function ns.build_link_button(frame, y)
    local button = look.head_button(frame, LINK_ICON, -156, L.LINK_PROFESSION, y)
    button:SetScript('OnClick', function()
        ns.chat_link(call('GetTradeSkillListLink'))
    end)
    button:Hide()
    frame.link = button
end
