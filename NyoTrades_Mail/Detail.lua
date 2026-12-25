-- The mail chosen, at the window's right: sender and subject, beside a player's name "Reply" (Send.lua); its
-- text, or for an auction house's mail the figures of its invoice; its items, with the game's own item tooltip
-- under the mouse; and its buttons: the gold, the items, and returned or deleted, whichever of the two the game
-- allows (InboxItemCanDelete). Hidden while the player writes a mail, and no text is asked for then.
-- An auction house's mail has no text worth asking for, and none is asked for: so it stays unread, and its time
-- left as it was, by which the ledger knows it. The text of a crafting order (Retail) the game's window makes
-- itself of parts; ours says to look there.
local _, ns = ...
local nt = ns.nt
local L = ns.L
local state = ns.state

local ipairs, pcall, tonumber, type, format, floor, max, min = ipairs, pcall, tonumber, type, string.format, math.floor, math.max, math.min

local look, dash = nt.window_look, nt.window_dash
local text, fill = dash.text, dash.fill
local RED, GRAY, QUESTION_MARK = dash.RED, dash.GRAY, dash.QUESTION_MARK

-- the places of a mail's items: the most a mail has, eight in a row
local SLOTS, IN_ROW, SLOT, GAP = 16, 8, 36, 5
local FIGURES, FIGURE_HEIGHT = 5, 20
local BODY_TOP = 52
-- "Reply", and the width of the sender's line it takes its room from
local REPLY_WIDTH, REPLY_HEIGHT = 80, 18
local line_width
local side

local function show_item(self)
    if not (self.index and self.slot) then
        return
    end
    GameTooltip:SetOwner(self, 'ANCHOR_RIGHT')
    if type(GameTooltip.SetInboxItem) == 'function' and pcall(GameTooltip.SetInboxItem, GameTooltip, self.index, self.slot) then
        GameTooltip:Show()
    else
        GameTooltip:Hide()
    end
end

local function build_slots(width, height)
    side.slots = {}
    local gap = min(GAP, floor((width - IN_ROW * SLOT) / (IN_ROW - 1)))
    for i = 1, SLOTS do
        local slot = CreateFrame('Button', nil, side)
        slot:SetSize(SLOT, SLOT)
        slot:SetPoint('TOPLEFT', ((i - 1) % IN_ROW) * (SLOT + gap), -(height - 30 - 2 * (SLOT + 4) + floor((i - 1) / IN_ROW) * (SLOT + 4)))
        slot.icon = slot:CreateTexture(nil, 'ARTWORK')
        slot.icon:SetAllPoints()
        slot.icon:SetTexCoord(.08, .92, .08, .92)
        slot.count = text(slot, 'NumberFontNormal', 'RIGHT')
        slot.count:SetPoint('BOTTOMRIGHT', -2, 2)
        local lit = fill(slot, 1, 1, 1, .15, 'HIGHLIGHT')
        lit:SetAllPoints()
        slot:SetScript('OnEnter', show_item)
        slot:SetScript('OnLeave', function()
            GameTooltip:Hide()
        end)
        slot:SetScript('OnClick', function(self)
            if self.slot then
                ns.take_items(self.slot)
            end
        end)
        side.slots[i] = slot
    end
end

function ns.build_detail(frame, x, y, width, height)
    side = CreateFrame('Frame', nil, frame)
    side:SetSize(width, height)
    side:SetPoint('TOPLEFT', x, -y)
    frame.detail = side
    side.pick = text(side, 'GameFontDisable')
    side.pick:SetPoint('TOPLEFT', 0, -4)
    side.pick:SetText(L.PICK)
    side.subject = text(side, 'GameFontNormal')
    side.subject:SetPoint('TOPLEFT', 0, -2)
    side.subject:SetWidth(width)
    side.sender = text(side, 'GameFontHighlightSmall')
    side.sender:SetPoint('TOPLEFT', 0, -22)
    side.sender:SetWidth(width)
    line_width = width
    side.reply = ns.button(side, REPLY_WIDTH, L.REPLY, function()
        if state.chosen then
            ns.reply(state.chosen)
        end
    end)
    side.reply:SetSize(REPLY_WIDTH, REPLY_HEIGHT)
    side.reply:SetPoint('TOPRIGHT', 0, -21)
    local under = look.head_line(side)
    under:ClearAllPoints()
    under:SetPoint('TOPLEFT', 0, -42)
    under:SetPoint('TOPRIGHT', 0, -42)
    -- the text, longer than its room now and then: the wheel moves it
    local scroll = CreateFrame('ScrollFrame', nil, side)
    scroll:SetPoint('TOPLEFT', 0, -BODY_TOP)
    scroll:SetSize(width, height - BODY_TOP - 30 - 2 * (SLOT + 4) - 8)
    local page = CreateFrame('Frame', nil, scroll)
    page:SetSize(width, 10)
    scroll:SetScrollChild(page)
    side.body = text(page, 'GameFontHighlight')
    side.body:SetWordWrap(true)
    side.body:SetPoint('TOPLEFT', 0, 0)
    side.body:SetWidth(width)
    scroll:EnableMouseWheel(true)
    scroll:SetScript('OnMouseWheel', function(self, delta)
        local most = tonumber((self:GetVerticalScrollRange())) or 0
        local at = tonumber((self:GetVerticalScroll())) or 0
        self:SetVerticalScroll(max(0, min(most, at - delta * 30)))
    end)
    side.scroll, side.page = scroll, page
    side.figures = {}
    for i = 1, FIGURES do
        local figure = CreateFrame('Frame', nil, side)
        figure:SetSize(width, FIGURE_HEIGHT)
        figure:SetPoint('TOPLEFT', 0, -(BODY_TOP + (i - 1) * FIGURE_HEIGHT))
        figure.label = text(figure, 'GameFontDisable')
        figure.label:SetPoint('LEFT')
        figure.value = text(figure, nil, 'RIGHT')
        figure.value:SetPoint('RIGHT')
        side.figures[i] = figure
    end
    build_slots(width, height)
    side.gold = ns.button(side, 100, L.TAKE_GOLD, function()
        ns.take_gold()
    end)
    side.gold:SetPoint('BOTTOMLEFT', 0, 0)
    side.items = ns.button(side, 114, L.TAKE_ITEMS, function()
        ns.take_items()
    end)
    side.items:SetPoint('LEFT', side.gold, 'RIGHT', 6, 0)
    side.away = ns.button(side, 98, '', function()
        if side.returns then
            ns.return_mail()
        else
            ns.delete_mail()
        end
    end)
    side.away:SetPoint('BOTTOMRIGHT', 0, 0)
