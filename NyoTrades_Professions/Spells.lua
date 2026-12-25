-- The one secure button that casts a spell of the overview page (fishing, find minerals, a campfire):
-- casting is protected, so an addon's own click may not do it; a button of the game's
-- SecureActionButtonTemplate clicked by the player may. A spell that opens a profession needs none: our
-- icon opens it (Overview.lua, Book.lua).
--
-- It is there only while the mouse is on such an icon of ours. The icon's OnEnter fires only when the
-- icon really is the topmost frame under the mouse, so the button never lies over another window that
-- covers our icons: it is put over the icon then (in our window's strata, one level above the icon) and
-- takes the mouse, with the icon's tooltip, drag and shift-click; its own OnLeave takes it away again.
--
-- It is kept apart from our window on purpose. A secure frame makes the frames it hangs from or is
-- anchored to protected; were it a child of our window or anchored to it, our window could no longer be
-- shown, hidden or moved in combat. So it hangs from UIParent alone and is placed by the icon's place on
-- the screen (its left and top, size and scale). Placed anew at each hover, it can never be stale.
--
-- It is never shown in combat (the game would refuse that), and hidden: by its OnLeave, when our window
-- or the overview page goes, at a tab click or page change, when our dialog opens, when the spell list
-- changes, and in the handler of PLAYER_REGEN_DISABLED (still allowed there). All of these are out of
-- combat or in that handler; in combat it is hidden already, so no call of ours is ever blocked.
-- Without the template's code or InCombatLockdown there is no button: the icons then only drag, link and
-- open professions.
local _, ns = ...
-- (WoW Forever's window alone: on another game this file leaves at once, should a client load it despite
-- its .toc line; Retail\Probe.lua counts such loads)
if not (ns.nt and ns.nt.game and ns.nt.game.id == 'forever') then
    ns.forever_loaded = (ns.forever_loaded or 0) + 1
    return
end

local type = type

local button
-- Combat by our own flag as well as by the game's: in the handlers of PLAYER_REGEN_DISABLED
-- InCombatLockdown() may still say false, and another handler of that event (a redraw) must not show the
-- button again.
local fighting = false

-- whether this client lets us build it: the template's click (SecureTemplates.lua) and combat's state
local function possible()
    return type(SecureActionButton_OnClick) == 'function' and type(InCombatLockdown) == 'function'
end

local function number(value)
    return type(value) == 'number' and value or nil
end

-- Hidden (with the tooltip it owns, should the mouse be on it). A no-op while hidden: so never a call
-- in combat, where it is hidden since combat began.
function ns.spell_button_hide()
    if not (button and button:IsShown()) then
        return
    end
    local owns = GameTooltip.IsOwned and GameTooltip:IsOwned(button) or GameTooltip.GetOwner and GameTooltip:GetOwner() == button
    button:Hide()
    button.entry = nil
    if owns then
        GameTooltip:Hide()
    end
end

-- (its scripts: the icon's, for the spell it lies over; the template's click stays its own)
local function enter(self)
    ns.spell_tip(self, self.entry)
end
local function leave()
    ns.spell_button_hide()
    GameTooltip:Hide()
end
local function drag(self)
    ns.pick_up(self.entry)
end
-- (a shift-click links the spell; once a click: the button hears the key both going down and up)
local function click(self, _, down)
    if not down and IsShiftKeyDown and IsShiftKeyDown() then
        ns.link_spell(self.entry)
    end
end

local function build()
    local b = CreateFrame('Button', nil, UIParent, 'SecureActionButtonTemplate')
    b:Hide()
    -- Left button only: right and middle clicks reach no handler. type1 casts a plain left click. The
    -- template looks for the attribute with the click's exact modifiers first (shift-type1 on a
    -- shift-click), then *type1: so shift-type1, the template's no action, wins on shift (the hooked
    -- click links instead), and *type1, no action as well, on ctrl, alt and any mix of them; a click
    -- without modifiers finds type1 first.
    b:RegisterForClicks('LeftButtonUp', 'LeftButtonDown')
    b:RegisterForDrag('LeftButton')
    local none = type(ATTRIBUTE_NOOP) == 'string' and ATTRIBUTE_NOOP or ''
    b:SetAttribute('type1', 'spell')
    b:SetAttribute('shift-type1', none)
    b:SetAttribute('*type1', none)
    b:HookScript('OnEnter', enter)
    b:HookScript('OnLeave', leave)
    b:HookScript('OnDragStart', drag)
    b:HookScript('OnClick', click)
    button = b
    ns.spell_button = b
    return b
end

-- Asked by an icon's OnEnter (Overview.lua): the button over it, for a spell cast from here, out of
-- combat, with our window on the overview and no dialog of ours. Whether it is shown.
function ns.spell_button_offer(icon)
    local entry = icon.entry
    local frame = ns.frame
    if not possible() or fighting or ns.in_combat() or not (entry and entry.cast and entry.spell) then
        return false
    end
    if not (frame and frame:IsShown() and frame.page == 'overview') or ns.dialog_shown() then
        return false
    end
    local left, top = number((icon:GetLeft())), number((icon:GetTop()))
    local width, height = number((icon:GetWidth())) or icon.size, number((icon:GetHeight())) or icon.size
    if not (left and top and width and height) then
        return false
    end
    local b = button or build()
    b.icon = icon
    -- (the icon's places are in its own scale; the button's in its own: UIParent's)
    local ratio = (number((icon:GetEffectiveScale())) or 1) / (number((b:GetEffectiveScale())) or 1)
    b.entry = entry
    b:SetAttribute('spell', entry.spell)
    b:SetFrameStrata(frame:GetFrameStrata() or 'HIGH')
    b:SetFrameLevel((number((icon:GetFrameLevel())) or 0) + 1)
    b:ClearAllPoints()
    b:SetPoint('TOPLEFT', UIParent, 'BOTTOMLEFT', left * ratio, top * ratio)
    b:SetSize(width * ratio, height * ratio)
    b:Show()
    return true
end

-- The overview drawn anew (Overview.lua): hidden where its icon no longer shows the spell it casts, so
-- that no stale spell is ever cast; else it keeps the icon's new entry
function ns.spell_button_check()
    if not (button and button:IsShown()) then
        return
    end
    local icon = button.icon
    local entry = icon and icon:IsShown() and icon.entry
    if entry and entry.cast and button.entry and entry.spell == button.entry.spell then
        button.entry = entry
    else
        ns.spell_button_hide()
    end
end

-- Combat: hidden at once as it starts (still allowed in this event), never shown till it ends; drawn
-- anew either way (the tooltips and Unlearn say what combat allows). Listened to for the whole session:
-- two tiny handlers.
local events = CreateFrame('Frame')
pcall(events.RegisterEvent, events, 'PLAYER_REGEN_DISABLED')
pcall(events.RegisterEvent, events, 'PLAYER_REGEN_ENABLED')
events:SetScript('OnEvent', function(_, event)
    if event == 'PLAYER_REGEN_DISABLED' then
        fighting = true
        ns.spell_button_hide()
    else
        fighting = false
    end
    ns.redraw_soon()
end)
