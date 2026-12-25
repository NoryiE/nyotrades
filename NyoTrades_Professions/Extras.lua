-- The list's parts beyond its rows' cells, built with the window (Frame.lua, ns.build) and drawn by its
-- ns.draw; what they show is worked out in Groups.lua.
--   a row     a star at its left (a favourite of the game's: a click sets or clears it, SetRecipeFavorite),
--             the skill points a making gives after the name where more than one; a group's head a
--             plus or minus at its right end, and a click on it folds or unfolds the group
--   the foot  under the list: "Makeable", "Gives skill" (on: gold; grey and without effect over the list
--             of those not learned), the slot choice (a click the next slot, a right click all slots; shown
--             where the profession makes things worn), and at its right end "Unlearned": a click swaps the
--             list for the recipes not learned (gold then), another swaps it back (Retail's foot: this alone)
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

local type, pcall, ipairs, format, tostring, tonumber, select, min, floor = type, pcall, ipairs, format, tostring, tonumber, select, math.min, math.floor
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

-- The lines of where a recipe not learned comes from (Trainer.lua, ns.source_words), built with the
-- recipe's column (Detail.lua) or the judgement's (Retail\Frame.lua): side.source, each {words (its text),
-- hover (over it: the item it names)}, at most rows rows of words each
function ns.build_source(side, rows)
    side.source = {}
    for i = 1, SOURCE_LINES do
        local words = text(side, 'GameFontHighlightSmall')
        words:SetWordWrap(true)
        words:SetMaxLines(rows)
        side.source[i] = {words = words, hover = ns.item_cover(side, words, 'line', true)}
    end
end
-- and drawn: place(words, said) puts a line's text where it belongs, under those before (said nil: no such
-- line, hidden)
function ns.draw_source(side, recipe, place)
    local lines = ns.source_words(recipe)
    for i, line in ipairs(side.source) do
        local one = lines[i]
        place(line.words, one and one.text)
        ns.hover_item(line.hover, one and one.item)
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

-- The button at the foot's right end: the recipes not learned in the list's place, and back (Groups.lua,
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
            -- (off over those not learned: its state is kept for the learned ones)
            if not state.unlearned then
                state[field], state.first_row = not state[field] or nil, 0
                ns.draw()
            end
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
    ns.build_view_button(frame)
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

-- the filters drawn (before the list: a slot the list shown does not offer is let go)
function ns.draw_filters(frame)
    local filters = frame.filters
    -- (first: it reads the recipes, and another profession than before puts the view back; List.lua)
    local choices, asked = ns.slot_choices()
    for _, field in ipairs({'makeable', 'skill'}) do
        local button, holds = filters[field], not state.unlearned
        button.on:SetShown(holds and state[field] == true)
        button.label:SetFontObject(holds and 'GameFontHighlightSmall' or 'GameFontDisableSmall')
        button:SetEnabled(holds)
    end
    ns.draw_view_button(frame)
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
