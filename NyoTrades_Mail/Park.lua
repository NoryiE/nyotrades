-- Our window in the place of the game's mailbox window (MailFrame), as NyoTrades' window stands in for the
-- game's auction house window (NyoTrades' House.lua, whose parking this uses: nt.park_frame and the rest).
--
-- The game's window must stay shown while the mailbox is open: its OnHide closes the mailbox (CloseMail). So
-- it is parked, invisible and off the screen, and ours shown; it hides, ours hides. Parked, it goes on
-- fetching the mails that wait behind those listed. Which window the player wants is remembered
-- (NyoTradesDB.blizzard_mail: true the game's), switched by our Classic button and a NyoTrades button on the
-- game's window.
--
-- While ours is the choice, the game's window is out of the game's window layout (nt.place_frame: its area
-- taken away while it is hidden, by NyoTrades at login, here as it hides). In it, another window opening could
-- take its place, which would close the mailbox. Switched to ours in the middle of a visit it stays in the
-- layout, taking no room, till it hides.
--
-- Ours closed by the player (its X, Escape): the mailbox is closed the game's way, CloseMail; the game's window
-- still shown a moment later is hidden. The game's window shown while it is out of the layout (Classic pressed
-- in the middle of a visit) is not closed by the game's Escape: a frame of ours, invisible, named for Escape,
-- stands in for it (as House.lua's for the auction house).
--
-- The one call of the game's mail window made here is that of its pages (MailFrameTab_OnClick): left on its
-- page for writing by the player, it is put on its inbox page again as ours comes back, else a right click in the
-- bags would go on attaching items to a mail no one sees.
local _, ns = ...
local nt = ns.nt
local L = ns.L
local state = ns.state

local type, pcall, ipairs = type, pcall, ipairs

-- true while ours is hidden for the game's window, which keeps the mailbox open
local leaving = false
local hooked = false
-- ours could not be built (said once, the game's window then stays)
local broken = false
-- ours closed by the player while the game's window is still shown: ours stays hidden meanwhile
local closing = false
-- whether the game's window stands in its place in this visit
local placed = false
-- the stand-in for Escape, and true while it is hidden by us
local escape, quiet = nil, false

-- the inbox among the pages of the game's window
local INBOX = 1

local function quiet_hide()
    if ns.frame and ns.frame:IsShown() then
        leaving = true
        ns.frame:Hide()
        leaving = false
    end
end

-- ours, built once; nil where building it failed
local function ours()
    if ns.frame or broken then
        return ns.frame
    end
    if not pcall(ns.build) then
        broken, ns.frame = true, nil
        nt.say(L.BUILD_FAILED)
    end
    return ns.frame
end

-- the mailbox closed: the game's way, and its window hidden where that did not do it
local function close_mailbox()
    closing = true
    ns.act('CloseMail')
    -- (The game hides its window when it hears that the mailbox is closed. Should that not come, the window would
    -- stay shown but parked, unseen, and the next mailbox would not open anew: so it is hidden here.)
    C_Timer.After(0, function()
        local window = MailFrame
        if closing and type(window) == 'table' and window:IsShown() then
            pcall(window.Hide, window)
        end
    end)
end

local function guard(window)
    local want = window:IsShown() and nt.frame_outside(window) and not nt.frame_parked(window) and not closing
    if want and not escape then
        escape = CreateFrame('Frame', 'NyoTradesMailEscape', UIParent)
        escape:Hide()
        escape:SetSize(1, 1)
        escape:SetAlpha(0)
        escape:EnableMouse(false)
        escape:SetScript('OnHide', function()
            if not quiet then
                close_mailbox()
            end
        end)
        if type(UISpecialFrames) == 'table' then
            tinsert(UISpecialFrames, 'NyoTradesMailEscape')
        end
    end
    if escape then
        quiet = true
        escape:SetShown(want and true or false)
        quiet = false
    end
end

-- Our button on the game's window, one frame strata above it: nothing of the window's own can lie over it then
-- and take its clicks (as NyoTrades Professions' Park.lua, seen in the game there).
local STRATA = {'BACKGROUND', 'LOW', 'MEDIUM', 'HIGH', 'DIALOG', 'FULLSCREEN', 'FULLSCREEN_DIALOG', 'TOOLTIP'}
local function lift_back(window)
    local at, above = window:GetFrameStrata(), 'HIGH'
    for i, name in ipairs(STRATA) do
        if name == at then
            above = STRATA[i + 1] or name
        end
    end
    ns.back:SetFrameStrata(above)
end

-- the game's window parked and ours shown, or the game's in its place and ours hidden, as the player wants it
function ns.settle()
    local window = MailFrame
    if type(window) ~= 'table' then
        return
    end
    ns.hook(window)
    if not window:IsShown() then
        quiet_hide()
        guard(window)
        return
    end
    local want = not nt.blizzard_mail() and not closing and ours() ~= nil
    if want then
        nt.park_frame(window)
    elseif not closing then
        if nt.frame_parked(window) or nt.frame_squeezed(window) then
            nt.unpark_frame(window)
        elseif nt.frame_outside(window) and not placed then
            -- (out of the layout and not parked, ours not to be had: nobody has placed it yet)
            nt.frame_home(window)
        end
        placed = true
    end
    lift_back(window)
    guard(window)
    if want and nt.frame_parked(window) then
        if not ns.frame:IsShown() then
            ns.frame:Show()
        end
    else
        quiet_hide()
    end
end

-- ours closed (Frame.lua's OnHide): by the player, the mailbox closed too
function ns.closed()
    local window = MailFrame
    if not leaving and type(window) == 'table' and window:IsShown() then
        close_mailbox()
    end
end

-- Switches between the game's window (true) and ours
function ns.use_classic(on)
    if type(NyoTradesDB) == 'table' then
        NyoTradesDB.blizzard_mail = on or nil
    end
    if not on then
        -- (A letter opened in the game's window stands in a window beside it, for a place in the list, not for
        -- a mail: left open, it would show and act on another once ours has taken one. So it is closed, as the
        -- game closes it; an empty letter of words it may delete then, as it always does.)
        if type(OpenMailFrame) == 'table' and OpenMailFrame:IsShown() then
            pcall(OpenMailFrame.Hide, OpenMailFrame)
        end
        if type(SendMailFrame) == 'table' and SendMailFrame:IsShown() then
            ns.act('MailFrameTab_OnClick', nil, INBOX)
        end
    end
    ns.settle()
end

-- The game's own "Open All" (its button, OpenAllMailMixin): begun in the game's window it goes on while that is
-- parked. It is not stopped, only watched, by the two methods it begins and ends with; ours keeps still
-- meanwhile (Take.lua, ns.busy). Asked is the button, off while it goes: a run that ends within its first
-- step tells its end before its beginning.
local function watch_game_run()
    local button = OpenAllMail
    if type(button) ~= 'table' then
        return
    end
    local function look()
        local ok, enabled = pcall(button.IsEnabled, button)
        state.game_run = ok and not enabled or nil
        ns.draw_soon()
    end
    for _, method in ipairs({'StartOpening', 'StopOpening'}) do
        if type(button[method]) == 'function' then
            pcall(hooksecurefunc, button, method, look)
        end
    end
end

-- hooked once the game's window is there
function ns.hook(window)
    if hooked then
        return
    end
    hooked = true
    window:HookScript('OnShow', function()
        closing = false
        ns.settle()
    end)
    window:HookScript('OnHide', function()
        closing, placed = false, false
        ns.send_drop()
        -- (its room and place in the layout given back, and in or out of it for the next visit)
        if nt.frame_parked(window) or nt.frame_squeezed(window) then
            nt.unpark_frame(window)
        end
        nt.place_frame(window, nt.blizzard_mail() or broken)
        ns.settle()
    end)
    -- (the game lays its windows out again as others open and close: parked again after it)
    if UpdateUIPanelPositions then
        pcall(hooksecurefunc, 'UpdateUIPanelPositions', ns.settle)
    end
    local back = CreateFrame('Button', nil, window, 'UIPanelButtonTemplate')
    back:SetSize(96, 20)
    back:SetPoint('TOPLEFT', 60, -1)
    back:SetText('NyoTrades')
    back:SetScript('OnClick', function()
        ns.use_classic(false)
    end)
    ns.back = back
    watch_game_run()
end

-- MAIL_SHOW: settled at once and again after the game's own handlers. MAIL_CLOSED: the game hides its window
-- itself. PLAYER_REGEN_ENABLED: what could not be moved in combat is moved now.
local events = CreateFrame('Frame')
for _, event in ipairs({'MAIL_SHOW', 'MAIL_CLOSED', 'PLAYER_REGEN_ENABLED'}) do
    pcall(events.RegisterEvent, events, event)
end
events:SetScript('OnEvent', function()
    C_Timer.After(0, ns.settle)
end)

-- (loaded by NyoTrades as the mailbox opens: settled now, and after the game's handlers)
ns.settle()
C_Timer.After(0, ns.settle)
