-- The player's professions as the game's overview page ("Berufe", its BookPage) knows them, and what our
-- window may do with their spells. Nothing drawn here (Overview.lua draws the page and the tabs).
-- The game is asked as its own overview and tabs ask it (the client's interface source, branch forever:
-- Blizzard_ProfessionsBook\Camelot\Blizzard_ProfessionsBook.lua, Update and FormatProfession;
-- Blizzard_Professions\Camelot\Blizzard_ProfessionsFrame.lua, RefreshRightTabs): GetProfessions gives the
-- indexes, GetProfessionInfo each one's name, skill and spell book slots, C_SpellBook each slot's spell.
-- Each of them is looked for before it is called, and called under pcall; what one would give is left
-- out where it is not there. Nothing is kept: the game is asked again at each drawing.
-- What is done with a spell is done only in the player's own click or drag (Overview.lua, Spells.lua):
-- opening a profession, picking a spell up for an action bar, its link into chat. Casting one is
-- protected; only the secure button of Spells.lua does that.
local _, ns = ...
-- (WoW Forever's window alone: on another game this file leaves at once, should a client load it despite
-- its .toc line; Retail\Probe.lua counts such loads)
if not (ns.nt and ns.nt.game and ns.nt.game.id == 'forever') then
    ns.forever_loaded = (ns.forever_loaded or 0) + 1
    return
end
local state = ns.state

local type, pcall, tonumber, ipairs = type, pcall, tonumber, ipairs

-- the spell book of the player's own spells (the game's: Enum.SpellBookSpellBank.Player)
local function bank()
    return Enum and type(Enum.SpellBookSpellBank) == 'table' and Enum.SpellBookSpellBank.Player or 0
end
ns.spell_bank = bank

-- a function of C_SpellBook or C_SkillInfo, nil where this client has none of that name
local function of(api, name)
    local f = type(api) == 'table' and api[name]
    return type(f) == 'function' and f or nil
end
function ns.book_api(name)
    return of(C_SpellBook, name)
end

-- whether our overview page can be drawn at all: without these the game's page stays
function ns.overview_ready()
    return type(GetProfessions) == 'function' and type(GetProfessionInfo) == 'function'
end

-- One profession by its index (one of GetProfessions'): {index, name, icon, level, most, bonus, count (its
-- spells), offset (the slot before its first spell), line (its skill line), primary}; nil where the
-- game says nothing of it.
local function profession(index, primary)
    if not index then
        return nil
    end
    local ok, name, icon, level, most, count, offset, line, bonus = pcall(GetProfessionInfo, index)
    if not ok or type(name) ~= 'string' then
        return nil
    end
    return {index = index, name = name, icon = icon, level = tonumber(level) or 0, most = tonumber(most) or 0,
        bonus = tonumber(bonus) or 0, count = tonumber(count) or 0, offset = tonumber(offset) or 0, line = line, primary = primary}
end

-- the indexes GetProfessions gives, its first seven (on this client: the two primary ones, then first aid,
-- fishing, cooking; the game's tabs take seven)
local function indexes()
    if not ns.overview_ready() then
        return {}
    end
    local got = {pcall(GetProfessions)}
    if not got[1] then
        return {}
    end
    return {n = 7, got[2], got[3], got[4], got[5], got[6], got[7], got[8]}
end

-- a slot's spell book entry (the game's table: name, iconID, spellID, itemType, isPassive), nil without one
function ns.slot_info(slot)
    local get = ns.book_api('GetSpellBookItemInfo')
    if not get then
        return nil
    end
    local ok, info = pcall(get, slot, bank())
    return ok and type(info) == 'table' and info or nil
end

-- whether a spell opens a profession's crafting list (as the game's tabs and spell buttons ask)
local function crafts(spell)
    local f = ns.api('CanTradeSkillShowCraftingUI')
    if not (f and spell) then
        return false
    end
    local ok, yes = pcall(f, spell)
    return ok and yes and true or false
end

-- A profession's spells, one per slot: {slot, name, icon, spell, passive, opens (it opens the crafting
-- list: the profession's skill line), cast (an active spell of its own: fishing, a campfire; cast only by
-- a secure button)}. A flyout or a spell still to come is shown, but neither cast nor picked up.
local function spells(p)
    local out = {}
    for i = 1, p.count do
        local slot = p.offset + i
        local info = ns.slot_info(slot)
        if info then
            local spell = info.spellID or info.actionID
            local kinds = Enum and type(Enum.SpellBookItemType) == 'table' and Enum.SpellBookItemType or nil
            local plain = not (kinds and info.itemType ~= nil and kinds.Spell ~= nil and info.itemType ~= kinds.Spell)
            local entry = {slot = slot, name = type(info.name) == 'string' and info.name or '', icon = info.iconID, spell = spell,
                passive = info.isPassive == true or not plain}
            if not entry.passive and crafts(spell) then
                entry.opens = p.line
            end
            entry.cast = not entry.passive and not entry.opens and spell ~= nil
            out[#out + 1] = entry
        end
    end
    return out
end

-- the game's table of a profession by its skill line (for the bar's art: List.lua, ns.bar_art), or nil
local function line_info(line)
    local f = ns.api('GetProfessionInfoBySkillLineID')
    if not (f and line) then
        return nil
    end
    local ok, info = pcall(f, line)
    return ok and type(info) == 'table' and info or nil
