-- The recipe chosen beyond its materials, built with the window (Frame.lua, build_recipe) and drawn by its
-- draw_recipe:
--   head      the product: a shift-click on its icon links it (Extras.lua, ns.recipe_link), a click
--             shows its market again (Market.lua); "Track recipe"
--             under the name (IsRecipeTracked, SetRecipeTracked in the click; none without them)
--   lines     between the head and the materials, each only where it has something to say: the
--             description of a recipe that makes no item (an enchantment: GetRecipeDescription), the
--             tools "Needs: …" with those missing red (GetRecipeRequirements), the cooldown left in words
--             (GetRecipeCooldown; the craft buttons off meanwhile; drawn anew once a minute while shown,
--             no OnUpdate); of a recipe not learned its source (Trainer.lua, ns.source_words)
--   making    a craft of more than one, one at a time: Create turns into "Stop (n)" (whatever recipe is
--             chosen meanwhile), its click StopRecipeRepeat; Create all is off. This client has no
--             GetRecipeRepeatCount, so the makings left are counted here from the amount started, by the
--             game's events (Blizzard_ProfessionsCrafting.lua, ProfessionsCraftingPageEvents;
--             TradeSkillUIDocumentation.lua): begun at the player's UNIT_SPELLCAST_START of the recipe's
--             spell, one made at its UNIT_SPELLCAST_SUCCEEDED; stopped at UPDATE_TRADESKILL_CAST_STOPPED,
--             failed at the player's UNIT_SPELLCAST_INTERRUPTED or _FAILED of it; the profession left at
--             TRADE_SKILL_CLOSE or TRADE_SKILL_SHOW (another opened) and as our window hides; neither begun
--             nor made three seconds after the click (refused without an event): over. Listened to only
--             while one runs. The button of "Skill up" (SkillPage.lua) crafts and stops by the same.
--   the bar   the skill bar's fill animated as the game's (Blizzard_ProfessionsRankBar.xml: a FlipBook of
--             two columns, as many rows as the sheet is 34 high, two seconds, once, as the profession or
--             the skill changes); a client without that kind of animation keeps the still picture.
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

local type, pcall, ipairs, format, tostring, tonumber, min, floor, ceil, concat = type, pcall, ipairs, format, tostring, tonumber, min, floor, ceil, table.concat

local dash = nt.window_dash
local text, fill, RED = dash.text, dash.fill, dash.RED

-- a line's height, the description's lines at most, and where the lines start under the head
local LINE_HEIGHT, DESCRIPTION_LINES, LINES_TOP = 14, 3, 44
local CHECK = [[Interface\Buttons\UI-CheckBox-Check]]
-- the game's flipbook of the bar: its columns and its time (Blizzard_ProfessionsRankBar.xml)
local FLIP_COLUMNS, FLIP_SECONDS = 2, 2
local CRAFT_EVENTS = {'UNIT_SPELLCAST_START', 'UNIT_SPELLCAST_SUCCEEDED', 'UNIT_SPELLCAST_INTERRUPTED', 'UNIT_SPELLCAST_FAILED',
    'UPDATE_TRADESKILL_CAST_STOPPED', 'TRADE_SKILL_CLOSE', 'TRADE_SKILL_SHOW'}
local UNIT_EVENTS = {UNIT_SPELLCAST_START = true, UNIT_SPELLCAST_SUCCEEDED = true, UNIT_SPELLCAST_INTERRUPTED = true, UNIT_SPELLCAST_FAILED = true}
-- how long a craft clicked may go without its cast beginning before its count ends (refused silently)
local CONFIRM_SECONDS = 3

local function call(name, ...)
    local f = ns.api(name)
    if f then
        local ok, a, b, c, d = pcall(f, ...)
        if ok then
            return a, b, c, d
        end
    end
end

-- "2 h 15 min", "1 d 4 h", "5 min" (at least a minute)
function ns.time_words(seconds)
    local minutes = ceil((tonumber(seconds) or 0) / 60)
    if minutes >= 1440 then
        return format(L.TIME_DAYS, floor(minutes / 1440), floor(minutes % 1440 / 60))
    elseif minutes >= 60 then
        return format(L.TIME_HOURS, floor(minutes / 60), minutes % 60)
    end
    return format(L.TIME_MINUTES, minutes < 1 and 1 or minutes)
