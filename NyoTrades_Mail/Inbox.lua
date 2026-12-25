-- What lies in the mailbox, read from what the game lists: at most a hundred mails, more may wait behind
-- them. The list asks only for the mails' heads and the auction house's invoices, as the ledger does at
-- every change of the mailbox; a mail's text is asked for when the player chooses it (Detail.lua). More
-- mails are fetched by the game's own window, which stays shown while it is parked.
local _, ns = ...
local nt = ns.nt
local L = ns.L
local state = ns.state

local ipairs, tonumber, type, format, min, abs, floor = ipairs, tonumber, type, string.format, math.min, math.abs, math.floor

local DAY, MAIL_DAYS = 86400, 30
-- a mail of fewer days left is said to expire
local SOON = 3
-- The moment a mail was sent is worked out from the days it has left, and moves a little from one reading to
-- the next: under SAME seconds apart it is the same moment; two mails under NEAR apart are not told by it.
local SAME, NEAR = 180, 600
local SENTENCES, SLOTS = 2, 16

-- what a mail has attached, by its places (they stay as others are emptied): {[slot] = {id, name, n}}
local function attached(index, items)
    local holds = {}
    for slot = 1, items > 0 and SLOTS or 0 do
        local name, id, _, count = ns.ask('GetInboxItem', index, slot)
        if name or id or ns.ask('HasInboxItem', index, slot) then
            holds[slot] = {id = id, name = name, n = count}
        end
    end
    return holds
end

-- The mails, in the game's order: {index, sender (nil: not known), subject, money, cod (copper), days
-- (left), sent (worked out from them), items (how many attachments), holds (them: attached), read, gm, icon,
-- auction (what a mail of the auction house's is: nt.mail_kind; nil for others), can_reply (a player's mail,
-- not one's own: the game's word), list (the mails it was read with)}; total: how many there are in all, the
-- second value too.
function ns.read_mails()
    local mails = {}
    local shown, total = ns.ask('GetInboxNumItems')
    shown = tonumber(shown) or 0
    local now = nt.now()
    local own = ns.ask('UnitName', 'player')
    for i = 1, shown do
        local package, stationery, sender, subject, money, cod, days, items, read, _, _, reply, gm = ns.ask('GetInboxHeaderInfo', i)
        days = tonumber(days) or 0
        local ok, auction = pcall(nt.mail_kind, i)
        auction = ok and auction or nil
        items = tonumber(items) or 0
        mails[i] = {list = mails, index = i, sender = type(sender) == 'string' and sender or nil, subject = type(subject) == 'string' and subject or '',
            money = tonumber(money) or 0, cod = tonumber(cod) or 0, days = days, sent = now - (MAIL_DAYS - days) * DAY, items = items,
            holds = attached(i, items), read =read and true or false, gm = gm and true or false, icon = package and not gm and package or stationery, auction = auction,
            can_reply = type(sender) == 'string' and sender ~= own and reply and not gm and not auction and true or false}
    end
    mails.total = math.max(shown, tonumber(total) or 0)
    return mails, mails.total
end

-- the days left as they are said: "12 days", "5 h"
function ns.days_text(days)
    return nt.window_dash.span_text(days * DAY)
end

-- what a sale's mail brings: the price and the deposit back, less the auction house's cut
function ns.payout(auction)
    return auction.price + auction.deposit - auction.cut
end

