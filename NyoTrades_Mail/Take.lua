-- What the player's clicks do in the mailbox. A single action (a mail's gold, its items, an item of it, the
-- mail returned or deleted) is one call of the game's in that click; the mail is found again right before it,
-- for its place in the list may have moved (ns.find_mail). Where it cannot be told for certain, nothing is done
-- and that is said. Cash on delivery and deleting are asked first, about one mail, and done to that one alone.
-- Nothing is sent while the game still works on a command (C_Mail.IsCommandPending): it waits for it.
--
-- A run, one per click, goes over the mails one by one, no faster than the game's own "Open All"
-- (Blizzard_MailFrame, OpenAllMailMixin): PAUSE seconds between two mails, and as long again while the game
-- still works on the last. Mail of the game's staff and cash on delivery is left alone, as there; a mail the
-- game refuses is left and the run goes on. Two kinds: "gold" takes the gold alone and needs no room in the
-- bags; "all" takes gold and items, and ends when the bags are full. Either ends by the player's click, with
-- the window, or when the game has a question of its own first. (A third, "items": the items of one mail
-- that also holds gold, one after another; it ends when that mail cannot be told any more.)
--
-- An auction house's mail is emptied whole, never one attachment at a time, and not begun where the bags lack
-- the room: the ledger tells an auction come back by its units (Ledger.lua), and one half emptied would look like
-- another. The ledger reads the mailbox before each step.
local _, ns = ...
local nt = ns.nt
local L = ns.L
local state = ns.state

local ipairs, pcall, tonumber, type, max, format = ipairs, pcall, tonumber, type, math.max, string.format

