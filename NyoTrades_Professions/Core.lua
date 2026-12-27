-- NyoTrades Professions: NyoTrades' own window in the place of the game's profession window, in the look
-- of NyoTrades' window, as NyoTrades stands in for the game's auction house window. An addon of its own,
-- loaded on demand by NyoTrades (House.lua) when the game loads its profession window or opens a
-- profession, or at a profession trainer; switched off, the game's window is as ever.
--
-- Its files, in their order (NyoTrades_Professions.toc):
--   Core.lua      NyoTrades' table taken (NyoTrades_Join, NyoTrades.lua), this addon's own state, its texts
--   Locales\      its texts; a sentence NyoTrades has already is taken from NyoTrades (nt.L)
--   Recipes\      what the game's data tables say of each recipe (generated, a file a game: Trainer.lua)
--   List.lua      what the open profession has: its name and skill, its recipes by the game's
--                 categories, their materials and how often they can be made; NyoTrades' profit of each;
--                 and which view of ours the game's window stands for (ns.own_view)
--   Groups.lua    the list as drawn: its groups that fold, the favourites, our filters and the search; or in
--                 its place the recipes not learned
--   Trainer.lua   what the profession trainers teach, read while the player is at one, and what it says of a
--                 recipe not learned: from which skill, whether now; with the tables above, its color and
--                 where it comes from
--   Book.lua      the player's professions as the game's overview page knows them, their spells, and what
--                 a click or a drag on one may do (open the profession, pick it up, link it)
--   Frame.lua     the window: the head (profession, skill bar, Classic), the list, the recipe with its
--                 making, the market's column; drawn anew once a burst of the game's events
--   Extras.lua    the list's stars, fold signs and filters, the empty list's reset, the chat links
--   Detail.lua    the recipe's description, tools, cooldown, "Track recipe", Stop, the bar's animation
--   Advice.lua    NyoTrades' judgement of the recipe chosen: its word, sentences and figures, and what
--                 each material costs
--   Market.lua    the market's column: the market of the recipe's product or of a material clicked, from
--                 NyoTrades' data (its words, its curves: nt.window_dash's new_curves, fill_curves)
--   Skill.lua     the cheapest way to raise the skill: which recipe from which skill on, what to learn for it
--   SkillPage.lua the page "Skill up" in the columns' place: the next step, its shopping, the way
--   Learn.lua     the page "Learn": the groups and cells of the recipes not learned, and which one is worth it
--   Earn.lua      what the learned recipes earn now: their groups, how many for a day, the suggestion
--   EarnPage.lua  the page "Earn" in the columns' place: the suggestion with its shopping, the list
--   Balance.lua   what the profession really brought in a period, by recipe, and what a skill point cost
--   BalancePage.lua the page "Balance" in the columns' place: the sums, the skill's cost, the recipes
--   Overview.lua  the window's other page, "Professions" (the game's overview page, ours), and the
--                 profession tabs at its right edge
--   Dialog.lua    our small dialogs over the window: a question to confirm (unlearning), a notice
--   Spells.lua    the one secure button, put over a spell icon of the overview while the mouse is on it, that
--                 casts the spell (fishing, a campfire): kept apart from our window, which stays unprotected
--   Park.lua      the game's window parked and ours shown, or the game's left alone: the player's choice
--                 (NyoTradesDB.blizzard_craft), and only for the player's own professions
--   Probe.lua     /nyo beruf, a tool for development: what the client has of the professions
-- What NyoTrades has, it is asked for through nt: its window's look in parts (nt.window_look) and
-- measures and colors (nt.window_dash), the recipes' profits (nt.crafts) and the judgement of one
-- (nt.craft_judge, nt.craft_notes, nt.chain_words), the bank's counts (nt.bank_count), the parking of a
-- game's window (nt.park_frame); for the market's column an item's prices, days and words (nt.price,
-- nt.series, nt.tsm, nt.item_parts, nt.item_text, nt.window_dash's watched_ware and curves). Its own state
-- is here, in ns.
local _, ns = ...

-- NyoTrades' table: what this addon uses of NyoTrades, by its names there
ns.nt = NyoTrades_Join()

-- The texts, by key: Locales/enUS.lua has every one, deDE.lua replaces those it has; a key no file has
-- shows as itself (as NyoTrades' own)
ns.L = setmetatable({}, {__index = function(_, key) return key end})

-- what changes while the window is used: the recipe chosen (its ID), the first row of the list shown,
-- the search's words, the amount to make; and the page the player chose in our window while the game's
-- is shown (page: 'profession' or 'overview', nil till chosen; List.lua, ns.own_view); our filters, not
-- saved (makeable, skill: true while on; slot: a slot's name; Groups.lua); the material whose market the
-- market's column shows (market_item, nil: the product) and the recipe it is of (market_recipe; Market.lua);
-- whether the list shows the recipes not learned (unlearned: true while so, never saved; Groups.lua), and
-- the slot chosen in the list not shown (other_slot, never saved); which part of the profession's page is
-- shown (rubric: 'craft', the three columns, 'skill', SkillPage.lua, 'learn', the columns with the recipes
-- not learned, Learn.lua, 'earn', EarnPage.lua, or 'balance', BalancePage.lua; never saved, 'craft' whenever the
-- window opens, but the page a click on NyoTrades' tracker asked for just before: open_on, {rubric, GetTime}), the recipe clicked on "Earn" (earn_pick, nil: its suggestion), the step clicked on
-- "Skill up" (skill_pick: {recipe, from}, nil: the first), the recipes the player took for its steps (skill_own,
-- by the profession's skill line, for the session: Skill.lua, ns.skill_take), and the period of "Balance" (balance_period: which of NyoTrades' three, 30 days at first; for the session)
ns.state = {rubric = 'craft', balance_period = 2, selected = nil, first_row = 0, search = '', amount = 1, page = nil, makeable = nil, skill = nil, slot = nil,
    market_item = nil, market_recipe = nil, unlearned = nil, other_slot = nil}

-- A function of the game's professions (C_TradeSkillUI), nil where this client has none of that name.
-- Every one beyond those NyoTrades' Crafts.lua already uses is asked for this way and called under pcall.
function ns.api(name)
    local api = C_TradeSkillUI
    local f = type(api) == 'table' and api[name]
    return type(f) == 'function' and f or nil
end

-- whether the game is in combat now (its lockdown: protected frames and calls refused)
function ns.in_combat()
    return InCombatLockdown ~= nil and InCombatLockdown() == true
end
