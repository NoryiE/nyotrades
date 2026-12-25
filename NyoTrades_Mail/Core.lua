-- NyoTrades Mail: NyoTrades' own window in the place of the game's mailbox, in the look of NyoTrades'
-- window. An addon of its own for both games (WoW Forever and Retail: their mailbox is the same), loaded on
-- demand by NyoTrades (House.lua) when a mailbox is first opened; switched off, the game's window is as ever.
--
-- Its files, in their order (NyoTrades_Mail.toc):
--   Core.lua      NyoTrades' table taken (NyoTrades_Join, NyoTrades.lua), this addon's own state, its texts
--   Locales\      its texts; one NyoTrades has already is taken from NyoTrades (nt.L)
--   Inbox.lua     what lies in the mailbox: a row a mail, their sums, the sentences, a mail found again
--   Take.lua      what the player's clicks do: a mail's gold or items taken, a mail returned or deleted, and
--                 the two runs over all mails ("Take gold", "Open all")
--   Frame.lua     the window: its head, the sums, the sentences, the list, the buttons under it
--   Detail.lua    the mail chosen: its text or its invoice, its items, its buttons
--   Send.lua      the form for writing a mail, in the chosen mail's place, and the sending
--   Dialog.lua    our small dialog over the window: a question, a notice
--   Park.lua      the game's window parked and ours shown, or the game's left alone: the player's choice
--                 (NyoTradesDB.blizzard_mail)
-- Of NyoTrades it uses, through nt: the window's look and measures (nt.window_look, nt.window_dash), what an
-- auction house's mail is and the ledger's reading of the mailbox (nt.mail_kind, nt.mail_read), the parking of a
-- game's window (nt.park_frame and what goes with it). Nothing is booked here.
--
-- Nothing is taken, returned, deleted, paid or sent but by the player's click. Saved are the window's place
-- and the choice of window alone (NyoTradesDB.mail_window, blizzard_mail); what the mails hold, their senders
-- among it, is in ns.state while the mailbox is open and forgotten as it closes, and so is a mail not sent.
local _, ns = ...

-- NyoTrades' table: what this addon uses of NyoTrades, by its names there
ns.nt = NyoTrades_Join()

-- The texts, by key: Locales/enUS.lua has every one, deDE.lua replaces those it has; a key no file has
-- shows as itself (as NyoTrades' own)
ns.L = setmetatable({}, {__index = function(_, key) return key end})

-- while the mailbox is open: the mails as last read (Inbox.lua), how many there are in all, the mail chosen
-- (one of them), the first row of the list shown, what the last run took (a sentence), whether the form for
-- writing is shown (Send.lua), whether the game's own "Open All" goes in its window (Park.lua)
ns.state = {mails = {}, total = 0, chosen = nil, first_row = 0, result = nil, compose = nil, game_run = nil}

-- A function of the game's, nil where this client has none of that name: a global one, or one of its tables
-- for mail (C_Mail) and for names being typed (C_AutoComplete).
function ns.api(name)
    local f = _G[name]
    if type(f) ~= 'function' then
        f = type(C_Mail) == 'table' and C_Mail[name] or type(C_AutoComplete) == 'table' and C_AutoComplete[name] or nil
    end
    return type(f) == 'function' and f or nil
end

-- What it gives back, nothing where it is not there or raises an error.
local function given(ok, ...)
    if ok then
        return ...
    end
end
function ns.ask(name, ...)
    local f = ns.api(name)
    if f then
        return given(pcall(f, ...))
    end
end

-- It called for what it does: whether it was there and raised no error.
function ns.act(name, ...)
    local f = ns.api(name)
    return f ~= nil and (pcall(f, ...))
end
