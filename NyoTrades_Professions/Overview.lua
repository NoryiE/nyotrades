-- The window's other page, "Professions": ours in the place of the game's overview page (its BookPage),
-- and the profession tabs at the window's right edge. Built with the window (Frame.lua, ns.build), drawn
-- by its ns.draw; what is shown is asked of the game there (Book.lua).
--   tabs      icon buttons outside the right edge, from the top: "Professions" first, then each of the
--             player's professions with a crafting list, in the game's order; the one shown marked. A
--             profession's tab opens it in the player's click (Book.lua, ns.open_profession); the first
--             turns our window to this page (state.page), nothing done to the game's window.
--   the page  a block per profession: the two primary ones in the top row (an empty one says so), cooking,
--             fishing and first aid below where learned. Each with its icon, name, skill bar (the head's:
--             Frame.lua, ns.skill_bar) and its spells as icons: the spell's tooltip, dragged onto an action
--             bar, shift-clicked into chat, a click on a profession's opens it. Casting any other is
--             protected: the secure button put over an icon under the mouse does it (Spells.lua). The primary ones
--             can be unlearned, after our question (Dialog.lua): never in combat.
local _, ns = ...
-- (WoW Forever's window alone: on another game this file leaves at once, should a client load it despite
-- its .toc line; Retail\Probe.lua counts such loads)
if not (ns.nt and ns.nt.game and ns.nt.game.id == 'forever') then
    ns.forever_loaded = (ns.forever_loaded or 0) + 1
    return
end
local nt = ns.nt
local L = ns.L
local state = ns.state

local floor, max, min, type, ipairs, pcall, format = floor, max, min, type, ipairs, pcall, format

local look, dash = nt.window_look, nt.window_dash
local text, fill = dash.text, dash.fill
local WIDTH, PAD, GRAY = dash.WIDTH, dash.PAD, dash.GRAY

-- the head's height (Frame.lua's TOP), the blocks' heights and widths, the spells' cells
local TOP = 40
local BLOCK_HEIGHT, GAP = 196, 12
local PRIMARY_WIDTH = floor((WIDTH - 3 * PAD) / 2)
local SECONDARY_WIDTH = floor((WIDTH - 4 * PAD) / 3)
local ICON, SPELL, SPELL_WIDTH, SPELL_ROWS, SPELLS_TOP = 36, 32, 180, 3, 60
local BAR_HEIGHT = 14
-- the tabs: their size, and the overview's own icon (the one the game's window shows for its page)
local TAB, TAB_GAP = 36, 6
local OVERVIEW_ICON = [[Interface\ICONS\INV_SideTab_Professions_c60]]
local SCROLL_ICON = [[Interface\Icons\INV_Scroll_04]]
-- (the most blocks: two primary, three secondary; Book.lua, ns.overview_blocks)
local BLOCKS = 5

local function hide_tip()
    GameTooltip:Hide()
end

-- The tooltip of a spell, over the icon or the secure button laid over it (Spells.lua): the game's own,
-- and one muted line of ours: it can be dragged onto an action bar, or, in combat, that it cannot be
-- cast from here then.
function ns.spell_tip(owner, entry)
    if not entry then
        return
    end
    GameTooltip:SetOwner(owner, 'ANCHOR_RIGHT')
    if not ns.spell_tooltip(entry) then
        GameTooltip:SetText(entry.name, 1, 1, 1)
    end
    if entry.cast and ns.in_combat() then
        GameTooltip:AddLine(L.SPELL_COMBAT, .62, .62, .62, true)
    elseif not entry.passive then
        GameTooltip:AddLine(L.SPELL_DRAG, .62, .62, .62, true)
    end
    GameTooltip:Show()
end

-- (a spell icon's scripts: all of them the player's own click or drag)
local function spell_click(self)
    local entry = self.entry
    if not entry then
        return
    end
    if IsShiftKeyDown and IsShiftKeyDown() then
        ns.link_spell(entry)
    elseif entry.opens then
        ns.open_profession(entry.opens)
    end