-- The sums: {gold (in all mails), sales (of that from sales), cod (to pay for all), items (attachments),
-- days (of the mail that expires first; nil without one), soon (mails that hold something and expire
-- soon), pending (sales' gold still to come)}
function ns.sums(mails)
    local sums = {gold = 0, sales = 0, cod = 0, items = 0, days = nil, soon = 0, pending = 0}
    for _, mail in ipairs(mails) do
        sums.gold, sums.cod, sums.items = sums.gold + mail.money, sums.cod + mail.cod, sums.items + mail.items
        sums.days = min(sums.days or mail.days, mail.days)
        if mail.days < SOON and mail.money + mail.items > 0 then
            sums.soon = sums.soon + 1
        end
        if mail.auction and mail.auction.kind == 'sold' then
            sums.sales = sums.sales + mail.money
        elseif mail.auction and mail.auction.kind == 'pending' then
            sums.pending = sums.pending + ns.payout(mail.auction)
        end
    end
    return sums
end

-- The sentences under the sums, the most pressing first, two at most.
function ns.sentences(sums, waiting)
    local lines = {}
    local function say(line)
        if #lines < SENTENCES then
            lines[#lines + 1] = line
        end
    end
    if sums.soon > 0 then
        say(sums.soon == 1 and L.S_EXPIRE_ONE or format(L.S_EXPIRE, sums.soon))
    end
    local own = tonumber((ns.ask('GetMoney')))
    if own and sums.cod > own then
        say(format(L.S_COD, nt.money(sums.cod - own)))
    end
    if waiting > 0 then
        say(waiting == 1 and L.S_MORE_ONE or format(L.S_MORE, waiting))
    end
    if sums.pending > 0 then
        say(format(L.S_PENDING, nt.money(sums.pending)))
    end
    return lines
end

-- what an auction house's mail is, in words: "Sold: 6x Copper Ore"
local KINDS = {sold = 'K_SOLD', pending = 'K_PENDING', bought = 'K_BOUGHT', expired = 'K_EXPIRED', cancelled = 'K_CANCELLED', outbid = 'K_OUTBID'}
function ns.kind_text(auction)
    return L[KINDS[auction.kind]] .. ': ' .. ((auction.n or 1) > 1 and auction.n .. 'x ' or '') .. auction.name
end

-- A mail has no number of its own in the game, only its place in the list, which moves as others come and go.
-- So one read before is found again by what it is, what it holds (each attachment, at its place) and when it
-- was sent. Never guessed: where another could be meant as well, or could have been when it was read, the
-- answer is nil. Only while the whole list stands as it was does its place tell a mail from its like.

-- an attachment as before (a name the game had not loaded yet says nothing)
local function same_item(a, b)
    return a ~= nil and b ~= nil and a.id == b.id and a.n == b.n and (a.name == b.name or not (a.name and b.name))
end
local function same_auction(a, b)
    return a == b or a ~= nil and b ~= nil and a.kind == b.kind and a.name == b.name and a.n == b.n and a.price == b.price
end
-- whether another mail is, but for its time, what is left of a mail (part), or the mail as it was
local function fits(mail, other, part)
    if mail.sender ~= other.sender or mail.subject ~= other.subject or mail.gm ~= other.gm or mail.cod ~= other.cod
        or not (part or mail.money == other.money and mail.items == other.items and same_auction(mail.auction, other.auction))
        or other.money > mail.money or other.items > mail.items then
        return false
    end
    for slot = 1, SLOTS do
        if other.holds[slot] and not same_item(mail.holds[slot], other.holds[slot]) then
            return false
        end
    end
    return true
end
-- sent at the same moment, as far as it can be told; or so near that the two could be taken for each other
local function same_time(a, b)
    return a.days == b.days or abs(a.sent - b.sent) < SAME
end
local function near(a, b)
    return a.days == b.days or abs(a.sent - b.sent) < NEAR
end

-- whether another mail could be taken for a mail, or for what is left of it (part)
function ns.may_be(mail, other, part)
    return near(mail, other) and fits(mail, other, part)
end

-- Whether the list a mail was read in stands as it was, each mail at its place; the mail itself may hold less
-- by now (part).
local function unmoved(asked, now, part)
    local before = asked.list
    if #before ~= #now or before.total ~= now.total then
        return false
    end
    for i, mail in ipairs(before) do
        if not (fits(mail, now[i], part and mail == asked) and same_time(mail, now[i])) then
            return false
        end
    end
    return true
end

local function locate(mail, mails, part)
    if unmoved(mail, mails, part) then
        mails[mail.index].may_age = mail.may_age
        return mails[mail.index]
    end
    for _, other in ipairs(mail.list) do
        if other ~= mail and ns.may_be(mail, other, part) then
            return nil
        end
    end
    local found, close, only, any = nil, 0, nil, 0
    for _, other in ipairs(mails) do
        if fits(mail, other, part) then
            only, any = other, any + 1
            close = close + (near(mail, other) and 1 or 0)
            found = same_time(mail, other) and other or found
        end
    end
    if found and close == 1 then
        found.may_age = mail.may_age
        return found
    end
    -- (its time left made shorter by what was done here: ns.may_age. It is a read one then, and must not be
    -- another come up from those waiting)
    local waiting = mail.list.total > #mail.list
    if mail.may_age and any == 1 and only.read and only.sent < mail.sent
        and (not waiting or mail.list.total == mails.total and only.index == mail.index) then
        return only
    end
end

-- a mail read before in a list read now, as it was; nil where it is gone or cannot be told for certain
function ns.find_mail(mail, mails)
    return locate(mail, mails, false)
end
-- the same, also where some of what it held was taken since
function ns.find_rest(mail, mails)
    return locate(mail, mails, false) or locate(mail, mails, true)
end

-- Something is done to a mail after which the game may give it less time (its text asked for, something
-- taken): told by all the rest it is then taken as the same, once, but only where no other is like it.
function ns.may_age(mail)
    for _, other in ipairs(mail.list) do
        if other ~= mail and fits(mail, other, true) then
            return
        end
    end
    mail.may_age = true
end

-- The mailbox read anew: the mail chosen stays chosen, also when part of what it held was taken; gone, or not
-- to be told for certain any more, none is.
function ns.refresh_mails()
    local chosen = state.chosen
    state.mails, state.total = ns.read_mails()
    state.chosen = chosen and ns.find_rest(chosen, state.mails) or nil
end

-- everything known of the mails forgotten, as the mailbox closes
function ns.forget()
    state.mails, state.total, state.chosen, state.first_row, state.result = {}, 0, nil, 0, nil
end
