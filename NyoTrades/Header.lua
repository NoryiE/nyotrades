-- The window's top and foot, as laid out (Window\Frame.lua builds the parts; this places them).
--
-- The top has two rows. The first: at the left the status text (the data's age, "live n/m", why the
-- rounds wait, the full scan's state: Window\Frame.lua's dash.status); at the right, from the window's edge,
-- close, the settings, the gold, then the buttons for the whole window, right to left in the order they
-- were added: Reload (Reload.lua), Full scan (Scan.lua), Rounds (Live.lua), and whatever is added after.
-- The second row holds the tabs alone.
--
--   ns.header_start(frame, gold, status, reload)  the first row's parts (Window\Frame.lua, once)
--   ns.header_button(spec)   a button added to the group at its left end (or at spec.at), the group laid
--                            out anew; returns the button. spec.button: one built elsewhere; else one is
--                            built like the others: spec.label, spec.width (96), spec.click(self, mouse
--                            button), spec.enter(self) (its tooltip), spec.right (right clicks too)
--   ns.header_layout()       the group anew when a button was shown or hidden, then fitted (cheap: the
--                            anchors are set only when what is shown changed)
--   ns.header_tabs(frame, tabs)   the tabs in a row, closer and then as icons where the width is short
--   ns.footer_layout(frame)  the foot: version and "Classic AH" at the right, the tab's own button and
--                            the row count left of them, the hint from the left up to them, cut short
--
-- When the first row is too narrow, it gives way in this order: the Reload button shows its icon
-- instead of its word, then the status text is cut short (an ellipsis), and last it goes. The gold and
-- the buttons stay.
local _, ns = ...

local ipairs, tinsert, tonumber, min, max, floor = ipairs, tinsert, tonumber, min, max, floor

