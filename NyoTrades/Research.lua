-- Research: the companion's AI research on an item, in the item's side panel (Window\Detail.lua), and the
-- player's ask for one. No window here, no tooltip line, no chat line, no auction-house query.
--
-- What the companion brings (Companion.lua, fetcher/companion.py's write_beat):
--   NyoTradesCompanion.research[id] = {s = two sentences, d = demand (sought, few, low, unknown), f = for whom,
--       w = with a web search, a = when, e = {[ending] = 'fit' or 'poor'}}
--   NyoTradesCompanion.research_state[id] = {at = the ask it answers, w = waiting, done, setup, cap, failed,
--       refused}
-- What goes to it (read at the next /reload or logout, fetcher/learn.py):
--   NyoTradesDB.research_asked[id] = when asked: ASK_MOST at most, none older than ASK_DAYS days; an ask the
--   beat answers with done goes, one answered failed or refused once the panel has said so (it may be asked
--   anew), setup and cap stay asked. Only gear can be asked for (armour and weapons, by the game's class); the
--   ask reads the piece's facts at once (Facts.lua's ns.facts_collect), so that they travel with it.
-- Every text from the companion through ns.ai_plain (Advisor.lua), as the other AI texts.
local _, ns = ...
local L = ns.L

local type, pairs, tonumber, floor, format, date, pcall = type, pairs, tonumber, floor, format, date, pcall
local strmatch = strmatch

local ASK_MOST, ASK_DAYS = 5, 14
-- bytes of the two sentences and of "for whom" in the line above the fold (that it stays one line) at most
local SHORT_MOST, FOR_MOST = 600, 48
-- seconds after the companion's next look was due from which it counts as not running
local LATE = 900
local DEMANDS = {sought = 'RS_D_SOUGHT', few = 'RS_D_FEW', low = 'RS_D_LOW', unknown = 'RS_D_UNKNOWN'}
local WORDS = {waiting = true, done = true, setup = true, cap = true, failed = true, refused = true}
-- (asks answered failed or refused and already said this session: the sentence stays, the ask is gone)
local said = {}

local function plain(text, most)
    return type(text) == 'string' and ns.ai_plain and ns.ai_plain(text, most, false) or ''
end

local function id_of(key)
    return type(key) == 'string' and strmatch(key, '^(%d+)') or nil
end

-- whether an item ID is gear (armour or weapon) by the game's class
local function gear(id)
    local instant = C_Item and C_Item.GetItemInfoInstant
    if not (id and instant) then
        return false
    end
    local ok, _, _, _, _, _, class = pcall(instant, tonumber(id))
    return ok and (class == 2 or class == 4)
end

-- the beat's answer to an ask: its word where it answers this ask or a later one of that item (another
-- account's ask for it, say); nil where the ask is newer than what the beat answers
local function answer(id, at)
    local all = type(NyoTradesCompanion) == 'table' and NyoTradesCompanion.research_state
    local one = type(all) == 'table' and all[id]
    if type(one) == 'table' and type(one.at) == 'number' and one.at >= at and WORDS[one.w] then
        return one.w
    end
    return nil
end

-- the asks, pruned: no key that is no ID, no time that is none, none older than ASK_DAYS, none the beat
-- answered done
local function asks()
    if type(NyoTradesDB) ~= 'table' then
        return {}
    end
    local list = type(NyoTradesDB.research_asked) == 'table' and NyoTradesDB.research_asked or {}
    NyoTradesDB.research_asked = list
    local now = ns.now()
    for id, at in pairs(list) do
        if type(id) ~= 'string' or not strmatch(id, '^%d+$') or type(at) ~= 'number' or now - at > ASK_DAYS * 86400
            or answer(id, at) == 'done' then
            list[id] = nil
        end
    end
    return list
end
ns.research_asks = asks

local function count(list)
    local n = 0
    for _ in pairs(list) do
        n = n + 1
    end
    return n
end

-- An ask for research on the item of a key: true when it is asked (now or before); false and why not
-- ('gear': no gear, 'full': ASK_MOST wait already) when it cannot be
function ns.research_ask(key)
    local id = id_of(key)
    if not gear(id) then
        return false, 'gear'
    end
    local list = asks()
    if list[id] then
        return true
    end
    if count(list) >= ASK_MOST then
        return false, 'full'
    end
    list[id], said[id] = floor(ns.now()), nil
    if ns.facts_collect then
        pcall(ns.facts_collect, key)
    end
    return true
end

-- the note the companion brought on the item of a key; nil without one
local function note_of(key)
    local id = id_of(key)
    local all = type(NyoTradesCompanion) == 'table' and NyoTradesCompanion.research
    local n = id and type(all) == 'table' and all[id]
    if type(n) ~= 'table' or type(n.s) ~= 'string' or not DEMANDS[n.d] then
        return nil
    end
    return n
end

-- The line above the fold, only where a note exists: "KI-Recherche: sought · for … · ending fits"; nil else
function ns.research_line(key)
    local n = note_of(key)
    if not n then
        return nil
    end
    local parts = {L[DEMANDS[n.d]]}
    local made_for = plain(n.f, FOR_MOST)
    if made_for ~= '' then
        parts[#parts + 1] = format(L.RS_FOR, made_for)
    end
    local ending = strmatch(key, '^%d+:([%d:]+)$')
    local fit = ending and type(n.e) == 'table' and n.e[ending]
    if fit == 'fit' or fit == 'poor' then
        parts[#parts + 1] = fit == 'fit' and L.RS_FITS or L.RS_FITS_POOR
    end
    return L.RS_HEAD .. ' ' .. table.concat(parts, ' \194\183 ')
end

-- whether the companion is running: its last look written, its next not long overdue
local function running()
    local beat = type(NyoTradesCompanion) == 'table' and NyoTradesCompanion or nil
    return beat and type(beat.next) == 'number' and ns.now() <= beat.next + LATE or false
end

-- The note's paragraph for the fold ("More"): its sentences and when (without a web search where so);
-- nil without a note. Shown only while the fold is open: closed, the line above stands alone.
function ns.research_more(key)
    local n = note_of(key)
    if not n then
        return nil
    end
    local when = type(n.a) == 'number' and n.a > 0 and date(L.FJ_DATE, n.a) or '?'
    return plain(n.s, SHORT_MOST) .. '\n' .. format(L.RS_WHEN, when) .. (n.w == false and ' ' .. L.RS_NOWEB or '')
end

-- The side's words and fold text with the note of a key: (words, more). A note: its line after the
-- words (no empty first line where there are none), its paragraph the fold's last (shown only while the
-- fold is open; the fold's button shows with it, though nothing else is under it). No note: as given.
function ns.research_compose(key, words, more)
    local line = ns.research_line(key)
    if not line then
        return words, more
    end
    words, more = words or '', more or ''
    return words .. (words ~= '' and '\n' or '') .. line, more .. (more ~= '' and '\n\n' or '') .. ns.research_more(key)
end

-- The row for gear without a note, always shown: (the state's sentence or nil, whether the button "ask"
-- shows); nil where there is nothing to show (a note exists, or no gear). No ask: the button alone. Asked:
-- the state's sentence instead of it. After failed or refused: the sentence and the button.
function ns.research_block(key)
    if note_of(key) then
        return nil
    end
    local id = id_of(key)
    if not gear(id) then
        return nil
    end
    local list = asks()
    local at = list[id]
    if at then
        local word = answer(id, at)
        if word == 'failed' or word == 'refused' then
            -- (said now: the ask goes, the sentence stays for the session, the button is back)
            list[id], said[id] = nil, word
            return L['RS_' .. word:upper()], true
        elseif word == 'setup' or word == 'cap' then
            return L['RS_' .. word:upper()], false
        end
        return running() and L.RS_ASKED or L.RS_NOT_RUNNING, false
    end
    if said[id] then
        return L['RS_' .. said[id]:upper()], true
    end
    return false, true
end

-- (for the checks: the session's memory of what was said)
ns.research_forget = function()
    said = {}
end
