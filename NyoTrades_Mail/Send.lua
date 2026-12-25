-- Writing a mail: the form in the place of the mail chosen (Detail.lua), shown while the player writes
-- (state.compose), and the sending. From the top: recipient, with names under it as he is typed; subject; text;
-- twelve places for items; a line that says how to attach one, or in red why the amount will not do; gold sent
-- along or cash on delivery, the amount, the postage; Send and Discard. A click on a mail in the list hides the
-- form and keeps what is written; closing the mailbox or the game's window chosen (Classic) forgets the texts.
--
-- The items lie with the game, which knows one mail being written: it attaches an item right-clicked in the
-- bags while it is told that a page for sending is shown (SetSendMailShowing), so exactly while the form is.
-- Nothing of the game's own page is used, nor the game's list of names, its fields for money or its dialogs:
-- they share frames with the chat, and an addon in them taints those.
--
-- A mail is sent by one click and once: from it on "sending" holds, the Send button and the list's actions off,
-- till the game answers: MAIL_SEND_SUCCESS (the form emptied), MAIL_FAILED (said, the form kept), or the mailbox
-- closes. No answer, no second mail: gold is at stake, and a button that stays off the lesser evil.
-- One case ends otherwise. Gold or items for a stranger the game asks about first, in a dialog of its own
-- (SECURE_TRANSFER_CONFIRM_SEND_MAIL); a "no" there tells nobody (SECURE_TRANSFER_CANCEL, where it comes, ends
-- the sending at once). But as that dialog closes, by yes or no, the game turns its own Send button on again
-- (SendMailFrame_EnableSendMailButton, only watched here). So from that moment, and only after that question
-- about our mail, the sending ends when the game works on no command and ANSWER seconds have brought no answer:
-- no laxer than the game, which waits for nothing. A success that comes later is still said, and empties the form
-- where it holds just what was sent: that is remembered till then, or till the mailbox closes.
local _, ns = ...
local nt = ns.nt
local L = ns.L
local state = ns.state

local ipairs, pcall, tonumber, type, format, floor, max, min = ipairs, pcall, tonumber, type, string.format, math.floor, math.max, math.min
local huge = math.huge

local look, dash = nt.window_look, nt.window_dash
local text, fill = dash.text, dash.fill
local RED, GRAY, QUESTION_MARK = dash.RED, dash.GRAY, dash.QUESTION_MARK

-- the places of a mail's items, six in a row
local SLOTS, IN_ROW, SLOT, GAP = 12, 6, 36, 5
-- the most letters of each, as in the game's window
local TO_LETTERS, SUBJECT_LETTERS, BODY_LETTERS = 77, 64, 500
-- from the form's top (it is 412 high): the subject, the text and its height, the items, the line under them, the
-- choice of gold or cash on delivery, the amount
local SUBJECT_TOP, BODY_TOP, BODY_HEIGHT, SLOTS_TOP = 26, 52, 172, 230
local HINT_TOP, CHOICE_TOP, AMOUNT_TOP = 312, 334, 360
local LABEL_WIDTH, FIELD_LEFT = 72, 76
local INSET = 6
-- the names shown under the recipient at most
local NAMES, NAME_HEIGHT = 5, 20
local SILVER, GOLD = 100, 10000
-- the most gold of cash on delivery where the game does not say
local MOST_COD = 10000
-- seconds: how long after the game's own question an answer is waited for; how long after a failure the game's
-- words for it are waited for, and how long before it they may have come; between two looks at a command the game
-- works on
local ANSWER, WORDS, BEFORE, AGAIN = 2, .1, .5, .2

local EVENTS = {'MAIL_FAILED', 'MAIL_SEND_SUCCESS', 'MAIL_SEND_INFO_UPDATE', 'MAIL_LOCK_SEND_ITEMS', 'MAIL_UNLOCK_SEND_ITEMS',
    'SECURE_TRANSFER_CONFIRM_SEND_MAIL', 'SECURE_TRANSFER_CANCEL'}

