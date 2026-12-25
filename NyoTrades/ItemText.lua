-- An item's few sentences at the side of the window, on every tab, and "More" under them.
--
-- The player's wish: a few sentences for an item, no fact twice, no word on how to read the curve. So
-- the side says at most:
--   what its tab is about first, where it has something of its own (a snipe's target and hit, an
--   auction undercut, a recipe's way to its materials: the lead, said whole);
--   (1) the situation in one sentence: the price now against the usual one, where it comes from, how
--       well it sells (and the data's price only where it lies clearly apart from the one read now);
--   (2) the verdict in one sentence; where there is none, what the price tends to (that is its reason);
--   (3) one note, the most important: a warning first (a price only asked, a target that leaves
--       nothing), then a chance (a market reset or buy-up, deals that go fast or stay, a good hour, the
--       other house), then the rest (the trend beside a verdict, what is listed lasts, what the player
--       holds brings). Among equals the one found first.
-- The other notes, what the note itself holds in detail (the reset's figures, its caveats) and the
-- data's time go under "More", a fold closed to begin with that stays as the player left it for the
-- session; shown only where there is something in it.
--
--   ns.item_text(parts)   the short paragraph and the fold's text ('' without), of
--                         parts = {lead = {sentences}, situation, verdict, notes = {{rank, text, more = {lines}}},
--                         more = {lines}}
--   ns.item_fold(d, body) the fold under the side's words, in the part that scrolls (Window\Detail.lua, once)
--   ns.item_fold_draw(d, more)   the fold with its text; the height the words, fold and its text take
local _, ns = ...
local L = ns.L

local ipairs, concat, max, tonumber = ipairs, table.concat, max, tonumber

-- what is said first, then the situation and the verdict, then the one note; the rest to the fold
function ns.item_text(parts)
    local lead, short, more = {}, {}, {}
    for _, sentence in ipairs(parts.lead or {}) do
        lead[#lead + 1] = sentence
    end
    short[#short + 1] = parts.situation
    short[#short + 1] = parts.verdict
    local notes, pick = parts.notes or {}, nil
    for i, note in ipairs(notes) do
        if note.text and (not pick or note.rank < notes[pick].rank) then
            pick = i
        end
    end
    if pick then
        short[#short + 1] = notes[pick].text
        for _, line in ipairs(notes[pick].more or {}) do
            more[#more + 1] = line
        end
    end
    for i, note in ipairs(notes) do
        if i ~= pick then
            more[#more + 1] = note.text
            for _, line in ipairs(note.more or {}) do
                more[#more + 1] = line
            end
        end
    end
    for _, line in ipairs(parts.more or {}) do
        more[#more + 1] = line
    end
    -- (what the tab has of its own a paragraph of its own, over the item's)
    local said = concat(short, ' ')
    return #lead > 0 and concat(lead, ' ') .. (said ~= '' and '\n' .. said or '') or said, concat(more, '\n')
end

-- (open or closed, for the session)
local open = false

function ns.item_fold(d, body)

    local b = CreateFrame('Button', nil, body)
    b:SetSize(120, 16)
    b.label = b:CreateFontString(nil, 'OVERLAY', 'GameFontNormalSmall')
    b.label:SetPoint('LEFT', 0, 0)
    b.label:SetJustifyH('LEFT')
    b:SetScript('OnClick', function()
        open = not open
        if ns.watch_refresh then
            ns.watch_refresh()
        end
    end)
    b:Hide()
    d.fold = b
    local more = body:CreateFontString(nil, 'OVERLAY', 'GameFontDisableSmall')
    more:SetJustifyH('LEFT')
    more:SetJustifyV('TOP')
    more:SetWordWrap(true)
    more:SetSpacing(2)
    more:Hide()
    d.more = more
end

-- whether the fold is open (for the tests)
function ns.item_fold_open()
    return open
end

-- The fold drawn under the words (words_tall: how high they are): its button where there is anything
-- for it, its text while open. Returns how much higher the words with all that are.
function ns.item_fold_draw(d, more, words_tall)
    local b, text = d.fold, d.more
    if not b then
        return 0
    end
    local any = more ~= nil and more ~= ''
    b:SetShown(any)
    text:SetShown(any and open)
    text:SetText(any and more or '')
    if not any then
        return 0
    end
    b.label:SetText((open and '- ' or '+ ') .. L.MORE_DETAILS)
    b:ClearAllPoints()
    b:SetPoint('TOPLEFT', 8, -(4 + words_tall + 4))
    local tall = 20
    if open then
        text:ClearAllPoints()
        text:SetPoint('TOPLEFT', 8, -(4 + words_tall + 4 + 18))
        text:SetWidth(max(80, (tonumber((d.words:GetWidth())) or 300)))
        tall = tall + (tonumber((text:GetStringHeight())) or 0) + 4
    end
    return tall
end
