-- NyoTrades' judgement of the recipe chosen, in the recipe's column under its materials, as NyoTrades'
-- side says an item's (its Window\Detail.lua): a word at the head's top right, a few sentences, then the
-- figures under headings. Built with the window (Frame.lua, build_recipe), drawn by its draw_recipe.
--   the word       Kein Preis, Material verkaufen, Für Fertigkeit, Lohnt sich nicht, Kaum Absatz, Lohnt
--                  sich: by NyoTrades' ns.craft_judge (Crafts.lua), which weighs one making against the
--                  materials held, sold today after the cut, and those missing, bought
--   the sentences  at most MOST_SENTENCES (counted as sentences, not as strings): the comparison first;
--                  then what follows from it (the profit, what crafting brings more than selling the
--                  materials, what a skill point costs, whether the product sells); then, where room is
--                  left, one note of NyoTrades' own for the recipe (a warning of ns.craft_notes, else the
--                  first sentence of its chain, ns.chain_words, else a chance of ns.craft_notes), none
--                  saying a figure said before, nor what the market's column says of the product while it
--                  shows it (Market.lua: its words handed to craft_notes, which leaves out what they say). A
--                  material's name is said once; after it, "the material".
--   the figures    "One making" (all its materials bought: what it brings, what they cost, the profit
--                  at the auction house and at a vendor), "With your stock" (the materials held counted,
--                  only where some are) and "Sales"; where the column has no room for all, rows go from the
--                  least important up (RANK below), never one sentence of several; where the sentences
--                  would end below the column's room, none of them nor of the figures is shown
-- All of it from NyoTrades' row of the recipe as List.lua's rows hold it (one working out of the
-- prices), with the counts this drawing reads, as the material lines beside it: never an older count.
-- The material lines' cost (what the making's units cost, "~" before a vendor's guess; "each" after the
-- name where it needs more than one) is from that row too: ns.material_cost.
local _, ns = ...
-- (WoW Forever's window alone: on another game this file leaves at once, should a client load it despite
-- its .toc line; Retail\Probe.lua counts such loads)
if not (ns.nt and ns.nt.game and ns.nt.game.id == 'forever') then
    ns.forever_loaded = (ns.forever_loaded or 0) + 1
    return
end
local nt = ns.nt
local L = ns.L

local type, ipairs, format, tostring, tonumber, floor, ceil, max, concat, sort = type, ipairs, format, tostring, tonumber, floor, ceil, max, table.concat, table.sort

local dash = nt.window_dash
local text = dash.text
local GREEN, ORANGE, RED, GRAY, HEADING = dash.GREEN, dash.ORANGE, dash.RED, dash.GRAY, dash.HEADING

local MOST_SENTENCES = 3
-- the word's width at the head's right, a figure line's height, the lines kept for them, the gaps
local WORD_WIDTH, FIGURE_HEIGHT, FIGURES, GAP = 120, 14, 13, 6
-- a letter's width and a line's height of the sentences guessed, where the game does not say how high
-- they stand yet (an estimate)
local LETTER_WIDTH, WORDS_LINE = 5.5, 13
-- The figures' importance, the first kept longest: the profit of a making sold at the auction house, what
-- it brings against the materials held sold, its profit with the pieces sold to a vendor, what it brings,
-- what all its materials cost bought, what sells a day, what the materials held bring sold, what the
-- missing ones cost to buy, the skill point's chance, how long a making takes to sell
local RANK = {profit = 1, vs_sell = 2, vendor = 3, brings = 4, cost = 5, sold = 6, held = 7, buy = 8, skill = 9, sells_in = 10}
-- the headings of the figures' groups (ns.advice_figures)
local HEAD = {'ADVICE_HEAD_MAKING', 'ADVICE_HEAD_STOCK', 'ADVICE_HEAD_SALES'}

