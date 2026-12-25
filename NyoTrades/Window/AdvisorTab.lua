-- The companion's tab: its table of the rules and figures, and its page of words and lists.
-- (Window\Core.lua says which file of the window holds what.)
local _, ns = ...
local L = ns.L
local dash = ns.window_dash

local floor, min, max, type, tonumber, tostring = floor, min, max, type, tonumber, tostring
local strmatch, format, ipairs = strmatch, format, ipairs
-- (the window's parts from its earlier files: Core.lua says which file holds what)
local PAD, HEADER, FOOTER, TABLE_WIDTH = dash.PAD, dash.HEADER, dash.FOOTER, dash.TABLE_WIDTH
local DETAIL_WIDTH, GREEN, GRAY, ORANGE, HEADING = dash.DETAIL_WIDTH, dash.GREEN, dash.GRAY, dash.ORANGE, dash.HEADING
local show_view, item_info, colored_name, text = dash.show_view, dash.item_info, dash.colored_name, dash.text
local fill, span_text = dash.fill, dash.span_text

-- The tab of what the addon has learned ("Companion"): whether the companion works (Companion.lua,
-- as it was when the game loaded it), what the journal holds of decisions and of what came of them
-- (Journal.lua), whether the companion's values for the rules are used (a click on that row turns it),
-- and the rules, a row each: its value now, the one it comes with, its bounds, and whose value it is.
-- Nothing is worked out here: the rows say what is there to learn from.
do
    -- so many outcomes (auctions sold or run out) are few, and so many are enough to go by
    local FEW, ENOUGH = 30, 100
    local learn = {of = {}, known = {}}
    ns.learn = learn

    -- a rule's value as it is said: percent against usual with its sign, a share, or a plain figure
    local function said(rule, value)
        local kind = rule[5]
        return kind == 'percent' and format('%+g%%', value) or kind == 'share' and format('%g%%', value) or format('%g', value)
    end

    -- how many lines of each kind the journal has (counted anew when it has grown)
    local function counts()
        local lines = ns.journal_lines and ns.journal_lines() or {}
        if learn.counted ~= #lines then
            local n = {}
            for _, line in ipairs(lines) do
                local kind = strmatch(line, '^%a') or '?'
                n[kind] = (n[kind] or 0) + 1
            end
            learn.counted, learn.n = #lines, n
        end
        return learn.n
    end

    -- the companion's sign of life: in words, whether it works (nil: never seen), and how long ago it
    -- was last active, in words
    local function companion()
        local beat = type(NyoTradesCompanion) == 'table' and NyoTradesCompanion or nil
        if not (beat and type(beat.at) == 'number') then
            return GRAY .. L.LEARN_NEVER .. '|r', nil
        end
        local now = ns.now()
        local ago = format(L.AGO, span_text(max(60, now - beat.at)))
        -- (a look that is overdue by more than the time between two: it has stopped. Reload.lua's, so
        -- that the reload button goes by the same)
        local works = ns.companion_works(now)
        return (works and GREEN or ORANGE) .. format(works and L.LEARN_WORKS or L.LEARN_STOPPED, ago) .. '|r', works, ago
    end

    -- What the companion worked out of the journal (NyoTradesCompanion.learned, fetcher/learn.py): its
    -- figures, and per rule a value its outcomes suggest. Shown only: no rule takes it. nil without.
    local function learned()
        local said = type(NyoTradesCompanion) == 'table' and NyoTradesCompanion.learned
        return type(said) == 'table' and type(said.rules) == 'table' and said or nil
    end

    -- what the companion suggests for a rule, in words: the value and the outcomes it rests on, or why
    -- there is none (too few outcomes, nothing measurable yet); nil when it said nothing of the rule.
    -- Second value: the outcomes and their share of hits, for the side.
    local function suggestion(rule)
        local all = learned()
        local its = all and all.rules[rule[1]]
        if type(its) ~= 'table' then
            return nil
        end
        local n = type(its.n) == 'number' and its.n or 0
        local outcomes = type(its.hit) == 'number' and format(L.LEARN_OUTCOMES_N, n, floor(its.hit * 100 + .5)) or tostring(n)
        if its.why == 'ok' and type(its.value) == 'number' then
            return format(L.LEARN_SUGGEST, said(rule, its.value), n), outcomes, format(L.LEARN_SUGGEST_SIDE, said(rule, its.value))
        elseif its.why == 'few' then
            return format(L.LEARN_SUGGEST_FEW, n, FEW), outcomes
        end
        return L.LEARN_SUGGEST_NONE, nil
    end

    local function own_values()
        local given, own = type(NyoTradesCompanion) == 'table' and NyoTradesCompanion.rules or nil, 0
        for _, rule in ipairs(ns.RULES) do
            if type(given) == 'table' and type(given[rule[1]]) == 'number' and given[rule[1]] ~= rule[2] then
                own = own + 1
            end
        end
        return own
    end

    -- (what the companion's page says is made of the same: Advisor.lua)
    learn.FEW, learn.ENOUGH = FEW, ENOUGH
    learn.said, learn.counts, learn.companion, learn.learned, learn.own_values = said, counts, companion, learned, own_values

    -- the rows' keys, the figures first
    function ns.learn_keys()
        local keys = {'i:companion', 'i:decided', 'i:came', 'i:use'}
        learn.of, learn.known, learn.first = {}, {}, nil
        for _, key in ipairs(keys) do
            learn.known[key] = true
        end
        for _, rule in ipairs(ns.RULES) do
            local key = 'r:' .. rule[1]
            keys[#keys + 1], learn.of[key], learn.known[key] = key, rule, true
            learn.first = learn.first or key
        end
        return keys
    end

    function ns.learn_fill(row, key)
        local cells, rule = row.cells, learn.of[key]
        row.key, row.link = key, nil
        row.plot:Hide()
        row.grade:Hide()
        for i = 1, 5 do
            cells[i]:SetText('')
        end
        if rule then
            local now = ns.rule[rule[1]]
            row.icon:SetTexture([[Interface\Icons\INV_Misc_Book_09]])
            row.chosen:SetShown(key == dash.selected)
            cells[2]:SetText(said(rule, now))
            cells[3]:SetText(GRAY .. said(rule, rule[2]) .. '|r')
            cells[4]:SetText(GRAY .. said(rule, rule[3]) .. ' .. ' .. said(rule, rule[4]) .. '|r')
            cells[5]:SetText(now ~= rule[2] and HEADING .. L.LEARN_TUNED .. '|r' or GRAY .. L.LEARN_BASE .. '|r')
            local suggested = suggestion(rule)
            row.name:SetText(L['RULE_' .. strupper(rule[1])] .. (suggested and '  ' .. GRAY .. suggested .. '|r' or ''))
        else
            local n = counts()
            local head, note, value
            if key == 'i:companion' then
                head, note = L.LEARN_COMPANION, (companion())
            elseif key == 'i:decided' then
                head, note = L.LEARN_DECIDED, format(L.LEARN_DECIDED_N, n.b or 0, n.p or 0, n.c or 0)
            elseif key == 'i:came' then
                local sold, out = (n.s or 0) + (n.g or 0), n.x or 0
                head, note = L.LEARN_CAME, format(L.LEARN_CAME_N, sold, out)
                -- (the companion's figures, where it gave them: settled by the ledger, the rest uncertain)
                local all = learned()
                if all and type(all.sold) == 'number' and type(all.out) == 'number' then
                    sold, out = all.sold, all.out
                    note = format(L.LEARN_CAME_SETTLED, sold, out, type(all.uncertain) == 'number' and all.uncertain or 0)
                end
                value = (sold + out >= ENOUGH and GREEN or sold + out >= FEW and '|cffffffff' or ORANGE) .. format(L.LEARN_OF, sold + out, ENOUGH) .. '|r'
            else
                local own = own_values()
                head = L.LEARN_USE
                note = own == 0 and GRAY .. L.LEARN_USE_NONE .. '|r' or dash.db.rules_off and ORANGE .. L.LEARN_USE_OFF .. '|r'
                    or GREEN .. format(L.LEARN_USE_ON, own) .. '|r'
                value = own > 0 and GRAY .. L.LEARN_USE_CLICK .. '|r' or nil
            end
            row.icon:SetTexture([[Interface\Icons\INV_Misc_Note_01]])
            row.chosen:Hide()
            cells[5]:SetText(value or '')
            row.name:SetText(HEADING .. head .. '|r  ' .. note)
        end
        row:SetAlpha(1)
        row:Show()
    end

    -- a click on a row that is no rule: true when it was one (the row of the companion's values turns
    -- them on and off)
    function ns.learn_click(key)
        if learn.of[key] then
            return false
        end
        if key == 'i:use' and own_values() > 0 then
            dash.db.rules_off = not dash.db.rules_off or nil
            ns.rules_apply(type(NyoTradesCompanion) == 'table' and NyoTradesCompanion.rules or nil, dash.db.rules_off)
        end
        return true
    end

    -- the side of a rule: its name, what it is for, and its figures as lines
    function ns.learn_side(key)
        local rule = learn.of[key]
        if not rule then
            return '', '', {}
        end
        local name = strupper(rule[1])
        local lines = {
            {L.COL_RULE_NOW, said(rule, ns.rule[rule[1]])},
            {L.COL_RULE_BASE, said(rule, rule[2])},
            {L.COL_RULE_RANGE, said(rule, rule[3]) .. ' .. ' .. said(rule, rule[4])},
            {L.COL_RULE_WHOSE, ns.rule[rule[1]] ~= rule[2] and L.LEARN_TUNED or L.LEARN_BASE},
        }
        -- (the companion's suggestion, not in use, and what it rests on)
        local suggested, outcomes, value = suggestion(rule)
        if suggested then
            lines[#lines + 1] = {L.COL_RULE_SUGGEST, GRAY .. (value or suggested) .. '|r'}
            if outcomes then
                lines[#lines + 1] = {L.COL_RULE_OUTCOMES, outcomes}
            end
        end
        return L['RULE_' .. name], L['RULE_' .. name .. '_WHY'], lines
    end

    -- the line under the list: how far what is there carries (the companion's settled outcomes, where
    -- it gave them)
    function ns.learn_hint()
        local n = counts()
        local all = learned()
        local came = all and type(all.sold) == 'number' and type(all.out) == 'number' and all.sold + all.out
            or (n.s or 0) + (n.g or 0) + (n.x or 0)
        local _, works = companion()
        return (came < FEW and ORANGE .. format(L.LEARN_FEW, came, ENOUGH) or came < ENOUGH and format(L.LEARN_SOME, came, ENOUGH)
            or GREEN .. format(L.LEARN_ENOUGH, came)) .. '|r' .. (works and '' or '  \194\183  ' .. L.LEARN_START)
    end
end

-- The companion's page, as its tab opens (what it says: Advisor.lua, ns.advisor). At the left its words,
-- a paragraph under a heading each, scrolled when long, and after them the buy verdicts' block
-- (Verdicts.lua, ns.verdict_words); at the right a few short lists, as the start
-- page's market side has them (a line a thing; hovered its tooltip; a click goes to the tab where it is
-- done, with it chosen, as the start page's rows do). A button in the foot turns to the table of the
-- rules and figures (ns.learn.details) and back. Said anew when the tab is opened, when the ledger has
-- changed, and while it is shown at most every FRESH seconds (RETRY while a name is still loading):
-- never at every drawing.
do
    local FRESH, RETRY, LINE = 10, 2, 17

    -- a part that scrolls: a body in a scroll frame, a bar at the right while there is more than is seen
    local function scroller(parent, width)
        local s = CreateFrame('Frame', nil, parent)
        local back = fill(s, 1, 1, 1, .03)
        back:SetAllPoints()
        s.scroll = CreateFrame('ScrollFrame', nil, s)
        s.scroll:SetPoint('TOPLEFT', 0, -6)
        s.scroll:SetPoint('BOTTOMRIGHT', 0, 6)
        s.body = CreateFrame('Frame', nil, s.scroll)
        s.body:SetSize(width, 10)
        s.scroll:SetScrollChild(s.body)
        s.scroll:EnableMouseWheel(true)
        s.thumb = fill(s, 1, 1, 1, .22, 'OVERLAY')
        s.thumb:SetWidth(3)
        s.scroll_to = function(offset)
            local seen, all = tonumber((s.scroll:GetHeight())) or 0, s.tall or 0
            offset = max(0, min(offset, all - seen))
            s.scroll:SetVerticalScroll(offset)
            s.thumb:SetShown(seen > 0 and all > seen)
            if seen > 0 and all > seen then
                s.thumb:SetHeight(max(12, seen * seen / all))
                s.thumb:ClearAllPoints()
                s.thumb:SetPoint('TOPRIGHT', s.scroll, 'TOPRIGHT', -2, -offset / all * seen)
            end
        end
        s.scroll:SetScript('OnMouseWheel', function(self, delta)
            s.scroll_to((tonumber((self:GetVerticalScroll())) or 0) - delta * 2 * LINE)
        end)
        return s
    end

    function dash.new_advisor(parent)
        local a = CreateFrame('Frame', nil, parent)
        a:SetPoint('TOPLEFT', PAD, -(HEADER + 4))
        a:SetPoint('BOTTOMRIGHT', -PAD, FOOTER + 4)
        -- the words, where the table is on the other tabs
        local w = scroller(a, TABLE_WIDTH)
        w:SetPoint('TOPLEFT')
        w:SetPoint('BOTTOMRIGHT', -(DETAIL_WIDTH + PAD), 0)
        w.heading = text(w.body, 'GameFontNormalLarge')
        w.heading:SetPoint('TOPLEFT', 10, -4)
        w.heading:SetText(L.ADV_TITLE)
        a.words = text(w.body)
        a.words:SetPoint('TOPLEFT', 10, -30)
        a.words:SetWidth(TABLE_WIDTH - 26)
        a.words:SetWordWrap(true)
        a.words:SetJustifyV('TOP')
        a.words:SetSpacing(3)
        a.talk = w
        -- the lists, where the chosen item is on the other tabs
        local l = scroller(a, DETAIL_WIDTH)
        l:SetPoint('TOPRIGHT')
        l:SetPoint('BOTTOMRIGHT')
        l:SetWidth(DETAIL_WIDTH)
        a.lists = l
        a.entries = {}
        return a
    end

    -- a line of the lists: a heading, or a thing (hovered: its tooltip; a click: to where it is)
    local function entry(a, index)
        local line = a.entries[index]
        if line then
            return line
        end
        line = CreateFrame('Button', nil, a.lists.body)
        line:SetSize(DETAIL_WIDTH - 22, LINE)
        line.hover = fill(line, 1, 1, 1, .06, 'HIGHLIGHT')
        line.hover:SetAllPoints()
        line.value = text(line, nil, 'RIGHT')
        line.value:SetPoint('RIGHT', 0, 0)
        line.label = text(line)
        line.label:SetPoint('LEFT', 0, 0)
        line.label:SetPoint('RIGHT', line.value, 'LEFT', -6, 0)
        line:SetScript('OnEnter', function(self)
            if not self.row then
                return
            end
            GameTooltip:SetOwner(self, 'ANCHOR_LEFT')
            if self.row.key then
                local _, link = item_info(self.row.key)
                GameTooltip:SetHyperlink(link)
            end
            if self.row.tip then
                GameTooltip:AddLine(self.row.tip, 1, 1, 1, 1, true)
            end
            -- (a row with no tab to go to says none: an item bought up that is no deal, Advisor.lua)
            if self.row.view then
                GameTooltip:AddLine(format(L.ADV_L_CLICK, L['TAB_' .. strupper(self.row.view)]), .6, .6, .6, true)
            elseif self.row.search and ns.at_house() and item_info(self.row.search) then
                -- (searched for by its name: none while the game has not loaded it)
                GameTooltip:AddLine(L.ADV_L_CLICK_SEARCH, .6, .6, .6, true)
            end
            GameTooltip:Show()
        end)
        line:SetScript('OnLeave', function()
            GameTooltip:Hide()
        end)
        -- (a row's deed of its own, over its value at the right: row.act = {click, tip}; the snipe
        -- suggestions' "Add to snipes", SnipeTips.lua. The rest of the row clicks as any.)
        line.act = CreateFrame('Button', nil, line)
        line.act:SetPoint('TOPRIGHT')
        line.act:SetPoint('BOTTOMRIGHT')
        line.act:SetWidth(60)
        line.act.lit = fill(line.act, 1, 1, 1, .12, 'HIGHLIGHT')
        line.act.lit:SetAllPoints()
        line.act:SetScript('OnClick', function()
            local act = line.row and line.row.act
            if act and act.click then
                act.click()
            end
        end)
        line.act:SetScript('OnEnter', function(self)
            local act = line.row and line.row.act
            if act and act.tip then
                GameTooltip:SetOwner(self, 'ANCHOR_LEFT')
                GameTooltip:SetText(act.tip, 1, 1, 1, 1, true)
                GameTooltip:Show()
            end
        end)
        line.act:SetScript('OnLeave', function()
            GameTooltip:Hide()
        end)
        line.act:Hide()
        line:SetScript('OnClick', function(self)
            if self.row and self.row.search then
                -- (an item that is no deal: searched for by its name in the Search tab, as the player would,
                -- and chosen there once it is among the results (dash.pick, listed); only at the auction house)
                local name = ns.at_house() and not ns.buying() and (item_info(self.row.search))
                if name and dash.frame.search then
                    show_view('search')
                    dash.frame.search:SetText(name)
                    dash.seek.clear()
                    dash.seek.go(name)
                    dash.pick = self.row.search
                    ns.watch_refresh()
                end
            elseif self.row and not self.row.away then
                show_view(self.row.view)
                dash.selected = self.row.select
                -- (the table scrolled to the row chosen)
                dash.reveal = true
                ns.watch_refresh()
            end
        end)
        a.entries[index] = line
        return line
    end

    function dash.fill_advisor()
        local a, learn = dash.frame.advisor, ns.learn
        -- (said anew too when the gold changed, something was read, or a walk through the full scan's
        -- items is through: what is worth buying up, and a reset above all, holds only for them; Buyup.lua;
        -- or candidates for the deals were found, by a round or the full scan's readings: Live.lua; or what
        -- it says of a reload has changed: Reload.lua; or the clock's hour or the program's hours of the
        -- day: Hours.lua; or a sample of how long deals last was added: Fleeting.lua; or the snipe list
        -- changed, a suggestion put on it among others: SnipeTips.lua)
        local now, version = GetTime(), ns.ledger_version() .. ':' .. GetMoney() .. ':' .. ns.live_version() .. ':' .. ns.buyup_walks()
            .. ':' .. select(2, ns.live_found()) .. ':' .. (ns.reload_said() or '') .. ':' .. ns.hours_version() .. ':' .. ns.fleeting_version()
            .. ':' .. ns.snipe_version()
        if learn.page and learn.page_at and learn.page_version == version and now >= learn.page_at
            and now - learn.page_at < (learn.page.missing and RETRY or FRESH) then
            return
        end
        local page = ns.advisor()
        learn.page, learn.page_at, learn.page_version = page, now, version
        -- (the words as wide as their side is now: the window may have been made wider)
        local wide = tonumber((a.talk:GetWidth())) or 0
        a.words:SetWidth((wide > 100 and wide or TABLE_WIDTH) - 26)
        local said = {}
        for _, paragraph in ipairs(page.paragraphs) do
            said[#said + 1] = HEADING .. paragraph[1] .. '|r\n' .. paragraph[2]
        end
        -- (a block of its own after the words: the buy verdicts, and where they were wrong; Verdicts.lua)
        for _, paragraph in ipairs(ns.verdict_words and ns.verdict_words() or {}) do
            said[#said + 1] = HEADING .. paragraph[1] .. '|r\n' .. paragraph[2]
        end
        a.words:SetText(table.concat(said, '\n\n'))
        -- (the tips it named are written down now that they are shown: only here, never at a build alone)
        if ns.journal_tips then
            ns.journal_tips(page.tips)
        end
        a.talk.tall = 30 + (tonumber((a.words:GetStringHeight())) or 400) + 12
        a.talk.body:SetHeight(a.talk.tall)
        a.talk.scroll_to(tonumber((a.talk.scroll:GetVerticalScroll())) or 0)
        local y, used = 4, 0
        for _, list in ipairs(page.lists) do
            -- (a heading stands off from what is over it)
            y = y + (used > 0 and 10 or 0)
            for i = 0, #list.rows do
                local row = list.rows[i]
                used = used + 1
                local line = entry(a, used)
                line:ClearAllPoints()
                line:SetPoint('TOPLEFT', 8, -y)
                if row then
                    local name, _, quality = item_info(row.key)
                    line.label:SetText((row.units and row.units > 1 and row.units .. 'x ' or '') .. (row.label or colored_name(name, quality, row.key)))
                    line.value:SetText(row.value or '')
                else
                    line.label:SetText(HEADING .. list.title .. '|r')
                    line.value:SetText('')
                end
                line.row = row
                line.act:SetShown(row and row.act and true or false)
                if row and row.act then
                    line.act:SetWidth(max(40, (tonumber((line.value:GetStringWidth())) or 0) + 8))
                end
                line.hover:SetShown(row ~= nil)
                line:Show()
                y = y + LINE
            end
        end
        for i = used + 1, #a.entries do
            a.entries[i].row = nil
            a.entries[i]:Hide()
        end
        a.lists.tall = y + 8
        a.lists.body:SetHeight(a.lists.tall)
        a.lists.scroll_to(tonumber((a.lists.scroll:GetVerticalScroll())) or 0)
    end

    -- the button in the foot: from the words to the table and back
    function dash.new_learn_button(parent)
        local b = CreateFrame('Button', nil, parent)
        b:SetSize(130, 18)
        b:SetPoint('RIGHT', parent.classic, 'LEFT', -6, 0)
        local back = fill(b, 1, 1, 1, .08)
        back:SetAllPoints()
        local lit = fill(b, 1, 1, 1, .08, 'HIGHLIGHT')
        lit:SetAllPoints()
        b.label = text(b, 'GameFontHighlightSmall', 'CENTER')
        b.label:SetAllPoints()
        b:SetScript('OnClick', function()
            ns.learn.details = not ns.learn.details or nil
            dash.selected, dash.first_row = nil, 0
            ns.watch_refresh()
        end)
        b:SetScript('OnEnter', function(self)
            GameTooltip:SetOwner(self, 'ANCHOR_TOPRIGHT')
            GameTooltip:SetText(ns.learn.details and L.ADV_BACK or L.ADV_DETAILS, 1, .82, 0)
            GameTooltip:AddLine(ns.learn.details and L.ADV_BACK_TIP or L.ADV_DETAILS_TIP, 1, 1, 1, 1, true)
            GameTooltip:Show()
        end)
        b:SetScript('OnLeave', function()
            GameTooltip:Hide()
        end)
        return b
    end
end
