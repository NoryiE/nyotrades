-- A small dialog over the window: a title, a sentence or two, and a button that closes it. One at a
-- time: shown again, it says the newest. It holds nothing up (the window stays usable beside it) and
-- goes by its button, by Escape or Enter, with the window, or when its owner closes it; never by time.
-- Today a click on Buy that did not buy says why in it (Search.lua). (Window\Core.lua says which file
-- of the window holds what.)
local _, ns = ...
local L = ns.L
local dash = ns.window_dash

local ipairs, tonumber = ipairs, tonumber
-- (the window's parts from its earlier files: Core.lua says which file holds what)
local text, fill = dash.text, dash.fill

local WIDE, PAD, BUTTON_HEIGHT = 340, 14, 24
local NAME, WINDOW = 'NyoTradesNotice', 'NyoTradesFrame'

-- the dialog (built when first shown), and the number of what it says now (nil while it is closed)
local box, said, count = nil, nil, 0

local function in_combat()
    return InCombatLockdown ~= nil and InCombatLockdown() == true
end

-- Escape closes the game's windows named in UISpecialFrames, all of those shown at once. While the
-- dialog is shown it stands in the window's place there, so that the first Escape closes it alone and
-- the next the window. (In place: the game may be going through that list as the dialog closes.)
local function swap(from, to)
    for i, name in ipairs(type(UISpecialFrames) == 'table' and UISpecialFrames or {}) do
        if name == from then
            UISpecialFrames[i] = to
            return
        end
    end
end

local function close()
    if box and box:IsShown() then
        box:Hide()
    end
end

-- (its height by what it says: the title, the sentences, the button)
local function fit()
    local width = WIDE - 2 * PAD
    box.sentence:SetWidth(width)
    local title = tonumber((box.title:GetStringHeight())) or 14
    local sentence = tonumber((box.sentence:GetStringHeight())) or 28
    box:SetHeight(PAD + title + 8 + sentence + 12 + BUTTON_HEIGHT + PAD)
end

local function build()
    local f = CreateFrame('Frame', NAME, dash.frame, 'BackdropTemplate')
    f:SetWidth(WIDE)
    f:SetPoint('CENTER', dash.frame, 'CENTER')
    f:SetBackdrop({bgFile = [[Interface\Buttons\WHITE8x8]], edgeFile = [[Interface\Buttons\WHITE8x8]], edgeSize = 1})
    f:SetBackdropColor(.07, .07, .08, .98)
    -- (an edge in the tabs' gold: the window's own black one is lost over the window)
    f:SetBackdropBorderColor(1, .82, 0, .6)
    f:SetFrameStrata('DIALOG')
    f:SetToplevel(true)
    f:SetClampedToScreen(true)
    -- (a click on it is its own, not the window's under it)
    f:EnableMouse(true)
    local top = fill(f, 1, 1, 1, .04)
    top:SetPoint('TOPLEFT', 1, -1)
    top:SetPoint('TOPRIGHT', -1, -1)
    top:SetHeight(PAD + 18)
    f.title = text(f, 'GameFontNormal', 'CENTER')
    f.title:SetPoint('TOPLEFT', PAD, -PAD)
    f.title:SetPoint('TOPRIGHT', -PAD, -PAD)
    f.sentence = text(f, 'GameFontHighlight', 'CENTER')
    f.sentence:SetWordWrap(true)
    f.sentence:SetPoint('TOP', f.title, 'BOTTOM', 0, -12)
    f.okay = CreateFrame('Button', nil, f)
    f.okay:SetSize(120, BUTTON_HEIGHT)
    f.okay:SetPoint('BOTTOM', 0, PAD)
    local back = fill(f.okay, 1, 1, 1, .1)
    back:SetAllPoints()
    local lit = fill(f.okay, 1, 1, 1, .08, 'HIGHLIGHT')
    lit:SetAllPoints()
    f.okay.label = text(f.okay, 'GameFontHighlight', 'CENTER')
    f.okay.label:SetAllPoints()
    f.okay.label:SetText(L.NOTICE_OK)
    f.okay:SetScript('OnClick', close)
    -- Enter closes it too. Its keys go on to the game (the player still moves and casts), except the
    -- Enter that closes it, out of combat; in combat the game allows no change of that, so the keys are
    -- taken only while out of it: shown in combat, Enter is the game's, and the button and Escape close it.
    f:SetScript('OnKeyDown', function(self, key)
        if key == 'ENTER' or key == 'NUMPADENTER' then
            if not in_combat() then
                self:SetPropagateKeyboardInput(false)
            end
            close()
        end
    end)
    f:SetScript('OnShow', function(self)
        swap(WINDOW, NAME)
        if not in_combat() then
            self:EnableKeyboard(true)
            self:SetPropagateKeyboardInput(true)
        end
    end)
    f:SetScript('OnHide', function(self)
        said = nil
        swap(NAME, WINDOW)
        -- (no keys taken while closed: shown again in combat, none are)
        if not in_combat() then
            self:EnableKeyboard(false)
        end
    end)
    f:Hide()
    return f
end

-- Shows the dialog over the window with a title and what is to be said (one shown already says this
-- instead). Only while the window is shown: nil then, else the number of what it says now.
function ns.notice(title, sentence)
    if not (dash.frame and dash.frame:IsShown()) then
        return nil
    end
    box = box or build()
    count = count + 1
    box.title:SetText(title)
    box.sentence:SetText(sentence)
    fit()
    box:Show()
    said = count
    return count
end

-- What the dialog says told more: only while it still says what number id was (not once the player has
-- closed it, nor over a newer one). Whether it was.
function ns.notice_replace(id, title, sentence)
    if id == nil or id ~= said or not (box and box:IsShown()) then
        return false
    end
    box.title:SetText(title)
    box.sentence:SetText(sentence)
    fit()
    return true
end

-- closed by its owner (the next click on Buy), and with the window (Frame.lua)
ns.notice_close, dash.notice_close = close, close
