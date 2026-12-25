-- Reload: when a /reload is worth it, and the button in the window's top that does it.
--
-- The game writes the saved settings (NyoTradesDB) only at logout and /reload, and loads the addon's
-- files (Companion.lua among them, written by the companion program outside the game) only at login and
-- /reload. The program notices a writing within seconds, takes it in and writes Companion.lua anew; it
-- also looks at the market every so often (NyoTradesCompanion.at, next, every). Neither shows before the
-- next /reload. The addon cannot see the program: everything here is concluded, not known.
--
-- The stamp (the contract with the program, fetcher/learn.py): at every writing NyoTradesDB.stamp is a
-- whole number of its own, the server's seconds times 1000 and 0 to 999 more, larger than the one before
-- it. The program names the stamp of the last writing it took in whole in Companion.lua's read.stamps.
-- NyoTradesDB.sent keeps the last MOST_SENT writings, oldest first: {stamp, time, lines}, lines being how
-- many lines the addon added to its records since the writing before (journal, ledger, makings: the
-- writing functions tell ns.record_added; the journal's tip lines are not counted, they only note what
-- the companion's page showed).
--
-- ns.reload_state() -> nil (nothing to say) or {kind, glow, text, note}:
--   send     lines were added since this load (RELOAD_LEAST or more): the program sees them only after a
--            reload. Glows.
--   fetch    the newest writing that carried lines is the one just before this load and the program has
--            not confirmed it yet (no stamp of it or of a later writing in read.stamps): READ_WAIT seconds
--            after the load it has probably taken it in. Glows.
--   market   the program's next look at the market (next) is MARKET_SLACK past: new market data is
--            probably ready. Glows.
--   idle     a writing with lines the program had IDLE_AFTER seconds or more for before this load, or
--            READ_WAIT and a reload after it, is still not confirmed: it seems not to run. No glow.
--   stopped  past next by more than the time between two looks (ns.companion_works, as the companion's
--            tab says it): probably not running. No glow.
-- send before fetch before market; idle and stopped hold back fetch and market and stand as the note of a
-- send. Without Companion.lua, without its read (an older program) or without stamps (a first run) there
-- is no fetch and no idle.
-- A limit: the program names the stamps only of the saved files it watches. Played on an account whose
-- file it does not watch, no writing is ever confirmed: that reads as idle.
local _, ns = ...
local L = ns.L

local floor, format, type, ipairs, select, tonumber, date = floor, format, type, ipairs, select, tonumber, date

-- Seconds (estimates, not measured): the program's watch takes in a writing within a few seconds, so
-- READ_WAIT after a load it has probably done it; a writing it had IDLE_AFTER for and did not take in
-- says it is not running; a look at the market takes MARKET_SLACK to fetch and write.
local READ_WAIT, IDLE_AFTER, MARKET_SLACK = 8, 60, 90
-- lines added since the load from which the button glows (one: a purchase or a post is what is worth
-- having looked at)
local RELOAD_LEAST = 1
-- the writings kept in NyoTradesDB.sent
local MOST_SENT = 6
-- seconds between two looks at the state while the window is shown
local TICK = 5
-- the stamps' bound: a Lua number keeps every digit under it (as the program reads them; a stamp now is
-- about 1.8e12, far under it)
local STAMP_MOST = 2 ^ 53

local added = 0 -- lines added to the records since this load
local loaded_at -- the server's seconds at the load
local at_load -- what was concluded at the load of the writings: nil, 'fetch' or 'idle'
local state, state_at, state_added -- the last state worked out, the second and the count it was worked out at

-- A line was added to the records (Journal.lua, Ledger.lua, Made.lua)
function ns.record_added(n)
    added = added + (type(n) == 'number' and n or 1)
end