local COLOR = {pays = GREEN, unsold = ORANGE, sell_mats = ORANGE, skill = ORANGE, loses = RED, noprice = GRAY}
local WORD = {pays = 'ADVICE_PAYS', unsold = 'ADVICE_UNSOLD', sell_mats = 'ADVICE_SELL_MATS', skill = 'ADVICE_SKILL', loses = 'ADVICE_LOSES',
    noprice = 'ADVICE_NOPRICE'}

local function money(copper)
    return nt.money(max(0, floor(copper + .5)))
end

local function name_of(id)
    return (nt.item_info and (nt.item_info(tostring(id)))) or format(nt.L.ADV_NAMELESS, tostring(id))
end

-- how many sentences a text has (an age's abbreviation after its figure ends none: "3 Min.", "2 Std.",
-- "3 T.")
function ns.sentences(said)
    said = said:gsub('(%d) Min%.', '%1 Min'):gsub('(%d) Std%.', '%1 Std'):gsub('(%d) T%.', '%1 T')
    local n = 0
    for _ in (said .. ' '):gmatch('[.!?]%s') do
        n = n + 1
    end
    return n
end

-- NyoTrades' row's material of an item
local function reagent_of(craft, id)
    for _, reagent in ipairs(craft and craft.reagents or {}) do
        if reagent[1] == id then
            return reagent
        end
    end
end

-- A material line's cost of the making's units ("~" before a vendor's guess; grey "no price" without
-- one) and what to put after its name ("each 1s 95c" where it needs more than one; "Vendor" in its place where
-- some or all of it is a vendor's at his known price); '' and '' without
-- NyoTrades' row
function ns.material_cost(craft, id, units)
    local reagent = craft and reagent_of(craft, id)
    if not reagent then
        return '', ''
    elseif not reagent.price then
        return GRAY .. nt.L.WATCH_NO_PRICE .. '|r', ''
    end
    local cost = reagent.cost or reagent.price * units
    if reagent.at_vendor then
        return money(cost), '  ' .. GRAY .. nt.L.W_VENDOR .. '|r'
    end
    return (reagent.vendor and '~' or '') .. money(cost), units > 1 and '  ' .. GRAY .. format(L.ADVICE_EACH, money(reagent.price)) .. '|r' or ''
end

-- whether making it may still raise the skill, by the open profession's own word (List.lua: the game's
-- canSkillUp and difficulty; 0 sure, 1 likely: a skill point is to be counted on)
local function skill_of(recipe)
    return recipe and recipe.skill and recipe.difficulty <= 1
end
-- the verdict of a judgement as it is said of that recipe here, and its word ("Earn": Earn.lua)
function ns.recipe_verdict(judge, recipe)
    return nt.craft_verdict(judge, skill_of(recipe))
end
function ns.verdict_word(kind)
    return L[WORD[kind]]
end