end

-- the figures of an auction's mail: {{label, value}}
local function figures_of(auction)
    if auction.kind == 'bought' then
        return {{L.PAID, nt.money(auction.price)}}
    elseif auction.kind ~= 'sold' and auction.kind ~= 'pending' then
        return {}
    end
    local figures = {{L.PRICE, nt.money(auction.price)}, {L.DEPOSIT, nt.money(auction.deposit)}, {L.CUT, RED .. '-' .. nt.money(auction.cut) .. '|r'},
        {L.PAYOUT, nt.money(ns.payout(auction))}}
    if auction.kind == 'pending' and auction.hour then
        figures[5] = {L.DUE, format('%02d:%02d', auction.hour, auction.minute or 0)}
    end
    return figures
end

local function draw_slots(mail)
    local shown = 0
    for at = 1, SLOTS do
        local name, id, icon, count = ns.ask('GetInboxItem', mail.index, at)
        if mail.items > 0 and (name or ns.ask('HasInboxItem', mail.index, at)) then
            shown = shown + 1
            local slot = side.slots[shown]
            slot.index, slot.slot, slot.item = mail.index, at, id
            slot.icon:SetTexture(icon or QUESTION_MARK)
            slot.count:SetText((tonumber(count) or 1) > 1 and count or '')
            slot:Show()
        end
    end
    for i = shown + 1, SLOTS do
        local slot = side.slots[i]
        slot.index, slot.slot = nil, nil
        slot:Hide()
    end
end

function ns.draw_detail()
    side:SetShown(not state.compose)
    if state.compose then
        return
    end
    local mail = state.chosen
    side.pick:SetShown(mail == nil)
    for _, part in ipairs({side.subject, side.sender, side.scroll, side.away}) do
        part:SetShown(mail ~= nil)
    end
    side.gold:SetShown(mail ~= nil and mail.money > 0)
    side.items:SetShown(mail ~= nil and mail.items > 0)
    local replies = mail ~= nil and mail.can_reply
    side.reply:SetShown(replies)
    side.sender:SetWidth(line_width - (replies and REPLY_WIDTH + 6 or 0))
    if not mail then
        ns.wipe_detail()
        return
    end
    side.subject:SetText(mail.auction and ns.kind_text(mail.auction) or mail.subject)
    side.sender:SetText((mail.sender or L.UNKNOWN_SENDER) .. (mail.cod > 0 and '  ' .. L.COD .. ': ' .. RED .. nt.money(mail.cod) .. '|r' or ''))
    local figures = mail.auction and figures_of(mail.auction) or {}
    for i, figure in ipairs(side.figures) do
        figure:SetShown(figures[i] ~= nil)
        if figures[i] then
            figure.label:SetText(figures[i][1])
            figure.value:SetText(figures[i][2])
        end
    end
    local words = ''
    if not mail.auction then
        -- (a mail read for the first time may be given less time by the game)
        if not mail.read then
            ns.may_age(mail)
        end
        local body, _, _, _, _, order = ns.ask('GetInboxText', mail.index)
        words = order and GRAY .. L.ORDER .. '|r' or body or ''
    end
    if side.body.words ~= words then
        side.body.words = words
        side.body:SetText(words)
        side.page:SetHeight(max(10, tonumber((side.body:GetStringHeight())) or 10))
        side.scroll:SetVerticalScroll(0)
    end
    draw_slots(mail)
    side.items.label:SetText(mail.cod > 0 and L.TAKE_COD or L.TAKE_ITEMS)
    side.returns = not ns.ask('InboxItemCanDelete', mail.index)
    side.away.label:SetText(side.returns and L.RETURN or L.DELETE)
    for _, button in ipairs({side.gold, side.items, side.away, side.reply}) do
        ns.set_off(button, ns.busy())
    end
end

-- nothing of a mail left in it
function ns.wipe_detail()
    side.subject:SetText('')
    side.sender:SetText('')
    side.body.words = nil
    side.body:SetText('')
    for _, part in ipairs(side.figures) do
        part:Hide()
    end
    for _, slot in ipairs(side.slots) do
        slot.index, slot.slot = nil, nil
        slot:Hide()
    end
end