-- the writings kept: only what reads as one
local function sent_list(db)
    local list = {}
    for _, one in ipairs(type(db) == 'table' and type(db.sent) == 'table' and db.sent or {}) do
        if type(one) == 'table' and type(one.stamp) == 'number' and type(one.time) == 'number' and type(one.lines) == 'number' then
            list[#list + 1] = one
        end
    end
    return list
end

-- the companion's beat as loaded, or nil
local function beat()
    return type(NyoTradesCompanion) == 'table' and NyoTradesCompanion or nil
end

-- At the load: whether the newest writing with lines waits for the program (fetch) or was left by it
-- (idle). Nothing without the program's stamps or without writings.
local function conclude()
    local read = beat() and beat().read
    local stamps = type(read) == 'table' and type(read.stamps) == 'table' and read.stamps or nil
    local sent = sent_list(NyoTradesDB)
    if not stamps or #sent == 0 then
        return nil
    end
    local known = {}
    for _, stamp in ipairs(stamps) do
        if type(stamp) == 'number' then
            known[stamp] = true
        end
    end
    local newest
    for i = #sent, 1, -1 do
        if sent[i].lines > 0 then
            newest = i
            break
        end
    end
    if not newest then
        return nil
    end
    -- (confirmed: its stamp or a later writing's is among those the program took in)
    for i = newest, #sent do
        if known[sent[i].stamp] then
            return nil
        end
    end
    -- (reloaded once already READ_WAIT or more after it, and still not taken in: it had its chance. Else
    -- the fetch's glow would ask for one reload after another while the program does not run)
    if newest < #sent and sent[#sent].time - sent[newest].time >= READ_WAIT then
        return 'idle'
    end
    return loaded_at - sent[newest].time < IDLE_AFTER and 'fetch' or 'idle'
end

-- Whether the companion runs, by its beat as loaded (Companion.lua), at `now`: true, false (a look
-- overdue by more than the time between two: it has stopped), nil (never seen). Second value: whether
-- it promises a next look (a paused program names none: next no later than at). Third: the time of the
-- next look, or of the last where none is promised. The companion's tab says it by the same (Window\AdvisorTab.lua).
function ns.companion_works(now)
    local its = beat()
    if not (its and type(its.at) == 'number') then
        return nil, false, nil
    end
    local every = type(its.every) == 'number' and its.every > 0 and its.every or 1200
    local promised = type(its.next) == 'number' and its.next > its.at
    local due = promised and its.next or its.at
    return now <= due + every, promised, due
end

ns.on_login(function()
    loaded_at, added, state = ns.now(), 0, nil
    at_load = conclude()
end)

-- At logout and /reload, as the game is about to write the saved settings: a stamp of this writing, and
-- the writing in NyoTradesDB.sent
local function stamp_writing()
    if type(NyoTradesDB) ~= 'table' then
        return
    end
    local db, now = NyoTradesDB, floor(ns.now())
    local stamp = now * 1000 + (math.random and math.random(0, 999) or 0)
    -- (never the same twice, never under the one before: a clock set back, two writings in a second)
    if type(db.stamp) == 'number' and db.stamp < STAMP_MOST - 1 and stamp <= db.stamp then
        stamp = floor(db.stamp) + 1
    end
    if stamp >= STAMP_MOST then
        return
    end
    local sent = sent_list(db)
    sent[#sent + 1] = {stamp = stamp, time = now, lines = added}
    while #sent > MOST_SENT do
        table.remove(sent, 1)
    end
    db.stamp, db.sent = stamp, sent
    -- (once: a second logout event of the same writing adds nothing)
    added = 0
end

local events = CreateFrame('Frame')
events:RegisterEvent('PLAYER_LOGOUT')
events:SetScript('OnEvent', function(_, event)
    if event == 'PLAYER_LOGOUT' then
        stamp_writing()
    end
end)

-- the moment of the next look as the player's clock says it: "12:05"
local function clock(t)
    return date('%H:%M', t)
end

local function work_out(now)
    -- (whether it runs as the companion's tab says it: never glowing for the market while that says it
    -- does not run; a paused program promises no look, so no market data)
    local works, promised, next_at = ns.companion_works(now)
    local stopped = works == false
    local market = works and promised and now > next_at + MARKET_SLACK and at_load ~= 'idle'
    local note
    if at_load == 'idle' then
        note = L.RELOAD_IDLE
    elseif stopped then
        local ago = ns.learn and ns.learn.companion and select(3, ns.learn.companion())
        note = format(L.RELOAD_STOPPED, ago or format(L.AGO, ns.age_text(now - beat().at)))
    end
    if added >= RELOAD_LEAST then
        -- (one text for both when new market data is probably there too)
        local text
        if market then
            text = added == 1 and format(L.RELOAD_SEND_ONE_MARKET, clock(next_at)) or format(L.RELOAD_SEND_MARKET, added, clock(next_at))
        else
            text = added == 1 and L.RELOAD_SEND_ONE or format(L.RELOAD_SEND, added)
        end
        return {kind = 'send', glow = true, text = text, note = note, lines = added}
    elseif at_load == 'fetch' and not stopped and now >= loaded_at + READ_WAIT then
        return {kind = 'fetch', glow = true, text = L.RELOAD_FETCH, note = note}
    elseif market then
        return {kind = 'market', glow = true, text = format(L.RELOAD_MARKET, clock(next_at)), market = next_at}
    elseif note then
        return {kind = at_load == 'idle' and 'idle' or 'stopped', glow = false, text = note}
    end
    return nil
end

-- What is worth a reload now, or nil: worked out at most once a second, and anew when lines were added
function ns.reload_state()
    local now = ns.now()
    if not loaded_at then
        return nil
    end
    if state_at ~= now or state_added ~= added then
        state, state_at, state_added = work_out(now), now, added
    end
    return state or nil
end

-- the companion page's sentence of it (Advisor.lua): for send, fetch and idle; the state's kind second
function ns.reload_said()
    local now = ns.reload_state()
    if now and (now.kind == 'send' or now.kind == 'fetch' or now.kind == 'idle') then
        return now.text, now.kind
    end
end

---------------------------------------------------------------------------------------------------

local function reload()
    if C_UI and C_UI.Reload then
        C_UI.Reload()
    elseif ReloadUI then
        ReloadUI()
    end
end

local function tip(self)
    local now = ns.reload_state()
    GameTooltip:SetOwner(self, 'ANCHOR_BOTTOMRIGHT')
    GameTooltip:SetText(L.RELOAD, 1, .82, 0)
    GameTooltip:AddLine(now and now.text or L.RELOAD_NOTHING, 1, 1, 1, true)
    if now and now.note then
        GameTooltip:AddLine(now.note, 1, 1, 1, true)
    end
    -- (and when the program last looked, as the companion's tab says it)
    if ns.learn and ns.learn.companion then
        local _, _, ago = ns.learn.companion()
        GameTooltip:AddLine(ago and format(L.RELOAD_LOOKED, ago) or L.RELOAD_NEVER, .6, .6, .6, true)
    end
    GameTooltip:Show()
end

-- A soft glow over a button, pulsing where the game has animations (a still light where not): made once
-- on b (b.glow, b.pulse), off to begin with; seconds a fade takes. Shared: the Snipes tab's button
-- "Suggest" pulses so while its target is stale (Window\SnipesTab.lua).
function ns.pulse_glow(b, seconds)
    if b.glow then
        return
    end
    b.glow = b:CreateTexture(nil, 'ARTWORK')
    b.glow:SetColorTexture(1, .82, 0, .45)
    b.glow:SetAllPoints()
    if b.glow.SetBlendMode then
        b.glow:SetBlendMode('ADD')
    end
    b.glow:Hide()
    local pulse = b.glow.CreateAnimationGroup and b.glow:CreateAnimationGroup()
    if pulse then
        pulse:SetLooping('BOUNCE')
        local fade = pulse:CreateAnimation('Alpha')
        if fade then
            fade:SetFromAlpha(.2)
            fade:SetToAlpha(1)
            fade:SetDuration(seconds or .9)
            if fade.SetSmoothing then
                fade:SetSmoothing('IN_OUT')
            end
        end
        b.pulse = pulse
    end
    b.glowing = false
end

-- the glow on or off (nothing changes while it is as asked: the pulse is not begun anew)
function ns.pulse_set(b, on)
    on = on and true or false
    if not b.glow and not on then
        return
    end
    ns.pulse_glow(b)
    if b.glowing == on then
        return
    end
    b.glowing = on
    b.glow:SetShown(on)
    if b.pulse then
        if on then
            b.pulse:Play()
        else
            b.pulse:Stop()
        end
    end
end
local glow = ns.pulse_set

-- The button as wide as the top's first row leaves it: whole, or as an icon (its word in its tooltip).
-- What is room enough is the top's to say (Header.lua: b.fit, true for the icon); nothing changes while
-- it cannot say yet.
local function fit(b)
    local narrow = b.fit and b.fit(b)
    if narrow == nil then
        return
    end
    b.narrow = narrow
    b:SetWidth(narrow and ns.HEADER_NARROW or b.wide)
    b.label:SetShown(not narrow)
    b.icon:SetShown(narrow)
end

-- what decides how wide the button is: f(b), true for the icon, nil while not known (Header.lua)
function ns.reload_fit(b, f)
    b.fit = f
    fit(b)
end

local draw
local function tick(b)
    b.ticking = false
    -- (only while the window is shown: closed, the glow stops and the looks with it)
    if not (b.parent:IsShown() and b:IsShown()) then
        glow(b, false)
        return
    end
    local before = b.said
    draw(b)
    -- (the state moved by time alone: the window is drawn anew, the companion's page with it)
    if b.said ~= before and ns.watch_refresh then
        ns.watch_refresh()
    end
end

function draw(b)
    fit(b)
    local now = ns.reload_state()
    b.said = now and now.kind .. ':' .. now.text or ''
    glow(b, (now and now.glow and b.parent:IsShown()) == true)
    if not b.ticking and b.parent:IsShown() and C_Timer and C_Timer.After then
        b.ticking = true
        C_Timer.After(TICK, function()
            tick(b)
        end)
    end
end

-- The button, at the right of the window's top left of `anchor` (the gold): always there, a click
-- reloads; it glows while a reload is worth it.
function ns.reload_button(parent, anchor)
    local b = CreateFrame('Button', nil, parent)
    b.parent = parent
    b.label = b:CreateFontString(nil, 'OVERLAY', 'GameFontHighlightSmall')
    b.label:SetJustifyH('CENTER')
    b.label:SetWordWrap(false)
    b.label:SetAllPoints()
    b.label:SetText(L.RELOAD)
    b.wide, b.anchor = (tonumber((b.label:GetStringWidth())) or 50) + 16, anchor
    b:SetSize(b.wide, 18)
    -- (its gap to the gold and its width as an icon: Header.lua's, which places it)
    b:SetPoint('RIGHT', anchor, 'LEFT', -(ns.HEADER_GOLD_GAP or 12), 0)
    -- (where the top has no room for its word: the button as an icon, the word in its tooltip)
    b.icon = b:CreateTexture(nil, 'ARTWORK')
    b.icon:SetSize(14, 14)
    b.icon:SetPoint('CENTER')
    b.icon:SetTexture([[Interface\Buttons\UI-RefreshButton]])
    b.icon:Hide()
    local back = b:CreateTexture(nil, 'BACKGROUND')
    back:SetColorTexture(1, 1, 1, .08)
    back:SetAllPoints()
    local lit = b:CreateTexture(nil, 'HIGHLIGHT')
    lit:SetColorTexture(1, 1, 1, .08)
    lit:SetAllPoints()
    ns.pulse_glow(b, .9)
    b:SetScript('OnClick', reload)
    b:SetScript('OnEnter', tip)
    b:SetScript('OnLeave', function()
        GameTooltip:Hide()
    end)
    b:SetScript('OnHide', function(self)
        glow(self, false)
    end)
    draw(b)
    return b
end

-- the button as the window is drawn
function ns.reload_draw(b)
    if b then
        draw(b)
    end
end
