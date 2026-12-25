-- The window's look in parts: its ground and edge, the band of its top, the small buttons at the top's
-- right end, the flat grey buttons, a text box, the line under the headings and a row's ground (stripe,
-- chosen, hover). Window\Frame.lua and Window\Rows.lua build the window with them, and the professions'
-- window of NyoTrades Professions (its own addon, handed NyoTrades' table: NyoTrades.lua, NyoTrades_Join)
-- builds its own with the same, so the two look as one: ns.window_look. (Window\Core.lua says which file
-- of the window holds what.)
local _, ns = ...
local dash = ns.window_dash

local text, fill = dash.text, dash.fill

local look = {}
ns.window_look = look

-- the window's ground, dark and nearly opaque, with a black edge
function look.backdrop(frame)
    frame:SetBackdrop({bgFile = [[Interface\Buttons\WHITE8x8]], edgeFile = [[Interface\Buttons\WHITE8x8]], edgeSize = 1})
    frame:SetBackdropColor(.07, .07, .08, .97)
    frame:SetBackdropBorderColor(0, 0, 0, 1)
end

-- the top: a lighter band height - 4 high, a black line under it; returns the band
function look.top(frame, height)
    local top = fill(frame, 1, 1, 1, .04)
    top:SetPoint('TOPLEFT', 1, -1)
    top:SetPoint('TOPRIGHT', -1, -1)
    top:SetHeight(height - 4)
    local line = fill(frame, 0, 0, 0, 1, 'BORDER')
    line:SetPoint('TOPLEFT', top, 'BOTTOMLEFT')
    line:SetPoint('TOPRIGHT', top, 'BOTTOMRIGHT')
    line:SetHeight(1)
    return top
end

-- A small button at the top's right end, an icon dim until the mouse is on it (close, the settings): x
-- from the window's right edge, y from its top (the top's first row: Header.lua, ns.header_y).
function look.head_button(frame, texture, x, tip, y)
    local button = CreateFrame('Button', nil, frame)
    button:SetSize(16, 16)
    button:SetPoint('RIGHT', frame, 'TOPRIGHT', x, y or ns.header_y())
    button.icon = button:CreateTexture(nil, 'ARTWORK')
    button.icon:SetAllPoints()
    button.icon:SetTexture(texture)
    button.icon:SetVertexColor(.7, .7, .7)
    button:SetScript('OnEnter', function(self)
        self.icon:SetVertexColor(1, 1, 1)
        GameTooltip:SetOwner(self, 'ANCHOR_BOTTOMRIGHT')
        GameTooltip:SetText(tip, 1, 1, 1)
        GameTooltip:Show()
    end)
    button:SetScript('OnLeave', function(self)
        self.icon:SetVertexColor(.7, .7, .7)
        GameTooltip:Hide()
    end)
    return button
end

-- a flat grey button with its words in the middle ("Classic AH"): .label
function look.flat_button(parent, width, height, words)
    local button = CreateFrame('Button', nil, parent)
    button:SetSize(width, height)
    local grey = fill(button, 1, 1, 1, .08)
    grey:SetAllPoints()
    local lit = fill(button, 1, 1, 1, .08, 'HIGHLIGHT')
    lit:SetAllPoints()
    button.label = text(button, 'GameFontHighlightSmall', 'CENTER')
    button.label:SetAllPoints()
    button.label:SetText(words or '')
    return button
end

-- A text box on a dark ground, with grey words in it while it is empty (.ghost); Escape lets it go.
-- changed(self, by_hand): after each change of its text, where given.
function look.edit_box(parent, width, ghost, changed)
    local box = CreateFrame('EditBox', nil, parent)
    box:SetSize(width, 20)
    box:SetFontObject('GameFontHighlight')
    box:SetAutoFocus(false)
    box:SetMaxLetters(60)
    box:SetTextInsets(6, 6, 0, 0)
    local dark = fill(box, 0, 0, 0, .5)
    dark:SetAllPoints()
    box.ghost = text(box, 'GameFontDisable')
    box.ghost:SetPoint('LEFT', 6, 0)
    box.ghost:SetText(ghost or '')
    box:SetScript('OnTextChanged', function(self, by_hand)
        self.ghost:SetShown((self:GetText() or '') == '')
        if changed then
            changed(self, by_hand)
        end
    end)
    box:SetScript('OnEscapePressed', box.ClearFocus)
    return box
end

-- the line under a table's headings
function look.head_line(heads)
    local under = fill(heads, 1, 1, 1, .08)
    under:SetPoint('BOTTOMLEFT')
    under:SetPoint('BOTTOMRIGHT')
    under:SetHeight(1)
    return under
end

-- a row's ground: every second one a faint stripe, the chosen one gold (.chosen, hidden or shown by
-- whoever draws it), the one under the mouse lighter
function look.row_ground(row, index)
    if index % 2 == 0 then
        local stripe = fill(row, 1, 1, 1, .025)
        stripe:SetAllPoints()
    end
    row.chosen = fill(row, 1, .82, 0, .14, 'BORDER')
    row.chosen:SetAllPoints()
    local hover = fill(row, 1, 1, 1, .06, 'HIGHLIGHT')
    hover:SetAllPoints()
end

dash.look = look
