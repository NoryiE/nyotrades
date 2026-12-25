-- Our small dialog over the window, in the look of NyoTrades' own (its Window\Notice.lua) and of NyoTrades
-- Professions'. Two kinds, one at a time: a question (a title, a sentence, a button that does it, in the
-- player's click, and Cancel), and a notice (a title, a sentence, "Got it"): an action that did not work.
-- It goes by its buttons, by Escape (it stands in the window's place in UISpecialFrames meanwhile, so that the
-- first Escape closes it alone), and with the window; never by time. The game's own dialogs (StaticPopup) are
-- not used: what an addon does in them taints them.
local _, ns = ...
local nt = ns.nt
local L = ns.L

local ipairs, type, tonumber = ipairs, type, tonumber

local look, dash = nt.window_look, nt.window_dash
local text, fill = dash.text, dash.fill

local WIDE, PAD, BUTTON_HEIGHT = 360, 14, 24
local NAME, WINDOW = 'NyoTradesMailDialog', 'NyoTradesMailFrame'

-- the dialog (built when first shown), and what its first button does (nil for a notice)
local box, on_yes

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
ns.dialog_close = close

local function button(parent)
    local b = look.flat_button(parent, 140, BUTTON_HEIGHT, '')
    b.label:SetFontObject('GameFontHighlight')
    return b
end

local function build()
    local f = CreateFrame('Frame', NAME, ns.frame, 'BackdropTemplate')
    f:Hide()
    f:SetWidth(WIDE)
    f:SetPoint('CENTER', ns.frame, 'CENTER')
    f:SetBackdrop({bgFile = [[Interface\Buttons\WHITE8x8]], edgeFile = [[Interface\Buttons\WHITE8x8]], edgeSize = 1})
    f:SetBackdropColor(.07, .07, .08, .98)
    f:SetBackdropBorderColor(1, .82, 0, .6)
    f:SetFrameStrata('DIALOG')
    f:SetToplevel(true)
    f:SetClampedToScreen(true)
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
    f.sentence:SetWidth(WIDE - 2 * PAD)
    f.yes, f.no = button(f), button(f)
    -- (closed first: what it does may have a notice of its own to show)
    f.yes:SetScript('OnClick', function()
        local act = on_yes
        close()
        if act then
            act()
        end
    end)
    f.no:SetScript('OnClick', close)
    f.no.label:SetText(L.CANCEL)
    f:SetScript('OnShow', function()
        swap(WINDOW, NAME)
    end)
    f:SetScript('OnHide', function()
        on_yes = nil
        swap(NAME, WINDOW)
    end)
    return f
end

local function show(title, sentence, yes, act)
    box = box or build()
    close()
    on_yes = act
    box.title:SetText(title)
    box.sentence:SetText(sentence)
    box.yes.label:SetText(yes)
    box.yes:ClearAllPoints()
    if act then
        box.yes:SetPoint('BOTTOMRIGHT', box, 'BOTTOM', -6, PAD)
        box.no:SetPoint('BOTTOMLEFT', box, 'BOTTOM', 6, PAD)
    else
        box.yes:SetPoint('BOTTOM', 0, PAD)
    end
    box.no:SetShown(act ~= nil)
    local high = tonumber((box.title:GetStringHeight())) or 14
    local words = tonumber((box.sentence:GetStringHeight())) or 28
    box:SetHeight(PAD + high + 12 + words + 14 + BUTTON_HEIGHT + PAD)
    box:Show()
end

-- a question over the window: {title, sentence, yes (the button's words), on_yes}
function ns.confirm(question)
    if ns.frame and ns.frame:IsShown() then
        show(question.title, question.sentence, question.yes, question.on_yes)
    end
end

-- a notice over the window; without the window shown, nothing (the player has closed the mailbox)
function ns.notice(title, sentence)
    if ns.frame and ns.frame:IsShown() then
        show(title, sentence, nt.L.NOTICE_OK)
    end
end
