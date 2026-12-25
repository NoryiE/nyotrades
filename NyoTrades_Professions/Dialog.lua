-- Our small dialog over the window, as NyoTrades' own (its Window\Notice.lua, whose look this mirrors:
-- that one belongs to NyoTrades' window and shows only while that is shown). Two kinds, one at a time:
--   a question  a title, a sentence, where asked a word to type first (unlearning: as the game's own
--               dialog demands it), a button that does it and one that does not; only the first does
--               anything, in the player's click
--   a notice    a title, a sentence, "Got it": a player's action that did not work, said
-- It goes by its buttons, by Escape (it stands in the window's place in UISpecialFrames meanwhile, so
-- that the first Escape closes it alone), and with the window; never by time. The game's own dialogs
-- (StaticPopup) are not used: their frames are the game's, and what an addon does in them taints them.
-- As it shows, the secure spell button goes (Spells.lua): none lies over it. A tab click or another page
-- closes it (Overview.lua, Frame.lua's ns.draw): it asks about the page left.
local _, ns = ...
local nt = ns.nt
local L = ns.L

local ipairs, type, tonumber, strupper = ipairs, type, tonumber, strupper

local look, dash = nt.window_look, nt.window_dash
local text, fill = dash.text, dash.fill

local WIDE, PAD, BUTTON_HEIGHT = 360, 14, 24
local NAME, WINDOW = 'NyoTradesProfessionsDialog', 'NyoTradesProfessionsFrame'

-- the dialog (built when first shown) and what it asks now ({word, on_yes}; nil for a notice)
local box, asked = nil, nil

-- (Escape: the dialog in the window's place in UISpecialFrames while shown; in place, as NyoTrades')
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

function ns.dialog_shown()
    return box ~= nil and box:IsShown() == true
end

-- whether the word asked for is typed (not minding case, as the game's ConfirmationStringMatches)
local function typed()
    if not (asked and asked.word) then
        return true
    end
    return strupper(box.edit:GetText() or '') == strupper(asked.word)
end

-- the confirming button off till the word is typed (its words grey)
local function settle_yes()
    -- (none yet while it is being built)
    if not box then
        return
    end
    local off = not typed()
    box.yes.off = off
    box.yes.label:SetFontObject(off and 'GameFontDisable' or 'GameFontHighlight')
end

local function confirm()
    if not asked or not typed() then
        return
    end
    local on_yes = asked.on_yes
    -- (false: it could not be done now, the question stays)
    if on_yes() ~= false then
        close()
    end
end

-- (its height by what it says: the title, the sentences, the word's box, the buttons)
local function fit()
    local width = WIDE - 2 * PAD
    box.sentence:SetWidth(width)
    local title = tonumber((box.title:GetStringHeight())) or 14
    local sentence = tonumber((box.sentence:GetStringHeight())) or 28
    local word = box.edit:IsShown() and 12 + 20 + 16 or 0
    box:SetHeight(PAD + title + 8 + sentence + word + 12 + BUTTON_HEIGHT + PAD)
end

local function button(parent, words)
    local b = look.flat_button(parent, 120, BUTTON_HEIGHT, words)
    b.label:SetFontObject('GameFontHighlight')
    return b
end

local function build()
    local f = CreateFrame('Frame', NAME, ns.frame, 'BackdropTemplate')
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
    -- the word to type: its box, a line saying which word, under the sentence
    f.edit = look.edit_box(f, 160, '', settle_yes)
    f.edit:SetPoint('TOP', f.sentence, 'BOTTOM', 0, -28)
    f.edit:SetMaxLetters(32)
    f.edit:SetScript('OnEnterPressed', confirm)
    f.edit:SetScript('OnEscapePressed', close)
    f.hint = text(f, 'GameFontDisableSmall', 'CENTER')
    f.hint:SetPoint('BOTTOM', f.edit, 'TOP', 0, 4)
    f.yes = button(f, '')
    f.no = button(f, '')
    f.yes:SetScript('OnClick', confirm)
    f.no:SetScript('OnClick', close)
    f:SetScript('OnShow', function()
        swap(WINDOW, NAME)
        ns.spell_button_hide()
    end)
    f:SetScript('OnHide', function(self)
        asked = nil
        self.edit:SetText('')
        self.edit:ClearFocus()
        swap(NAME, WINDOW)
    end)
    f:Hide()
    return f
end

-- (shown with what it says: a question (yes, no) or a notice (one button))
local function show(title, sentence, yes, no)
    box.title:SetText(title)
    box.sentence:SetText(sentence)
    box.yes.label:SetText(yes)
    box.yes:ClearAllPoints()
    if no then
        box.yes:SetPoint('BOTTOMRIGHT', box, 'BOTTOM', -6, PAD)
        box.no:SetPoint('BOTTOMLEFT', box, 'BOTTOM', 6, PAD)
        box.no.label:SetText(no)
        box.no:Show()
    else
        box.yes:SetPoint('BOTTOM', 0, PAD)
        box.no:Hide()
    end
    fit()
    box:Show()
end

-- A question over the window (only while it is shown): {title, sentence, word (to be typed first, or
-- nil), yes, no (the buttons' words), on_yes (in the confirming click; false: not now, it stays)}.
-- Whether it is shown.
function ns.confirm(question)
    if not (ns.frame and ns.frame:IsShown()) then
        return false
    end
    box = box or build()
    close()
    asked = {word = question.word, on_yes = question.on_yes}
    box.edit:SetShown(question.word ~= nil)
    box.hint:SetShown(question.word ~= nil)
    box.hint:SetText(question.word and L.TYPE_WORD:format(question.word) or '')
    box.edit:SetText('')
    show(question.title, question.sentence, question.yes, question.no)
    settle_yes()
    if question.word then
        box.edit:SetFocus()
    end
    return true
end

-- A notice over the window, "Got it" closes it; without the window shown, said in the chat
function ns.notice(title, sentence)
    if not (ns.frame and ns.frame:IsShown()) then
        nt.say(sentence)
        return
    end
    box = box or build()
    close()
    asked = {on_yes = function() end}
    box.edit:Hide()
    box.hint:Hide()
    show(title, sentence, nt.L.NOTICE_OK)
    box.yes.off = false
    box.yes.label:SetFontObject('GameFontHighlight')
end
