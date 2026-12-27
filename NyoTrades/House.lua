-- NyoTrades in the place of the game's own auction house window, and the professions' window of
-- NyoTrades Professions (an addon of its own) in the place of the game's profession window.
--
-- The game's window must stay shown while the auction house is open: hiding it ends the visit. So it is
-- parked instead, invisible and off the screen's left edge at its full size, and brought back where
-- the game had put it when the player asks for it (the window's Classic button; a NyoTrades button on
-- the game's window leads back). Which of the two a visit opens with is remembered (NyoTradesDB.blizzard).
-- The way of it is Trade Prince's (main.lua, park_blizzard_frame; MIT licence): it is no protected frame.
-- The game's profession window (ProfessionsFrame) is parked the same way, by the same functions
-- (ns.park_frame, ns.unpark_frame, ns.frame_parked), each window's own place kept apart.
--
-- The game lays its windows out side by side (Blizzard_UIParentPanelManager), and a parked window kept
-- its room there: the character window opened beside it, in the middle of the screen. So the game's
-- window layout is told otherwise, the one thing of the game's own that is set here: through the game's
-- own SetUIPanelAttribute, a parked window gets the width 0 and the x offset that cancels the layout's
-- spacing (its neighbours stand where they would alone), and the auction house window has no area (it
-- is shown and hidden plainly, out of the layout) while NyoTrades' window is the player's choice; the
-- game's values are kept and put back. The area only on a hidden window, the others never on a locked
-- one. These are frame attributes, the channel the game itself reads its layout through (a value read
-- back carries no taint), so nothing of the game's code runs as ours.
--
-- NyoTrades Professions is loaded on demand, here: when the game loads its profession window
-- (Blizzard_Professions) or opens a profession (TRADE_SKILL_SHOW), or at a profession trainer (it reads what
-- he teaches), whichever comes first, once. Not there or switched off, nothing happens, and the game's
-- window is as ever.
local _, ns = ...

local ipairs, type, unpack, tinsert, pcall, abs = ipairs, type, unpack, tinsert, pcall, math.abs

local PARK = 4000
-- where the game had each parked window, by the window
local homes, hooked = {}, false
-- The game's layout values changed here, by the window and the value's name: {value = the game's}
-- (nil kept too). outside: the auction house window out of the layout, its area kept the same way.
local kept, outside = {}, {}
-- true while our own call of the game's layout runs (our hooks run inside it and park again)
local busy = false

-- whether the player has chosen the game's own window
function ns.blizzard_house()
    return type(NyoTradesDB) == 'table' and NyoTradesDB.blizzard == true
end

-- whether the game lays this window out (it has an entry in the game's window table), in a client
-- that lets it be told otherwise
local function laid_out(window)
    if type(SetUIPanelAttribute) ~= 'function' or type(UIPanelWindows) ~= 'table'
        or type(window.GetName) ~= 'function' or type(window.GetAttribute) ~= 'function' then
        return false
    end
    local name = window:GetName()
    return name ~= nil and type(UIPanelWindows[name]) == 'table'
end

-- One of the window's layout values as the game reads it: its attribute, once the game has copied
-- them over from its table; till then the table's.
local function layout_value(window, name)
    if window:GetAttribute('UIPanelLayout-defined') then
        return window:GetAttribute('UIPanelLayout-' .. name)
    end
    return UIPanelWindows[window:GetName()][name]
end

-- one of the layout's own values (its offsets and spacing), or the game's usual one
local function layout_constant(name, usual)
    local value = type(GetUIPanelLayoutAttribute) == 'function' and GetUIPanelLayoutAttribute(name)
    return type(value) == 'number' and value or usual
end

-- The game's layout run once more, its neighbours moved for what was changed. Best effort: never in
-- combat, never inside our own call, and an error of it kept to itself (the game's next layout moves
-- them then; nothing here depends on it).
local function relayout(current)
    if busy or type(UpdateUIPanelPositions) ~= 'function' or (InCombatLockdown and InCombatLockdown()) then
        return
    end
    busy = true
    pcall(UpdateUIPanelPositions, current)
    busy = false
end

-- what a parked window's layout values are while it is parked: no room, and no spacing after it
local function roomless()
    return {{'width', 0}, {'xoffset', -layout_constant('PANEl_SPACING_X', 32)}}
end

-- A parked window takes no room in the layout (one out of it, without an area, needs nothing). A value
-- not yet kept is kept as it is and ours set; one kept and still ours is left; one kept but not ours is
-- the game's new one (the profession window sets its width as its pages change): kept, ours again.
local function squeeze(window)
    if not laid_out(window) or layout_value(window, 'area') == nil then
        return
    end
    local held = kept[window] or {}
    kept[window] = held
    local changed = false
    for _, pair in ipairs(roomless()) do
        local name, ours = pair[1], pair[2]
        local now = layout_value(window, name)
        if not held[name] or now ~= ours then
            held[name] = {value = now}
            SetUIPanelAttribute(window, name, ours)
            changed = changed or now ~= ours
        end
    end
    if changed then
        relayout(nil)
    end
end

-- and its room back: a value still ours gets the game's back, one the game has set since stays the
-- game's (laid out again where shown, as the window it is now: a window the game scales to fit the
-- screen gets its scale back by it)
local function release(window)
    local held = kept[window]
    kept[window] = nil
    if not held or not laid_out(window) then
        return
    end
    local changed = false
    for _, pair in ipairs(roomless()) do
        local name, ours = pair[1], pair[2]
        if held[name] and layout_value(window, name) == ours then
            SetUIPanelAttribute(window, name, held[name].value)
            changed = true
        end
    end
    if changed and window:IsShown() then
        relayout(window)
    end
end

-- whether a window takes no room in the layout by us (its values ours, the game's kept)
function ns.frame_squeezed(window)
    return kept[window] ~= nil
end

-- A window of the game's out of the layout while ours is the player's choice, in it (inside) while the
-- game's is; only while it is hidden (a window shown cannot leave or enter the layout's places). Its area
-- kept as the squeezed values are: an area found again where we had none is the game's new one. The
-- auction house window (place_house), and the mailbox's for NyoTrades Mail.
function ns.place_frame(window, inside)
    if not window or window:IsShown() or not laid_out(window) then
        return
    end
    if inside then
        if outside[window] then
            SetUIPanelAttribute(window, 'area', outside[window].value)
            outside[window] = nil
        end
    else
        local now = layout_value(window, 'area')
        if not outside[window] or now ~= nil then
            outside[window] = {value = now}
            SetUIPanelAttribute(window, 'area', nil)
        end
    end
end
local function place_house(window)
    ns.place_frame(window, ns.blizzard_house())
end

-- whether a window is out of the layout by us
function ns.frame_outside(window)
    return outside[window] ~= nil
end

-- (A window says where it stands not always to the last digit of where it was put: one the game draws
-- at a scale of its own gave -4000.0002 for -4000, seen of the profession window in the game. Asked for
-- to the digit, it counted as not parked while it was: invisible, and ours never shown. So within a
-- point of the place.)
local function parked(window)
    local point, relative_to, relative_point, x = window:GetPoint(1)
    return point == 'TOPRIGHT' and relative_to == UIParent and relative_point == 'TOPLEFT' and type(x) == 'number' and abs(x + PARK) < 1
end
ns.frame_parked = parked

-- a window back at the points the game had it at (none kept: the screen's middle). One out of the
-- layout (the auction house window, the player having switched to it in the middle of a visit) where
-- the layout puts a lone window of its kind: the points it had were the screen's middle or the park.
local function home(window)
    window:ClearAllPoints()
    if outside[window] then
        local scale = type(window.GetScale) == 'function' and window:GetScale() or 1
        scale = type(scale) == 'number' and scale > 0 and scale or 1
        local x = layout_constant('LEFT_OFFSET', 16) + (tonumber(layout_value(window, 'xoffset')) or 0)
        local y = layout_constant('TOP_OFFSET', -116) + (tonumber(layout_value(window, 'yoffset')) or 0)
        window:SetPoint('TOPLEFT', UIParent, 'TOPLEFT', x / scale, y / scale)
        return
    end
    for _, point in ipairs(homes[window] or {}) do
        window:SetPoint(unpack(point))
    end
    if not homes[window] then
        window:SetPoint('CENTER', UIParent, 'CENTER', 0, 0)
    end
end
ns.frame_home = home

-- Whether a window may not be moved now: one that says it is protected, in combat (the game then blocks
-- moving it from an addon's code without an error: the call does nothing). The auction house's window is
-- none, so this never holds for it. The profession window's way with it: NyoTrades Professions' Park.lua.
local function locked(window)
    if not (InCombatLockdown and InCombatLockdown()) or type(window.IsProtected) ~= 'function' then
        return false
    end
    local ok, protected = pcall(window.IsProtected, window)
    return ok and protected and true or false
end
ns.frame_locked = locked

-- A window of the game's parked: invisible, deaf to the mouse, off the screen's left edge; shown still.
-- Nothing done to a locked one (above); whether it is parked: ns.frame_parked. All or nothing: a window
-- that does not say it stands there once put there is put back and left visible and usable (false), so
-- that the player is never without a window; true when it is parked.
function ns.park_frame(window)
    if locked(window) then
        return
    end
    if not parked(window) then
        local points = {}
        for i = 1, window:GetNumPoints() or 1 do
            local point = {window:GetPoint(i)}
            if point[1] then
                tinsert(points, point)
            end
        end
        -- (not while it takes no room: the layout has put it at a place of that, a little off the screen)
        homes[window] = #points > 0 and not kept[window] and points or homes[window]
        window:SetClampedToScreen(false)
        window:ClearAllPoints()
        window:SetPoint('TOPRIGHT', UIParent, 'TOPLEFT', -PARK, 0)
        if not parked(window) then
            home(window)
            window:SetClampedToScreen(true)
            -- (one parked before bears our marks: visible, usable and with the game's layout values again.
            -- The layout run by release parks it again through our hooks, which fails again: nothing is
            -- kept by then, so no further run.)
            if window:GetAlpha() ~= 1 then
                window:SetAlpha(1)
            end
            window:EnableMouse(true)
            release(window)
            return false
        end
    end
    window:SetAlpha(0)
    window:EnableMouse(false)
    -- (its room in the layout given up only now that it stands parked; the layout run again inside this
    -- moves it back on the screen, and our hooks on it park it again)
    squeeze(window)
    return true
end

-- and back where the game had it, its room in the layout too; true when it was invisible till now (then
-- it is raised too). Nothing done to a locked one.
function ns.unpark_frame(window)
    if locked(window) then
        return
    end
    -- (one still taking no room is brought home too: a layout run may have put it on the screen at the
    -- place of that, unparked by nobody in combat, and our own layout run below is best effort only)
    if parked(window) or kept[window] then
        home(window)
    end
    window:SetClampedToScreen(true)
    window:EnableMouse(true)
    local raised = false
    if window:GetAlpha() ~= 1 then
        window:SetAlpha(1)
        window:Raise()
        raised = true
    end
    release(window)
    return raised or nil
end

local function park(window)
    ns.park_frame(window)
    -- (the game asks about a post in a dialog of this window's: NyoTrades asks itself, Sell.lua)
    window:UnregisterEvent('AUCTION_HOUSE_POST_WARNING')
    window:UnregisterEvent('AUCTION_HOUSE_POST_ERROR')
end

local function unpark(window)
    if ns.unpark_frame(window) then
        window:RegisterEvent('AUCTION_HOUSE_POST_WARNING')
        window:RegisterEvent('AUCTION_HOUSE_POST_ERROR')
    end
end

-- Escape for the game's window out of the layout: the game's Escape closes the windows in its layout
-- and those UISpecialFrames names, and this one is in neither. So a frame of ours, invisible, named there,
-- is shown exactly while the game's window is shown, out of the layout and not parked; hidden by the
-- game, it ends the visit as the game's window ends it; hidden by us (quiet), nothing.
local escape, quiet = nil, false
local function guard()
    local window = AuctionHouseFrame
    local want = window and window:IsShown() and outside[window] ~= nil and not parked(window) or false
    if not escape then
        if not want then
            return
        end
        escape = CreateFrame('Frame', 'NyoTradesHouseEscape', UIParent)
        escape:SetSize(1, 1)
        escape:SetAlpha(0)
        escape:EnableMouse(false)
        escape:SetScript('OnHide', function()
            if not quiet and C_AuctionHouse and C_AuctionHouse.CloseAuctionHouse then
                C_AuctionHouse.CloseAuctionHouse()
            end
        end)
        if type(UISpecialFrames) == 'table' then
            tinsert(UISpecialFrames, 'NyoTradesHouseEscape')
        end
    end
    if want then
        escape:Show()
    elseif escape:IsShown() then
        quiet = true
        escape:Hide()
        quiet = false
    end
end

local function settle()
    local window = AuctionHouseFrame
    if window and window:IsShown() then
        if ns.blizzard_house() then
            unpark(window)
        else
            park(window)
        end
        guard()
    end
end

-- the game's window hidden: the visit over; its room given back (no layout run: a hidden window has no
-- place in it), and in or out of the layout for the next visit as the player has chosen
local function house_hidden(window)
    guard()
    release(window)
    place_house(window)
end

-- Switches between the game's window (true) and NyoTrades'
function ns.use_blizzard(on)
    NyoTradesDB.blizzard = on or nil
    settle()
    -- (hidden: in or out of the layout now; shown: as it hides)
    if AuctionHouseFrame then
        place_house(AuctionHouseFrame)
    end
    if on then
        ns.hide_window()
    elseif ns.at_house() then
        ns.show_window(true)
    end
end

-- hooked once the game's window is there (the game loads it at the first visit)
local function hook()
    local window = AuctionHouseFrame
    if hooked or not window then
        return
    end
    hooked = true
    window:HookScript('OnShow', settle)
    window:HookScript('OnHide', house_hidden)
    -- (loaded by the game as a visit begins, before it shows the window: out of the layout already)
    place_house(window)
    -- (the game lays its windows out again as others open and close: parked again after it)
    if UpdateUIPanelPositions then
        hooksecurefunc('UpdateUIPanelPositions', settle)
    end
    -- An item right-clicked in the bags goes to the game's Sell page, which locks it there. While that
    -- page is parked the item is let go again and shown in NyoTrades' Sell tab instead.
    if window.SetPostItem then
        hooksecurefunc(window, 'SetPostItem', function(self, location)
            -- (only a right-click in the bags: Trade Prince, core/shortcut.lua)
            if ns.blizzard_house() or (GetMouseButtonClicked and GetMouseButtonClicked() ~= 'RightButton') then
                return
            end
            if self.ClearPostItem then
                self:ClearPostItem()
            end
            local id = type(location) == 'table' and C_Item and C_Item.DoesItemExist and C_Item.DoesItemExist(location)
                and C_Item.GetItemID(location)
            if id and ns.show_bag_item then
                ns.show_bag_item(id)
            end
        end)
    end
    local back = CreateFrame('Button', nil, window, 'UIPanelButtonTemplate')
    back:SetSize(96, 20)
    -- (on the left of the title bar: at the right, by the close button, it could not be clicked)
    back:SetPoint('TOPLEFT', 60, -1)
    -- (The game's title bar is a frame of its own, far over the window's level: TitleContainer, at 510
    -- in this client. Where it takes the mouse, a button under it is seen and gets no click: so over it.)
    local title = type(window.TitleContainer) == 'table' and window.TitleContainer or nil
    local over = title and type(title.GetFrameLevel) == 'function' and title:GetFrameLevel() or 0
    back:SetFrameLevel(math.max(window:GetFrameLevel() or 0, type(over) == 'number' and over or 0) + 20)
    back:SetText('NyoTrades')
    back:SetScript('OnClick', function()
        ns.use_blizzard(false)
    end)
end

ns.on_login(function()
    -- (another addon may have loaded the game's window before the login)
    hook()
    local frame = CreateFrame('Frame')
    frame:RegisterEvent('AUCTION_HOUSE_SHOW')
    frame:RegisterEvent('ADDON_LOADED')
    frame:SetScript('OnEvent', function(_, event, name)
        if event == 'ADDON_LOADED' and name ~= 'Blizzard_AuctionHouseUI' then
            return
        end
        hook()
        settle()
        -- (the game's window may come only after this event has gone round)
        if event == 'AUCTION_HOUSE_SHOW' then
            C_Timer.After(0, function()
                hook()
                settle()
            end)
        end
    end)
end)

-- Whether the trainer whose window is open teaches a profession (the game's type of trainer; IsTradeskillTrainer
-- where a client lacks that). Nothing is set.
function ns.at_profession_trainer()
    local kind = type(C_Trainer) == 'table' and C_Trainer.GetTrainerType
    local kinds = Enum and Enum.TrainerType
    if type(kind) == 'function' and type(kinds) == 'table' and kinds.Tradeskills ~= nil then
        local ok, got = pcall(kind)
        return ok and got == kinds.Tradeskills
    end
    if type(IsTradeskillTrainer) ~= 'function' then
        return false
    end
    local ok, got = pcall(IsTradeskillTrainer)
    return ok and got and true or false
end

-- NyoTrades Professions, loaded once: when the game loads its profession window or opens a profession, or
-- at a profession trainer, whichever comes first (the game loads Blizzard_Professions only then), or at
-- login when another addon has loaded that window already. Not there or switched off: the game says so in
-- what it gives back, and nothing else happens. (Its frame is made as this file loads: the game may load
-- its window before the login. TRAINER_UPDATE: as TRAINER_SHOW comes, the game may not say yet which kind
-- of trainer it is.)
local COMPANION = 'NyoTrades_Professions'
local companion = CreateFrame('Frame')
local function load_companion()
    companion:UnregisterEvent('ADDON_LOADED')
    companion:UnregisterEvent('TRADE_SKILL_SHOW')
    companion:UnregisterEvent('TRAINER_SHOW')
    companion:UnregisterEvent('TRAINER_UPDATE')
    -- (only for a game it has a window for: Forever's, and Retail's own build of it; Game.lua, craft_window)
    if companion.asked or not ns.game.craft_window then
        return
    end
    companion.asked = true
    local load = C_AddOns and C_AddOns.LoadAddOn or LoadAddOn
    if type(load) == 'function' then
        pcall(load, COMPANION)
    end
end
-- (and in a click on the tracker: Tracker.lua)
ns.load_professions = load_companion
companion:RegisterEvent('ADDON_LOADED')
-- (an event this client does not know raises an error when asked for)
pcall(companion.RegisterEvent, companion, 'TRADE_SKILL_SHOW')
pcall(companion.RegisterEvent, companion, 'TRAINER_SHOW')
pcall(companion.RegisterEvent, companion, 'TRAINER_UPDATE')
local function companion_event(event, name)
    local trainer = event == 'TRAINER_SHOW' or event == 'TRAINER_UPDATE'
    if event == 'TRADE_SKILL_SHOW' or trainer and ns.at_profession_trainer() or name == 'Blizzard_Professions' then
        load_companion()
    end
end
ns.on_login(function()
    if ProfessionsFrame then
        load_companion()
    end
end)

-- NyoTrades Mail (an addon of its own: our window in the place of the game's mailbox), loaded once, when a
-- mailbox is first opened. The game's mailbox window is there from the start; where ours is the player's
-- choice (NyoTradesDB.blizzard_mail: true the game's) and the addon can be loaded, it leaves the layout at
-- login, before it is ever shown: in it, another window of the game's opening (the friends list) would
-- take its place, and hidden it closes the mailbox. Should the loading fail after all, the game's window
-- stands where the layout would put it, and is in the layout again from the next visit on.
-- (Heard by the same frame as the loading of NyoTrades Professions, each with its own events.)
local MAIL = 'NyoTrades_Mail'
function ns.blizzard_mail()
    return type(NyoTradesDB) == 'table' and NyoTradesDB.blizzard_mail == true
end
local function mail_loadable()
    local ask = C_AddOns and C_AddOns.IsAddOnLoadable
    if type(ask) ~= 'function' then
        return false
    end
    -- (third: as an addon loaded on demand; else the game says it is not loadable for being one)
    local ok, loadable = pcall(ask, MAIL, nil, true)
    return ok and loadable == true
end
pcall(companion.RegisterEvent, companion, 'MAIL_SHOW')
local function mailbox_event(event)
    local window = MailFrame
    if event == 'MAIL_CLOSED' then
        -- (only after a failed loading; once the game has hidden its window)
        C_Timer.After(0, function()
            if window and not window:IsShown() then
                ns.place_frame(window, true)
                companion:UnregisterEvent('MAIL_CLOSED')
            end
        end)
        return
    end
    companion:UnregisterEvent('MAIL_SHOW')
    local load = C_AddOns and C_AddOns.LoadAddOn or LoadAddOn
    local ok, loaded
    if type(load) == 'function' then
        ok, loaded = pcall(load, MAIL)
    end
    if not (ok and loaded) and type(window) == 'table' and outside[window] then
        home(window)
        pcall(companion.RegisterEvent, companion, 'MAIL_CLOSED')
    end
end
companion:SetScript('OnEvent', function(_, event, name)
    if event == 'MAIL_SHOW' or event == 'MAIL_CLOSED' then
        mailbox_event(event)
    else
        companion_event(event, name)
    end
end)
ns.on_login(function()
    if type(MailFrame) == 'table' and not ns.blizzard_mail() and mail_loadable() then
        ns.place_frame(MailFrame, false)
    end
end)