end
local function spell_drag(self)
    ns.pick_up(self.entry)
end
-- (the mouse on the icon, which is then the topmost frame there: a spell cast from here gets the secure
-- button over it, which takes the mouse and the tooltip; Spells.lua)
local function spell_enter(self)
    ns.spell_tip(self, self.entry)
    ns.spell_button_offer(self)
end

local function build_spell(block, i, columns)
    local button = CreateFrame('Button', nil, block)
    button:SetSize(SPELL, SPELL)
    button.size = SPELL
    local column, row = (i - 1) % columns, floor((i - 1) / columns)
    button:SetPoint('TOPLEFT', 10 + column * SPELL_WIDTH, -(SPELLS_TOP + row * (SPELL + 8)))
    button.icon = button:CreateTexture(nil, 'ARTWORK')
    button.icon:SetAllPoints()
    button.icon:SetTexCoord(.08, .92, .08, .92)
    local lit = fill(button, 1, 1, 1, .15, 'HIGHLIGHT')
    lit:SetAllPoints()
    button.name = text(block, 'GameFontHighlightSmall')
    button.name:SetPoint('LEFT', button, 'RIGHT', 8, 0)
    button.name:SetWidth(SPELL_WIDTH - SPELL - 16)
    button:RegisterForClicks('LeftButtonUp')
    button:RegisterForDrag('LeftButton')
    button:SetScript('OnClick', spell_click)
    button:SetScript('OnDragStart', spell_drag)
    button:SetScript('OnEnter', spell_enter)
    button:SetScript('OnLeave', hide_tip)
    return button
end

local function unlearn_tip(self)
    GameTooltip:SetOwner(self, 'ANCHOR_RIGHT')
    GameTooltip:SetText(L.UNLEARN, 1, .82, 0)
    GameTooltip:AddLine(ns.in_combat() and L.UNLEARN_COMBAT or L.UNLEARN_TIP, 1, 1, 1, true)
    GameTooltip:Show()
end

local function build_block(book, i)
    local primary = i <= 2
    local width = primary and PRIMARY_WIDTH or SECONDARY_WIDTH
    local block = CreateFrame('Frame', nil, book)
    block:SetSize(width, BLOCK_HEIGHT)
    if primary then
        block:SetPoint('TOPLEFT', PAD + (i - 1) * (PRIMARY_WIDTH + PAD), -(TOP + 8))
    else
        block:SetPoint('TOPLEFT', PAD + (i - 3) * (SECONDARY_WIDTH + PAD), -(TOP + 8 + BLOCK_HEIGHT + GAP))
    end
    local ground = fill(block, 1, 1, 1, .03)
    ground:SetAllPoints()
    block.icon = block:CreateTexture(nil, 'ARTWORK')
    block.icon:SetSize(ICON, ICON)
    block.icon:SetPoint('TOPLEFT', 8, -8)
    block.icon:SetTexCoord(.08, .92, .08, .92)
    block.name = text(block, 'GameFontNormal')
    block.name:SetPoint('TOPLEFT', block.icon, 'TOPRIGHT', 10, -1)
    block.bar = ns.skill_bar(block, min(240, width - ICON - 120), BAR_HEIGHT)
    block.bar:SetPoint('BOTTOMLEFT', block.icon, 'BOTTOMRIGHT', 10, 1)
    block.empty = text(block, 'GameFontDisable')
    block.empty:SetPoint('LEFT', block.icon, 'RIGHT', 10, 0)
    block.empty:SetText(L.NO_PROFESSION)
    if primary then
        -- (muted: it is no button to press lightly)
        local unlearn = look.flat_button(block, 84, 18, L.UNLEARN)
        unlearn:SetPoint('TOPRIGHT', -8, -8)
        unlearn.label:SetFontObject('GameFontDisableSmall')
        unlearn:SetScript('OnClick', function(self)
            if not ns.in_combat() and block.profession then
                ns.ask_unlearn(block.profession)
            end
        end)
        unlearn:SetScript('OnEnter', unlearn_tip)
        unlearn:SetScript('OnLeave', hide_tip)
        block.unlearn = unlearn
    end
    local columns = max(1, floor((width - 16) / SPELL_WIDTH))
    block.spells = {}
    for n = 1, columns * SPELL_ROWS do
        block.spells[n] = build_spell(block, n, columns)
    end
    return block