end

-- the cooldown left in seconds, nil where none runs (a charge left counts as none, as the game's
-- Professions.IsRecipeOnCooldown). One seen on cooldown is remembered till the next reload, never saved
-- (ns.cooled: Skill.lua leaves it out, ready or not); not one of a moment, which may be the game's global one
local MOMENT = 2
ns.cooled = {}
function ns.cooldown_left(id)
    local left, _, charges = call('GetRecipeCooldown', id)
    if type(left) == 'number' and left > MOMENT then
        ns.cooled[id] = true
    end
    if type(left) ~= 'number' or left <= 0 or type(charges) == 'number' and charges > 0 then
        return nil
    end
    return left
end

-- "Needs: Blacksmith Hammer, Anvil", those missing red; nil without any (or without the function)
local function tools_text(id)
    local list = call('GetRecipeRequirements', id)
    local parts = {}
    for _, need in ipairs(type(list) == 'table' and list or {}) do
        if type(need) == 'table' and type(need.name) == 'string' then
            parts[#parts + 1] = need.met == false and RED .. need.name .. '|r' or need.name
        end
    end
    return #parts > 0 and format(L.NEEDS, concat(parts, ', ')) or nil
end

-- a recipe's description, kept till another profession is open (List.lua, ns.profession_kept)
local descriptions_turn, descriptions = nil, {}
local function description(id)
    if descriptions_turn ~= ns.profession_kept() then
        descriptions_turn, descriptions = ns.profession_kept(), {}
    end
    if descriptions[id] == nil then
        local got = call('GetRecipeDescription', id, {})
        descriptions[id] = type(got) == 'string' and got ~= '' and got or false
    end
    return descriptions[id] or nil
end

-- the product's icon clicked: with shift, its link; else the market's column shows the product again
-- (Market.lua)
local function product_click()
    if state.selected and ns.shift_down() then
        ns.chat_link(ns.recipe_link(state.selected))
    else
        ns.market_back()
    end
end

-- "Track recipe" clicked: the game asked to track it, or no longer
local function track_click(self)
    local set = ns.api('SetRecipeTracked')
    if set and state.selected then
        pcall(set, state.selected, not self.on, false)
        ns.draw()
    end
end

-- a material's line clicked: with shift, the material's link; else the market's column shows that
-- material (Market.lua)
function ns.material_click(line)
    if line.item and ns.shift_down() then
        local _, link = nt.item_info(tostring(line.item))
        ns.chat_link(link)
    elseif line.item and state.market_item ~= line.item then
        state.market_item = line.item
        ns.draw()
    end
end

local function build_track(side)
    local box = CreateFrame('Button', nil, side)
    box:SetSize(150, 16)
    box:SetPoint('BOTTOMLEFT', side.icon, 'BOTTOMRIGHT', 8, 0)
    local square = fill(box, 0, 0, 0, .5)
    square:SetSize(14, 14)
    square:SetPoint('LEFT', 0, 0)
    box.check = box:CreateTexture(nil, 'OVERLAY')
    box.check:SetSize(20, 20)
    box.check:SetPoint('CENTER', square, 'CENTER')
    box.check:SetTexture(CHECK)
    box.label = text(box, 'GameFontHighlightSmall')
    box.label:SetPoint('LEFT', square, 'RIGHT', 6, 0)
    box.label:SetText(L.TRACK)
    box:SetScript('OnClick', track_click)
    side.track = box
end

-- the head's and the lines' parts (Frame.lua, build_recipe; width: the column's)
function ns.build_detail(side, width)
    local product = CreateFrame('Button', nil, side)
    product:SetAllPoints(side.icon)
    product:SetScript('OnClick', product_click)
    -- (its item's tooltip: Extras.lua; which item, Frame.lua says as it draws)
    ns.item_hover(product, 'head')
    side.product = product
    build_track(side)
    for _, name in ipairs({'description', 'tools', 'cooldown'}) do
        local line = text(side, 'GameFontHighlightSmall')
        local wraps = name == 'description'
        line:SetWordWrap(wraps)
        if wraps then
            line:SetMaxLines(DESCRIPTION_LINES)
        end
        side[name] = line
    end
    -- (as wide as place puts the lines: 2 in at each side)
    ns.build_source(side, DESCRIPTION_LINES, width - 4)
end

-- once a minute while a cooldown is shown: drawn anew (nothing while the window is hidden)
local ticking = false
local function tick()
    ticking = false
    ns.draw()
end

-- (a line put under the one before, or hidden; how far down the next one goes. rows: the most it may have,
-- nil: DESCRIPTION_LINES)
local function place(side, line, words, y, rows)
    line:ClearAllPoints()
    if not words then
        line:Hide()
        return y
    end
    line:SetText(words)
    line:SetPoint('TOPLEFT', side, 'TOPLEFT', 2, -y)
    line:SetPoint('TOPRIGHT', side, 'TOPRIGHT', -2, -y)
    line:Show()
    local height = tonumber((line:GetStringHeight())) or LINE_HEIGHT
    return y + min((rows or DESCRIPTION_LINES) * LINE_HEIGHT, height < LINE_HEIGHT and LINE_HEIGHT or height) + 4
end

-- The head's and the lines' parts drawn for the recipe chosen (nil: none). Returns how far below the
-- head the materials start, and whether a cooldown runs.
function ns.draw_detail(side, recipe, materials)
    local id = recipe and recipe.id
    side.product:SetShown(id ~= nil)
    local tracked = id and ns.api('SetRecipeTracked') and call('IsRecipeTracked', id, false)
    side.track:SetShown(tracked ~= nil)
    side.track.on = tracked == true
    side.track.check:SetShown(tracked == true)
    local left = id and ns.cooldown_left(id)
    local y = place(side, side.description, id and not materials.item and description(id) or nil, LINES_TOP)
    y = place(side, side.tools, id and tools_text(id) or nil, y)
    y = place(side, side.cooldown, left and RED .. format(L.COOLDOWN, ns.time_words(left)) .. '|r' or nil, y)
    ns.draw_source(side, recipe, function(line, words, rows)
        y = place(side, line, words, y, rows)
    end)
    if left and not ticking then
        ticking = true
        C_Timer.After(60, tick)
    end
    return y - LINES_TOP, left ~= nil
end


-- the craft running: {id, left, confirmed}, nil while none (one at a time)
local craft, listener = nil, nil

local function craft_over()
    craft = nil
    if not listener then
        return
    end
    for _, event in ipairs(CRAFT_EVENTS) do
        pcall(listener.UnregisterEvent, listener, event)
    end
end

-- (the game's events of the craft running: begun, one made, stopped, failed, the profession left)
local function heard(_, event, unit, _, spell)
    if not craft then
        return
    end
    if UNIT_EVENTS[event] and (unit ~= 'player' or spell ~= nil and spell ~= craft.id) then
        return
    end
    if event == 'UNIT_SPELLCAST_START' then
        craft.confirmed = true
        return
    elseif event == 'UNIT_SPELLCAST_SUCCEEDED' then
        craft.confirmed = true
        craft.left = craft.left - 1
        if craft.left <= 0 then
            craft_over()
        end
    else
        craft_over()
    end
    ns.redraw_soon()
end

-- (a craft the game refused without a word: neither begun nor made a while after the click, its count
-- ends; the timer is void once that craft is confirmed, over or replaced)
local function guard(this)
    C_Timer.After(CONFIRM_SECONDS, function()
        if craft == this and not this.confirmed then
            craft_over()
            ns.redraw_soon()
        end
    end)
end

local function craft_start(id, amount)
    listener = listener or CreateFrame('Frame')
    listener:SetScript('OnEvent', heard)
    craft = {id = id, left = amount}
    for _, event in ipairs(CRAFT_EVENTS) do
        if UNIT_EVENTS[event] and listener.RegisterUnitEvent then
            pcall(listener.RegisterUnitEvent, listener, event, 'player')
        else
            pcall(listener.RegisterEvent, listener, event)
        end
    end
    guard(craft)
end

-- the makings left of the craft running, nil while none
function ns.craft_left()
    return craft and craft.left or nil
end

-- the craft forgotten (our window hidden: the profession left)
function ns.craft_reset()
    if craft then
        craft_over()
    end
end

-- In the player's click on a button that crafts: a recipe, so many times. While a craft runs: one that reads
-- Stop stops it (StopRecipeRepeat), whatever recipe it is of; nothing else starts. Else, unless the button is
-- off, CraftRecipe with the amount; counted where more than one, it went through and the client can stop it.
-- (Not held back in combat: the game says whether it crafts; only the count may not stick: guard.)
function ns.craft_click(button, id, amount)
    if craft then
        if button.stop then
            local stop = ns.api('StopRecipeRepeat')
            if stop then
                pcall(stop)
            end
            craft_over()
            ns.draw()
        end
        return
    end
    -- (one that still reads Stop though its craft has just ended: drawn anew, nothing started)
    if button.stop then
        ns.draw()
        return
    end
    if button.off or not id or (amount or 0) < 1 then
        return
    end
    -- (one not learned: its buttons are hidden or off, and nothing is asked of the game)
    local _, known = ns.recipes()
    if known[id] and not known[id].learned then
        return
    end
    local ok = pcall(C_TradeSkillUI.CraftRecipe, id, amount)
    if ok and amount > 1 and ns.api('StopRecipeRepeat') then
        craft_start(id, amount)
        ns.draw()
    end
end

-- Create or Create all clicked: the recipe chosen
function ns.create_click(button, amount)
    ns.craft_click(button, state.selected, amount)
end

-- While a craft runs: the button drawn as "Stop (n)". Returns whether one runs
function ns.stop_button(button)
    local left = ns.craft_left()
    button.stop = left and true or nil
    if left then
        button.off = nil
        button.label:SetFontObject('GameFontHighlightSmall')
        button.label:SetText(format(L.STOP, left))
    end
    return left ~= nil
end

-- While a craft runs: Create drawn as "Stop (n)" whatever recipe is chosen, Create all off; else Create
function ns.draw_stop(side)
    if ns.stop_button(side.create) then
        side.all.off = L.CREATE_RUNNING
        side.all.label:SetFontObject('GameFontDisableSmall')
    else
        side.create.label:SetText(L.CREATE)
    end
end

-- (the bar's flipbook, made once; false where the client has none)
local function flipbook(bar)
    if bar.flip ~= nil then
        return bar.flip
    end
    bar.flip = false
    local texture = bar.fill
    local ok, group = pcall(texture.CreateAnimationGroup, texture)
    if not (ok and type(group) == 'table') then
        return false
    end
    local made, anim = pcall(group.CreateAnimation, group, 'FlipBook')
    if not (made and type(anim) == 'table' and type(anim.SetFlipBookRows) == 'function' and type(anim.SetFlipBookColumns) == 'function'
        and type(anim.SetFlipBookFrames) == 'function') then
        return false
    end
    anim:SetDuration(FLIP_SECONDS)
    anim:SetFlipBookColumns(FLIP_COLUMNS)
    pcall(group.SetToFinalAlpha, group, true)
    -- (played through: the first picture again, as the bar stands)
    group:SetScript('OnFinished', function()
        local still = bar.still
        texture:SetTexture(still[1])
        texture:SetTexCoord(still[2][1], still[2][2], still[2][3], still[2][4])
    end)
    bar.flip = {group = group, anim = anim}
    return bar.flip
end

-- The bar's fill animated where the client can (List.lua, ns.bar_art: sheet), once as the profession or
-- the skill changed, as the game's; true while it plays (the still picture is not set over it then).
function ns.bar_flipbook(bar, file, corners, sheet, ratio)
    bar.still = {file, corners}
    local flip = sheet and type(bar.fill.CreateAnimationGroup) == 'function' and flipbook(bar)
    if not flip then
        return false
    end
    local key = sheet.atlas .. ':' .. tostring(ratio)
    if bar.flip_key == key then
        return flip.group:IsPlaying() == true
    end
    bar.flip_key = key
    flip.anim:SetFlipBookRows(sheet.rows)
    flip.anim:SetFlipBookFrames(sheet.rows * FLIP_COLUMNS)
    local texture, whole = bar.fill, sheet.corners
    texture:SetTexture(file)
    texture:SetTexCoord(whole[1], whole[2], whole[3], whole[4])
    if type(texture.SetAtlas) == 'function' then
        pcall(texture.SetAtlas, texture, sheet.atlas, true)
    end
    texture:SetVertexColor(1, 1, 1)
    flip.group:Stop()
    flip.group:Play()
    return true
end
