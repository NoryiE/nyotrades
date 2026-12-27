-- What the companion's page says (Window\AdvisorTab.lua's tab "Companion", as it opens): a few paragraphs of plain
-- sentences and a few short lists, put together by fixed rules from what the other tabs already work
-- out. Nothing here judges anything anew: the advice on an item is ware_of's (ns.ware_of), on an
-- auction ns.auction_advice's, the deals are the shopping plan's lots (Plan.lua), the recipes ns.crafts', the sales the ledger's
-- (Ledger.lua), the decisions and what came of them the journal's (Journal.lua), and what was learned
-- of them the companion program's (NyoTradesCompanion.learned, read by ns.learn). A sentence is said
-- only when there is something under it; a whole sentence a text, so that every language can keep its
-- own order. No window here: Window\AdvisorTab.lua draws it.
--
-- ns.advisor() -> {paragraphs = {{title, text}}, lists = {{title, rows = {{key, units, label, value,
-- view, select, tip, away (true: a click cannot go there now), search (an item's key: a click searches for it),
-- act ({click, tip}: a deed of its own at the row's right, over its value: SnipeTips.lua)}}}}, missing (true: an item's name was not loaded yet, said again soon),
-- tips = {{sort, key, id, units, price, off, expect, trust, ahead, said; of buyup and reset also cost, sell,
-- back, sold, by, share, wall}}: the tips it names, for the journal
-- (Journal.lua's ns.journal_tips; Window\AdvisorTab.lua writes them only once the words are shown)}
--
-- What came of its tips (the program's record: NyoTradesCompanion.learned.tips by sort, tip_items by
-- "sort:item") is used only where the numbers allow it: see TIP_FEW below.
local _, ns = ...
local L = ns.L

local format, floor, min, max, ipairs, pairs, sort, type, tonumber, tostring, select = format, floor, min, max, ipairs, pairs, sort, type,
    tonumber, tostring, select
local strmatch, strupper, concat = strmatch, strupper, table.concat
local gsub, strsub, strfind, date = string.gsub, string.sub, string.find, date

local SURE_DAYS = 90 -- the days of sales the confidence counts (the ledger keeps 90)
-- How sure the companion is, in three steps. Estimates, not measured: the settled outcomes are the
-- learn tab's (FEW and ENOUGH there, 30 and 100); next to them the player's own sales the ledger knows.
-- "growing" from GROWING_SALES sales or FEW outcomes, "solid" from SOLID_SALES sales and ENOUGH outcomes
-- the program settled. Without the program's figures only the auctions seen sold count (a "g" or "x"
-- line of the journal is a guess), and it is "growing" at most.
local GROWING_SALES, SOLID_SALES = 20, 60
local DATA_OLD = 6 * 3600 -- price data older than this is said to be old (an estimate)
-- what suits the player: over SUIT_DAYS days; an item sold SUIT_LEAST times is "often", and only such
-- an item is said to have brought the most; the share of sales in the auction house's mail is said from
-- QUOTA_LEAST units; an item that came back BACK_LEAST times and more often than it sold (or probably
-- sold) is named, one seen sold GOOD_LEAST times that came back at most GOOD_BACK of that is too
local SUIT_DAYS, SUIT_LEAST, QUOTA_LEAST, BACK_LEAST, GOOD_LEAST, GOOD_BACK = 30, 2, 5, 2, 3, .2
-- a good to sell is a tip only when its units bring SELL_LEAST copper together after the cut, where a
-- vendor is known to buy it (Forever AH's or the game's vendor price): a few coppers are no tip (an estimate)
local SELL_LEAST = 1000
local MOST_ROWS = 5 -- rows of a list at most
local MOST_MOVES = 2 -- rules whose suggested move is said at most
local MOST_TRIES = 3 -- builds an item's name is waited for; then it is said by its number
-- The record of the tips (estimates, not measured): a sort's record is said from TIP_FEW settled outcomes
-- (as few cases while under TIP_ENOUGH) and orders what to do now from TIP_ENOUGH; a sort of which under
-- TIP_POOR of the settled ones worked out is said as such and comes last (never left out); an item's own
-- record is said instead of its sort's from ITEM_LEAST settled outcomes. A sort given TIP_ENOUGH times
-- whose window is over (the record's "over") and never followed is said once in what was learned.
local TIP_FEW, TIP_ENOUGH, TIP_POOR, ITEM_LEAST = 5, 15, .4, 3
-- the sorts of tips; the journal shows whether the player followed all but the recipes' (a making is
-- not seen). (The snipe suggestions' snipe and snipeadd, SnipeTips.lua, are noted too, but the program
-- keeps no record of them yet: fetcher/learn.py passes over a sort it does not know.)
local SORTS ={'sell', 'down', 'undercut', 'dear', 'deal', 'craft', 'unlearned', 'buyup', 'reset'}
local SEEN_SORTS = {sell = true, down = true, undercut = true, dear = true, deal = true, buyup = true, reset = true}
-- the sorts to buy up to a price (Buyup.lua), whose record is said a sort a sentence in what was learned,
-- and an item's own next to its tip: their texts' part of the name
local BUY_SORTS = {buyup = 'BUYUP', reset = 'RESET'}
local MEND_SORTS = {'down', 'undercut', 'dear'} -- by ns.auction_advice's rank
-- an item's own record, in words: what following the tip was
local ITEM_WORDS = {sell = 'POSTED', craft = 'POSTED', deal = 'BOUGHT', down = 'MENDED', undercut = 'MENDED', dear = 'MENDED'}
-- The advice an AI left through the companion program (fetcher/mcp_server.py: NyoTradesCompanion.advice
-- = {at, title, text}), shown as its own paragraph first (after its event advice, below): said older than AI_OLD_DAYS that it may be out
-- of date (an estimate); its words cut to AI_MOST bytes, its title to AI_TITLE_MOST (the program lets no
-- more through: companion.py's ADVICE_BYTES, ADVICE_TITLE_BYTES; so the game shows what the page shows),
-- a word broken after AI_WORD letters (one long word would run out of the tab), a time after AI_LATEST
-- undated (as the program has it)
local AI_OLD_DAYS, AI_MOST, AI_TITLE_MOST, AI_WORD, AI_LATEST = 3, 4000, 320, 60, 4000000000
-- the companion's own market forecast (kind "forecast": an outlook for the next weeks, at most weekly) is
-- said to be old only after FORECAST_OLD_DAYS, so that it does not stand marked old before the next one
local FORECAST_OLD_DAYS = 8
-- The event advice an AI left (NyoTradesCompanion.event = {at, day, title, text}, fetcher/mcp_server.py's
-- set_event_advice), apart from the advice and first of all: within the same bounds, shown till
-- EVENT_AFTER_DAYS UTC days after the event's day (mcp_server.py's EVENT_AFTER_DAYS), then left out
local EVENT_AFTER_DAYS = 2

-- a count said in a sentence: the text's "_ONE" form for one, where it has one
local function counted(key, n, ...)
    if n == 1 and L[key .. '_ONE'] then
        return format(L[key .. '_ONE'], ...)
    end
    return format(L[key], n, ...)
end

-- a row's tooltip with, under it, when the item is cheapest (Hours.lua): an addition, never a reason
-- to leave a purchase
local function buy_hours(tip, key)
    local hours = ns.hours_words(key, 'buy', (ns.item_info(key)))
    return hours and tip .. '\n' .. hours or tip
end

-- An item's name in its quality's colour. nil while the game is still loading it (missing: the page is
-- said again soon); after MOST_TRIES builds without it the item is named by its number.
local missing
local tries = {}
local function named(key)
    local name, _, quality = ns.item_info(key)
    if not name then
        tries[key] = (tries[key] or 0) + 1
        if tries[key] <= MOST_TRIES then
            missing = true
            return nil
        end
        return format(L.ADV_NAMELESS, key)
    end
    local color = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
    return color and color.hex and color.hex .. name .. '|r' or name
end

local function percent(part, all)
    return floor(part / all * 100 + .5)
end

-- a word of more than AI_WORD letters (UTF-8: a letter is a byte under 128 or one that begins a
-- sequence) with a space after every AI_WORD of them
local function broken(word)
    if #word <= AI_WORD then
        return nil
    end
    local parts, count, from = {}, 0, 1
    for i = 1, #word do
        local byte = word:byte(i)
        if byte < 128 or byte >= 192 then
            if count == AI_WORD then
                parts[#parts + 1], from, count = strsub(word, from, i - 1), i, 0
            end
            count = count + 1
        end
    end
    parts[#parts + 1] = strsub(word, from)
    return concat(parts, ' ')
end

-- An AI's words as plain text for a font string: no control character but line breaks (none where
-- not `lines`), no empty line, at most `most` bytes (not cut within a letter), no word longer than
-- AI_WORD letters, and every "|" doubled: the game reads "|c", "|T", "|H" and the like as colours,
-- pictures and links, "||" as one "|".
local function plain_words(text, most, lines)
    text = gsub(gsub(text, '\r\n?', '\n'), '[%z\1-\9\11-\31\127]', '')
    text = lines and gsub(gsub(text, '[ ]*\n[%s]*', '\n'), '\n+', '\n') or gsub(text, '\n', ' ')
    -- (the left trimmed first, anchored: cheap; then cut to a little over what is kept, so the trimming
    -- match below cannot stall on a long run of blanks; the cut of a letter below still repairs it)
    text = gsub(text, '^%s+', '')
    text = strsub(text, 1, most + 64)
    text = strmatch(text, '^%s*(.-)%s*$')
    if #text > most then
        text = strsub(text, 1, most)
        -- (a letter of several bytes cut short goes; one the cut left whole stays)
        local lead = strfind(text, '[\192-\255][\128-\191]*$')
        if lead then
            local byte = text:byte(lead)
            if #text - lead + 1 < (byte >= 240 and 4 or byte >= 224 and 3 or 2) then
                text = strsub(text, 1, lead - 1)
            end
        end
        text = text .. '...'
    end
    return (gsub(gsub(text, '%S+', broken), '|', '||'))
end

-- An AI's record (NyoTradesCompanion.advice or .event) as its paragraph {heading, words}; nil when there
-- is none. day: a line said after when it was written, in place of its being old (nil: it ages); old: the
-- days after which it is said to be old (nil: AI_OLD_DAYS)
local function ai_paragraph(its, heading, day, old)
    old = old or AI_OLD_DAYS
    if type(its) ~= 'table' or type(its.text) ~= 'string' then
        return nil
    end
    local words = plain_words(its.text, AI_MOST, true)
    if words == '' then
        return nil
    end
    local title = type(its.title) == 'string' and plain_words(its.title, AI_TITLE_MOST, false) or ''
    local at = type(its.at) == 'number' and its.at > 0 and its.at <= AI_LATEST and its.at or nil
    local said = at and format(L.ADV_AI_WHEN, date('%Y-%m-%d %H:%M', at), ns.age_text(max(0, ns.now() - at))) or L.ADV_AI_UNDATED
    if day then
        said = said .. ' ' .. day
    elseif at and ns.now() - at > old * 86400 then
        said = said .. ' ' .. format(L.ADV_AI_OLD, old)
    end
    return {heading, said .. '\n' .. (title ~= '' and title .. ':\n' or '') .. words}
end

-- the paragraph of the AI's advice {heading, words}; nil when there is none. Headed by who wrote it:
-- kind "forecast", the market forecast of the companion's own AI; anything else, an AI through the
-- companion's MCP server
local function ai_advice()
    local its = type(NyoTradesCompanion) == 'table' and NyoTradesCompanion.advice
    local forecast = type(its) == 'table' and its.kind == 'forecast'
    -- (the companion's own forecast, an outlook for weeks run weekly at most: said old after FORECAST_OLD_DAYS)
    return ai_paragraph(its, forecast and L.ADV_P_AI_FORECAST or L.ADV_P_AI, nil, forecast and FORECAST_OLD_DAYS or nil)
end

-- The paragraph of the AI's event advice (NyoTradesCompanion.event = {at, day, title, text}; day: the
-- event's day, the time of its 00:00 UTC), apart from its advice: said with its day as a UTC date and
-- the UTC days to it, so that no time zone shifts it; gone after EVENT_AFTER_DAYS days past it. Without
-- a day that could be, it ages as the advice. nil when there is none (or it is over).
local function ai_event()
    local its = type(NyoTradesCompanion) == 'table' and NyoTradesCompanion.event
    if type(its) ~= 'table' then
        return nil
    end
    local day = its.day
    if type(day) ~= 'number' or day <= 0 or day > AI_LATEST or day % 86400 ~= 0 then
        return ai_paragraph(its, L.ADV_P_EVENT)
    end
    local ahead = floor(day / 86400) - floor(ns.now() / 86400)
    if ahead < -EVENT_AFTER_DAYS then
        return nil
    end
    local when = date('!%Y-%m-%d', day)
    local said = ahead > 0 and counted('ADV_EVENT_DAY', ahead, when) or format(ahead == 0 and L.ADV_EVENT_TODAY or L.ADV_EVENT_PAST, when)
    return ai_paragraph(its, L.ADV_P_EVENT, said)
end

-- The next events the companion's own AI found on the web (NyoTradesCompanion.calendar = {at, events =
-- {{day, title, certainty}}}: fetcher/companion.py's write_beat, the calendar's search), as a paragraph
-- above the event advice: at most CAL_SHOWN lines of the date (UTC), how far off, the title and, for one
-- not confirmed, its certainty in a word (a rumour in the page's warning colour), then when they were found.
-- By the game's own clock: an event whose UTC day is past is left out; the whole block is gone once the
-- search is more than CAL_GONE_DAYS old, or nothing is left. Titles cleaned as the other AI texts are
-- (plain_words, CAL_TITLE_MOST bytes: the program lets no more through, companion.py's BEAT_TITLE_BYTES).
local CAL_SHOWN, CAL_GONE_DAYS, CAL_TITLE_MOST, CAL_LOOKED = 3, 14, 240, 20
local CAL_WORDS = {announced = 'ADV_CAL_ANNOUNCED', rumour = 'ADV_CAL_RUMOUR'}
local CAL_WARN = '|cfff0c060'
local function ai_calendar()
    local its = type(NyoTradesCompanion) == 'table' and NyoTradesCompanion.calendar
    if type(its) ~= 'table' or type(its.events) ~= 'table' then
        return nil
    end
    local now = ns.now()
    local at = its.at
    if type(at) ~= 'number' or at <= 0 or at > AI_LATEST or at > now + 86400 or now - at > CAL_GONE_DAYS * 86400 then
        return nil
    end
    local today = floor(now / 86400)
    local lines = {}
    -- (no more than CAL_LOOKED entries looked at, whatever the file holds; the day first, the title
    -- cleaned only for an event that is shown)
    for i = 1, CAL_LOOKED do
        local event = its.events[i]
        if #lines >= CAL_SHOWN or event == nil then
            break
        end
        local day = type(event) == 'table' and event.day
        local sure = type(event) == 'table' and event.certainty
        local ahead = type(day) == 'number' and day > 0 and day <= AI_LATEST and day % 86400 == 0 and floor(day / 86400) - today or -1
        if ahead >= 0 and type(event.title) == 'string' and (sure == 'confirmed' or CAL_WORDS[sure]) then
            local title = plain_words(event.title, CAL_TITLE_MOST, false)
            if title ~= '' then
                local off = ahead == 0 and L.ADV_CAL_TODAY or ahead == 1 and L.ADV_CAL_IN_ONE or format(L.ADV_CAL_IN, ahead)
                local line = date('!' .. L.FJ_DATE, day) .. ' (' .. off .. '): ' .. title
                if CAL_WORDS[sure] then
                    local word = L[CAL_WORDS[sure]]
                    line = line .. ' (' .. (sure == 'rumour' and CAL_WARN .. word .. '|r' or word) .. ')'
                end
                lines[#lines + 1] = line
            end
        end
    end
    if #lines == 0 then
        return nil
    end
    lines[#lines + 1] = format(L.ADV_CAL_FOUND, date(L.FJ_DATE, at))
    return {L.ADV_P_CALENDAR, concat(lines, '\n')}
end

-- What the companion brought of an AI since it was last said, as chat lines: its advice or forecast and
-- its event advice, each once (db.ai_told keeps by sort when the one last said was written). Only one the
-- Companion tab shows, with a time that can be (not more than a day ahead of the clock), and not old yet
-- (AI_OLD_DAYS): the line says which it is and when it was written. Window\Core.lua says them a little
-- after login: the companion's file is read at no other time.
function ns.ai_news(db)
    local lines, now = {}, ns.now()
    local told = type(db.ai_told) == 'table' and db.ai_told or {}
    db.ai_told = told
    local beat = type(NyoTradesCompanion) == 'table' and NyoTradesCompanion or {}
    local function news(sort, its, shown, text)
        local at = shown and type(its.at) == 'number' and its.at > 0 and its.at <= now + 86400 and its.at or nil
        if not at or at <= (tonumber(told[sort]) or 0) then
            return
        end
        told[sort] = at
        if now - at <= AI_OLD_DAYS * 86400 then
            local today = date('%Y%m%d', at) == date('%Y%m%d', now)
            lines[#lines + 1] = format(text, today and format(L.AI_SAY_TODAY, date('%H:%M', at)) or format(L.AI_SAY_DAY, date(L.FJ_DATE, at), date('%H:%M', at)))
        end
    end
    local advice = beat.advice
    news('advice', advice, ai_advice(), type(advice) == 'table' and advice.kind == 'forecast' and L.AI_SAY_FORECAST or L.AI_SAY_ADVICE)
    news('event', beat.event, ai_event(), L.AI_SAY_EVENT)
    return lines
end

-- An AI's recommendation on one item at one house (NyoTradesCompanion.items["<item ID>@<house>"] = {at,
-- stance, addon, short}: fetcher/companion.py's write_beat, the AI's item job or set_item_advice), for the
-- item's side panel (Window\Detail.lua): only the one of the house the character is at, by the item ID
-- (a key with bonus IDs goes by it). Said older than ITEM_OLD_DAYS that it may be out of date, gone after
-- ITEM_GONE_DAYS; its words cut to ITEM_SHORT_MOST bytes, one line (the program lets no more through:
-- companion.py's ITEM_SHORT_BYTES). From what is in memory only: a table looked up when the side is drawn.
local ITEM_OLD_DAYS, ITEM_GONE_DAYS, ITEM_SHORT_MOST = 3, 14, 600
-- The one rule by which a stance is held against the addon's verdict (fetcher/companion.py's
-- VERDICT_STANCE and STANCE_LIKE, mirrored: a test holds them alike): the stance a verdict word advises
-- (fair and lone advise nothing), and a stance taken as another. Only a stance of KNOWN_STANCES is
-- compared. The craft verdict is not compared here: the side panel has no craft verdict of the item in
-- memory on most tabs, and working one out would mean a pass over the recipes while it is drawn; so a
-- stance to craft is left uncompared (neither said to differ nor to agree), where the companion compares it.
local STANCE_OF = {buy = 'buy', hold = 'hold', jump = 'sell', sell = 'sell'}
local STANCE_LIKE = {wait = 'hold'}
local KNOWN_STANCES = {sell = true, hold = true, buy = true, wait = true}

-- whether a stance (a word) differs from the addon's verdict word now (nil: none), by the rule above;
-- false where it is not compared (a stance to craft or no known one, a verdict that advises nothing)
function ns.ai_stance_differs(stance, verdict)
    local advised = verdict and STANCE_OF[verdict]
    if not advised or type(stance) ~= 'string' or not KNOWN_STANCES[stance] then
        return false
    end
    return (STANCE_LIKE[stance] or stance) ~= advised
end

-- what may close a sentence after its mark: quotes, brackets, the typographic quotes and guillemets (as bytes)
local CLOSERS = {'"', "'", ')', ']', '\226\128\157', '\226\128\156', '\226\128\153', '\226\128\152', '\194\187', '\194\171', '\226\128\186',
    '\226\128\185'}
-- a sentence with its closing mark: a full stop where it has none (. ! ? or an ellipsis), looked for in
-- front of what closes after it ("(Hold.)" has one); one without gets it after them
local function closed(text)
    local body, cut = text, true
    while cut do
        cut = false
        for _, closer in ipairs(CLOSERS) do
            if #body > #closer and strsub(body, -#closer) == closer then
                body, cut = strsub(body, 1, #body - #closer), true
                break
            end
        end
    end
    if strfind(body, '[%.!%?]$') or strsub(body, -3) == '\226\128\166' then
        return text
    end
    return text .. '.'
end

-- The heading and the words of the recommendation on an item (its key) at this house, nil when there is
-- none to show (or one written more than a day ahead of now, as ns.ai_news holds it). verdict: the
-- addon's verdict on it now (ns.advice_of's word; nil: none). The words begin by saying the stance differs
-- from it, where it does; they say the market moved since where the AI was given a verdict and the one now
-- is another; and that it may be out of date, once it is (the heading gives its age).
function ns.ai_item_words(key, verdict)
    local all = type(NyoTradesCompanion) == 'table' and NyoTradesCompanion.items
    local id = type(key) == 'string' and strmatch(key, '^(%d+)') or nil
    local house = ns.house_key and ns.house_key()
    local its = type(all) == 'table' and id and house and all[id .. '@' .. house]
    if type(its) ~= 'table' or type(its.short) ~= 'string' then
        return nil
    end
    local now = ns.now()
    local at = type(its.at) == 'number' and its.at > 0 and its.at <= AI_LATEST and its.at <= now + 86400 and its.at or nil
    local age = at and max(0, now - at)
    if not at or age > ITEM_GONE_DAYS * 86400 then
        return nil
    end
    local words = plain_words(its.short, ITEM_SHORT_MOST, false)
    if words == '' then
        return nil
    end
    local said = {}
    if ns.ai_stance_differs(its.stance, verdict) then
        said[#said + 1] = L.AI_ITEM_DIFFERS
    end
    said[#said + 1] = closed(words)
    local given = type(its.addon) == 'string' and its.addon ~= '' and its.addon or nil
    if given and given ~= verdict then
        said[#said + 1] = L.AI_ITEM_MOVED
    end
    if age > ITEM_OLD_DAYS * 86400 then
        said[#said + 1] = L.AI_ITEM_OLD
    end
    return format(L.AI_ITEM_HEAD, date(L.FJ_DATE, at), ns.age_text(age)), concat(said, ' ')
end

-- (an AI's words as plain text for a font string, for the other files: plain_words)
ns.ai_plain = plain_words

-- The tips the page names (page.tips): one a sort, item and auction; said in the words wins over a list.
local tips, tip_at
local function note(sort, key, said, tip)
    tip.sort, tip.key, tip.said = sort, key, said or nil
    local sign = sort .. ';' .. tostring(key) .. ';' .. tostring(tip.id or 0)
    if tip_at[sign] then
        tips[tip_at[sign]].said = tips[tip_at[sign]].said or tip.said
    else
        tips[#tips + 1] = tip
        tip_at[sign] = #tips
    end
end

-- The program's record of the tips, of this build: by sort, and by "sort:item"
local by_sort, by_item
-- a record as numbers {n (given), over (of them, their window over: only those can have gone unfollowed;
-- 0 when the record does not say), followed, settled, hits}; nil when there is none or it is no record
local function record_of(records, name)
    local its = type(records) == 'table' and records[name]
    if type(its) ~= 'table' or type(its.n) ~= 'number' or type(its.followed) ~= 'number' or type(its.settled) ~= 'number' then
        return nil
    end
    local settled = max(0, floor(its.settled))
    local hits = type(its.hit) == 'number' and settled > 0 and floor(its.hit * settled + .5) or 0
    local followed = max(0, floor(its.followed))
    return {n = max(0, floor(its.n)), over = type(its.over) == 'number' and max(0, floor(its.over)) or 0, followed = max(followed, settled),
        settled = settled, hits = max(0, min(hits, settled))}
end

-- what came of a sort's tips (or of this item's, where it has enough of its own), in words; nil when
-- the record is too thin to be said
local function record_words(sort, key, name)
    local item = ITEM_WORDS[sort] and name and record_of(by_item, sort .. ':' .. tostring(key))
    if item and item.settled >= ITEM_LEAST then
        local text = 'ADV_TIP_ITEM_' .. ITEM_WORDS[sort] .. (item.hits == 0 and '_NONE' or item.hits == 1 and '_ONE' or '')
        -- (first how often the tip was followed, then of how many of those the outcome is known, and how it went)
        return format(L[text], name, item.followed, item.settled, item.hits)
    end
    local its = record_of(by_sort, sort)
    if not its or its.settled < TIP_FEW then
        return nil
    end
    return format(L[its.settled < TIP_ENOUGH and 'ADV_TIP_FEW' or its.hits < TIP_POOR * its.settled and 'ADV_TIP_POOR' or 'ADV_TIP_GOOD'],
        its.hits, its.settled)
end

-- where a sort's tip goes in what to do now: 1 a record of TIP_ENOUGH that worked out, 2 none such yet
-- (as it comes), 3 a poor one; and its share
local function place(sort)
    local its = record_of(by_sort, sort)
    if its and its.settled >= TIP_ENOUGH then
        local share = its.hits / its.settled
        return share < TIP_POOR and 3 or 1, share
    end
    return 2, 0
end

-- a buy-up's or reset's item, its own record in words from ITEM_LEAST settled outcomes; nil else
local function buy_item_words(sort, key, name)
    local item = name and record_of(by_item, sort .. ':' .. tostring(key))
    if not item or item.settled < ITEM_LEAST then
        return nil
    end
    local text = 'ADV_TIP_ITEM_' .. BUY_SORTS[sort]
    return item.hits == 0 and format(L[text .. '_NONE'], name, item.settled) or format(L[text], name, item.hits, item.settled)
end

-- What came of a buy-up's or reset's tips, in words (in what was learned): from one settled outcome, by
-- TIP_FEW, TIP_ENOUGH and TIP_POOR as the other sorts; of a reset from TIP_FEW also of how many it sold
-- under the price named and still brought no loss (the program's "fell"; a record without it, of an older
-- program, says nothing of it). {} when nothing is settled.
local function buy_lessons(sort)
    local its, said = record_of(by_sort, sort), {}
    if not its or its.settled == 0 then
        return said
    end
    local text, settled, hits = 'ADV_TIPS_' .. BUY_SORTS[sort], its.settled, its.hits
    if settled < TIP_FEW then
        said[1] = settled == 1 and L[text .. '_FEW_ONE'] or format(L[text .. '_FEW'], settled)
        return said
    end
    if settled >= TIP_ENOUGH and hits < TIP_POOR * settled then
        said[1] = format(L[text .. '_POOR'], hits, settled)
    else
        said[1] = format(L[text .. (settled < TIP_ENOUGH and '_SOME' or '_GOOD')], settled, hits)
    end
    local fell = sort == 'reset' and by_sort[sort].fell
    if type(fell) == 'number' and fell >= 1 then
        said[2] = format(L.ADV_TIPS_RESET_FELL, min(floor(fell), settled))
    end
    return said
end

-- the warning in front of a reset, when the reset tips' record is poor with TIP_ENOUGH settled; nil else
local function reset_warning()
    local its = record_of(by_sort, 'reset')
    if place('reset') == 3 then
        return format(L.ADV_RESET_POOR, its.hits, its.settled)
    end
end

-- The journal of the last days by item, of this character on its own house: [key] = {sold (s: seen
-- sold), guess (g: gone before its end, taken as sold), back (x: probably run out, c: taken down)}
local function journal_by_item(days)
    local since, by = ns.now() - days * 86400, {}
    local who = (UnitName and UnitName('player') or '?') .. '-' .. (GetRealmName and GetRealmName() or '?')
    local house = ns.house_key and ns.house_key() or '?'
    for _, line in ipairs(ns.journal_lines and ns.journal_lines() or {}) do
        local kind, t, char, home, key = strmatch(type(line) == 'string' and line or '', '^(%a);(%d+);([^;]*);([^;]*);[^;]*;([^;]+);')
        if kind and char == who and home == house and tonumber(t) >= since and (kind == 's' or kind == 'g' or kind == 'x' or kind == 'c') then
            local item = by[key]
            if not item then
                item = {sold = 0, guess = 0, back = 0}
                by[key] = item
            end
            local field = kind == 's' and 'sold' or kind == 'g' and 'guess' or 'back'
            item[field] = item[field] + 1
        end
    end
    return by
end

-- The bags' goods advised to sell, the most gold first: {key, units, off, brings}. Left out: what a
-- vendor gives more for (the Sell tab leaves it out too); a price far over usual (the rule lone_over)
-- with nothing to show that the item sells (no sold-a-day figure, or one under the rule sells_ok): that
-- is somebody's asking price, not a chance; and, of what a vendor buys, what brings under SELL_LEAST.
-- The bank's goods as remembered among them (Bank.lua, ns.held_items): units the bags' and the bank's
-- together, bank (of them in the bank: the sentence says to fetch them).
local function to_sell()
    local list = {}
    local info = C_Item and C_Item.GetItemInfo or GetItemInfo
    for _, item in ipairs((ns.held_items())) do
        local ware = ns.ware_of(item.key)
        if ware and ware.verdict == 'sell' and ware.off then
            local vendor = info and select(11, info(item.id))
            local known = ns.known and ns.known(item.id)
            local units = item.count + item.bank
            local brings = units * (ware.net or 0)
            local unsold = ware.off > ns.rule.lone_over and not (type(ware.sold) == 'number' and ware.sold >= ns.rule.sells_ok)
            local vendored = type(vendor) == 'number' and vendor > 0 or known and type(known.vendor) == 'number' and known.vendor > 0
            if not (type(vendor) == 'number' and vendor > (ware.net or 0)) and not unsold and not (vendored and brings < SELL_LEAST) then
                list[#list + 1] = {key = item.key, units = units, bank = item.bank, off = ware.off, brings = brings, price = ware.price}
            end
        end
    end
    sort(list, function(a, b)
        if a.brings ~= b.brings then
            return a.brings > b.brings
        end
        return a.key < b.key
    end)
    return list
end

-- the player's auctions that want something done, the most pressing first (ns.auction_advice's rank:
-- 1 take down, 2 undercut, 3 too dear): {auction, rank, word, ahead}
local function to_mend()
    local list = {}
    for _, auction in ipairs((ns.own_auctions())) do
        if not auction.sold and auction.key then
            local word, rank, ahead = ns.auction_advice(auction)
            if rank == 1 or rank == 2 or rank == 3 then
                list[#list + 1] = {auction = auction, rank = rank, word = word, ahead = ahead}
            end
        end
    end
    sort(list, function(a, b)
        if a.rank ~= b.rank then
            return a.rank < b.rank
        end
        return a.auction.price * a.auction.count > b.auction.price * b.auction.count
    end)
    return list
end

-- (a) how sure it is
local function sureness(learn)
    local said = {}
    local n = learn.counts()
    local all = learn.learned()
    local settled = all and type(all.sold) == 'number' and type(all.out) == 'number'
    local outcomes = settled and all.sold + all.out or (n.s or 0)
    local sales = 0
    for _, row in ipairs(ns.ledger_frequent(SURE_DAYS)) do
        sales = sales + row.trades
    end
    local level = settled and outcomes >= learn.ENOUGH and sales >= SOLID_SALES and 'SOLID'
        or (outcomes >= learn.FEW or sales >= GROWING_SALES) and 'GROWING' or 'THIN'
    said[#said + 1] = L['ADV_' .. level]
    said[#said + 1] = sales == 0 and format(L.ADV_SALES_NONE, SURE_DAYS) or sales == 1 and format(L.ADV_SALES_ONE, SURE_DAYS)
        or format(L.ADV_SALES, SURE_DAYS, sales)
    if settled then
        said[#said + 1] = outcomes == 0 and L.ADV_OUTCOMES_NONE or outcomes == 1 and format(L.ADV_OUTCOMES_ONE, learn.ENOUGH)
            or outcomes < learn.ENOUGH and format(L.ADV_OUTCOMES_FEW, outcomes, learn.ENOUGH) or format(L.ADV_OUTCOMES, outcomes)
    else
        said[#said + 1] = outcomes == 0 and L.ADV_SEEN_NONE or counted('ADV_SEEN', outcomes)
    end
    -- (the prices: whose they are and how old, as the window's top says it; the program's that are too
    -- old to be shown are said with their age)
    local made, data_at = ns.prices_made(), ns.prices_data_at and ns.prices_data_at()
    local stale = data_at and not (made and not ns.prices_alone())
    if stale then
        said[#said + 1] = format(L.ADV_DATA_STALE, ns.age_text(ns.now() - data_at))
    end
    if ns.prices_alone() then
        said[#said + 1] = ns.tsm_here() and L.ADV_DATA_TSM or L.ADV_DATA_OWN
    elseif made then
        local age = ns.now() - made
        said[#said + 1] = format(age >= DATA_OLD and L.ADV_DATA_OLD or L.ADV_DATA_AGE, ns.age_text(age))
    else
        said[#said + 1] = ns.tsm_here() and L.ADV_DATA_TSM or stale and L.ADV_DATA_LITTLE or L.ADV_DATA_NONE
    end
    -- (and a full scan's, while its readings count: Scan.lua)
    local scanned = ns.scan_ago and ns.scan_ago()
    if scanned then
        said[#said + 1] = format(L.ADV_DATA_SCAN, scanned)
        -- (and the deals it found that neither the data nor a round had: Deals.lua. Those the player's
        -- choice hides on the Deals tab are said apart: they are not there to be found)
        local new, hidden = 0, 0
        if ns.scan_new_deals then
            new, hidden = ns.scan_new_deals()
        end
        if new > 0 then
            said[#said + 1] = new == 1 and L.ADV_DATA_SCAN_DEAL or format(L.ADV_DATA_SCAN_DEALS, new)
            if hidden > 0 then
                said[#said + 1] = hidden == 1 and L.ADV_DATA_SCAN_HIDDEN_ONE or format(L.ADV_DATA_SCAN_HIDDEN, hidden)
            end
        elseif hidden > 0 then
            said[#said + 1] = hidden == 1 and L.ADV_DATA_SCAN_ONLY_HIDDEN_ONE or format(L.ADV_DATA_SCAN_ONLY_HIDDEN, hidden)
        end
    end
    local _, works, ago = learn.companion()
    -- (and what a reload would bring it, or that it seems not to have taken in the last ones: Reload.lua.
    -- That is said instead of "it runs", and not after "it does not run": one sentence of whether it runs)
    local reload, kind = ns.reload_said()
    if kind == 'idle' and works then
        said[#said + 1] = reload
    else
        said[#said + 1] = works and L.ADV_RUNS or works == false and format(L.ADV_STOPPED, ago) or L.ADV_NEVER
        if reload and kind ~= 'idle' then
            said[#said + 1] = reload
        end
    end
    if level ~= 'SOLID' then
        said[#said + 1] = L['ADV_HEED_' .. level]
    end
    return concat(said, ' '), level
end

-- (b) what to do now: a part a sort of tip (an auction to mend, a good to sell, a deal), each with what
-- came of such tips where the record says enough; in this order until a sort's record is TIP_ENOUGH (place)
local function actions(sells, mends, deals, here)
    local parts, loading = {}, false
    -- an auction to mend first: its gold is tied up (away from the auction house: as it was last seen)
    for i, mend in ipairs(mends) do
        local name = named(mend.auction.key)
        if name then
            local said = {sort = MEND_SORTS[mend.rank]}
            if not here then
                said[#said + 1] = L.ADV_AWAY
            end
            local ahead = type(mend.ahead) == 'number' and mend.ahead > 0 and mend.ahead or nil
            local off = mend.rank == 3 and ns.auction_off(mend.auction) or nil
            if mend.rank == 1 then
                said[#said + 1] = ahead == 1 and format(L.ADV_DOWN_ONE, name) or format(L.ADV_DOWN, name, ahead or 0)
            elseif mend.rank == 2 then
                said[#said + 1] = ahead == 1 and format(L.ADV_UNDERCUT_ONE, name) or ahead and format(L.ADV_UNDERCUT, name, ahead) or format(L.ADV_UNDERCUT_SOME, name)
            else
                said[#said + 1] = format(L.ADV_DEAR, name, off or 0)
            end
            said[#said + 1] = record_words(said.sort, mend.auction.key, name)
            note(said.sort, mend.auction.key, true, {id = mend.auction.id, units = mend.auction.count, price = mend.auction.price, ahead = ahead, off = off})
            if #mends > i then
                said[#said + 1] = counted('ADV_MEND_MORE', #mends - i)
            end
            parts[#parts + 1] = said
            break
        end
        loading = true
    end
    for i, sell in ipairs(sells) do
        local name = named(sell.key)
        if name then
            -- (units in the bank said apart, with that they are to be fetched first: Bank.lua)
            local bags = sell.units - sell.bank
            local said = {sort = 'sell', sell.bank <= 0 and format(L.ADV_SELL, name, sell.units, sell.off, ns.money(sell.brings))
                or bags <= 0 and format(L.ADV_SELL_BANK, name, sell.bank, sell.off, ns.money(sell.brings))
                or format(L.ADV_SELL_BOTH, name, bags, sell.bank, sell.off, ns.money(sell.brings))}
            said[#said + 1] = record_words('sell', sell.key, name)
            note('sell', sell.key, true, {units = sell.units, price = sell.price, off = sell.off, expect = sell.brings})
            if #sells > i then
                -- ("in your bags" only where the rest lie there all)
                local banked = false
                for j = i + 1, #sells do
                    banked = banked or sells[j].bank > 0
                end
                said[#said + 1] = counted(banked and 'ADV_SELL_MORE_HELD' or 'ADV_SELL_MORE', #sells - i)
            end
            parts[#parts + 1] = said
            break
        end
        loading = true
    end
    -- (the shopping plan's first lot: as read just now at the auction house, or by the data and its age)
    for i, deal in ipairs(deals) do
        local name = named(deal.key)
        if name then
            local made = ns.prices_made()
            local args = {deal.units, name, ns.money(deal.cost), ns.money(deal.profit), deal.trust}
            local said = {sort = 'deal'}
            if deal.live then
                said[#said + 1] = format(L.ADV_DEAL, unpack(args))
            elseif made then
                said[#said + 1] = format(L.ADV_DEAL_DATA, ns.age_text(ns.now() - made), unpack(args))
            else
                said[#said + 1] = format(L.ADV_DEAL_UNDATED, unpack(args))
            end
            said[#said + 1] = record_words('deal', deal.key, name)
            note('deal', deal.key, true, {units = deal.units, price = deal.cost / max(deal.units, 1), expect = deal.profit, trust = deal.trust})
            -- (and the shopping plan it is a lot of, where it has more lots than this one: what they cost
            -- and the profit expected of them by the trust; Plan.lua)
            local plan = ns.shopping_plan()
            if #plan.lots > 1 then
                said[#said + 1] = format(L.ADV_PLAN, #plan.lots, ns.money(plan.cost), ns.money(plan.expected))
            end
            parts[#parts + 1] = said
            break
        end
        loading = true
    end
    -- (the sorts that worked out for the player first, a poor one last; else as they came)
    for i, part in ipairs(parts) do
        part.at, part.place, part.share = i, place(part.sort)
    end
    sort(parts, function(a, b)
        if a.place ~= b.place then
            return a.place < b.place
        end
        if a.share ~= b.share then
            return a.share > b.share
        end
        return a.at < b.at
    end)
    local said = {}
    for _, part in ipairs(parts) do
        for _, sentence in ipairs(part) do
            said[#said + 1] = sentence
        end
    end
    if loading then
        said[#said + 1] = L.ADV_LOADING
        return concat(said, ' ')
    end
    -- (without fresh prices nothing can be said to stand out)
    return #said > 0 and concat(said, ' ') or (ns.prices_made() or ns.tsm_here()) and L.ADV_NOTHING or L.ADV_NOTHING_BLIND
end

-- (c) what suits the player: the ledger's sales, and the journal's auctions by item
local function suits()
    local said = {}
    local often, trades = {}, {}
    for _, row in ipairs(ns.ledger_frequent(SUIT_DAYS)) do
        trades[row.name] = row.trades
        if row.trades >= SUIT_LEAST and #often < 2 then
            often[#often + 1] = row
        end
    end
    if often[2] then
        said[#said + 1] = format(L.ADV_OFTEN_TWO, often[1].name, often[1].trades, SUIT_DAYS, often[2].name, often[2].trades)
    elseif often[1] then
        said[#said + 1] = format(L.ADV_OFTEN, often[1].name, often[1].trades, SUIT_DAYS)
    end
    local rows = ns.ledger_rows(SUIT_DAYS)
    local best = rows[1]
    if best and best.profit > 0 and (trades[best.name] or 0) >= SUIT_LEAST then
        said[#said + 1] = format(L.ADV_BEST, best.name, ns.money(best.profit), SUIT_DAYS)
    end
    local sales = ns.ledger_sales(SUIT_DAYS)
    if sales.sold + sales.back >= QUOTA_LEAST then
        said[#said + 1] = format(L.ADV_QUOTA, SUIT_DAYS, percent(sales.sold, sales.sold + sales.back), sales.sold, sales.back)
    end
    -- (by the journal: what went well, and what came back more often than it sold or probably sold)
    local good, bad
    for key, item in pairs(journal_by_item(SUIT_DAYS)) do
        if item.back >= BACK_LEAST and item.back > item.sold + item.guess and (not bad or item.back > bad[2].back or item.back == bad[2].back and key < bad[1]) then
            bad = {key, item}
        end
        if item.sold >= GOOD_LEAST and item.back <= item.sold * GOOD_BACK and (not good or item.sold > good[2].sold or item.sold == good[2].sold and key < good[1]) then
            good = {key, item}
        end
    end
    local loading = false
    if good then
        local name = named(good[1])
        local back = good[2].back
        if name then
            said[#said + 1] = back == 0 and format(L.ADV_WENT_WELL_NONE, name, good[2].sold) or back == 1 and format(L.ADV_WENT_WELL_ONE, name, good[2].sold)
                or format(L.ADV_WENT_WELL, name, good[2].sold, back)
        else
            loading = true
        end
    end
    if bad then
        local name = named(bad[1])
        local sold = bad[2].sold
        if name then
            said[#said + 1] = sold == 0 and format(L.ADV_CAME_BACK_NONE, name, bad[2].back) or sold == 1 and format(L.ADV_CAME_BACK_ONE, name, bad[2].back)
                or format(L.ADV_CAME_BACK, name, bad[2].back, sold)
        else
            loading = true
        end
    end
    if loading then
        said[#said + 1] = L.ADV_LOADING
    end
    return #said > 0 and concat(said, ' ') or L.ADV_YOU_NONE
end

-- (d) the professions: the character's own recipes (ns.crafts), in the Professions tab's order (by
-- what a recipe is guessed to make in a day, then by its profit). Nothing is known of a profession the
-- character does not have, so none is suggested to learn; a recipe not learned yet is named only when
-- its product shows that it sells (a sold-a-day figure of the rule sells_ok at least) at a price that
-- is not one seller's own. A learned recipe is a tip where it pays by the judgement NyoTrades
-- Professions says too (Crafts.lua, ns.craft_judge and ns.craft_verdict), at its figure: the gap, the
-- profit where nothing of its materials is held.
local function professions(crafts)
    if #crafts == 0 then
        return L.ADV_CRAFT_NONE, {}, {}
    end
    local said, known, seen = {}, {}, {}
    local best, unlearned, can, unsold = nil, nil, {}, false
    local pays, judged = {}, {}
    for _, craft in ipairs(crafts) do
        if not seen[craft.profession] and craft.profession ~= '?' then
            seen[craft.profession], known[#known + 1] = true, craft.profession
        end
        if craft.learned then
            local judge = ns.craft_judge(craft)
            local verdict = ns.craft_verdict(judge)
            if verdict == 'pays' then
                pays[#pays + 1], judged[craft] = craft, judge
                best = best or craft
                if craft.can > 0 then
                    can[#can + 1] = craft
                end
            elseif verdict == 'unsold' then
                unsold = true
            end
        elseif (craft.profit or 0) > 0 then
            if (not unlearned or craft.profit > unlearned.profit) and type(craft.sold) == 'number' and craft.sold >= ns.rule.sells_ok then
                local ware = ns.ware_of(craft.item_key)
                if ware and not ware.lone then
                    unlearned = craft
                end
            end
        end
    end
    sort(known)
    if #known > 0 then
        said[#said + 1] = format(L.ADV_CRAFT_KNOWN, concat(known, ', '))
    end
    local best_gap = best and judged[best].gap
    if best then
        -- (first by a day's guess where it has one, else by the profit of one making: said as what it is.
        -- Where materials of it are held, its figure counts them at what they bring sold: no percent on
        -- the materials, and said so)
        local day = (best.daily or 0) > 0 and '_DAY' or ''
        local held = judged[best].held > 0
        said[#said + 1] = best.percent and not held and format(L['ADV_CRAFT_BEST' .. day], best.name, best.profession, ns.money(best_gap), best.percent)
            or format(L['ADV_CRAFT_BEST' .. day .. '_PLAIN'], best.name, best.profession, ns.money(best_gap))
        said[#said + 1] = held and L.ADV_CRAFT_HELD or nil
        -- (one warning: which price the profit is at, where it is not the price now (the level, else the
        -- usual one); else that the product's level still falls, which ranked it lower: Crafts.lua)
        said[#said + 1] = best.on_level and L.ADV_CRAFT_ON_LEVEL or best.on_usual and L.ADV_CRAFT_ON_USUAL or best.falling and L.ADV_CRAFT_FALLING or nil
        -- (the cheapest way to its materials: what making one instead of buying it saves, where buying
        -- is cheaper, where to stop; its lines are on the Professions tab: Chains.lua)
        for _, sentence in ipairs(ns.chain_words and ns.chain_words(best) or {}) do
            said[#said + 1] = sentence
        end
        said[#said + 1] = record_words('craft', best.item_key, best.name)
        -- (what the player really made of it and sold, against what its materials cost: Results.lua)
        said[#said + 1] = ns.results_made_words and ns.results_made_words(best.item) or nil
        note('craft', best.item_key, true, {units = 1, price = best.sell, expect = best_gap, chain = ns.chain_mark and ns.chain_mark(best)})
        if #can > 0 then
            said[#said + 1] = counted('ADV_CRAFT_CAN', #can)
        end
    else
        -- (none pays; some would on paper, but their products show no sales)
        said[#said + 1] = unsold and L.ADV_CRAFT_UNSOLD or L.ADV_CRAFT_LOSS
    end
    if unlearned and (not best or unlearned.profit > best_gap) then
        said[#said + 1] = format(L.ADV_CRAFT_UNLEARNED, unlearned.name, unlearned.profession, ns.money(unlearned.profit))
        said[#said + 1] = unlearned.on_level and L.ADV_CRAFT_ON_LEVEL or unlearned.on_usual and L.ADV_CRAFT_ON_USUAL or unlearned.falling and L.ADV_CRAFT_FALLING or nil
        said[#said + 1] = record_words('unlearned', unlearned.item_key, unlearned.name)
        note('unlearned', unlearned.item_key, true, {units = 1, price = unlearned.sell, expect = unlearned.profit, chain = ns.chain_mark and ns.chain_mark(unlearned)})
    end
    -- (the list: the learned ones that pay, in the Professions tab's order; a chain's sentences in the tooltip)
    local rows = {}
    for _, craft in ipairs(pays) do
        if #rows < MOST_ROWS then
            local gap = judged[craft].gap
            local chained = ns.chain_words and ns.chain_words(craft)
            local can = craft.can > 0 and format(L.ADV_L_CAN, craft.can) or nil
            rows[#rows + 1] = {key = craft.item_key, label = craft.name, value = '|cff40c040+' .. ns.money(gap) .. '|r',
                view = 'crafts', select = craft.key, tip = chained and concat(chained, ' ') .. (can and '\n' .. can or '') or can}
            note('craft', craft.item_key, false, {units = 1, price = craft.sell, expect = gap, chain = ns.chain_mark and ns.chain_mark(craft)})
        end
    end
    -- (what to buy for one making of the best, where it rests on a chain: a click searches for it at the
    -- auction house, as a buy-up's row does; minus what the bags hold; Chains.lua)
    local shop = {}
    local here = ns.at_house() and true or false
    for _, item in ipairs(best and ns.chain_shop and ns.chain_shop(best) or {}) do
        if #shop < MOST_ROWS then
            local key, tip = tostring(item.id), format(L.ADV_L_SHOP_TIP, best.name)
            -- (all of it from a vendor: nothing to search for at the auction house, and no hour to buy it there;
            -- where only the rest is his, the cheaper listings are bought at the house first)
            shop[#shop + 1] = item.all_vendor and {key = key, units = item.units, value = ns.money(item.cost) .. '  |cff9d9d9d' .. L.W_VENDOR .. '|r', away = true, tip = tip}
                or {key = key, units = item.units, value = ns.money(item.cost) .. (item.short > 0 and '  |cffff9933!|r' or ''),
                    search = key, away = not here or nil, tip = buy_hours(tip, key)}
        end
    end
    return concat(said, ' '), rows, shop, best
end

-- what came of the tips, in words: given, followed as far as the journal shows, worked out of those
-- settled; a sort never followed though given TIP_ENOUGH times; without a record, that they are noted
-- (once the journal holds one)
local function tip_lessons(learn)
    local said = {}
    local given, followed, settled, hits = 0, 0, 0, 0
    for _, sort in ipairs(SORTS) do
        local its = record_of(by_sort, sort)
        if its then
            given, followed, settled, hits = given + its.n, followed + its.followed, settled + its.settled, hits + its.hits
        end
    end
    if given == 0 then
        if (learn.counts().t or 0) > 0 then
            said[1] = L.ADV_TIPS_NOTING
        end
        return said
    end
    said[1] = settled >= TIP_FEW and format(L.ADV_TIPS, given, followed, hits, settled) or given == 1 and L.ADV_TIPS_FEW_ONE
        or format(L.ADV_TIPS_FEW, given, followed)
    local never = {}
    for _, sort in ipairs(SORTS) do
        local its = SEEN_SORTS[sort] and record_of(by_sort, sort)
        -- (only tips whose window is over can have gone unfollowed: one still running is not counted)
        if its and its.over >= TIP_ENOUGH and its.followed == 0 then
            never[#never + 1] = L['ADV_TIP_KIND_' .. strupper(sort)]
        end
    end
    if #never > 0 then
        said[2] = #never == 1 and format(L.ADV_TIPS_IGNORED_ONE, never[1]) or format(L.ADV_TIPS_IGNORED, concat(never, ', '))
    end
    -- (the buy-ups and resets, each their own: they bind much gold, so how they went is said apart)
    for _, sort in ipairs({'buyup', 'reset'}) do
        for _, sentence in ipairs(buy_lessons(sort)) do
            said[#said + 1] = sentence
        end
    end
    return said
end

-- (e) what was learned: the program's suggestions, in words, and what came of the tips
local function lessons(learn)
    local all = learn.learned()
    local tipped = tip_lessons(learn)
    local after = #tipped > 0 and ' ' .. concat(tipped, ' ') or ''
    if not all then
        local n = learn.counts()
        local decided = (n.b or 0) + (n.p or 0) + (n.c or 0)
        return L.ADV_LEARN_NONE .. (decided > 0 and ' ' .. counted('ADV_LEARN_NOTED', decided) or '') .. after
    end
    local said = {}
    local settled = type(all.sold) == 'number' and type(all.out) == 'number' and all.sold + all.out or 0
    if settled > 0 then
        said[#said + 1] = counted('ADV_LEARN_N', settled)
    end
    local moves, few, fit = {}, 0, 0
    for _, rule in ipairs(ns.RULES) do
        local its = all.rules[rule[1]]
        if type(its) == 'table' then
            local now = ns.rule[rule[1]]
            if its.why == 'ok' and type(its.value) == 'number' then
                if its.value ~= now then
                    moves[#moves + 1] = {rule, its}
                else
                    fit = fit + 1
                end
            elseif its.why == 'few' then
                few = few + 1
            end
        end
    end
    sort(moves, function(a, b)
        local x, y = type(a[2].n) == 'number' and a[2].n or 0, type(b[2].n) == 'number' and b[2].n or 0
        if x ~= y then
            return x > y
        end
        return a[1][1] < b[1][1]
    end)
    for i = 1, min(#moves, MOST_MOVES) do
        local rule, its = moves[i][1], moves[i][2]
        local n = type(its.n) == 'number' and its.n or 0
        local on = type(its.hit) == 'number' and format(L.ADV_ON_HIT, n, floor(its.hit * 100 + .5)) or format(L.ADV_ON, n)
        said[#said + 1] = format(its.value > ns.rule[rule[1]] and L.ADV_LEARN_UP or L.ADV_LEARN_DOWN, L['RULE_' .. strupper(rule[1])],
            learn.said(rule, its.value), learn.said(rule, ns.rule[rule[1]]), on)
    end
    if #moves > 0 then
        said[#said + 1] = L.ADV_LEARN_ONLY
    elseif fit > 0 then
        said[#said + 1] = L.ADV_LEARN_FIT
    end
    if few > 0 then
        said[#said + 1] = counted('ADV_LEARN_FEW', few)
    end
    local own = learn.own_values()
    if own > 0 and not (type(NyoTradesDB) == 'table' and NyoTradesDB.rules_off) then
        said[#said + 1] = counted('ADV_LEARN_USED', own)
    end
    return (#said > 0 and concat(said, ' ') or L.ADV_LEARN_NOTHING) .. after
end

function ns.advisor()
    missing = false
    tips, tip_at = {}, {}
    local learn = ns.learn
    local all = learn.learned()
    by_sort = all and type(all.tips) == 'table' and all.tips or nil
    by_item = all and type(all.tip_items) == 'table' and all.tip_items or nil
    local sells, mends = to_sell(), to_mend()
    -- (the good deals as the shopping plan takes them for the gold: its lots, each of the units planned,
    -- so that what the page names is what the plan buys; Plan.lua)
    local deals = {}
    for _, lot in ipairs(ns.shopping_plan().lots) do
        deals[#deals + 1] = lot
    end
    -- (in the plan's order, the best worth first, by its speed too: the page names its first lot, as the
    -- start page's first buy row is)
    local here = ns.at_house() and true or false
    local crafts = ns.crafts()
    local sure = sureness(learn)
    local craft_words, craft_rows, shop_rows, best_craft = professions(crafts)
    -- (what the player bought and has not been seen to post or sell ends what to do now: gold lies in it.
    -- Results.lua's, from the ledger; no tip, so not noted for the journal)
    local now_words = actions(sells, mends, deals, here)
    local waiting = ns.results_needs_words and ns.results_needs_words()
    local paragraphs = {
        {L.ADV_P_SURE, sure},
        {L.ADV_P_NOW, waiting and now_words .. ' ' .. waiting or now_words},
        {L.ADV_P_YOU, suits()},
        {L.ADV_P_CRAFT, craft_words},
        {L.ADV_P_LEARNED, lessons(learn)},
    }
    -- (what is worth putting on the snipe list, and why: after how long deals last; a click at the right
    -- puts one there. Noted for the journal as tips of the sort snipe; SnipeTips.lua)
    local snipe_words, snipe_rows = nil, {}
    if ns.snipe_tips_advice then
        local snipe_tips
        snipe_words, snipe_rows, snipe_tips = ns.snipe_tips_advice(named, here)
        table.insert(paragraphs, 3, {L.ADV_P_SNIPES, snipe_words})
        for _, tip in ipairs(snipe_tips) do
            note(tip.sort, tip.key, tip.said, tip)
        end
    end
    -- (the gear list's deals, where there are any: how many and the best one; nothing when there are
    -- none. Gear.lua)
    local gear_words = ns.gear_advice and ns.gear_advice(named)
    if gear_words then
        table.insert(paragraphs, 3, {L.ADV_P_GEAR, gear_words})
    end
    -- (how long deals last at this house, where the addon has seen enough of them go: after the hours
    -- of the day; Fleeting.lua)
    local lasts = ns.fleeting_advice and ns.fleeting_advice(named)
    if lasts then
        table.insert(paragraphs, 3, {L.ADV_P_FLEETING, lasts})
    end
    -- (the hours of the day: the house's, and the player's goods whose good time to sell is now or soon;
    -- after what to do now, where the program counts them: Hours.lua)
    local hours_words, hours_rows = ns.hours_advice(named, here)
    if hours_words then
        table.insert(paragraphs, 3, {L.ADV_P_HOURS, hours_words})
    end
    -- (the gold goal, where the player set one: how far it is, and the pace where the ledger shows one;
    -- Results.lua. After what to do now; a market reset comes before it)
    local goal = ns.results_goal_words and ns.results_goal_words()
    if goal then
        table.insert(paragraphs, 3, {L.ADV_P_GOAL, goal})
    end
    -- (what is worth buying up, and a market reset only where one is sensible and the gold allows it:
    -- of none that is not, nothing is said; Buyup.lua. Noted for the journal as tips of the sorts buyup
    -- and reset. A reset whose sort's record is poor is said all the same, with a warning in front.)
    local ups, resets = {}, {}
    if ns.buyup_list then
        ups, resets = ns.buyup_list()
    end
    if resets[1] then
        local entry = resets[1]
        local name = named(entry.key)
        if name then
            local reset = entry.reset
            local said = {}
            said[#said + 1] = reset_warning()
            said[#said + 1] = ns.buyup_words({reset = reset}, name)
            said[#said + 1] = buy_item_words('reset', entry.key, name)
            table.insert(paragraphs, 3, {L.ADV_P_RESET, concat(said, ' ')})
            note('reset', entry.key, true, {units = reset.units, price = reset.limit, cost = reset.cost, sell = reset.price, expect = reset.holds,
                back = reset.falls, sold = entry.sold, by = entry.by, share = reset.share and reset.share * 100})
        end
    end
    -- (an AI's advice, where one was left, first: marked as such, never mixed with the addon's own; its
    -- event advice before it, apart from it)
    local ai = ai_advice()
    if ai then
        table.insert(paragraphs, 1, ai)
    end
    local event = ai_event()
    if event then
        table.insert(paragraphs, 1, event)
    end
    -- (the next events the companion's search found, directly above the event advice)
    local coming = ai_calendar()
    if coming then
        table.insert(paragraphs, 1, coming)
    end
    -- the lists at the right, only those that have something
    local lists = {}
    local function list(title, rows)
        if #rows > 0 then
            lists[#lists + 1] = {title = title, rows = rows}
        end
    end
    local rows = {}
    for i = 1, min(#sells, MOST_ROWS) do
        local sell = sells[i]
        rows[i] = {key = sell.key, units = sell.units, value = '|cff40c040+' .. sell.off .. '%|r  ' .. ns.money(sell.brings), view = 'bags', select = sell.key}
        note('sell', sell.key, false, {units = sell.units, price = sell.price, off = sell.off, expect = sell.brings})
    end
    list(L.ADV_L_SELL, rows)
    rows = {}
    for i = 1, min(#mends, MOST_ROWS) do
        local mend = mends[i]
        -- (away from the auction house its tab cannot be shown: the row is as last seen, and a click does nothing)
        rows[i] = {key = mend.auction.key, units = mend.auction.count, value = mend.word, view = 'auctions', select = 'a' .. mend.auction.id,
            away = not here or nil, tip = not here and L.ADV_L_AWAY or nil}
        local ahead = type(mend.ahead) == 'number' and mend.ahead > 0 and mend.ahead or nil
        note(MEND_SORTS[mend.rank], mend.auction.key, false, {id = mend.auction.id, units = mend.auction.count, price = mend.auction.price, ahead = ahead,
            off = mend.rank == 3 and ns.auction_off(mend.auction) or nil})
    end
    list(L.ADV_L_WATCH, rows)
    list(L.ADV_L_CRAFT, craft_rows)
    list(best_craft and format(L.ADV_L_SHOP, best_craft.name) or '', shop_rows)
    rows = {}
    for i = 1, min(#deals, MOST_ROWS) do
        local deal = deals[i]
        rows[i] = {key = deal.key, units = deal.units, value = '|cff40c040+' .. ns.money(deal.profit) .. '|r', view = 'deals', select = deal.key,
            tip = buy_hours(format(L.T_BUY_NOTE, ns.money(deal.cost), deal.trust), deal.key)}
        note('deal', deal.key, false, {units = deal.units, price = deal.cost / max(deal.units, 1), expect = deal.profit, trust = deal.trust})
    end
    list(L.ADV_L_DEALS, rows)
    list(L.SNT_L_TITLE, snipe_rows)
    -- (the row says what and how many, what it costs and makes; its tooltip the sentences. An item that
    -- is no deal has no tab to go to: its row says how it is bought instead, and at the auction house a
    -- click searches for it (search: its key; Window\AdvisorTab.lua). Away from it the click does nothing.)
    rows = {}
    for i = 1, min(#ups, MOST_ROWS) do
        local entry, up = ups[i], ups[i].up
        -- (the item's own record of such tips, where it has enough, in the tooltip after the sentences)
        local lesson = buy_item_words('buyup', entry.key, ns.item_info(entry.key))
        rows[i] = {key = entry.key, units = up.units, value = ns.money(up.cost) .. '  |cff40c040+' .. ns.money(up.profit) .. '|r',
            view = entry.deal and 'deals' or nil, select = entry.deal and entry.key or nil, away = not entry.deal and not here or nil,
            search = not entry.deal and entry.key or nil,
            tip = buy_hours(ns.buyup_words({up = up}) .. (lesson and ' ' .. lesson or '') .. (entry.deal and '' or '\n' .. L.ADV_L_NOT_DEAL), entry.key)}
        note('buyup', entry.key, false, {units = up.units, price = up.limit, cost = up.cost, sell = up.price, expect = up.profit,
            sold = entry.sold or up.sold, by = entry.by, share = up.share and up.share * 100, wall = up.wall and true or nil,
            ahead = up.ahead > 0 and up.ahead or nil})
    end
    list(L.ADV_L_BUY_UP, rows)
    -- (what the companion's jump log saw jump again and again and stands cheap now, checked again here:
    -- Flips.lua. The row says how many fit the gold and what they cost, its tooltip how it jumped and the
    -- rule of the units; at the auction house a click searches for it, as a buy-up's that is no deal)
    rows = {}
    for i, entry in ipairs(ns.flip_candidates and ns.flip_candidates() or {}) do
        rows[i] = {key = entry.key, units = entry.units, value = ns.money(entry.cost), search = entry.key, away = not here or nil,
            tip = entry.said}
    end
    list(L.ADV_L_FLIPS, rows)
    list(L.ADV_L_HOURS, hours_rows or {})
    return {paragraphs = paragraphs, lists = lists, missing = missing, tips = tips}
end