end

function ns.build_overview(frame)
    local book = CreateFrame('Frame', nil, frame)
    book:SetAllPoints()
    book:Hide()
    book.blocks = {}
    for i = 1, BLOCKS do
        book.blocks[i] = build_block(book, i)
    end
    book.none = text(book, 'GameFontDisable')
    book.none:SetPoint('TOPLEFT', PAD + 6, -(TOP + 14))
    book.none:SetText(L.NO_PROFESSIONS)
    frame.book = book
end

local function draw_block(block, p)
    block.profession = not p.empty and p or nil
    block.empty:SetShown(p.empty == true)
    block.name:SetShown(not p.empty)
    block.icon:SetTexture(p.empty and SCROLL_ICON or p.icon or SCROLL_ICON)
    block.icon:SetDesaturated(p.empty == true)
    block.icon:SetAlpha(p.empty and .4 or 1)
    if p.empty then
        block.bar:Hide()
    else
        block.name:SetText(p.name)
        block.bar:SetShown(p.most > 0)
        if p.most > 0 then
            ns.fill_bar(block.bar, p.level, p.most, p.bonus, p.info)
        end
    end
    if block.unlearn then
        block.unlearn:SetShown(p.unlearn == true)
        -- (off in combat: its tooltip says why; Spells.lua draws anew as combat starts and ends)
        block.unlearn.off = ns.in_combat()
    end
    local spells = p.spells or {}
    for i, button in ipairs(block.spells) do
        local entry = spells[i]
        button.entry = entry
        if entry then
            button.icon:SetTexture(entry.icon or dash.QUESTION_MARK)
            button.icon:SetDesaturated(entry.passive == true)
            button.name:SetText(entry.passive and GRAY .. entry.name .. '|r' or entry.name)
            button:Show()
            button.name:Show()
        else
            button:Hide()
            button.name:Hide()
        end
    end
end