end

-- Whether the profession tabs can be built: the overview's functions, the spell book's, whether a spell
-- opens a crafting list, and opening one (without OpenTradeSkill a tab could do nothing)
function ns.tabs_ready()
    return ns.overview_ready() and ns.book_api('GetSpellBookItemInfo') ~= nil and ns.api('CanTradeSkillShowCraftingUI') ~= nil
        and ns.api('OpenTradeSkill') ~= nil
end

-- The professions that get a tab, in the game's order: each one whose first spell opens a crafting list
-- (fishing has none). Empty where tabs_ready is not.
function ns.tab_professions()
    local out = {}
    if not ns.tabs_ready() then
        return out
    end
    local list = indexes()
    for i = 1, list.n or 0 do
        local p = profession(list[i], i <= 2)
        local first = p and ns.slot_info(p.offset + 1)
        if first and crafts(first.spellID or first.actionID) then
            out[#out + 1] = p
        end
    end
    return out
end

-- The overview's blocks, in the game's order of them: the two primary professions (an empty slot as
-- {empty = true, primary = true}), then cooking, fishing, first aid where learned. Each with its spells,
-- its game table (info, for the bar) and whether it can be unlearned (unlearn: the primary ones, where
-- the client has C_SkillInfo.AbandonSkill).
function ns.overview_blocks()
    local out = {}
    if not ns.overview_ready() then
        return out
    end
    local list = indexes()
    local abandon = of(C_SkillInfo, 'AbandonSkill') ~= nil
    for _, at in ipairs({1, 2, 5, 4, 3}) do
        local p = profession(list[at], at <= 2)
        if p then
            p.spells, p.info = spells(p), line_info(p.line)
            p.unlearn = p.primary and abandon and p.line ~= nil
            out[#out + 1] = p
        elseif at <= 2 then
            out[#out + 1] = {empty = true, primary = true}
        end
    end
    return out
end

-- whether the player still has the profession of this skill line
function ns.has_line(line)
    local list = indexes()
    for i = 1, list.n or 0 do
        local p = profession(list[i])
        if p and p.line == line then
            return true
        end
    end
    return false
end

-- In the player's click: the profession of this skill line opened in our window. Open already: our view
-- turns to it (state.page; nothing is done to the game's window); else the game is asked to open it
-- (C_TradeSkillUI.OpenTradeSkill, as the game's own OpenProfessionUIToSkillLine does), and its
-- TRADE_SKILL_SHOW turns our view (Park.lua).
function ns.open_profession(line)
    if not line then
        return
    end
    if ns.open_line() == line then
        state.page = 'profession'
        ns.settle()
        return
    end
    local open = ns.api('OpenTradeSkill')
    if open then
        pcall(open, line)
    end
end

-- In the player's drag: the spell on the cursor, for an action bar (the slot's, else the spell's). Not a
-- passive one; not in combat, where the game refuses it.
function ns.pick_up(entry)
    if not entry or entry.passive or ns.in_combat() then
        return false
    end
    local pick = ns.book_api('PickupSpellBookItem')
    if pick then
        pcall(pick, entry.slot, bank())
        return true
    end
    local spell = C_Spell and of(C_Spell, 'PickupSpell')
    if spell and entry.spell then
        pcall(spell, entry.spell)
        return true
    end
    return false
end

-- In the player's shift-click: the spell's link into the chat box open (the profession's link where it has
-- one, as the game's). Whether it went in.
function ns.link_spell(entry)
    if not entry then
        return false
    end
    local link
    for _, name in ipairs({'GetSpellBookItemTradeSkillLink', 'GetSpellBookItemLink'}) do
        local get = ns.book_api(name)
        if not link and get then
            local ok, got = pcall(get, entry.slot, bank())
            link = ok and type(got) == 'string' and got ~= '' and got or nil
        end
    end
    local insert = type(ChatFrameUtil) == 'table' and of(ChatFrameUtil, 'InsertLink') or (type(ChatEdit_InsertLink) == 'function' and ChatEdit_InsertLink)
    if not (link and insert) then
        return false
    end
    local ok, done = pcall(insert, link)
    return ok and done and true or false
end

-- the spell's own tooltip on the tooltip owned already (the slot's, else the spell's); whether one is there
function ns.spell_tooltip(entry)
    if type(GameTooltip.SetSpellBookItem) == 'function' then
        local ok = pcall(GameTooltip.SetSpellBookItem, GameTooltip, entry.slot, bank())
        if ok then
            return true
        end
    end
    if entry.spell and type(GameTooltip.SetSpellByID) == 'function' then
        return (pcall(GameTooltip.SetSpellByID, GameTooltip, entry.spell))
    end
    return false
end