local form
-- the subject as last set by the items (nil: none)
local title
-- cash on delivery chosen, not gold sent along
local cod = false
-- the mail being sent: {draft (what the form held: snapshot), asked (the game asked about a stranger), closed (its
-- dialog went), failed (when), message, heard (the game's last words, and when)}; nil: none
local sending
-- what was sent by a sending given up after the game's question: its success may still come; nil: none
local late
-- the game asks about an item that loses its refund, in its own dialog
local locked = false
-- the names shown, the one marked, whether by the player (the arrow keys)
local names, marked, picked = {}, 0, false
local looking = false

function ns.sending()
    return sending ~= nil
end

local function trim(words)
    return words:match('^%s*(.-)%s*$')
end
local function words_of(box)
    return box:GetText() or ''
end
local function digits(box)
    return tonumber(words_of(box):match('^%d+$')) or 0
end
local function amount()
    return digits(form.gold) * GOLD + digits(form.silver) * SILVER + digits(form.copper)
end

-- Whether a mail can be sent, and what about its amount stands against it (a text's key; nil: nothing).
-- draft: {to, subject, items (how many), cod (cash on delivery), cod_on (the game allows it), amount, most (of
-- cash on delivery), postage, own (the player's gold)}, all money in copper
function ns.can_send(draft)
    local reason
    if draft.cod and draft.amount == 0 then
        reason = 'S_COD_AMOUNT'
    elseif draft.cod and draft.amount > draft.most then
        reason = 'S_COD_MAX'
    elseif draft.postage + (draft.cod and 0 or draft.amount) > draft.own then
        reason = 'FAILED_GOLD'
    end
    local ok = reason == nil and trim(draft.to) ~= '' and trim(draft.subject) ~= '' and (not draft.cod or draft.items > 0 and draft.cod_on)
    return ok, reason
end

local function attached()
    local n = 0
    for i = 1, SLOTS do
        n = n + (ns.ask('HasSendMailItem', i) and 1 or 0)
    end
    return n
end

local function read_draft()
    return {to = words_of(form.to), subject = words_of(form.subject), items = attached(), cod = cod, cod_on = ns.ask('IsCODEnabled') ~= false,
        amount = amount(), most = (tonumber(MAX_COD_AMOUNT) or MOST_COD) * GOLD, postage = tonumber((ns.ask('GetSendMailPrice'))) or 0,
        own = tonumber((ns.ask('GetMoney'))) or huge}
end

-- all the form holds but the items, and whether it holds just that still
local function snapshot()
    local draft = {cod = cod}
    for i, box in ipairs(form.boxes) do
        draft[i] = words_of(box)
    end
    return draft
end
local function unchanged(draft)
    for i, box in ipairs(form.boxes) do
        if draft[i] ~= words_of(box) then
            return false
        end
    end
    return draft.cod == cod
end

local function is_empty()
    for _, box in ipairs(form.boxes) do
        if words_of(box) ~= '' then
            return false
        end
    end
    return not cod and attached() == 0
end

local function drop_focus()
    for _, box in ipairs(form.boxes) do
        box:ClearFocus()
    end
end

-- the fields written in, or not while a mail is being sent
local function set_open(on)
    for _, box in ipairs(form and form.boxes or {}) do
        box:SetEnabled(on)
    end
end

-- Whether our field may take the keyboard: nobody has it, one of ours, or a box not to be seen (the game's
-- hidden one); not from another the player writes in, the chat's.
local function may_focus()
    if not ns.api('GetCurrentKeyboardFocus') then
        return true
    end
    local now = ns.ask('GetCurrentKeyboardFocus')
    if now == nil then
        return true
    end
    for _, box in ipairs(form.boxes) do
        if box == now then
            return true
        end
    end
    local ok, seen = pcall(now.IsVisible, now)
    return ok and not seen
end

-- the names under the recipient

local function hide_names()
    names, marked, picked = {}, 0, false
    form.names:Hide()
end

local function mark(at)
    marked = at
    for i, row in ipairs(form.names.rows) do
        row.mark:SetShown(i == marked)
    end
end

-- the names the game knows for what is typed (friends, guild, own characters): shown, never kept
local function show_names()
    local typed = words_of(form.to)
    local filter = type(AUTOCOMPLETE_LIST) == 'table' and AUTOCOMPLETE_LIST.MAIL
    if typed == '' or type(filter) ~= 'table' then
        hide_names()
        return
    end
    local at = tonumber((form.to:GetUTF8CursorPosition())) or #typed
    local found = ns.ask('GetAutoCompleteResults', typed, NAMES, at, true, filter.include, filter.exclude)
    names, picked = {}, false
    local same = 1
    for _, one in ipairs(type(found) == 'table' and found or {}) do
        local name = type(one) == 'table' and one.name
        if type(name) == 'string' and #names < NAMES then
            names[#names + 1] = name
            -- (a name typed in full is the one meant, not a longer one that begins like it)
            if name:lower() == typed:lower() then
                same = #names
            end
        end
    end
    if #names == 0 or #names == 1 and names[1] == typed then
        hide_names()
        return
    end
    for i, row in ipairs(form.names.rows) do
        row.label:SetText(names[i] and (ns.ask('Ambiguate', names[i], 'mail') or names[i]) or '')
        row:SetShown(names[i] ~= nil)
    end
    form.names:SetSize(form.names.wide, #names * NAME_HEIGHT)
    mark(same)
    form.names:Show()
end

-- a name of the list into the field, as the game writes it there
local function take_name(at)
    local name = names[at]
    if name then
        name = ns.ask('Ambiguate', name, 'none') or name
        hide_names()
        form.to:SetText(name)
        form.to:SetCursorPosition(#name)
        form.to:SetFocus()
    end
end

-- the items

-- the places drawn as the game has them; how many hold something, and what the first gives as a subject
local function draw_slots()
    local n, first = 0, nil
    for i, slot in ipairs(form.slots) do
        slot.held = ns.ask('HasSendMailItem', i) and true or false
        local name, icon, count, _
        if slot.held then
            name, _, icon, count = ns.ask('GetSendMailItem', i)
            n, count = n + 1, tonumber(count) or 1
            first = first or name and (count > 1 and name .. ' (' .. count .. ')' or name)
        end
        slot.icon:SetTexture(slot.held and (icon or QUESTION_MARK) or nil)
        slot.icon:SetShown(slot.held)
        slot.count:SetText(slot.held and count > 1 and count or '')
    end
    return n, first
end

-- The items changed: an empty subject, or one that came from an item, is named after the first of them, as in
-- the game's window. With none left there is no cash on delivery, and its amount goes with it: it must not turn
-- into gold sent along.
local function follow_items(n, first)
    local now = words_of(form.subject)
    if n > 0 then
        if now == '' or now == title then
            title = first
            form.subject:SetText(first or '')
        end
        return
    end
    if title and now == title then
        form.subject:SetText('')
    end
    title = nil
    if cod then
        cod = false
        for _, box in ipairs({form.gold, form.silver, form.copper}) do
            box:SetText('')
        end
    end
end
-- (While a mail is being sent its items may be gone from here, and come back. Gone with one whose success is still
-- to come, what they change here is no change of the player's.)
local function slots_changed()
    local n, first = draw_slots()
    if not sending then
        local same = late and unchanged(late)
        follow_items(n, first)
        if same then
            late = snapshot()
        end
    end
end

local function click_slot(...)
    if not sending then
        ns.act('ClickSendMailItemButton', ...)
    end
end
-- an item on the cursor let go over the form: into the first free place
local function drop()
    if ns.ask('CursorHasItem') then
        click_slot()
        return true
    end
end

local function show_item(self)
    if self.held and type(GameTooltip.SetSendMailItem) == 'function' then
        GameTooltip:SetOwner(self, 'ANCHOR_RIGHT')
        if pcall(GameTooltip.SetSendMailItem, GameTooltip, self.at) then
            GameTooltip:Show()
        else
            GameTooltip:Hide()
        end
    end
end

-- built once, with the window

local function build_fields(frame, width)
    local function changed()
        ns.draw_form()
    end
    local function field(words, y, letters, on_change)
        local label = text(form, 'GameFontDisable')
        label:SetPoint('TOPLEFT', 0, -(y + 3))
        label:SetWidth(LABEL_WIDTH)
        label:SetText(words)
        local box = look.edit_box(form, width - FIELD_LEFT, nil, on_change)
        box:SetPoint('TOPLEFT', FIELD_LEFT, -y)
        box:SetMaxLetters(letters)
        return box
    end
    form.to = field(L.TO, 0, TO_LETTERS, function(_, by_hand)
        if by_hand then
            show_names()
        else
            hide_names()
        end
        ns.draw_form()
    end)
    form.subject = field(L.COL_SUBJECT, SUBJECT_TOP, SUBJECT_LETTERS, changed)

    local ground = CreateFrame('Frame', nil, form)
    ground:SetSize(width, BODY_HEIGHT)
    ground:SetPoint('TOPLEFT', 0, -BODY_TOP)
    fill(ground, 0, 0, 0, .5):SetAllPoints()
    local seen = BODY_HEIGHT - 2 * INSET
    local scroll = CreateFrame('ScrollFrame', nil, ground)
    scroll:SetSize(width - 2 * INSET, seen)
    scroll:SetPoint('TOPLEFT', INSET, -INSET)
    local body = CreateFrame('EditBox', nil, scroll)
    body:SetMultiLine(true)
    body:SetSize(width - 2 * INSET, seen)
    body:SetFontObject('GameFontHighlight')
    body:SetAutoFocus(false)
    body:SetMaxLetters(BODY_LETTERS)
    body:SetScript('OnEscapePressed', body.ClearFocus)
    scroll:SetScrollChild(body)
    local ghost = text(ground, 'GameFontDisable')
    ghost:SetPoint('TOPLEFT', INSET, -INSET)
    ghost:SetText(L.BODY)
    body:SetScript('OnTextChanged', function(self)
        ghost:SetShown(words_of(self) == '')
    end)
    -- (the line written on kept in sight: y is its top, from the text's top down)
    body:SetScript('OnCursorChanged', function(_, _, y, _, high)
        local at, top = tonumber((scroll:GetVerticalScroll())) or 0, -y
        scroll:UpdateScrollChildRect()
        if top < at then
            scroll:SetVerticalScroll(max(0, top))
        elseif top + high > at + seen then
            scroll:SetVerticalScroll(top + high - seen)
        end
    end)
    scroll:EnableMouseWheel(true)
    scroll:SetScript('OnMouseWheel', function(self, delta)
        local most = tonumber((self:GetVerticalScrollRange())) or 0
        local at = tonumber((self:GetVerticalScroll())) or 0
        self:SetVerticalScroll(max(0, min(most, at - delta * 30)))
    end)
    -- (a click under a short text writes on in it)
    scroll:EnableMouse(true)
    scroll:SetScript('OnMouseUp', function()
        if not drop() and not sending then
            body:SetFocus()
        end
    end)
    scroll:SetScript('OnReceiveDrag', drop)
    ns.pass_drag(scroll, frame)
    form.body, form.scroll, form.ghost = body, scroll, ghost

    -- the amount: a field a coin
    local x = 0
    for _, coin in ipairs({{'gold', 64, 7, 'Gold'}, {'silver', 34, 2, 'Silver'}, {'copper', 34, 2, 'Copper'}}) do
        local box = look.edit_box(form, coin[2], nil, changed)
        box:SetNumeric(true)
        box:SetMaxLetters(coin[3])
        box:SetPoint('TOPLEFT', x, -AMOUNT_TOP)
        local icon = form:CreateTexture(nil, 'ARTWORK')
        icon:SetSize(12, 12)
        icon:SetPoint('LEFT', box, 'RIGHT', 2, 0)
        icon:SetTexture([[Interface\MoneyFrame\UI-]] .. coin[4] .. 'Icon')
        form[coin[1]] = box
        x = x + coin[2] + 20
    end
end

local function build_names(width)
    local list = CreateFrame('Frame', nil, form)
    list:Hide()
    list.wide = width - FIELD_LEFT
    list:SetPoint('TOPLEFT', FIELD_LEFT, -22)
    list:SetFrameLevel((tonumber((form:GetFrameLevel())) or 0) + 20)
    list:EnableMouse(true)
    fill(list, .13, .13, .15, 1):SetAllPoints()
    list.rows = {}
    for i = 1, NAMES do
        local row = CreateFrame('Button', nil, list)
        row:SetSize(list.wide, NAME_HEIGHT)
        row:SetPoint('TOPLEFT', 0, -(i - 1) * NAME_HEIGHT)
        row.mark = fill(row, 1, .82, 0, .14, 'BORDER')
        row.mark:SetAllPoints()
        fill(row, 1, 1, 1, .06, 'HIGHLIGHT'):SetAllPoints()
        row.label = text(row)
        row.label:SetPoint('LEFT', 6, 0)
        row.label:SetPoint('RIGHT', -6, 0)
        row:SetScript('OnClick', function()
            take_name(i)
        end)
        list.rows[i] = row
    end
    form.names = list
end

-- Tab goes from field to field, with Shift back; Enter on to the next, but for the text, where it is a new line.
-- In the recipient's field Tab completes to the name marked; Enter takes it only where the player marked it or
-- typed it in full: else what is typed stands, for it may be another's name.
local function build_keys()
    local order = {form.to, form.subject, form.body, form.gold, form.silver, form.copper}
    form.boxes = order
    for i, box in ipairs(order) do
        box:SetScript('OnTabPressed', function()
            local back = ns.ask('IsShiftKeyDown')
            if box == form.to and names[marked] and not back then
                take_name(marked)
            else
                order[(i - 1 + (back and -1 or 1)) % #order + 1]:SetFocus()
            end
        end)
        if box ~= form.body then
            box:SetScript('OnEnterPressed', function()
                if box == form.to and names[marked] and (picked or names[marked]:lower() == words_of(box):lower()) then
                    take_name(marked)
                elseif order[i + 1] then
                    order[i + 1]:SetFocus()
                else
                    box:ClearFocus()
                end
            end)
        end
        if i > 3 then
            box:SetScript('OnEditFocusLost', function(self)
                self:HighlightText(0, 0)
            end)
        end
        box:SetScript('OnEditFocusGained', function(self)
            if box ~= form.to then
                hide_names()
            end
            -- (a number is written anew)
            if i > 3 then
                self:HighlightText()
            end
        end)
    end
    form.to:SetAltArrowKeyMode(false)
    form.to:SetScript('OnArrowPressed', function(_, key)
        if #names > 0 and (key == 'UP' or key == 'DOWN') then
            mark((marked - 1 + (key == 'UP' and -1 or 1)) % #names + 1)
            picked = true
        end
    end)
    form.to:SetScript('OnEscapePressed', function(self)
        hide_names()
        self:ClearFocus()
    end)
    -- (a click on a name takes the focus away before it counts: the list stays for it)
    form.to:SetScript('OnEditFocusLost', function()
        if not form.names:IsMouseOver() then
            hide_names()
        end
    end)
end

local function build_slots()
    form.slots = {}
    for i = 1, SLOTS do
        local slot = CreateFrame('Button', nil, form)
        slot.at = i
        slot:SetSize(SLOT, SLOT)
        slot:SetPoint('TOPLEFT', ((i - 1) % IN_ROW) * (SLOT + GAP), -(SLOTS_TOP + floor((i - 1) / IN_ROW) * (SLOT + 4)))
        fill(slot, 1, 1, 1, .06):SetAllPoints()
        slot.icon = slot:CreateTexture(nil, 'ARTWORK')
        slot.icon:SetAllPoints()
        slot.icon:SetTexCoord(.08, .92, .08, .92)
        slot.count = text(slot, 'NumberFontNormal', 'RIGHT')
        slot.count:SetPoint('BOTTOMRIGHT', -2, 2)
        fill(slot, 1, 1, 1, .15, 'HIGHLIGHT'):SetAllPoints()
        slot:RegisterForClicks('LeftButtonUp', 'RightButtonUp')
        slot:SetScript('OnClick', function(_, button)
            GameTooltip:Hide()
            if button == 'RightButton' then
                click_slot(i, true)
            else
                click_slot(i)
            end
        end)
        slot:SetScript('OnReceiveDrag', function()
            click_slot(i)
        end)
        slot:SetScript('OnEnter', show_item)
        slot:SetScript('OnLeave', function()
            GameTooltip:Hide()
        end)
        form.slots[i] = slot
    end
end

function ns.build_form(frame, x, y, width, height)
    form = CreateFrame('Frame', nil, frame)
    form:Hide()
    form:SetSize(width, height)
    form:SetPoint('TOPLEFT', x, -y)
    frame.form = form
    form:EnableMouse(true)
    form:SetScript('OnMouseUp', drop)
    form:SetScript('OnReceiveDrag', drop)
    ns.pass_drag(form, frame)
    build_fields(frame, width)
    build_slots()
    build_names(width)
    build_keys()
    form.hint = text(form, 'GameFontHighlightSmall')
    form.hint:SetPoint('TOPLEFT', 0, -HINT_TOP)
    form.hint:SetWidth(width)
    -- one of the two chosen, marked in gold as a row of the list. Cash on delivery is off without an item, as
    -- in the game's window, and where the game has turned it off: a click on it then says why (a button that
    -- only stays dead looks broken), in the game's own words where it has some
    local function choice(words, on_delivery)
        local button = look.flat_button(form, 110, 20, words)
        button:SetScript('OnClick', function(self)
            if sending then
                return
            end
            if self.off then
                local why = L.COD_ITEM
                if ns.ask('IsCODEnabled') == false then
                    why = type(COD_DISABLED) == 'string' and COD_DISABLED ~= '' and COD_DISABLED or L.COD_OFF
                end
                -- (an amount typed stays what it was: gold sent along; said, for gold is at stake)
                ns.notice(L.COD, amount() > 0 and why .. ' ' .. L.COD_GOLD or why)
                return
            end
            cod = on_delivery
            ns.draw_form()
        end)
        button.chosen = fill(button, 1, .82, 0, .14, 'BORDER')
        button.chosen:SetAllPoints()
        return button
    end
    form.with_gold, form.on_delivery = choice(L.SEND_GOLD, false), choice(L.COD, true)
    form.with_gold:SetPoint('TOPLEFT', 0, -CHOICE_TOP)
    form.on_delivery:SetPoint('LEFT', form.with_gold, 'RIGHT', 6, 0)
    form.postage = text(form, 'GameFontHighlightSmall', 'RIGHT')
    form.postage:SetPoint('TOPRIGHT', 0, -(AMOUNT_TOP + 4))
    form.postage:SetWidth(130)
    form.send = ns.button(form, 110, L.SEND, function()
        ns.send()
    end)
    form.send:SetPoint('BOTTOMLEFT', 0, 0)
    form.discard = ns.button(form, 110, L.DISCARD, function()
        ns.discard()
    end)
    form.discard:SetPoint('BOTTOMRIGHT', 0, 0)
end

-- shown while the player writes, as the game has the items and the player the gold by now
function ns.draw_form()
    form:SetShown(state.compose == true)
    if not state.compose then
        return
    end
    draw_slots()
    local draft = read_draft()
    local ok, reason = ns.can_send(draft)
    form.with_gold.chosen:SetShown(not cod)
    form.on_delivery.chosen:SetShown(cod)
    ns.set_off(form.on_delivery, draft.items == 0 or not draft.cod_on)
    form.postage:SetText(L.POSTAGE .. ': ' .. nt.money(draft.postage))
    form.hint:SetText(reason and RED .. format(L[reason], nt.money(draft.most)) .. '|r' or GRAY .. L.ATTACH_HINT .. '|r')
    local pending = ns.ask('IsCommandPending')
    ns.set_off(form.send, not ok or locked or pending or ns.busy())
    ns.set_off(form.discard, sending ~= nil)
    -- (the game does not tell when it is done with a command: looked at again)
    if pending and not looking then
        looking = true
        C_Timer.After(AGAIN, function()
            looking = false
            ns.draw_form()
        end)
    end
end

-- nothing written left in it (the items lie with the game)
function ns.wipe_form()
    title, cod = nil, false
    for _, box in ipairs(form.boxes) do
        box:SetText('')
    end
    form.scroll:SetVerticalScroll(0)
    hide_names()
    for _, row in ipairs(form.names.rows) do
        row.label:SetText('')
    end
end

-- in and out of it

local function open_form()
    ns.dialog_close()
    state.compose = true
    ns.act('SetSendMailShowing', true)
    slots_changed()
    ns.draw()
end

-- "Write mail": the form, as it was left
function ns.write_mail()
    open_form()
    if not sending then
        local box = words_of(form.to) == '' and form.to or form.body
        box:SetFocus()
    end
end

-- the items back in the bags, the texts, the amount and the choice gone
local function empty_form()
    for i = 1, SLOTS do
        if ns.ask('HasSendMailItem', i) then
            ns.act('ClickSendMailItemButton', i, true)
        end
    end
    ns.wipe_form()
end

-- The form for an answer to a mail, always begun empty: gold or items meant for another must not go to its sender.
-- So where something is written already, the player is asked first.
function ns.reply(mail)
    if sending or not mail.can_reply then
        return
    end
    local function answer()
        if sending then
            return
        end
        empty_form()
        local prefix = (type(MAIL_REPLY_PREFIX) == 'string' and MAIL_REPLY_PREFIX or 'RE:') .. ' '
        form.to:SetText(mail.sender)
        form.subject:SetText(mail.subject:sub(1, #prefix) == prefix and mail.subject or prefix .. mail.subject)
        open_form()
        form.body:SetFocus()
    end
    if is_empty() then
        answer()
    else
        ns.confirm({title = L.REPLY, sentence = L.REPLY_ASK, yes = L.REPLY, on_yes = answer})
    end
end

-- the form hidden, what is written in it kept
function ns.leave_form()
    if state.compose then
        state.compose = nil
        ns.act('SetSendMailShowing', false)
        drop_focus()
        hide_names()
        form:Hide()
    end
end

-- "Discard"
function ns.discard()
    if sending then
        return
    end
    empty_form()
    ns.leave_form()
    ns.draw()
end

-- the sending

-- the game's red words, heard only while a mail is being sent
local function hear_words(on)
    local frame = ns.frame
    if frame then
        pcall(on and frame.RegisterEvent or frame.UnregisterEvent, frame, 'UI_ERROR_MESSAGE')
    end
end

-- the events about sending: heard from the window's first showing till the mailbox closes, also while the player
-- has switched to the game's window, for an answer may come then
function ns.send_listen(on)
    local frame = ns.frame
    for _, event in ipairs(frame and EVENTS or {}) do
        pcall(on and frame.RegisterEvent or frame.UnregisterEvent, frame, event)
    end
end

local function over()
    sending = nil
    set_open(true)
    hear_words(false)
    ns.draw_soon()
end

-- the mailbox closed: nothing remembered
function ns.send_drop()
    sending, late, locked = nil, nil, false
    set_open(true)
    hear_words(false)
    ns.send_listen(false)
end

-- (a late success: a form written in since is another mail's)
local function sent()
    local clear = sending ~= nil or unchanged(late)
    over()
    late = nil
    if clear then
        ns.wipe_form()
    end
    if ns.frame:IsShown() then
        state.result = L.R_SENT
    end
    -- (a moment later: the game's own window, hidden, asks for the focus as it hears this, and turns to its
    -- inbox page where its last mail was an answer, which ends the attaching)
    C_Timer.After(0, function()
        if state.compose then
            ns.act('SetSendMailShowing', true)
            if clear and not sending and may_focus() then
                form.to:SetFocus()
            end
        end
    end)
end

local function clock()
    return tonumber((ns.ask('GetTime'))) or 0
end

-- (still being sent till it is said: the game's words may come after its "failed"; older ones are about
-- something else)
local function failed()
    local this = sending
    if this.failed then
        return
    end
    this.failed = clock()
    C_Timer.After(WORDS, function()
        if sending == this then
            over()
            local words = this.message and this.heard >= this.failed - BEFORE and ' ' .. this.message or ''
            ns.notice(L.FAILED, L.FAILED_SEND .. words)
        end
    end)
end

-- a sending given up without an answer: its success may still come
local function give_up()
    late = sending.draft
    over()
end

-- the game's question about a stranger is off the screen, by yes or no
local function question_closed()
    local this = sending
    if not this or not this.asked or this.closed then
        return
    end
    this.closed = true
    local function look_again()
        if sending ~= this then
            return
        end
        if ns.ask('IsCommandPending') then
            C_Timer.After(AGAIN, look_again)
        else
            give_up()
        end
    end
    C_Timer.After(ANSWER, look_again)
end
pcall(hooksecurefunc, 'SendMailFrame_EnableSendMailButton', question_closed)

-- the game's answers (Frame.lua hears them); true where nobody else is to take it for his
function ns.send_event(event, _, message)
    if event == 'MAIL_FAILED' then
        if not sending then
            return false
        end
        failed()
    elseif event == 'MAIL_SEND_SUCCESS' then
        if sending or late then
            sent()
        end
    elseif event == 'UI_ERROR_MESSAGE' then
        if sending and type(message) == 'string' then
            sending.message, sending.heard = message, clock()
        end
    elseif event == 'SECURE_TRANSFER_CONFIRM_SEND_MAIL' then
        if sending then
            sending.asked = true
        end
    elseif event == 'SECURE_TRANSFER_CANCEL' then
        if sending and sending.asked then
            give_up()
        end
    elseif event == 'MAIL_LOCK_SEND_ITEMS' then
        locked = true
    elseif event == 'MAIL_UNLOCK_SEND_ITEMS' then
        locked = false
    elseif event == 'MAIL_SEND_INFO_UPDATE' then
        if state.compose then
            slots_changed()
        end
    else
        return false
    end
    return true
end

-- an amount set with the game: done, unless it is not there, raises an error or says no (nothing said is no no)
local function set_amount(name, copper)
    local f = ns.api(name)
    if not f then
        return false
    end
    local ok, said = pcall(f, copper)
    -- (set back to nothing, only an error counts: the game itself does not look at what that gives back,
    -- and a client that answered false to it would never send a mail from here)
    return ok and (copper == 0 or said ~= false)
end

-- "Send": the mail as it stands, once
function ns.send()
    if not state.compose or locked or ns.busy() or ns.ask('IsCommandPending') then
        return
    end
    local draft = read_draft()
    if not ns.can_send(draft) then
        return
    end
    ns.dialog_close()
    drop_focus()
    hide_names()
    local this = {draft = snapshot()}
    sending, late, state.result = this, nil, nil
    set_open(false)
    hear_words(true)
    -- (what an earlier mail left there is taken off first; should any of it not be done, nothing is sent)
    local done = set_amount('SetSendMailCOD', 0) and set_amount('SetSendMailMoney', 0)
    if done and draft.amount > 0 then
        done = set_amount(draft.cod and 'SetSendMailCOD' or 'SetSendMailMoney', draft.amount)
    end
    done = done and ns.act('SendMail', trim(draft.to), trim(draft.subject), words_of(form.body))
    if not done and sending == this then
        failed()
    end
    ns.draw()
end