function ns.draw_overview(frame)
    local book = frame.book
    -- (the two primary slots always first, an empty one too: the secondary ones from the third block on)
    local blocks = ns.overview_blocks()
    for i, block in ipairs(book.blocks) do
        if blocks[i] then
            draw_block(block, blocks[i])
            block:Show()
        else
            block.profession = nil
            block:Hide()
        end
    end
    book.none:SetShown(#blocks == 0)
end

-- the tabs: one built as more are needed, never taken down (hidden)
local function tab_enter(self)
    GameTooltip:SetOwner(self, 'ANCHOR_RIGHT')
    if self.profession then
        local p = self.profession
        GameTooltip:SetText(p.name, 1, .82, 0)
        GameTooltip:AddLine(ns.skill_text(p.level, p.most, p.bonus), 1, 1, 1)
    else
        GameTooltip:SetText(L.OVERVIEW, 1, .82, 0)
    end
    GameTooltip:Show()
end

-- (a tab clicked: our question about the page left and the secure spell button go first)
local function tab_click(self)
    ns.dialog_close()
    ns.spell_button_hide()
    if self.profession then
        ns.open_profession(self.profession.line)
    else
        state.page = 'overview'
        ns.settle()
    end
end

local function build_tab(frame, i)
    local tab = CreateFrame('Button', nil, frame, 'BackdropTemplate')
    tab:SetSize(TAB, TAB)
    tab:SetPoint('TOPLEFT', frame, 'TOPRIGHT', 2, -(8 + (i - 1) * (TAB + TAB_GAP)))
    look.backdrop(tab)
    tab.icon = tab:CreateTexture(nil, 'ARTWORK')
    tab.icon:SetPoint('TOPLEFT', 3, -3)
    tab.icon:SetPoint('BOTTOMRIGHT', -3, 3)
    tab.icon:SetTexCoord(.08, .92, .08, .92)
    local lit = fill(tab, 1, 1, 1, .15, 'HIGHLIGHT')
    lit:SetAllPoints()
    tab:SetScript('OnClick', tab_click)
    tab:SetScript('OnEnter', tab_enter)
    tab:SetScript('OnLeave', hide_tip)
    frame.tabs[i] = tab
    return tab
end

function ns.build_tabs(frame)
    frame.tabs = {}
end

-- a tab marked (the page or profession shown: a gold edge, as NyoTrades' dialogs have) or not
local function mark(tab, on)
    tab.marked = on and true or false
    if on then
        tab:SetBackdropBorderColor(1, .82, 0, 1)
    else
        tab:SetBackdropBorderColor(0, 0, 0, 1)
    end
end

-- The tabs drawn: none without the overview's functions; "Professions", then the professions with a
-- crafting list (Book.lua, ns.tab_professions: none without OpenTradeSkill and the rest)
function ns.draw_tabs(frame)
    local list = {}
    if ns.overview_ready() then
        list[1] = false
        for _, p in ipairs(ns.tab_professions()) do
            list[#list + 1] = p
        end
    end
    local open = ns.open_line()
    for i = 1, max(#list, #frame.tabs) do
        local tab = frame.tabs[i]
        if i <= #list then
            tab = tab or build_tab(frame, i)
            local p = list[i] or nil
            tab.profession = p
            tab.icon:SetTexture(p and (p.icon or dash.QUESTION_MARK) or OVERVIEW_ICON)
            mark(tab, p and frame.page == 'profession' and open == p.line or not p and frame.page == 'overview')
            tab:Show()
        elseif tab then
            tab.profession = nil
            tab:Hide()
        end
    end
end

-- In the player's click on Unlearn: our question (Dialog.lua), with the word the game demands typed where
-- it has one (UNLEARN_SKILL_CONFIRMATION, as its own dialog: UNLEARN_SKILL); only its confirming click
-- unlearns (C_SkillInfo.AbandonSkill), and closes the profession if it is the one open. Still learned
-- two seconds later: a notice says it did not work. Never in combat.
function ns.ask_unlearn(p)
    local abandon = type(C_SkillInfo) == 'table' and type(C_SkillInfo.AbandonSkill) == 'function' and C_SkillInfo.AbandonSkill
    if not abandon or ns.in_combat() or not p.line then
        return
    end
    local word = type(UNLEARN_SKILL_CONFIRMATION) == 'string' and UNLEARN_SKILL_CONFIRMATION ~= '' and UNLEARN_SKILL_CONFIRMATION or nil
    local line, name = p.line, p.name
    ns.confirm({
        title = L.UNLEARN_TITLE,
        sentence = format(L.UNLEARN_ASK, format('%s (%d/%d)', name, p.level, p.most)),
        word = word,
        yes = L.UNLEARN,
        no = L.CANCEL,
        on_yes = function()
            if ns.in_combat() then
                return false
            end
            pcall(abandon, line)
            -- (the profession unlearned is the one open: closed, as the game's own window does it
            -- (Camelot\Blizzard_ProfessionsFrame.lua, OnSkillAbandoned). The game may then hide its
            -- window, and ours goes with it; else ours shows the overview, nothing of the gone one)
            local close = ns.api('CloseTradeSkill')
            if close and ns.open_line() == line then
                pcall(close)
            end
            ns.redraw_soon()
            C_Timer.After(2, function()
                if ns.has_line(line) then
                    ns.notice(L.UNLEARN_FAILED_TITLE, format(L.UNLEARN_FAILED, name))
                end
            end)
        end,
    })
end
