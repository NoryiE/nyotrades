-- The tracker: a small box on the screen with the next step of the way "Skill up" shows (NyoTrades
-- Professions' SkillPage.lua), while no profession is open too. Off till its toggle on that page is clicked.
-- Here, and not in NyoTrades Professions, as that is loaded on demand: the box is there from the login on.
--
-- It works no way out: it shows the one handed over last (ns.tracker_set, each time that page draws another way,
-- while the box is on), and of it what the game says now: the skill (which step it is in, how many makings are
-- left of it), the bags and the bank (what is held), a recipe learned (its sentence goes). A material reads
-- "bags / needed"; while the bags alone do not do and the bank holds some, "bags +n bank / needed": those are
-- to be fetched first. Red: both together lack it; white: enough with the bank's; grey: the bags do.
--   skill at the maximum          one line that says so
--   below it, but in no step      (a higher rank learned) one line: the page is to be opened
--   no way of this character's, the profession gone, no skill said by the game: hidden
-- Drawn anew by events alone, once for a burst; switched off, nothing is listened to and nothing written, and
-- before it is first switched on there is no frame. WoW Forever alone: the page is there only.
-- Saved: NyoTradesDB.tracker = {on (true, or nil), at {point, relative point, x, y}, of {["name-realm"] = the way:
--   {line (the profession's skill line), name, made (the server's time), level (the skill it begins at), now (the
--   first step's chance at that skill, as the way counted it; nil: the thresholds'), steps {{recipe, name, item
--   (nil: none made), from, to, yellow, grey, ups, parts ("item:units,item:units", of a making), learn (the page's
--   sentence of what to learn first, nil: nothing)}}}}}
-- For the game alone: the companion reads the saved tables by name (fetcher\learn.py), and not this one.
local _, ns = ...
local L = ns.L

local type, ipairs, pcall, tonumber, format, gmatch, ceil, max, min = type, ipairs, pcall, tonumber, format, gmatch, ceil, max, min

---------------------------------------------------------------------------------------------------
-- how skill is gained: the one rule, for the box and for the way itself (NyoTrades Professions' Skill.lua)

-- the chance that a making gives skill at a skill, by the thresholds {yellow, grey}
function ns.skill_chance(fact, skill)
    if skill < fact.yellow then
        return 1
    elseif skill >= fact.grey then
        return 0
    end
    return (fact.grey - skill) / (fact.grey - fact.yellow)
end

-- the makings a point takes on average (only where the recipe gives any there); own: the character's skill as the
-- way begins, where one.now goes before the thresholds
function ns.skill_makings_at(one, skill, own)
    return 1 / ((skill == own and one.now or ns.skill_chance(one, skill)) * one.ups)
end

-- a sum of makings as a step has it: whole (a hair less, so that a sum that is whole but for its rounding
-- stays it)
function ns.whole_makings(sum)
    return sum > 0 and max(1, ceil(sum - 1e-6)) or 0
end

---------------------------------------------------------------------------------------------------
-- what the box says

local DAY = 86400
-- the rows of materials at most (then one that says how many more)
local MATERIALS = 6

local function forever()
    return ns.game.id == 'forever'
end

local function me()
    return (UnitName and UnitName('player') or '?') .. '-' .. (GetRealmName and GetRealmName() or '?')
end

-- the tracker's saved table; nil without one (made where asked to: create)
local function saved(create)
    if type(NyoTradesDB) ~= 'table' then
        return nil
    end
    if type(NyoTradesDB.tracker) ~= 'table' and create then
        NyoTradesDB.tracker = {}
    end
    return type(NyoTradesDB.tracker) == 'table' and NyoTradesDB.tracker or nil
end

function ns.tracker_on()
    local db = forever() and saved()
    return db and db.on == true or false
end

-- (a saved file may have been edited by hand: only a whole way is one)
local function all_of(kind, t, names)
    for _, name in ipairs(names) do
        if type(t[name]) ~= kind then
            return false
        end
    end
    return true
end
local WAY, STEP = {'line', 'made', 'level'}, {'recipe', 'from', 'to', 'yellow', 'grey', 'ups'}
local function kept()
    local db = saved()
    local way = db and type(db.of) == 'table' and db.of[me()]
    if type(way) ~= 'table' or not all_of('number', way, WAY) or type(way.name) ~= 'string' or type(way.steps) ~= 'table'
        or way.now ~= nil and type(way.now) ~= 'number' then
        return nil
    end
    for _, step in ipairs(way.steps) do
        if type(step) ~= 'table' or not all_of('number', step, STEP) or type(step.name) ~= 'string' or type(step.parts) ~= 'string'
            or step.learn ~= nil and type(step.learn) ~= 'string' then
            return nil
        end
    end
    return way
end

-- a profession's skill and its maximum now, by its skill line; nil where the character has it not, or the game
-- says none
local function skill_of(line)
    if type(GetProfessions) ~= 'function' or type(GetProfessionInfo) ~= 'function' then
        return nil
    end
    local got = {pcall(GetProfessions)}
    for i = 2, got[1] and 8 or 0 do
        if got[i] then
            local ok, _, _, level, most, _, _, its = pcall(GetProfessionInfo, got[i])
            if ok and its == line then
                level, most = tonumber(level), tonumber(most)
                if level and most and most > 0 then
                    return level, most
                end
                return nil
            end
        end
    end
end

-- the makings left of a step from a skill on; nil where the saved figures give none
local function makings_left(way, step, level)
    local one, sum = {yellow = step.yellow, grey = step.grey, ups = step.ups, now = way.now}, 0
    for skill = level, step.to - 1 do
        sum = sum + ns.skill_makings_at(one, skill, way.level)
    end
    return sum > 0 and sum < 1e6 and ns.whole_makings(sum) or nil
end

-- what the bags hold of an item, and what the bank holds besides (as remembered: Bank.lua)
local function held(id)
    local count = C_Item and C_Item.GetItemCount or GetItemCount
    return type(count) == 'function' and tonumber((count(id))) or 0, ns.bank_count(id, true)
end

-- The box's lines from the way kept and what the game says now: {{text, right (words at the right end), head,
-- wide (the words at the right name the bank too: they take more room)}}, nil: hidden. Second value: a
-- material's name is not known to the game yet
function ns.tracker_lines()
    local way = kept()
    local level, most
    if way then
        level, most = skill_of(way.line)
    end
    if not level then
        return nil
    end
    local dash = ns.window_dash
    local GRAY, RED = dash.GRAY, dash.RED
    local lines, unnamed = {{text = format(L.TRK_HEAD, way.name, level, most), head = true}}, false
    local function add(text, right, wide)
        lines[#lines + 1] = {text = text, right = right, wide = wide}
    end
    if level >= most then
        add(GRAY .. L.TRK_MAX .. '|r')
        return lines, false
    end
    local at, makings
    for i, step in ipairs(way.steps) do
        if step.from <= level and level < step.to then
            at, makings = i, makings_left(way, step, level)
            break
        end
    end
    if not makings then
        add(GRAY .. L.TRK_OPEN .. '|r')
        return lines, false
    end
    local step, after = way.steps[at], way.steps[at + 1]
    if step.learn then
        add(step.learn)
    end
    add(format(L.TRK_MAKE, makings, step.name, step.to))
    local count = 0
    for id, units in gmatch(step.parts, '(%d+):(%d+)') do
        count = count + 1
        if count <= MATERIALS then
            local name, _, quality = ns.item_info(id)
            unnamed = unnamed or not name
            local need = tonumber(units) * makings
            local bags, bank = held(tonumber(id))
            local ready = bags >= need
            -- (the bank's are named only while they are needed: then they are to be fetched)
            local fetch = not ready and bank > 0
            local color = ready and GRAY or bags + bank < need and RED or ''
            local stop = color ~= '' and '|r' or ''
            local count = fetch and color .. bags .. stop .. ' ' .. format(L.BANK_CELL, bank) .. color .. ' / ' .. need .. stop
                or color .. bags .. ' / ' .. need .. stop
            add(ready and name and GRAY .. name .. '|r' or dash.colored_name(name, quality, id), count, fetch or nil)
        end
    end
    if count > MATERIALS then
        add(GRAY .. format(L.TRK_MORE, count - MATERIALS) .. '|r')
    end
    if after then
        add(GRAY .. format(L.TRK_NEXT, after.name, after.from) .. '|r')
    end
    local age = ns.now() - way.made
    if age > DAY then
        add(GRAY .. format(L.TRK_AGE, ns.age_text(age)) .. '|r')
    end
    return lines, unnamed
end

---------------------------------------------------------------------------------------------------
-- the box

-- (the room of a material's count at the right, and of one that names the bank too: "107 +107 Bank / 216"; the box
-- as wide as its longest sentence, between WIDTH and MOST_WIDTH: the game breaks a line before a coin's picture
-- too, which left the last coin of an amount alone in a second row)
local WIDTH, MOST_WIDTH, EDGE, LINE, GAP, COUNT_WIDTH, BANK_WIDTH = 280, 360, 8, 14, 3, 76, 128
local EVENTS = {'SKILL_LINES_CHANGED', 'NEW_RECIPE_LEARNED', 'BAG_UPDATE_DELAYED'}
-- where a frame can be held (a saved place names two of them), and how far from there at most
local ANCHORS = {TOPLEFT = true, TOP = true, TOPRIGHT = true, LEFT = true, CENTER = true, RIGHT = true, BOTTOMLEFT = true, BOTTOM = true, BOTTOMRIGHT = true}
local FAR = 1e5
local box, waiting

local function row(i)
    local one = box.rows[i]
    if not one then
        local text = ns.window_dash.text
        one = {text = text(box, i == 1 and 'GameFontNormal' or 'GameFontHighlightSmall'), right = text(box, 'GameFontHighlightSmall', 'RIGHT')}
        one.right:SetWidth(COUNT_WIDTH)
        box.rows[i] = one
    end
    return one
end

local function draw()
    local lines, unnamed = ns.tracker_lines()
    -- (as large as our windows, also once their scale is changed)
    local dash, scale = ns.window_dash, NyoTradesDB.scale
    box:SetScale(type(scale) == 'number' and max(dash.LEAST_SCALE, min(dash.MOST_SCALE, scale)) or 1)
    -- (a name still to come: heard of only while one is)
    if unnamed then
        pcall(box.RegisterEvent, box, 'GET_ITEM_INFO_RECEIVED')
    else
        pcall(box.UnregisterEvent, box, 'GET_ITEM_INFO_RECEIVED')
    end
    -- (how wide a sentence is in one row: asked of its own text, which has its font; a client that cannot say: WIDTH)
    local width = WIDTH
    for i, line in ipairs(lines or {}) do
        if not line.right then
            local text = row(i).text
            text:SetText(line.text)
            local whole = text.GetUnboundedStringWidth and tonumber((text:GetUnboundedStringWidth()))
            width = max(width, min(MOST_WIDTH, ceil(whole or 0) + 1 + 2 * EDGE))
        end
    end
    box:SetWidth(width)
    local y = EDGE
    for i = 1, max(#box.rows, lines and #lines or 0) do
        local line, one = lines and lines[i], row(i)
        if line then
            local room = line.right and (line.wide and BANK_WIDTH or COUNT_WIDTH) or nil
            one.right:SetWidth(room or COUNT_WIDTH)
            one.text:SetPoint('TOPLEFT', EDGE, -y)
            one.text:SetWidth(width - 2 * EDGE - (room and room + 4 or 0))
            -- (a sentence may take two rows; a material's name stays in its own)
            one.text:SetWordWrap(not line.right)
            one.text:SetMaxLines(line.right and 1 or 2)
            one.text:SetText(line.text)
            one.right:SetPoint('TOPRIGHT', -EDGE, -y)
            one.right:SetText(line.right or '')
            y = y + max(LINE, not line.right and tonumber((one.text:GetStringHeight())) or 0) + GAP
        end
        one.text:SetShown(line ~= nil)
        one.right:SetShown(line ~= nil and line.right ~= nil)
    end
    box:SetHeight(y - GAP + EDGE)
    box:SetShown(lines ~= nil)
end

-- drawn anew once for a burst of events (Bank.lua too, once the bank is read anew); nothing while it is off
function ns.tracker_refresh()
    if waiting or not (box and ns.tracker_on()) then
        return
    end
    waiting = true
    C_Timer.After(0, function()
        waiting = false
        if ns.tracker_on() then
            draw()
        end
    end)
end

-- a recipe learned: what was to be learned for it is done
local function learned(id)
    local way = kept()
    for _, step in ipairs(way and way.steps or {}) do
        if step.recipe == id then
            step.learn = nil
        end
    end
end

-- In the player's click: "Skill up" of the profession shown. NyoTrades Professions is loaded for it where it is not
-- yet (not in combat), and opens it (its SkillPage.lua, ns.tracker_open: false where it could not, in combat with
-- the window closed). A click that opens nothing says why
local function open(self)
    local way = not self.dragged and kept()
    if not way then
        return
    end
    local fight = InCombatLockdown and InCombatLockdown() and true or false
    if not ns.tracker_open and not fight then
        ns.load_professions()
    end
    if not ns.tracker_open then
        ns.notice(L.TRK_TITLE, fight and L.TRK_COMBAT or L.TRK_UNLOADED)
    elseif ns.tracker_open(way.line) == false then
        ns.notice(L.TRK_TITLE, L.TRK_COMBAT)
    end
end

-- an own plain frame, without a name: the game's saved layout then knows nothing of it
local function build()
    box = CreateFrame('Button', nil, UIParent, 'BackdropTemplate')
    box:Hide()
    box.rows = {}
    box:SetSize(WIDTH, LINE + 2 * EDGE)
    ns.window_look.backdrop(box)
    -- (under our windows, which are HIGH)
    box:SetFrameStrata('MEDIUM')
    box:SetClampedToScreen(true)
    -- (a saved file may have been edited by hand: a place the game would refuse is not taken)
    local at = saved().at
    if not (type(at) == 'table' and type(at[1]) == 'string' and type(at[2]) == 'string' and ANCHORS[at[1]] and ANCHORS[at[2]]
        and type(at[3]) == 'number' and type(at[4]) == 'number' and at[3] > -FAR and at[3] < FAR and at[4] > -FAR and at[4] < FAR) then
        at = {'LEFT', 'LEFT', 40, 80}
    end
    box:SetPoint(at[1], UIParent, at[2], at[3], at[4])
    box:SetMovable(true)
    box:RegisterForDrag('LeftButton')
    box:SetScript('OnDragStart', function(self)
        self.dragged = true
        self:StartMoving()
    end)
    box:SetScript('OnDragStop', function(self)
        self:StopMovingOrSizing()
        local point, _, relative, x, y = self:GetPoint(1)
        saved(true).at = {point, relative, x, y}
        -- (the button let go is no click, whichever of the two the game tells first)
        C_Timer.After(0, function()
            self.dragged = nil
        end)
    end)
    box:SetScript('OnClick', open)
    box:SetScript('OnEvent', function(_, event, id)
        if event == 'NEW_RECIPE_LEARNED' then
            learned(id)
        end
        ns.tracker_refresh()
    end)
end

local function start()
    if not box then
        build()
    end
    for _, event in ipairs(EVENTS) do
        -- (an event this client does not know raises an error when asked for)
        pcall(box.RegisterEvent, box, event)
    end
    ns.tracker_refresh()
end

-- In the player's click on the page's toggle: on or off; the way kept stays
function ns.tracker_toggle()
    local db = forever() and saved(true)
    if not db then
        return
    end
    db.on = not db.on or nil
    if db.on then
        start()
    elseif box then
        for _, event in ipairs(EVENTS) do
            pcall(box.UnregisterEvent, box, event)
        end
        pcall(box.UnregisterEvent, box, 'GET_ITEM_INFO_RECEIVED')
        box:Hide()
    end
end

-- The way the page shows, for this character (its shape: above); nothing while the box is off
function ns.tracker_set(way)
    if not ns.tracker_on() then
        return
    end
    local db = saved()
    if type(db.of) ~= 'table' then
        db.of = {}
    end
    db.of[me()] = way
    ns.tracker_refresh()
end

ns.on_login(function()
    if ns.tracker_on() then
        start()
    end
end)
