-- Our window in the place of the game's profession window (ProfessionsFrame), as NyoTrades' window
-- stands in for the game's auction house window (NyoTrades' House.lua, whose parking this uses:
-- nt.park_frame, nt.unpark_frame, nt.frame_parked).
--
-- The game's window must stay shown while a profession is open: its OnHide closes the profession
-- (C_TradeSkillUI.CloseTradeSkill; Blizzard_ProfessionsFrame.lua, ProfessionsMixin:OnHide). So it is
-- parked, invisible and off the screen, and ours shown; it hides, ours hides. Ours stands in for both its
-- pages: one of the player's own professions open on its crafting page (our profession view), and its
-- overview page (its BookPage, or no profession open: our overview page). Which one is asked of the game
-- at each decision (List.lua, ns.own_view); ours alone is the page the player last turned to
-- (state.page): a TRADE_SKILL_SHOW turns it to the profession, the game's BookPage showing (its key, the
-- micro button: ToggleProfessionsBook) and our "Professions" tab to the overview, the last without
-- anything done to the game's window. Another's recipes (a link, the guild's, an NPC's, runeforging),
-- the player's choice of the game's window, or a client without the functions leave the game's window as
-- it is. Which window the player wants is remembered (NyoTradesDB.blizzard_craft: true the game's),
-- switched by our Classic button and a NyoTrades button on the game's window.
--
-- Ours closed by the player (its X, Escape): the profession open is closed the game's way,
-- CloseTradeSkill, and the game then hides its own window, unless its BookPage is shown (Camelot\
-- Blizzard_ProfessionsFrame.lua, OnTradeSkillClosed); whatever of it is still shown is hidden with
-- HideUIPanel, so that the game's key for the overview opens ours with one press and closes it with the
-- next. The game's window is brought back to its place for the next time.
--
-- In combat: the game's window has protected parts (the overview page's spell buttons), so it may not be
-- moved, shown or hidden from here then; a call to do it would do nothing, without an error. So in combat
-- its parking is never changed and it is never hidden by us: that is owed and done when combat ends
-- (PLAYER_REGEN_ENABLED, listened to only while something is owed). Meanwhile what is shown follows how
-- the window is: parked, ours (ours is no protected frame and may come and go in combat); not parked, the
-- game's as it is and ours hidden. Ours closed in combat while the game's window stays shown: ours stays
-- hidden (closing, below), and the game's window is hidden as combat ends; it showing again, a
-- profession opened or its overview page asked for, ours comes back. The one case that cannot be helped:
-- the window still parked when, in combat, another's recipes come up in it; ours shows the profession
-- view till combat ends, then the game's window is brought back by itself.
--
-- The one thing of the game's own set for this: while parked, the game's window takes no room in its
-- window layout (attributes width 0 and the x offset that cancels the layout's spacing, set by
-- nt.park_frame through the game's own SetUIPanelAttribute and put back by nt.unpark_frame), so that
-- the game's other windows open where they would without it; one still taking no room is unparked when
-- the game's window is wanted, parked or not (nt.frame_squeezed). Never on a locked window (in combat the
-- game blocks attributes of this protected one); frame attributes are the channel the game reads its
-- layout through, a value read back carrying no taint. It stays in the layout otherwise: it must come
-- up as itself for another's recipes, and in combat.
local _, ns = ...
local nt = ns.nt
local L = ns.L
local state = ns.state

local type, pcall, ipairs = type, pcall, ipairs

-- true while ours is hidden for the game's window, which keeps the profession open
local leaving = false
local hooked = false
-- a decision owed till combat ends; ours could not be built (said once, the game's window then stays)
local owed, broken = false, false
-- ours closed by the player while the game's window is still shown: it is to be hidden (in combat, when
-- combat ends), and ours stays hidden meanwhile; over as the game's window hides or is asked for again
local closing = false
local events

-- whether the player has chosen the game's own window
function ns.classic()
    return type(NyoTradesDB) == 'table' and NyoTradesDB.blizzard_craft == true
end

-- whether the game's window may not be moved now: in combat, unless it says it is no protected frame
local function locked(window)
    if not ns.in_combat() then
        return false
    end
    if type(window.IsProtected) ~= 'function' then
        return true
    end
    return nt.frame_locked(window)
end