-- (the game's own pause; how many of them a mail may stay as it was before it counts as refused)
local PAUSE, PATIENCE = .15, 10
-- how long after a single action the game's "failed" is taken as the answer to it (seconds)
local ANSWER = 3
local SLOTS = 16
-- how often a run takes the game's word that a mail was emptied where the list cannot show it
local DOUBTS = 3

-- the run: {kind, emptied, gold, asked (the mail asked for last: {mail, money, items, holding (as group),
-- partly (some of it is out)}), waits, failed, yes (the game said so of it), doubts, skip (the mails refused),
-- left (one was), stop (the player's click), only (kind "items": the mail as last found)}
local run
-- the single action waiting for the game to be done with another command
local queued
-- the single action sent, waiting for the game's answer: {items = true where it takes items, mail, key (what is
-- done to it)}
local single

-- Free places in the ordinary bags, which take any item: a reagent bag or another special one does not (the
-- game's own count of all bags does not say what it counts). nil where the client does not say.
local function free_slots()
    local count = type(C_Container) == 'table' and C_Container.GetContainerNumFreeSlots
    local all = 0
    for bag = 0, tonumber(NUM_BAG_SLOTS) or 4 do
        local ok, free, family = pcall(count, bag)
        free = ok and tonumber(free)
        if not free then
            return nil
        end
        all = all + (family == 0 and free or 0)
    end
    return all
end

-- whether the bags lack the room for a mail's items: full, or too full for an auction's mail as a whole
-- (a mail of gold alone needs none)
local function no_room(mail)
    local free = free_slots()
    return mail.items > 0 and free ~= nil and (free == 0 or mail.auction ~= nil and mail.items > free)
end

function ns.running()
    return run and run.kind or nil
end
-- whether anything goes on that a click would come in the way of: a run, an action waiting, the game's own run,
-- a mail being sent (Send.lua)
function ns.busy()
    return run ~= nil or queued ~= nil or state.game_run == true or ns.sending()
end

-- the mailbox read, the ledger first
local function read()
    pcall(nt.mail_read)
    return (ns.read_mails())
end

-- whether a run of a kind has anything to do with a mail
local function wanted(mail, kind)
    return not mail.gm and mail.cod == 0 and (mail.money > 0 or kind == 'all' and mail.items > 0)
end
function ns.run_wants(kind)
    for _, mail in ipairs(state.mails) do
        if wanted(mail, kind) then
            return true
        end
    end
    return false
end

-- What a mail holds in a list, with those that cannot be told from it (sent near it, holding the same or
-- less: what they hold together goes down as one of them is emptied); mostly it is the mail alone. One like it
-- that came at another time is no part of it. {money, items, holding (how many still hold what the run takes)}
local function group(mail, mails, kind)
    local all = {money = 0, items = 0, holding = 0}
    for _, other in ipairs(mails) do
        if ns.may_be(mail, other, true) then
            all.money, all.items = all.money + other.money, all.items + other.items
            all.holding = all.holding + (wanted(other, kind) and 1 or 0)
        end
    end
    return all
end

-- what the run did, in a line: what it took, and why it ended early
local REASONS = {stopped = 'R_STOPPED', bags = 'R_BAGS', asked = 'R_ASKED', broken = 'R_BROKEN', left = 'R_LEFT'}
local function result(was, reason)
    local line = L.R_NOTHING
    if was.emptied > 0 or was.gold > 0 then
        local n = max(1, was.emptied)
        if was.kind == 'gold' then
            line = n == 1 and format(L.R_GOLD_ONE, nt.money(was.gold)) or format(L.R_GOLD, n, nt.money(was.gold))
        elseif was.gold > 0 then
            line = n == 1 and format(L.R_EMPTIED_ONE, nt.money(was.gold)) or format(L.R_EMPTIED, n, nt.money(was.gold))
        else
            line = n == 1 and L.R_ITEMS_ONE or format(L.R_ITEMS, n)
        end
    end
    return line .. (reason and ' ' .. L[REASONS[reason]] or '')
end

local function finish(reason)
    local was = run
    run = nil
    ns.act('SetOpeningAll', false)
    if was.kind ~= 'items' then
        state.result = result(was, reason or was.left and 'left' or nil)
    elseif reason == 'changed' then
        ns.notice(L.FAILED, L.CHANGED)
    elseif reason == 'bags' or was.left then
        ns.notice(L.FAILED, (reason == 'bags' or free_slots() == 0) and L.FAILED_BAGS or L.FAILED_MAIL)
    end
    ns.draw_soon()
end

-- Whether the mail asked for last is done with: what it held is gone (counted), or the game refused it (left
-- alone from now on). Not yet: false.
local function answered(mails)
    local asked = run.asked
    if not asked then
        return true
    end
    local now = group(asked.mail, mails, run.kind)
    if now.money < asked.money or now.items < asked.items then
        run.gold, run.emptied = run.gold + max(0, asked.money - now.money), run.emptied + max(0, asked.holding - now.holding)
        if now.holding >= asked.holding and not run.failed then
            -- (emptied in parts: the rest waited for)
            asked.money, asked.items, asked.partly, run.waits = now.money, now.items, true, 0
            return false
        end
    elseif not run.failed and run.waits < PATIENCE then
        run.waits = run.waits + 1
        return false
    elseif not asked.partly then
        if run.yes and not run.failed and run.doubts < DOUBTS then
            -- (one just like it came as it went)
            run.doubts, run.gold, run.emptied = run.doubts + 1, run.gold + asked.mail.money, run.emptied + 1
        else
            run.skip[#run.skip + 1], run.left = asked.mail, true
        end
    end
    run.asked = nil
    return true
end

local function skipped(mail)
    for _, refused in ipairs(run.skip) do
        if ns.may_be(refused, mail) then
            return true
        end
    end
    return false
end

-- the next mail of the run, or nil
local function next_mail(mails)
    for _, mail in ipairs(mails) do
        if wanted(mail, run.kind) and not skipped(mail) then
            return mail
        end
    end
end

-- A mail's gold: an auction's mail without items emptied as a whole, as NyoTrades' own button on the game's
-- window does it (nothing of it is left standing then).
local function gold_call(mail)
    return mail.auction and mail.items == 0 and 'AutoLootMailItem' or 'TakeInboxMoney'
end

-- the last place of a mail that holds an item, as the game's own run goes from the last to the first
local function last_slot(mail)
    for slot = SLOTS, 1, -1 do
        if mail.holds[slot] then
            return slot
        end
    end
end

local step
local function later()
    local this = run
    if not this then
        return
    end
    C_Timer.After(PAUSE, function()
        if run ~= this then
            return
        end
        if ns.ask('IsCommandPending') then
            later()
        else
            step()
        end
    end)
end

-- what a step of a run asks of the game
local function ask_for(mail, name, slot)
    run.asked, run.waits, run.failed, run.yes = group(mail, mail.list, run.kind), 0, false, false
    run.asked.mail = mail
    ns.may_age(mail)
    local this = run
    local done = ns.act(name, mail.index, slot)
    -- (the game may have ended the run within that call: its own question)
    if run == this then
        this.failed = this.failed or not done
        later()
    end
end

-- A step of the run over one mail's items: the mail found again as what is left of it, else the run ends.
local function item_step(mails)
    local mail = ns.find_rest(run.only, mails)
    if not mail then
        finish('changed')
        return
    end
    local taken = mail.items < run.only.items
    if run.asked and not taken then
        if not run.failed and run.waits < PATIENCE then
            run.waits = run.waits + 1
            later()
        else
            run.left = true
            finish()
        end
        return
    end
    run.only = mail
    if mail.items == 0 then
        finish()
    elseif no_room(mail) then
        finish('bags')
    else
        ask_for(mail, 'TakeInboxItem', last_slot(mail))
    end
end

function step()
    local mails = read()
    if run.only then
        item_step(mails)
        return
    end
    if not answered(mails) then
        later()
        return
    end
    if run.stop then
        finish('stopped')
        return
    end
    local mail = next_mail(mails)
    if not mail then
        finish()
    elseif run.kind == 'gold' then
        ask_for(mail, gold_call(mail))
    elseif no_room(mail) then
        finish('bags')
    else
        ask_for(mail, 'AutoLootMailItem')
    end
end

local function start(kind, only)
    ns.dialog_close()
    run = {kind = kind, only = only, emptied = 0, gold = 0, waits = 0, doubts = 0, skip = {}}
    single, state.result = nil, nil
    ns.act('SetOpeningAll', true)
    if ns.ask('IsCommandPending') then
        later()
    else
        step()
    end
    ns.draw_soon()
end

-- "Take gold", "Open all": the run begun; the same button again ends it, once the mail asked for is done with
function ns.run_click(kind)
    if run then
        if run.kind == kind then
            run.stop = true
        end
    elseif not ns.busy() and ns.run_wants(kind) then
        start(kind)
    end
end

-- the window closed: what goes on over at once, nothing more said or asked
function ns.run_drop()
    if run then
        run = nil
        ns.act('SetOpeningAll', false)
    end
    single, queued = nil, nil
end

-- the game's answers (Frame.lua hears them; one to a mail being sent does not come here: ns.send_event)
function ns.take_event(event)
    if event == 'MAIL_FAILED' then
        if run then
            run.failed = true
        elseif single then
            local full = single.items and free_slots() == 0
            single = nil
            ns.notice(L.FAILED, full and L.FAILED_BAGS or L.FAILED_MAIL)
        end
    elseif event == 'MAIL_SUCCESS' then
        -- (forgotten a moment later, once the window shows what came of it: a second click till then is still
        -- the same one)
        local this = single
        if this then
            C_Timer.After(PAUSE, function()
                if single == this then
                    single = nil
                end
            end)
        end
        if run then
            run.yes = true
        end
    elseif event == 'SECURE_TRANSFER_CONFIRM_TAKE_MAIL_MONEY' then
        -- (the game asks whether to take a stranger's gold, in its own dialog)
        single = nil
        if run then
            finish('asked')
        end
    elseif event == 'MAIL_OPEN_ALL_CANCELED' and run then
        finish('broken')
    end
end

-- Something done to a mail (act, told the mail as it stands now): at once, or when the game is done with the
-- command before; not at all, and said so, where the mail is gone or cannot be told for certain. While
-- something else goes on nothing is done.
local function act_on(mail, act)
    if ns.busy() then
        return
    end
    ns.dialog_close()
    local this = {}
    queued = this
    local function try()
        if queued ~= this then
            return
        end
        if ns.ask('IsCommandPending') then
            C_Timer.After(PAUSE, try)
            return
        end
        queued = nil
        local now = ns.find_mail(mail, read())
        if now then
            act(now)
        else
            ns.notice(L.FAILED, L.CHANGED)
        end
        ns.draw_soon()
    end
    try()
    ns.draw_soon()
end

-- a question about a mail, and what is done to that very mail after a yes, whichever is chosen by then
local function ask_about(mail, question, act)
    question.on_yes = function()
        if ns.busy() then
            ns.notice(L.FAILED, L.FAILED_MAIL)
        else
            act_on(mail, act)
        end
    end
    ns.confirm(question)
end

local function perform(mail, key, items, name, slot)
    local this = {items = items, mail = mail, key = key}
    single = this
    local function forget()
        if single == this then
            if ns.ask('IsCommandPending') then
                C_Timer.After(ANSWER, forget)
            else
                single = nil
            end
        end
    end
    C_Timer.After(ANSWER, forget)
    if not ns.act(name, mail.index, slot) and single == this then
        single = nil
        ns.notice(L.FAILED, L.FAILED_MAIL)
    end
end

-- The mail chosen, where a click may do something (key) to it now: not the same again while the game has not
-- answered the first click.
local function chosen(key)
    local mail = state.chosen
    if ns.busy() or not mail or single and single.key == key and ns.find_mail(single.mail, mail.list) == mail then
        return nil
    end
    return mail
end

function ns.take_gold()
    local mail = chosen('gold')
    if mail and mail.money > 0 then
        ns.may_age(mail)
        act_on(mail, function(now)
            perform(now, 'gold', false, gold_call(now))
        end)
    end
end

-- The chosen mail's items: all, or the one at a place (slot). An auction's mail always as a whole; cash on
-- delivery after a question with its price.
function ns.take_items(slot)
    -- (an auction's mail and cash on delivery go as a whole, whichever item is clicked)
    local whole = state.chosen and (state.chosen.auction or state.chosen.cod > 0)
    local key = 'items' .. (not whole and slot or '')
    local mail = chosen(key)
    if not mail or mail.items == 0 then
        return
    end
    if no_room(mail) then
        ns.notice(L.FAILED, L.FAILED_BAGS)
        return
    end
    if mail.cod > 0 then
        local own = tonumber((ns.ask('GetMoney')))
        if own and own < mail.cod then
            ns.notice(L.FAILED, L.FAILED_GOLD)
            return
        end
        ask_about(mail, {title = L.COD, sentence = format(L.COD_ASK, nt.money(mail.cod)), yes = L.TAKE_COD}, function(now)
            perform(now, key, true, 'AutoLootMailItem')
        end)
        return
    end
    ns.may_age(mail)
    act_on(mail, function(now)
        if slot and not now.auction then
            perform(now, key, true, 'TakeInboxItem', slot)
        elseif now.auction or now.money == 0 then
            perform(now, key, true, 'AutoLootMailItem')
        else
            start('items', now)
        end
    end)
end

function ns.return_mail()
    local mail = chosen('away')
    if mail then
        act_on(mail, function(now)
            if ns.ask('InboxItemCanDelete', now.index) then
                ns.notice(L.FAILED, L.FAILED_MAIL)
            else
                perform(now, 'away', false, 'ReturnInboxItem')
            end
        end)
    end
end

-- deleted after a question
function ns.delete_mail()
    local mail = chosen('away')
    if not mail then
        return
    end
    ask_about(mail, {title = L.DELETE, sentence = mail.money + mail.items > 0 and L.DELETE_ASK_FULL or L.DELETE_ASK, yes = L.DELETE}, function(now)
        if ns.ask('InboxItemCanDelete', now.index) then
            perform(now, 'away', false, 'DeleteInboxItem')
        else
            ns.notice(L.FAILED, L.FAILED_MAIL)
        end
    end)
end