-- The judgement of a recipe chosen in words: its kind ('pays', 'unsold', 'sell_mats', 'skill', 'loses',
-- 'noprice'), and its sentences (a list). craft: NyoTrades' row (Crafts.lua), judge: ns.craft_judge's,
-- recipe: the open profession's (List.lua); told: what the market's column says of the product while it
-- shows it ({situation, notes}: Market.lua, ns.market_data), nil while it does not.
function ns.advice_words(craft, judge, recipe, told)
    local said = {}
    local function say(sentence)
        said[#said + 1] = sentence
    end
    if judge.outcome == 'noprice' then
        say(judge.unknown == 0 and L.ADVICE_S_NOPRICE_PRODUCT or format(L.ADVICE_S_NOPRICE_MATERIAL, name_of(judge.unknown)))
        return 'noprice', said
    end
    local brings, gap, held = money(judge.brings), judge.gap, judge.held
    -- (the kind by NyoTrades' one rule, which its start page and companion go by too: Crafts.lua)
    local kind = ns.recipe_verdict(judge, recipe)
    -- (the comparison: all to buy; one material held and nothing to buy, its count before its name, the
    -- verb by the count; several; some held, the rest to buy)
    if held == 0 then
        local cost = money(judge.buy_cost)
        if gap > 0 then
            say(format(L.ADVICE_S_BUY_PAYS, brings, cost, money(gap)))
        elseif gap < 0 and kind == 'loses' then
            say(format(L.ADVICE_S_BUY_LOSES, brings, cost, money(-gap)))
        else
            say(format(L.ADVICE_S_BUY, brings, cost))
        end
    elseif judge.held_id and judge.buy_cost == 0 then
        say(format(judge.held_units > 1 and L.ADVICE_S_HELD_ONE or L.ADVICE_S_HELD_SINGLE, brings, judge.held_units, name_of(judge.held_id), money(judge.held_value)))
    elseif judge.buy_cost > 0 then
        say(format(L.ADVICE_S_HELD_PART, brings, money(judge.held_value), money(judge.buy_cost)))
    else
        say(format(L.ADVICE_S_HELD_MANY, brings, money(judge.held_value)))
    end
    -- (what follows from it; at a gap of 0, that it brings nothing and costs nothing)
    if kind == 'pays' or kind == 'unsold' then
        if held > 0 then
            say(format(L.ADVICE_S_HELD_PAYS, money(gap)))
        end
        local sold = judge.sold
        say(kind == 'pays' and format(L.ADVICE_S_SELLS, nt.sold_text(sold)) or sold == nil and L.ADVICE_S_SALES_FEW
            or sold > 0 and format(L.ADVICE_S_SALES_LOW, nt.sold_text(sold)) or L.ADVICE_S_SALES_NONE)
    elseif kind == 'skill' then
        -- (a point sure: the loss over the points it gives; else the loss is the least a point costs)
        local word = nt.L['CRAFT_SKILL_' .. recipe.difficulty]
        local sure = recipe.difficulty == 0
        say(gap == 0 and format(L.ADVICE_S_SKILL_FREE, word) or format(sure and L.ADVICE_S_SKILL or L.ADVICE_S_SKILL_LEAST, word,
            money(sure and ceil(-gap / max(1, recipe.ups or 1)) or -gap)))
    elseif kind == 'sell_mats' then
        say(format(L.ADVICE_S_SELL_MATS, money(-gap)))
    elseif gap == 0 then
        say(L.ADVICE_S_EVEN)
    elseif held > 0 then
        say(format(L.ADVICE_S_LOSES, money(-gap)))
    end
    -- (one note of NyoTrades' own where room is left for all of its sentences: a warning first, then
    -- the chain's first sentence, then a chance; ns.craft_notes leaves out what is said already)
    local count = ns.sentences(concat(said, ' '))
    local situation = concat(said, ' ') .. (told and told.situation and ' ' .. told.situation or '')
    local notes = nt.craft_notes and nt.craft_notes(craft, {situation = situation, notes = told and told.notes}, name_of(craft.item)) or {}
    local chained = nt.chain_words and nt.chain_words(craft) or {}
    local picks = {}
    for _, n in ipairs(notes) do
        if n.rank == 1 then
            picks[#picks + 1] = n.text
        end
    end
    picks[#picks + 1] = chained[1]
    for _, n in ipairs(notes) do
        if n.rank == 2 then
            picks[#picks + 1] = n.text
        end
    end
    for _, pick in ipairs(picks) do
        if count + ns.sentences(pick) <= MOST_SENTENCES then
            say(pick)
            break
        end
    end
    return kind, said
end

-- The figures of a recipe chosen: {{rank, group (1 one making with all its materials bought, 2 the same
-- with the materials held counted, 3 sales), label, value}} in the order shown; a sum only where every
-- material is in it
function ns.advice_figures(craft, judge, recipe)
    local out = {}
    local function add(key, group, label, value)
        out[#out + 1] = {rank = RANK[key], group = group, label = label, value = value}
    end
    if judge.brings then
        add('brings', 1, nt.L.D_BRINGS, money(judge.brings))
    end
    -- (what all its materials cost bought, the sum both profits below are of: NyoTrades' row's; where that
    -- has none and nothing is held, what the judgement counted to buy)
    local all = craft.cost or judge.held == 0 and judge.buy_cost
    if all then
        add('cost', 1, nt.L.D_C_COST, money(all))
    end
    if craft.profit then
        add('profit', 1, L.ADVICE_F_PROFIT_AH, dash.signed(craft.profit))
    end
    -- (the same making with its pieces sold to a vendor: where he pays for them and every material has its
    -- price; what he pays by Skill.lua's vendor_pays, which has the item asked for where the game has not told
    -- of it yet: its coming draws this anew, Frame.lua)
    local pays = craft.cost and craft.item and (craft.yield or 0) > 0 and ns.vendor_pays and ns.vendor_pays(craft.item) or 0
    if pays > 0 then
        add('vendor', 1, L.ADVICE_F_PROFIT_VENDOR, dash.signed(floor(craft.yield * pays - craft.cost + .5)))
    end
    -- (the same making with the materials held counted, a group of its own and only where some are held: what
    -- those bring sold, what the missing ones cost, what the making brings against selling them; without any
    -- held it would be the profit again)
    if judge.held > 0 then
        if judge.held_value then
            add('held', 2, L.ADVICE_F_HELD, money(judge.held_value))
        end
        if judge.buy_cost and judge.buy_cost > 0 then
            add('buy', 2, L.ADVICE_F_BUY, money(judge.buy_cost))
        end
        if judge.gap then
            add('vs_sell', 2, L.ADVICE_F_VS_SELL, dash.signed(judge.gap))
        end
    end
    add('sold', 3, nt.L.COL_SOLD, judge.sold and nt.sold_text(judge.sold) or GRAY .. L.ADVICE_FEW_DATA .. '|r')
    -- (how long what one making gives is guessed to take to sell, as NyoTrades' side says it)
    if craft.sell and dash.sell_forecast and dash.forecast_text then
        local reading = nt.live and nt.live(craft.item_key)
        local _, seconds = dash.sell_forecast(craft.item_key, craft.item, craft.sell + 1, craft.yield, reading and reading.tiers)
        if seconds then
            add('sells_in', 3, nt.L.D_SELLS_IN, dash.forecast_text(seconds, 2 * 86400))
        end
    end
    if recipe and recipe.skill then
        add('skill', 3, nt.L.D_C_SKILL, ((dash.DIFFICULTY_COLOR or {})[recipe.difficulty] or '') .. nt.L['CRAFT_SKILL_' .. recipe.difficulty] .. '|r')
    end
    return out
end

-- the word, the sentences and the figure lines (Frame.lua, build_recipe); width: the column's
function ns.build_advice(side, width)
    side.verdict = text(side, 'GameFontNormal', 'RIGHT')
    side.verdict:SetWidth(WORD_WIDTH)
    side.verdict:SetPoint('TOPRIGHT', side, 'TOPRIGHT', -2, -4)
    side.words = text(side, 'GameFontHighlightSmall')
    side.words:SetWidth(width - 4)
    side.words:SetWordWrap(true)
    side.figures = {}
    for i = 1, FIGURES do
        side.figures[i] = {label = text(side, 'GameFontDisableSmall'), value = text(side, 'GameFontHighlightSmall', 'RIGHT')}
    end
    side.advice_width = width
end

-- how high the sentences stand: as the game says, else guessed by their letters (a coin's picture two,
-- colors none)
local function words_height(words, said, width)
    local height = tonumber((words:GetStringHeight()))
    if height and height > 0 then
        return height
    end
    local letters = #(said:gsub('|T.-|t', 'xx'):gsub('|c%x%x%x%x%x%x%x%x', ''):gsub('|r', ''))
    return ceil(letters / max(1, floor(width / LETTER_WIDTH))) * WORDS_LINE
end

-- Which figures fit in room lines: by rank, a row a line and one more where it opens its group; the first
-- that does not fit ends it (none of lower rank after it). {[index] = true}
function ns.advice_fit(figures, room)
    local order, keep, opened, used = {}, {}, {}, 0
    for i = 1, #figures do
        order[i] = i
    end
    sort(order, function(a, b) return figures[a].rank < figures[b].rank end)
    for _, i in ipairs(order) do
        local need = opened[figures[i].group] and 1 or 2
        if used + need > room or used + need > FIGURES then
            break
        end
        used, keep[i], opened[figures[i].group] = used + need, true, true
    end
    return keep
end

-- The judgement drawn for the recipe chosen (nil: none), from top (under the materials) down to bottom,
-- both from the column's top; count: the drawing's counter (List.lua, ns.counter), as the material
-- lines'. Nothing where NyoTrades has no row of it (an enchantment, a recipe not read yet). told: what the
-- market's column says of the product (advice_words). The sentences drawn are kept as side.said, for the
-- market's column to leave them out (Market.lua). spare (nil: none): the height the recipe's bar wants over
-- bottom; the figures of the lowest rank give way to it, the sentences do not. Returns whether it is left free.
function ns.draw_advice(side, recipe, top, bottom, count, told, spare)
    local craft = recipe and ns.craft_row(recipe.id)
    local judge = craft and nt.craft_judge and nt.craft_judge(craft, count)
    local kind, said, figures
    if judge then
        kind, said = ns.advice_words(craft, judge, recipe, told)
        figures = ns.advice_figures(craft, judge, recipe)
    end
    side.verdict:SetText(kind and COLOR[kind] .. L[WORD[kind]] .. '|r' or '')
    side.verdict:SetShown(kind ~= nil)
    side.title:SetPoint('RIGHT', side, 'RIGHT', kind and -(WORD_WIDTH + 6) or 0, 0)
    local words = concat(said or {}, ' ')
    side.words:SetText(words)
    side.words:ClearAllPoints()
    side.words:SetPoint('TOPLEFT', side, 'TOPLEFT', 2, -top)
    local height = words ~= '' and words_height(side.words, words, side.advice_width - 4) or 0
    local y = top + (height > 0 and height + GAP or 0)
    local free = spare ~= nil and top + height <= bottom - spare
    bottom = free and bottom - spare or bottom
    -- (no room for them under a long source and many materials: not shown, nor the figures under them)
    if top + height > bottom then
        words = ''
        side.words:SetText(words)
    end
    side.said = words
    side.words:SetShown(words ~= '')
    figures = figures or {}
    local keep = ns.advice_fit(figures, floor((bottom - y) / FIGURE_HEIGHT))
    local at, group = 0, nil
    local function line(label, value)
        at = at + 1
        local pair = side.figures[at]
        pair.label:SetText(label)
        pair.value:SetText(value)
        pair.label:ClearAllPoints()
        pair.label:SetPoint('TOPLEFT', side, 'TOPLEFT', 2, -(y + (at - 1) * FIGURE_HEIGHT))
        pair.value:ClearAllPoints()
        pair.value:SetPoint('TOPRIGHT', side, 'TOPRIGHT', -2, -(y + (at - 1) * FIGURE_HEIGHT))
        pair.label:Show()
        pair.value:Show()
    end
    for i, figure in ipairs(figures) do
        if keep[i] then
            if figure.group ~= group then
                group = figure.group
                line(HEADING .. L[HEAD[group]] .. '|r', '')
            end
            line(figure.label, figure.value)
        end
    end
    for i = at + 1, FIGURES do
        side.figures[i].label:Hide()
        side.figures[i].value:Hide()
    end
    return free
end