-- the first row's height; the second row has the rest of the top (Window\Core.lua's HEADER)
local TOP_ROW = 26
ns.HEADER_TOP = TOP_ROW
local PAD = 12
-- from the window's right edge to the gold's right end (close and settings are in it)
local GOLD_RIGHT = 62
-- between the buttons, between the last button and the gold, before the status text
local GAP, GOLD_GAP, STATUS_GAP = 6, 12, 10
-- the status text is not shown narrower than this; the Reload button as an icon is this wide (Reload.lua)
local STATUS_LEAST, NARROW = 90, 22
-- (Reload.lua's button takes its gap to the gold and its width as an icon from here: one source)
ns.HEADER_GOLD_GAP, ns.HEADER_NARROW = GOLD_GAP, NARROW
-- between tabs, and their least room before they are drawn as icons
local TAB_GAP = 2
local TAB_ICON = 32
-- the foot: between its parts
local FOOT_GAP, FOOT_BUTTON_GAP = 10, 6

local head

-- the middle of the first row, from the window's top
function ns.header_y()
    return -TOP_ROW / 2
end
ns.HEADER_GOLD_RIGHT = GOLD_RIGHT

local function width_of(region)
    return tonumber((region:GetWidth())) or 0
end

-- what the status text would take whole
local function wanted(status)
    local f = status.GetUnboundedStringWidth or status.GetStringWidth
    return tonumber((f(status))) or 0
end

-- The room left for the Reload button and the status text, and the call on both: true when the
-- button is to be an icon. nil while the game has not sized the window yet.
local function fit()
    local h = head
    local wide = h and tonumber((h.frame:GetWidth()))
    if not wide then
        return nil
    end
    local others = 0
    for _, b in ipairs(h.buttons) do
        if b ~= h.reload and b:IsShown() then
            others = others + width_of(b) + GAP
        end
    end
    local gold = tonumber((h.gold:GetStringWidth())) or 0
    local room = wide - GOLD_RIGHT - gold - GOLD_GAP - others - STATUS_GAP - PAD
    local want = wanted(h.status)
    local narrow = room - h.reload.wide < want
    local left = room - (narrow and NARROW or h.reload.wide)
    h.status:SetShown(left >= min(max(want, 1), STATUS_LEAST))
    h.room = left
    return narrow
end
ns.header_fit = fit

function ns.header_start(frame, gold, status, reload)
    head = {frame = frame, gold = gold, status = status, reload = reload, buttons = {reload}}
    status:SetPoint('LEFT', frame, 'TOPLEFT', PAD, ns.header_y())
    ns.reload_fit(reload, fit)
    ns.header_layout()
end

function ns.header_layout()
    local h = head
    if not h then
        return
    end
    -- (what is shown and how wide: a button's width changes with its words, Snipes.lua)
    local key = ''
    for _, b in ipairs(h.buttons) do
        key = key .. (b:IsShown() and floor(width_of(b) + .5) or '-') .. ','
    end
    if key ~= h.shown then
        h.shown = key
        local before, gap = h.gold, GOLD_GAP
        for _, b in ipairs(h.buttons) do
            if b:IsShown() then
                b:ClearAllPoints()
                b:SetPoint('RIGHT', before, 'LEFT', -gap, 0)
                before, gap = b, GAP
            end
        end
        h.status:SetPoint('RIGHT', before, 'LEFT', -STATUS_GAP, 0)
        h.leftmost = before
    end
    ns.reload_draw(h.reload)
end

-- A button of the group says something else: as wide as its words (spec.width at the least), and the
-- group laid out anew and fitted where that changed anything (cheap: the anchors only when it did).
function ns.header_text(b, said)
    b.label:SetText(said)
    local least = b.least or tonumber((b:GetWidth())) or 0
    b.least = least
    local words = tonumber((b.label:GetStringWidth()))
    b:SetWidth(words and max(least, floor(words + 16 + .5)) or least)
    ns.header_layout()
end

-- the first row fitted anew (the status text changed: Window\Frame.lua's status line, every second)
function ns.header_refit()
    if head then
        ns.reload_fit(head.reload, fit)
    end
end

-- the group's buttons, right to left, and the leftmost shown (for the tests)
function ns.header_group()
    return head and head.buttons or {}, head and head.leftmost
end

function ns.header_button(spec)
    local h = head
    -- (before the window is built there is no top to add to; a button added twice is there once)
    if not h then
        return nil
    end
    for _, known in ipairs(h.buttons) do
        if spec.button and known == spec.button then
            return known
        end
    end
    local b = spec.button
    if not b then
        b = CreateFrame('Button', nil, h.frame)
        b:SetSize(spec.width or 96, 18)
        local back = b:CreateTexture(nil, 'BACKGROUND')
        back:SetColorTexture(1, 1, 1, .08)
        back:SetAllPoints()
        local lit = b:CreateTexture(nil, 'HIGHLIGHT')
        lit:SetColorTexture(1, 1, 1, .08)
        lit:SetAllPoints()
        b.label = b:CreateFontString(nil, 'OVERLAY', 'GameFontHighlightSmall')
        b.label:SetJustifyH('CENTER')
        b.label:SetWordWrap(false)
        b.label:SetAllPoints()
        b.label:SetText(spec.label or '')
        if spec.right then
            b:RegisterForClicks('LeftButtonUp', 'RightButtonUp')
        end
        if spec.click then
            b:SetScript('OnClick', spec.click)
        end
        if spec.enter then
            b:SetScript('OnEnter', spec.enter)
            b:SetScript('OnLeave', function()
                GameTooltip:Hide()
            end)
        end
    end
    tinsert(h.buttons, max(1, min(floor(tonumber(spec.at) or #h.buttons + 1), #h.buttons + 1)), b)
    h.shown = nil
    ns.header_layout()
    return b
end

-- The tabs in a row from the left (tabs: in their order, each with .full, its width with its word):
-- TAB_GAP apart while they fit; closer (no gap) where not; as icons where that is still too wide (the
-- word then in the tab's tooltip, Window\Frame.lua). nil width (not sized yet): as they are.
function ns.header_tabs(frame, tabs)
    local wide = tonumber((frame:GetWidth()))
    if not wide then
        return
    end
    local room, total = wide - 2 * PAD + 12, 0
    for _, tab in ipairs(tabs) do
        total = total + tab.full
    end
    local gap = total + TAB_GAP * (#tabs - 1) <= room and TAB_GAP or 0
    local compact = total > room
    for i, tab in ipairs(tabs) do
        tab.compact = compact or nil
        tab.label:SetShown(not compact)
        tab:SetWidth(compact and TAB_ICON or tab.full)
        if i > 1 then
            tab:SetPoint('LEFT', tabs[i - 1], 'RIGHT', gap, 0)
        end
    end
    return gap, compact
end

-- The foot, right to left: the version, "Classic AH" (at the auction house), the tab's own buttons (the
-- deals' filter and rounds, the snipes' listening, the ledger's period, the companion's table), the row count; the hint from the left up
-- to the count, cut short with an ellipsis where it is longer.
function ns.footer_layout(f)
    local before = f.version
    local gap = FOOT_GAP
    for _, b in ipairs({f.classic, f.safe, f.rounds, f.listen, f.period, f.learn_button}) do
        if b and b:IsShown() then
            b:ClearAllPoints()
            b:SetPoint('RIGHT', before, 'LEFT', -gap, 0)
            before, gap = b, FOOT_BUTTON_GAP
        end
    end
    f.count:ClearAllPoints()
    f.count:SetPoint('RIGHT', before, 'LEFT', -FOOT_GAP, 0)
    f.hint:ClearAllPoints()
    f.hint:SetPoint('BOTTOMLEFT', f, 'BOTTOMLEFT', PAD, 8)
    f.hint:SetPoint('BOTTOMRIGHT', f.count, 'BOTTOMLEFT', -FOOT_GAP, 0)
    return before
end
