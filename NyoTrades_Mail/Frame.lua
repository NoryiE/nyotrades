-- The window, in NyoTrades' look (NyoTrades' Window\Look.lua, nt.window_look; its measures and colors,
-- nt.window_dash):
--   head       "Mailbox", Classic (the game's window), close
--   sums       six figures side by side: the gold in the mailbox, that of it from sales, cash on delivery to
--              pay, the mails (shown of all), the items attached, the time to the next expiry
--   sentences  two lines: what is most pressing (Inbox.lua), or what the last run took (Take.lua)
--   list       a row a mail; an auction house's mail by what it is ("Sold: 6x Copper Ore")
--   foot       "Take gold" and "Open all" (while one runs, its button is Stop), "Write mail"
--   right      the mail chosen (Detail.lua); none is chosen by itself: the game marks a mail read when its text
--              is asked for. While the player writes one, the form for it (Send.lua)
-- Built when first shown; drawn anew once for a burst of the game's events, never while hidden: its events
-- are listened to only while it is shown (those about sending till the mailbox closes: Send.lua).
local _, ns = ...
local nt = ns.nt
local L = ns.L
local state = ns.state

local floor, max, min, ipairs, pcall, type, tostring, format = math.floor, math.max, math.min, ipairs, pcall, type, tostring, string.format

local look, dash = nt.window_look, nt.window_dash
local text, fill = dash.text, dash.fill
local PAD, ROW_HEIGHT, FOOTER = dash.PAD, dash.ROW_HEIGHT, dash.FOOTER
local GRAY, RED, QUESTION_MARK = dash.GRAY, dash.RED, dash.QUESTION_MARK

local WIDTH, LIST_WIDTH, DETAIL_WIDTH = 940, 580, 324
-- from the top: the head, the sums, the sentences, the list's headings, its rows, the buttons under it
local TOP, TILE_HEIGHT = 40, 44
local TILES_TOP = TOP + 8
local LINES_TOP = TILES_TOP + TILE_HEIGHT + 8
local HEADS_TOP = LINES_TOP + 2 * 18 + 4
local LIST_TOP = HEADS_TOP + 22
local ROWS = 15
local FOOT_TOP = LIST_TOP + ROWS * ROW_HEIGHT + 8
local HEIGHT = FOOT_TOP + 22 + 8 + FOOTER
local NAME = 'NyoTradesMailFrame'
-- the list's cells: sender, amount, items, time left (the subject has the rest)
local SENDER_WIDTH, AMOUNT_WIDTH, ITEMS_WIDTH, LEFT_WIDTH = 120, 96, 40, 56

-- (and MAIL_FAILED, with the events about sending: Send.lua, ns.send_listen)
local EVENTS = {'MAIL_INBOX_UPDATE', 'MAIL_SUCCESS', 'MAIL_OPEN_ALL_CANCELED', 'SECURE_TRANSFER_CONFIRM_TAKE_MAIL_MONEY', 'PLAYER_MONEY',
    'GET_ITEM_INFO_RECEIVED'}

-- a button that does nothing now: its words grey
function ns.set_off(button, off)
    button.off = off and true or false
    button.label:SetFontObject(off and 'GameFontDisableSmall' or 'GameFontHighlightSmall')
end
-- a flat button that does nothing while it is off
function ns.button(parent, width, words, clicked)
    local button = look.flat_button(parent, width, 22, words)
    button:SetScript('OnClick', function(self)
        if not self.off then
            clicked()
        end
    end)
    return button
end

local waiting = false
-- the mailbox read and drawn anew once for a burst of events; nothing while hidden
function ns.draw_soon()
    if waiting or not (ns.frame and ns.frame:IsShown()) then
        return
    end
    waiting = true
    C_Timer.After(.05, function()
        waiting = false
        ns.draw()
    end)
end

local function hide_tip()
    GameTooltip:Hide()
end

local function build_head(frame)
    look.top(frame, TOP)
    local y = -(TOP - 4) / 2 - 1
    local title = text(frame, 'GameFontNormal')
    title:SetPoint('LEFT', frame, 'TOPLEFT', PAD, y)
    title:SetText(L.TITLE)
    frame.close = look.head_button(frame, [[Interface\Buttons\UI-StopButton]], -12, CLOSE or 'Close', y)
    frame.close:SetScript('OnClick', function()
        frame:Hide()
    end)
    local classic = look.flat_button(frame, 110, 18, L.CLASSIC)
    classic:SetPoint('RIGHT', frame, 'TOPRIGHT', -36, y)
    classic:SetScript('OnClick', function()
        ns.use_classic(true)
    end)
    classic:SetScript('OnEnter', function(self)
        GameTooltip:SetOwner(self, 'ANCHOR_BOTTOMRIGHT')
        GameTooltip:SetText(L.CLASSIC, 1, .82, 0)
        GameTooltip:AddLine(L.CLASSIC_TIP, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    classic:SetScript('OnLeave', hide_tip)
    frame.classic = classic
end

local TILES = {'GOLD', 'SALES', 'COD', 'MAILS', 'ITEMS', 'EXPIRY'}
local function build_sums(frame)
    frame.tiles = {}
    local gap = 8
    local width = floor((WIDTH - 2 * PAD - (#TILES - 1) * gap) / #TILES)
    for i, key in ipairs(TILES) do
        local tile = CreateFrame('Frame', nil, frame)
        tile:SetSize(width, TILE_HEIGHT)
        tile:SetPoint('TOPLEFT', PAD + (i - 1) * (width + gap), -TILES_TOP)
        local ground = fill(tile, 1, 1, 1, .04)
        ground:SetAllPoints()
        tile.label = text(tile, 'GameFontDisableSmall')
        tile.label:SetPoint('TOPLEFT', 8, -6)
        tile.label:SetText(L[key])
        tile.value = text(tile, 'GameFontHighlight')
        tile.value:SetPoint('BOTTOMLEFT', 8, 7)
        tile.value:SetPoint('BOTTOMRIGHT', -4, 7)
        frame.tiles[key] = tile
    end
    frame.lines = {}
    for i = 1, 2 do
        local line = text(frame, 'GameFontHighlight')
        line:SetPoint('TOPLEFT', PAD + 2, -(LINES_TOP + (i - 1) * 18))
        line:SetWidth(WIDTH - 2 * PAD - 4)
        frame.lines[i] = line
    end
end

local draw_list

local function row_click(row)
    if row.mail then
        ns.dialog_close()
        ns.leave_form()
        state.chosen = row.mail
        ns.draw()
    end
end

local function build_list(frame)
    local heads = CreateFrame('Frame', nil, frame)
    heads:SetSize(LIST_WIDTH, 20)
    heads:SetPoint('TOPLEFT', PAD, -HEADS_TOP)
    look.head_line(heads)
    -- the cells of the headings and of a row, from the right end
    local function cells(row, font)
        row.left = text(row, font, 'RIGHT')
        row.left:SetWidth(LEFT_WIDTH)
        row.left:SetPoint('RIGHT', -4, 0)
        row.items = text(row, font, 'RIGHT')
        row.items:SetWidth(ITEMS_WIDTH)
        row.items:SetPoint('RIGHT', row.left, 'LEFT', -6, 0)
        row.amount = text(row, font, 'RIGHT')
        row.amount:SetWidth(AMOUNT_WIDTH)
        row.amount:SetPoint('RIGHT', row.items, 'LEFT', -6, 0)
        row.sender = text(row, font)
        row.sender:SetWidth(SENDER_WIDTH)
        row.sender:SetPoint('LEFT', 28, 0)
        row.subject = text(row, font)
        row.subject:SetPoint('LEFT', row.sender, 'RIGHT', 8, 0)
        row.subject:SetPoint('RIGHT', row.amount, 'LEFT', -8, 0)
    end
    cells(heads, 'GameFontDisable')
    heads.sender:SetText(L.COL_SENDER)
    heads.subject:SetText(L.COL_SUBJECT)
    heads.amount:SetText(L.COL_AMOUNT)
    heads.items:SetText(L.ITEMS)
    heads.left:SetText(L.COL_LEFT)
    frame.rows = {}
    for i = 1, ROWS do
        local row = CreateFrame('Button', nil, frame)
        row:SetSize(LIST_WIDTH, ROW_HEIGHT)
        row:SetPoint('TOPLEFT', PAD, -(LIST_TOP + (i - 1) * ROW_HEIGHT))
        look.row_ground(row, i)
        row.icon = row:CreateTexture(nil, 'ARTWORK')
        row.icon:SetSize(18, 18)
        row.icon:SetPoint('LEFT', 4, 0)
        row.icon:SetTexCoord(.08, .92, .08, .92)
        cells(row)
        row:SetScript('OnClick', row_click)
        frame.rows[i] = row
    end
    frame.empty = text(frame, 'GameFontDisable')
    frame.empty:SetPoint('TOPLEFT', PAD + 6, -(LIST_TOP + 6))
    frame.empty:SetText(L.EMPTY)
    frame:EnableMouseWheel(true)
    frame:SetScript('OnMouseWheel', function(_, delta)
        state.first_row = state.first_row - delta * 3
        draw_list(frame)
    end)
end

local function build_foot(frame)
    frame.gold = ns.button(frame, 130, '', function()
        ns.run_click('gold')
    end)
    frame.gold:SetPoint('TOPLEFT', PAD, -FOOT_TOP)
    frame.all = ns.button(frame, 130, '', function()
        ns.run_click('all')
    end)
    frame.all:SetPoint('LEFT', frame.gold, 'RIGHT', 8, 0)
    frame.write = ns.button(frame, 130, L.WRITE, function()
        ns.write_mail()
    end)
    frame.write:SetPoint('TOPRIGHT', frame, 'TOPLEFT', PAD + LIST_WIDTH, -FOOT_TOP)
end

-- the window put down after it was moved: its place kept
local function moved(frame)
    frame:StopMovingOrSizing()
    local point, _, relative, x, y = frame:GetPoint(1)
    if type(NyoTradesDB) == 'table' then
        NyoTradesDB.mail_window = {point, relative, x, y}
    end
end
-- a part of the window that takes the mouse itself: the window is moved by it all the same
function ns.pass_drag(part, frame)
    part:RegisterForDrag('LeftButton')
    part:SetScript('OnDragStart', function()
        frame:StartMoving()
    end)
    part:SetScript('OnDragStop', function()
        moved(frame)
    end)
end

function ns.build()
    local frame = CreateFrame('Frame', NAME, UIParent, 'BackdropTemplate')
    -- (hidden until the game's window asks for it: Park.lua; so too if building it fails on the way)
    frame:Hide()
    frame:SetSize(WIDTH, HEIGHT)
    look.backdrop(frame)
    frame:SetFrameStrata('HIGH')
    frame:SetToplevel(true)
    frame:SetClampedToScreen(true)
    local db = type(NyoTradesDB) == 'table' and NyoTradesDB or {}
    local at = db.mail_window
    if not (type(at) == 'table' and type(at[1]) == 'string' and type(at[2]) == 'string' and type(at[3]) == 'number' and type(at[4]) == 'number') then
        at = {'CENTER', 'CENTER', 0, 0}
    end
    frame:SetPoint(at[1], UIParent, at[2], at[3], at[4])
    -- (as large as NyoTrades' window is drawn: its setting)
    if type(db.scale) == 'number' then
        frame:SetScale(max(dash.LEAST_SCALE, min(dash.MOST_SCALE, db.scale)))
    end
    frame:EnableMouse(true)
    frame:SetMovable(true)
    frame:RegisterForDrag('LeftButton')
    frame:SetScript('OnDragStart', frame.StartMoving)
    frame:SetScript('OnDragStop', moved)
    build_head(frame)
    build_sums(frame)
    build_list(frame)
    build_foot(frame)
    ns.build_detail(frame, 2 * PAD + LIST_WIDTH, HEADS_TOP, DETAIL_WIDTH, FOOT_TOP + 22 - HEADS_TOP)
    ns.build_form(frame, 2 * PAD + LIST_WIDTH, HEADS_TOP, DETAIL_WIDTH, FOOT_TOP + 22 - HEADS_TOP)
    local version = text(frame, 'GameFontDisableSmall', 'RIGHT')
    version:SetPoint('BOTTOMRIGHT', -PAD - 8, 8)
    version:SetText('v' .. tostring(nt.VERSION))
    -- (first to the sending: an answer to a mail being sent is none to an action on one in the list)
    frame:SetScript('OnEvent', function(_, event, ...)
        if not ns.send_event(event, ...) then
            ns.take_event(event)
        end
        ns.draw_soon()
    end)
    frame:SetScript('OnShow', function(self)
        for _, event in ipairs(EVENTS) do
            -- (an event this client does not know raises an error when asked for)
            pcall(self.RegisterEvent, self, event)
        end
        ns.send_listen(true)
        ns.draw()
    end)
    frame:SetScript('OnHide', function(self)
        for _, event in ipairs(EVENTS) do
            pcall(self.UnregisterEvent, self, event)
        end
        GameTooltip:Hide()
        ns.run_drop()
        ns.leave_form()
        ns.dialog_close()
        ns.forget()
        ns.wipe(self)
        ns.closed()
    end)
    -- (ours only once all of it is built: Park.lua's ours)
    ns.frame = frame
    -- Escape closes it, as it does the game's own windows
    if UISpecialFrames then
        tinsert(UISpecialFrames, NAME)
    end
    return frame
end

local function draw_sums(frame, sums)
    local tiles = frame.tiles
    tiles.GOLD.value:SetText(nt.money(sums.gold))
    tiles.SALES.value:SetText(nt.money(sums.sales))
    tiles.COD.value:SetText(sums.cod > 0 and nt.money(sums.cod) or '-')
    tiles.MAILS.value:SetText(state.total > #state.mails and format(L.MAILS_OF, #state.mails, state.total) or tostring(state.total))
    tiles.ITEMS.value:SetText(tostring(sums.items))
    tiles.EXPIRY.value:SetText(sums.days and ns.days_text(sums.days) or '-')
    local lines = state.game_run and {L.S_GAME_RUN} or state.result and {state.result} or ns.sentences(sums, state.total - #state.mails)
    for i, line in ipairs(frame.lines) do
        line:SetText(lines[i] or '')
    end
end

function draw_list(frame)
    local mails = state.mails
    state.first_row = max(0, min(state.first_row, #mails - ROWS))
    for i, row in ipairs(frame.rows) do
        local mail = mails[state.first_row + i]
        row.mail = mail
        if mail then
            -- (one read already in grey, as in the game's list)
            local color = mail.read and GRAY or ''
            local rest = mail.read and '|r' or ''
            row.icon:SetTexture(mail.icon or QUESTION_MARK)
            row.sender:SetText(color .. (mail.sender or L.UNKNOWN_SENDER) .. rest)
            row.subject:SetText(color .. (mail.auction and ns.kind_text(mail.auction) or mail.subject) .. rest)
            row.amount:SetText(mail.cod > 0 and RED .. '-' .. nt.money(mail.cod) .. '|r' or mail.money > 0 and nt.money(mail.money) or '')
            row.items:SetText(mail.items > 0 and tostring(mail.items) or '')
            row.left:SetText(ns.days_text(mail.days))
            row.chosen:SetShown(mail == state.chosen and not state.compose)
            row:Show()
        else
            row:Hide()
        end
    end
    frame.empty:SetShown(#mails == 0)
end

-- a run's button: Stop while its run goes, off while something else does (ns.busy) or there is nothing for it
local function draw_run(button, kind, words)
    local running = ns.running() == kind
    button.label:SetText(running and L.STOP or words)
    ns.set_off(button, not running and (ns.busy() or not ns.run_wants(kind)))
end

-- the mailbox read and everything drawn anew; nothing while the window is hidden
function ns.draw()
    local frame = ns.frame
    if not (frame and frame:IsShown()) then
        return
    end
    ns.refresh_mails()
    draw_sums(frame, ns.sums(state.mails))
    draw_list(frame)
    draw_run(frame.gold, 'gold', L.TAKE_GOLD)
    draw_run(frame.all, 'all', L.OPEN_ALL)
    ns.set_off(frame.write, ns.running() ~= nil)
    ns.draw_detail()
    ns.draw_form()
end

-- what the window still shows of the mails, and of one being written, taken off it as it closes (no sender and
-- no recipient is left in it)
function ns.wipe(frame)
    for _, row in ipairs(frame.rows) do
        row.mail = nil
        for _, cell in ipairs({row.sender, row.subject, row.amount, row.items, row.left}) do
            cell:SetText('')
        end
    end
    ns.wipe_detail()
    ns.wipe_form()
end