-- something owed till combat ends
local function owe()
    if not owed then
        owed = true
        pcall(events.RegisterEvent, events, 'PLAYER_REGEN_ENABLED')
    end
end

-- ours hidden without closing the profession
function ns.quiet_hide()
    if ns.frame and ns.frame:IsShown() then
        leaving = true
        ns.frame:Hide()
        leaving = false
    end
end

-- ours, built once; nil where building it failed (the game's window then stays, said once)
local function ours()
    if ns.frame or broken then
        return ns.frame
    end
    local ok = pcall(ns.build)
    if not ok then
        broken, ns.frame = true, nil
        nt.say(L.BUILD_FAILED)
    end
    return ns.frame
end

-- ours shown (drawn anew as it comes up, or as the page it stands for changes) or hidden, as the game's
-- window is: shown and parked
local function follow(window)
    if window:IsShown() and nt.frame_parked(window) and not closing and ours() then
        if not ns.frame:IsShown() then
            ns.frame:Show()
        else
            ns.page_check()
        end
    else
        ns.quiet_hide()
    end
end

-- ours closed (Frame.lua's OnHide): by the player, the profession closed the game's way, and the game's
-- window hidden where it is still shown
function ns.closed()
    local window = ProfessionsFrame
    if leaving or not (type(window) == 'table' and window:IsShown() and nt.frame_parked(window)) then
        return
    end
    closing = true
    local close = ns.api('CloseTradeSkill')
    if close and ns.open_line() then
        pcall(close)
    end
    ns.settle()
end

-- The game's window hidden after ours was closed, where it is still shown: now, or owed in combat. True
-- while that is still to be done (ours stays hidden).
local function close_window(window)
    if not (closing and window:IsShown()) then
        closing = false
        return false
    end
    ns.quiet_hide()
    if locked(window) then
        owe()
        return true
    end
    if HideUIPanel then
        pcall(HideUIPanel, window)
    end
    -- (hidden: its OnHide has settled it. Still shown, whyever: the window as ours again, so that the
    -- player is never left without one)
    if window:IsShown() then
        closing = false
        return false
    end
    return true
end

-- Our button on the game's window, one frame strata above the window. It hangs from the window (shown,
-- hidden, faded and scaled with it), but nothing in the window's own strata can then lie over it and take
-- its clicks, whatever its frame level: not the window's pages (level 100: Camelot\
-- Blizzard_ProfessionsFrame.xml), not its title bar and close button (510: Blizzard_SharedXML\
-- PortraitFrame.lua), not what other addons hang on the window. Seen in the game: twenty levels above the
-- window, and then twenty above its pages at the title bar's other end, the button was shown but could
-- not be clicked. Asked anew whenever the button is shown (one compare).
local STRATA = {'BACKGROUND', 'LOW', 'MEDIUM', 'HIGH', 'DIALOG', 'FULLSCREEN', 'FULLSCREEN_DIALOG', 'TOOLTIP'}
local function lift_back(window)
    local at, above = window:GetFrameStrata(), 'HIGH'
    for i, name in ipairs(STRATA) do
        if name == at then
            above = STRATA[i + 1] or name
        end
    end
    if ns.back:GetFrameStrata() ~= above then
        ns.back:SetFrameStrata(above)
    end
end

-- (DEVELOPMENT only, for Probe.lua's page 4, gone with it: this file's own flags)
function ns.park_flags()
    return broken, owed, closing
end

-- the game's window parked and ours shown, or the game's back and ours hidden, as the player and the
-- view the window stands for want it
function ns.settle()
    local window = ProfessionsFrame
    if type(window) ~= 'table' then
        ns.quiet_hide()
        return
    end
    ns.hook(window)
    if close_window(window) then
        return
    end
    local view = ns.own_view(window)
    local want = view ~= nil and not ns.classic() and not broken
    if ns.back then
        ns.back:SetShown(view ~= nil)
        if view ~= nil then
            lift_back(window)
        end
    end
    -- (not wanted but still taking no room: a layout run in combat put it on the screen, invisible, and
    -- it could not be parked again then; brought back all the same)
    local squeezed = not want and nt.frame_squeezed ~= nil and nt.frame_squeezed(window)
    if want ~= nt.frame_parked(window) or squeezed then
        if locked(window) then
            -- (owed till combat ends; meanwhile what the window's state allows)
            owe()
        elseif want then
            -- (ours first: parked only once there is ours to show)
            if ours() then
                nt.park_frame(window)
            end
        else
            nt.unpark_frame(window)
        end
    end
    follow(window)
end

-- Switches between the game's window (true) and ours
function ns.use_classic(on)
    if type(NyoTradesDB) == 'table' then
        NyoTradesDB.blizzard_craft = on or nil
    end
    ns.settle()
end

-- the game's window or its overview page asked for anew: whatever closing was pending is over
local function window_shown()
    closing = false
    ns.settle()
end
local function window_hidden()
    closing, state.page = false, nil
    ns.settle()
end
local function book_shown()
    closing, state.page = false, 'overview'
    ns.settle()
end
-- (its overview page left for its crafting page: the game's page counts again)
local function book_hidden()
    state.page = nil
    ns.settle()
end

-- hooked once the game's window is there (the game loads it with the first profession opened)
function ns.hook(window)
    if hooked then
        return
    end
    hooked = true
    window:HookScript('OnShow', window_shown)
    window:HookScript('OnHide', window_hidden)
    -- (the overview page shown or left inside the same window, no new OnShow of it: the overview tab,
    -- the key binding, the micro button; Camelot\Blizzard_ProfessionsFrame.lua, SelectBookPage)
    if type(window.BookPage) == 'table' and window.BookPage.HookScript then
        window.BookPage:HookScript('OnShow', book_shown)
        window.BookPage:HookScript('OnHide', book_hidden)
    end
    -- (the game lays its windows out again as others open and close: parked again after it)
    if UpdateUIPanelPositions then
        hooksecurefunc('UpdateUIPanelPositions', ns.settle)
    end
    -- (at the title bar's left end: its right end is where other addons put their buttons on this
    -- window, TradeSkillMaster for one; its strata: lift_back, above)
    local back = CreateFrame('Button', nil, window, 'UIPanelButtonTemplate')
    back:SetSize(96, 20)
    back:SetPoint('TOPLEFT', 60, -1)
    back:SetText('NyoTrades')
    back:SetScript('OnClick', function()
        ns.use_classic(false)
        -- (DEVELOPMENT only, gone with Probe.lua: a click that does not bring ours says how things stand)
        if ns.park_lines and not (ns.frame and ns.frame:IsShown()) then
            for _, line in ipairs(ns.park_lines()) do
                nt.say(line)
            end
        end
    end)
    ns.back = back
end

-- The game's events that open, close or change a profession: settled at once, and again once the
-- game's own handlers have run (its window shows on TRADE_SKILL_SHOW: ShowProfessionsFrame). A profession
-- opened: our view turns to it, its recipes read anew (List.lua). A profession closed: settled only after
-- the game's handlers, which hide its window or keep its overview page (else ours would turn to the
-- overview for a moment).
events = CreateFrame('Frame')
for _, event in ipairs({'TRADE_SKILL_SHOW', 'TRADE_SKILL_CLOSE', 'TRADE_SKILL_DATA_SOURCE_CHANGED', 'TRADE_SKILL_LIST_UPDATE', 'ADDON_LOADED'}) do
    pcall(events.RegisterEvent, events, event)
end
events:SetScript('OnEvent', function(self, event, name)
    if event == 'ADDON_LOADED' and name ~= 'Blizzard_Professions' then
        return
    elseif event == 'PLAYER_REGEN_ENABLED' then
        owed = false
        self:UnregisterEvent('PLAYER_REGEN_ENABLED')
    elseif event == 'TRADE_SKILL_SHOW' then
        closing, state.page = false, 'profession'
        -- (On Retail an error of the list's own reading must not keep the window from settling: handed to
        -- Retail\Frame.lua's ns.retail_fail, which gives ours up. Forever has none: the error as ever.)
        local ok, err = pcall(ns.list_changed)
        if not ok then
            if not ns.retail_fail then
                error(err, 0)
            end
            ns.retail_fail(err)
        end
        ns.redraw_soon()
    end
    if event ~= 'TRADE_SKILL_CLOSE' then
        ns.settle()
    end
    if event ~= 'TRADE_SKILL_LIST_UPDATE' and event ~= 'PLAYER_REGEN_ENABLED' then
        C_Timer.After(0, ns.settle)
    end
end)

-- (loaded by NyoTrades while the game's window opens: settled now, and after the game's handlers)
ns.settle()
C_Timer.After(0, ns.settle)
