-- The ledger: what was bought and what sold, and what that made. No window here (Window\ResultsTab.lua's Results
-- tab shows it).
--
-- A purchase is written down when NyoTrades makes it (Search.lua): the item, how many, and what was
-- paid. What is bought with the game's own window is not seen.
-- A sale is read from the mailbox, as Trade Prince does (core/ledger.lua; MIT licence): the auction
-- house's mail of a sale has an invoice that says the item's name, how many, what the buyer paid and
-- what the house kept. The deposit it gives back is left out (it was the player's before). A mail
-- stays in the box and is read at every look: one is written down once, told by its item, units,
-- gold and the moment it was sent (worked out from the days it has left, so SAME seconds apart count
-- as the same; two like mails in one box are two sales).
-- A sale has only the item's name, so the ledger goes by names: a purchase is kept with the name the
-- game gives its item. (Two items of one name are one to the ledger: the mail does not tell them apart.)
-- Kept account-wide in NyoTradesDB.ledger, a line an entry ("b" bought, "s" sold or "x" come back unsold;
-- the time; the item's ID, 0 for a sale; the units; the gold in copper; the name), for KEEP_DAYS and MOST
-- entries at most. A line carries the auction house it was written at on its kind, after an "@"
-- ("kind@house;time;id;units;gold;name": the house's key as the journal writes it, Prices.lua's
-- ns.house_key, "?" while not known); lines written before that have none ("kind;time;..."). The
-- character after the kind tells the two apart, whatever the name holds. The house is kept, not used yet.
-- A purchase of a deal also writes down what the deal said ("p": the units, and in the gold's place the
-- price for one it said to list them at); so does a snipe hit's, with the price it was judged to resell
-- at (Window\DealsTab.lua). What came of it is told from the sales after it (ns.ledger_record):
-- the deals' own account of how right they were.
-- An auction that runs out or is cancelled loses its deposit (seen by Trade Prince on Forever: such a
-- mail brings no money). Its mail says the item and how many, not the deposit. Every posting NyoTrades
-- sees made (through its Sell tab or the game's own window: Sell.lua, the game's answer that the auction
-- was made) is kept by itself in NyoTradesDB.postings, a line an auction "time;character;auction ID;
-- units;hours;deposit (copper, all its units; 0: the game did not say);units come back;ended (when the
-- game said it was taken down or ran out; 0: not said);name" (the character as the journal writes it),
-- for POST_KEEP_DAYS and POST_MOST lines at most. The companion never reads them. A mail of units come
-- back is laid on the posting it is of (lay_on: by when it ended, else by its time and hours, else the
-- newest still out; by units), and written down with its units times that posting's deposit for one;
-- where none fits, or it has no deposit, times the deposit of the item's last post (NyoTradesDB.deposits,
-- by name, as before). A posting NyoTrades did not see has none, and is not counted.
--
-- What an item made: what its sales brought, less what the units sold cost on the purchases they came
-- from, the oldest first (the book: one rule for every figure of profit), less the deposits it lost.
-- Units sold that were never bought (farmed, crafted) cost nothing.
-- What the player made (Made.lua, NyoTradesDB.made) is a lot too, a "made" lot of its product: its
-- making took its materials from their oldest lots then unsold and unused (bought, or made before:
-- chains of any depth), and it cost what those units cost. Materials no lot had (gathered, bought before
-- the ledger began, sent by another character) have no known cost: such a lot says for how many of its
-- materials' units the cost is known. A material's cost goes on to the product and is counted there,
-- once, when the product sells: a lot used up so sold nothing and made no profit of its own.
local _, ns = ...

local ipairs, pairs, sort, type, tonumber, tostring, floor, min, max, abs, format, strmatch, gsub, tremove, select = ipairs, pairs, sort, type,
    tonumber, tostring, floor, min, max, abs, format, strmatch, gsub, tremove, select
local next = next

local KEEP_DAYS, MOST, SAME, MAIL_DAYS, DAY = 90, 3000, 180, 30, 86400
-- the postings kept (days, lines), and how far a mail's time may lie from when its posting ended (seconds)
local POST_KEEP_DAYS, POST_MOST, FIT = 90, 1000, 900
local CUT = ns.game.cut -- percent the auction house keeps of a sale (Game.lua)
local WHOLE = 1e-9 -- a share of a lot's cost known this close to all of it is all of it (a float's rest)

local frame
local version = 0 -- moves with every entry: what was worked out is worked out again
local post_version = 0 -- moves with every change of the postings

local function redraw()
    if ns.watch_refresh then
        ns.watch_refresh()
    end
end

local function entries()
    if type(NyoTradesDB) ~= 'table' then
        return {}
    end
    if type(NyoTradesDB.ledger) ~= 'table' then
        NyoTradesDB.ledger = {}
    end
    return NyoTradesDB.ledger
end

-- a line as its parts: kind, time, id, units, gold, name, house (as written, "?" not known; nil: a line
-- of before the houses)
local function parse(line)
    local text, house = type(line) == 'string' and line or '', nil
    local kind, t, id, n, money, name = strmatch(text, '^([bsxp]);(%d+);(%d+);(%d+);(%d+);(.+)$')
    if not kind then
        kind, house, t, id, n, money, name = strmatch(text, '^([bsxp])@([^;]*);(%d+);(%d+);(%d+);(%d+);(.+)$')
    end
    if kind then
        return kind, tonumber(t), tonumber(id), tonumber(n), tonumber(money), name, house
    end
end

-- a line of these parts: without a house (nil) as before the houses, else with it
local function line_of(kind, t, id, n, money, name, house)
    if house == nil then
        return format('%s;%d;%d;%d;%d;%s', kind, t, id, n, money, name)
    end
    return format('%s@%s;%d;%d;%d;%d;%s', kind, house, t, id, n, money, name)
end

-- the key of the auction house the character is at, as the journal writes it ("?": not known yet)
local function house_now()
    local key = ns.house_key and ns.house_key()
    return type(key) == 'string' and key ~= '' and (gsub(key, '[;\r\n]', ',')) or '?'
end

local function write(kind, t, id, n, money, name)
    local list = entries()
    list[#list + 1] = line_of(kind, t, id or 0, n, money, name, house_now())
    version = version + 1
    -- (news for the companion until the next reload: Reload.lua)
    if ns.record_added then
        ns.record_added()
    end
end

local function item_name(id)
    local get = C_Item and C_Item.GetItemInfo or GetItemInfo
    local name = get and get('item:' .. id)
    return type(name) == 'string' and name ~= '' and name or nil
end

-- old entries let go, at login
local function prune()
    local list, oldest = entries(), ns.now() - KEEP_DAYS * DAY
    local kept = {}
    for _, line in ipairs(list) do
        local kind, t = parse(line)
        if kind and t >= oldest then
            kept[#kept + 1] = line
        end
    end
    for _ = 1, #kept - MOST do
        tremove(kept, 1)
    end
    NyoTradesDB.ledger = kept
    version = version + 1
end

-- A purchase made just now: n of an item for total (copper), by the name the game gives it.
function ns.ledger_bought(id, n, total, name)
    if type(NyoTradesDB) == 'table' and type(name) == 'string' and name ~= '' and n > 0 and total > 0 then
        -- (an item the game had not loaded has no name yet: kept as "#" and its ID, named when it is read)
        if name == tostring(id) then
            name = item_name(id) or '#' .. id
        end
        write('b', ns.now(), id, n, floor(total), name)
    end
end

-- What one of an item cost at the mean over its purchases of the last PAID_DAYS days, or nil when none
-- was bought (by NyoTrades) in them. For the Sell tab: a price under it sells at a loss.
local PAID_DAYS = 14
local paid_of, paid_version = {}, nil -- [id] = the price, false for none; of this version of the ledger
function ns.ledger_paid(id)
    if paid_version ~= version then
        paid_of, paid_version = {}, version
    end
    if paid_of[id] ~= nil then
        return paid_of[id] or nil
    end
    local since, units, spent = ns.now() - PAID_DAYS * DAY, 0, 0
    for _, line in ipairs(entries()) do
        local kind, t, item, n, money = parse(line)
        if kind == 'b' and item == id and t >= since then
            units, spent = units + n, spent + money
        end
    end
    paid_of[id] = units > 0 and spent / units or false
    return paid_of[id] or nil
end

function ns.ledger_version()
    return version
end

-- What the book rests on changed outside the ledger (a making written down: Made.lua): everything
-- worked out of it is worked out again.
function ns.ledger_touch()
    version = version + 1
end

-- The ledger's lines as they are kept, and a line as its parts (kind, time, id, units, gold, name, house), for
-- Results.lua, which follows every purchase. Read only: nothing is written through them.
function ns.ledger_lines()
    return entries()
end
ns.ledger_parse = parse

-- Sales matched to lots of an item, the oldest lot first: every sale of the names, from SAME seconds
-- before the first lot on, in the ledger's order, fills the lots in their order, each as far as it has
-- units left. list: the lines to look through (an item's own, ledger order); lots: {{at, left}} in their
-- order (left goes down as units are matched); took(lot, units, each, time, gold) is told of every share
-- (each: copper for one, after the cut; time: the sale's; gold: the share's whole copper, the shares of a
-- sale adding up to its gold exactly); rest(units, gold, time), where given, of what of a sale no lot
-- took (the player's own goods). The deals' record (ns.ledger_record), the table by item
-- (ns.ledger_rows) and Results.lua's purchases all go by it.
-- (a sale is told only by its name and comes in the ledger's order, which is the order the mails were
-- read: a sale can fill a lot bought after it when the lots before are full. Results.lua marks that.)
-- (one sale onto the lots: first, the time of the first lot; start: the first lot that may have units
-- left, those before it have none)
local function sale_onto(lots, first, t, n, money, took, rest, start)
    local each, units, done = money / n, n, 0
    if first and t >= first - SAME then
        for i = start or 1, #lots do
            local lot = lots[i]
            if units == 0 then
                break
            end
            local take = min(units, lot.left)
            lot.left, units = lot.left - take, units - take
            if take > 0 then
                took(lot, take, each, t, floor(money * (done + take) / n) - floor(money * done / n))
                done = done + take
            end
        end
    end
    if units > 0 and rest then
        rest(units, money - floor(money * done / n), t)
    end
end
local function match(list, lots, names, took, rest)
    local first = lots[1] and lots[1].at
    for _, line in ipairs(list) do
        local kind, t, _, n, money, name = parse(line)
        if kind == 's' and names[name] then
            sale_onto(lots, first, t, n, money, took, rest)
        end
    end
end
ns.ledger_match = match

-- what of a lot had sold or gone into a making by a time
local function sold_by(lot, at)
    local n = 0
    for _, share in ipairs(lot.shares) do
        if share.at <= at then
            n = n + share.n
        end
    end
    for _, use in ipairs(lot.uses or {}) do
        if use.at <= at then
            n = n + use.n
        end
    end
    return n
end

-- a lot put into a list of lots in time order: after those of its time or before (looked for from the
-- end: the makings come in by their time, so mostly it is the last); its place
local function insert_by_time(list, lot)
    local at = #list + 1
    while at > 1 and list[at - 1].at > lot.at do
        at = at - 1
    end
    table.insert(list, at, lot)
    return at
end

-- the first lot of a list that may have units left (those before it have none; left only goes down):
-- open[list] remembers it, so that a list is walked through once, not once per sale or making
local function first_open(open, list)
    local i = open[list] or 1
    while list[i] and list[i].left == 0 do
        i = i + 1
    end
    open[list] = i
    return i
end

-- what the cost of so many of a lot's units is, in whole copper (the lot's units taken so far counted:
-- the parts add up to what it cost), and the lot told they are taken
local function take_cost(lot, take)
    local cost = floor(lot.total * (lot.taken + take) / lot.units) - floor(lot.total * lot.taken / lot.units)
    lot.taken = lot.taken + take
    return cost
end

-- The ledger as a book, worked out once per change of it: every line read once and put with its item
-- (by name: a sale has no more), and per item its purchases as lots, its sales matched to them (match),
-- what no lot took the player's own goods, and every lost deposit laid on the oldest lot of the item
-- still unsold when its mail came (else on the own goods). Everything in whole copper: a lot's cost of
-- the units it sold is its price split by units, so that the shares add up to what was paid.
-- The makings (Made.lua) come in by their time: before one is made, the sales of its materials up to
-- its moment are matched (in the ledger's order, up to the first one after it), and it takes its
-- materials from their oldest lots of that moment with units left; its product's lot is put among the
-- item's lots by its time, and the item's sales (all matched after the makings that come before them)
-- fill it as any other lot. Without makings every sale is matched as before.
-- {items = {[name] = {name, id, lines, at (their places in the ledger), lots (bought and made, in time
-- order), own {{at, n, gold}}, lost {{at, money}} (deposits on no lot), buys, sells {{at, n, money}},
-- deposits {{at, n, money}}}}, lots (the purchases, in the ledger's order: {id, name, at, units, total,
-- left, shares {{at, n, gold, cost}}, lost {{at, money}}, uses {{at, n, cost, into (the made lot)}}, whole
-- (1: its cost is known)}), made (the made lots, oldest first: the same, and making (Made.lua's), who,
-- inputs {{lot, n, cost}} (what it took of which lot), missing {{id, n, price}} (units of a material no
-- lot had; price: of one at the making, nil: not known), need (the materials' units), known (of them, the
-- units whose cost is known; a lot made in part of such counts as far as its own cost is known), whole
-- (known of need), bare (true: whole < 1), worth (what the units of unknown cost would have brought sold
-- as they were, after the cut, at their usual price at the making, along the chain; nil: a price not
-- known)), promises {[item ID] = {{at, n, sell}}}, names {[item ID] = {[name] = true}}}
local book_kept, book_key
local function book()
    local list = entries()
    local makings = ns.made_list and ns.made_list() or {}
    local key = version .. ':' .. #list .. ':' .. #makings
    if book_key == key then
        return book_kept
    end
    local items, lots, promises, names = {}, {}, {}, {}
    for i, line in ipairs(list) do
        local kind, t, id, n, money, name, house = parse(line)
        if kind == 'b' and name == '#' .. id then
            -- (a purchase written down without its name: named now, if the game knows it by now; the
            -- line keeps its form and its house)
            local real = item_name(id)
            if real then
                name = real
                list[i] = line_of(kind, t, id, n, money, name, house)
                line = list[i]
            end
        end
        if kind == 'p' then
            promises[id] = promises[id] or {}
            promises[id][#promises[id] + 1] = {at = t, n = n, sell = money}
        elseif kind then
            local item = items[name]
            if not item then
                item = {name = name, lines = {}, at = {}, lots = {}, own = {}, lost = {}, buys = {}, sells = {}, deposits = {}}
                items[name] = item
            end
            item.lines[#item.lines + 1], item.at[#item.at + 1] = line, i
            if kind == 'b' then
                item.id = id > 0 and id or item.id
                local lot = {id = id, name = name, at = t, units = n, total = money, left = n, taken = 0, shares = {}, lost = {}, uses = {}, whole = 1}
                item.lots[#item.lots + 1], lots[#lots + 1] = lot, lot
                item.buys[#item.buys + 1] = {at = t, n = n, money = money}
                names[id] = names[id] or {}
                names[id][name] = true
            elseif kind == 's' then
                item.sells[#item.sells + 1] = {at = t, n = n, money = money}
            else
                item.deposits[#item.deposits + 1] = {at = t, n = n, money = money}
            end
        end
    end
    -- (an item's sales matched in the ledger's order, up to the first after a time; nil: all)
    local cursor, rests, open = {}, {}, {}
    local function took(lot, take, _, t, gold)
        lot.shares[#lot.shares + 1] = {at = t, n = take, gold = gold, cost = take_cost(lot, take)}
    end
    local function sell(item, upto)
        local i = cursor[item] or 1
        rests[item] = rests[item] or function(units, gold, t)
            item.own[#item.own + 1] = {at = t, n = units, gold = gold}
        end
        while item.lines[i] do
            local kind, t, _, n, money = parse(item.lines[i])
            if upto and t > upto then
                break
            end
            if kind == 's' then
                sale_onto(item.lots, item.lots[1] and item.lots[1].at, t, n, money, took, rests[item], first_open(open, item.lots))
            end
            i = i + 1
        end
        cursor[item] = i
    end
    -- (the lots by item ID in time order, the names they go by, and the makings by their time)
    local by_id, id_names, made = {}, {}, {}
    local function named(id, name)
        id_names[id] = id_names[id] or {}
        for _, known in ipairs(id_names[id]) do
            if known == name then
                return
            end
        end
        id_names[id][#id_names[id] + 1] = name
    end
    for _, lot in ipairs(lots) do
        by_id[lot.id] = by_id[lot.id] or {}
        by_id[lot.id][#by_id[lot.id] + 1] = lot
        named(lot.id, lot.name)
    end
    for _, making in ipairs(makings) do
        -- (a product the game had no name for when it was made: by the name the game has now, else by one
        -- its purchases went by, so that its sales are told as its own)
        local name = making.name ~= '' and making.name or item_name(making.item) or id_names[making.item] and id_names[making.item][1] or '#' .. making.item
        local lot = {id = making.item, name = name, at = making.at, units = making.units, total = 0, left = making.units, taken = 0, shares = {}, lost = {},
            uses = {}, making = making, who = making.who, inputs = {}, missing = {}, need = 0, known = 0, worth = 0}
        for _, reagent in ipairs(making.reagents) do
            local from_lots = by_id[reagent.id] or {}
            for _, from_name in ipairs(id_names[reagent.id] or {}) do
                sell(items[from_name], making.at)
            end
            local units = reagent.n
            lot.need = lot.need + units
            for i = first_open(open, from_lots), #from_lots do
                local from = from_lots[i]
                if units == 0 or from.at > making.at then
                    break
                end
                local take = min(units, from.left)
                if take > 0 then
                    local cost = take_cost(from, take)
                    from.left, units = from.left - take, units - take
                    from.uses[#from.uses + 1] = {at = making.at, n = take, cost = cost, into = lot}
                    lot.inputs[#lot.inputs + 1] = {lot = from, n = take, cost = cost}
                    lot.total, lot.known = lot.total + cost, lot.known + take * from.whole
                    if from.whole < 1 then
                        lot.worth = lot.worth and from.worth and lot.worth + floor(from.worth * take / from.units) or nil
                    end
                end
            end
            if units > 0 then
                lot.missing[#lot.missing + 1] = {id = reagent.id, n = units, price = reagent.price}
                lot.worth = lot.worth and reagent.price and lot.worth + units * floor(reagent.price * (100 - CUT) / 100) or nil
            end
        end
        lot.whole = lot.need > 0 and lot.known / lot.need or 1
        if lot.whole > 1 - WHOLE then
            lot.whole = 1
        end
        lot.bare = lot.whole < 1
        local item = items[name]
        if not item then
            item = {name = name, lines = {}, at = {}, lots = {}, own = {}, lost = {}, buys = {}, sells = {}, deposits = {}}
            items[name] = item
        end
        item.id = item.id or making.item
        -- (put in by its time; before the first lot with units left, it is the first now)
        local at = insert_by_time(item.lots, lot)
        if open[item.lots] and at <= open[item.lots] then
            open[item.lots] = at
        end
        by_id[lot.id] = by_id[lot.id] or {}
        at = insert_by_time(by_id[lot.id], lot)
        if open[by_id[lot.id]] and at <= open[by_id[lot.id]] then
            open[by_id[lot.id]] = at
        end
        named(lot.id, name)
        names[lot.id] = names[lot.id] or {}
        names[lot.id][name] = true
        made[#made + 1] = lot
    end
    for _, item in pairs(items) do
        sell(item)
        for _, x in ipairs(item.deposits) do
            local onto = item.lost
            for _, lot in ipairs(item.lots) do
                if lot.at <= x.at + SAME and sold_by(lot, x.at) < lot.units then
                    onto = lot.lost
                    break
                end
            end
            onto[#onto + 1] = {at = x.at, money = x.money}
        end
    end
    book_kept, book_key = {items = items, lots = lots, made = made, promises = promises, names = names}, key
    return book_kept
end
ns.ledger_book = book

-- Units of an item were bought as a deal that said to list them at sell (copper for one), or as a snipe
-- hit judged to resell at sell.
function ns.ledger_promised(id, n, sell)
    if type(NyoTradesDB) == 'table' and type(id) == 'number' and type(n) == 'number' and n > 0 and type(sell) == 'number' and sell >= 1 then
        write('p', ns.now(), id, n, floor(sell), item_name(id) or '#' .. id)
    end
end

-- What came of the deals bought of an item: the sales of it since (by its names, the oldest deal's units
-- first) against what the deals said. {sold (units of deals that sold), promised and got (copper for one,
-- after the cut: what the deals said and what the sales brought; nil when none sold), stale (units not
-- sold STALE_DAYS after they were bought), waiting (units bought later than that, not sold yet), factor
-- (0 to 1: the share of what was said that came, counting stale units as nothing; 1 until MIN_JUDGED
-- units are sold or stale), promised_sum and got_sum (of all units sold)}; nil when no deal of it was
-- bought. Units of the item that were farmed or bought otherwise sell under the same name and count as
-- the deals': the mail does not tell them apart. (A snipe hit's promise counts the same: Window\DealsTab.lua.)
-- Units still unsold FORGOT_DAYS after their purchase count no longer, neither stale nor waiting (kept,
-- used or sold elsewhere: nothing says; an estimate), so that what the player keeps does not mark an item
-- down for good; what of them sold still counts.
local STALE_DAYS, MIN_JUDGED, FORGOT_DAYS = 3, 3, 14
local record_of, record_version, record_hour = {}, nil, nil
function ns.ledger_record(id)
    local hour = floor(ns.now() / 3600)
    if record_version ~= version or record_hour ~= hour then
        record_of, record_version, record_hour = {}, version, hour
    end
    if record_of[id] ~= nil then
        return record_of[id] or nil
    end
    -- (from the book: the deal's promises, and the lines of the item's names in the ledger's order)
    local b, names, lots = book(), {}, {}
    for _, promise in ipairs(b.promises[id] or {}) do
        lots[#lots + 1] = {at = promise.at, left = promise.n, net = floor(promise.sell * (100 - CUT) / 100)}
    end
    if not lots[1] then
        record_of[id] = false
        return
    end
    for name in pairs(b.names[id] or {}) do
        names[name] = true
    end
    local real = item_name(id)
    if real then
        names[real] = true
    end
    local placed = {}
    for name in pairs(names) do
        local item = b.items[name]
        for i, line in ipairs(item and item.lines or {}) do
            placed[#placed + 1] = {item.at[i], line}
        end
    end
    sort(placed, function(x, y)
        return x[1] < y[1]
    end)
    local list = {}
    for i, entry in ipairs(placed) do
        list[i] = entry[2]
    end
    local sold, promised, got = 0, 0, 0
    match(list, lots, names, function(lot, take, each)
        sold, promised, got = sold + take, promised + take * lot.net, got + take * each
    end)
    local stale, waiting, old, forgot = 0, 0, ns.now() - STALE_DAYS * DAY, ns.now() - FORGOT_DAYS * DAY
    for _, lot in ipairs(lots) do
        if lot.at < forgot then
            -- (unsold this long: for or against, no longer)
        elseif lot.at < old then
            stale = stale + lot.left
        else
            waiting = waiting + lot.left
        end
    end
    local judged = sold + stale
    local factor = 1
    if judged >= MIN_JUDGED then
        factor = (promised > 0 and min(1, got / promised) or 1) * sold / judged
    end
    record_of[id] = {sold = sold, stale = stale, waiting = waiting, factor = factor, promised_sum = promised, got_sum = got,
        promised = sold > 0 and promised / sold or nil, got = sold > 0 and got / sold or nil}
    return record_of[id]
end

-- The same over every item a deal was bought of: {sold, stale, percent (what the sales brought of what the
-- deals said, nil when none sold)}; nil when no deal was bought.
function ns.ledger_hits()
    local seen, sold, stale, promised, got = {}, 0, 0, 0, 0
    for _, line in ipairs(entries()) do
        local kind, _, item = parse(line)
        if kind == 'p' and not seen[item] then
            seen[item] = true
            local record = ns.ledger_record(item)
            if record then
                sold, stale, promised, got = sold + record.sold, stale + record.stale, promised + record.promised_sum, got + record.got_sum
            end
        end
    end
    if next(seen) then
        return {sold = sold, stale = stale, percent = promised > 0 and floor(got / promised * 100 + .5) or nil}
    end
end

-- How many units of an item were bought in the last OPEN_DAYS days and not sold since (a sale is told
-- by the item's name): what the player still sits on, wherever it lies (bags, mailbox, auctions).
local OPEN_DAYS = 2
local open_of, open_version = {}, nil
function ns.ledger_open(id)
    if open_version ~= version then
        open_of, open_version = {}, version
    end
    if not open_of[id] then
        local since, bought, names = ns.now() - OPEN_DAYS * DAY, 0, {}
        local list = entries()
        for _, line in ipairs(list) do
            local kind, t, item, n, _, name = parse(line)
            if kind == 'b' and item == id and t >= since then
                bought, names[name] = bought + n, true
            end
        end
        local real = item_name(id)
        if real then
            names[real] = true
        end
        local sold = 0
        for _, line in ipairs(list) do
            local kind, t, _, n, _, name = parse(line)
            if kind == 's' and names[name] and t >= since then
                sold = sold + n
            end
        end
        open_of[id] = max(0, bought - sold)
    end
    return open_of[id]
end

-- What one unit of an item cost in deposit at its last post (Sell.lua says it at every post), and for
-- how many hours that post was (NyoTradesDB.deposit_hours by the same name, the real hours of Sell.lua's
-- DURATION_HOURS; what was kept by the old wrong figure is put right once: Journal.lua, fix_hours; kept
-- apart, so that what was kept before, without hours, reads as it did; nil hours: not said)
function ns.ledger_deposit(name, each, hours)
    if type(NyoTradesDB) == 'table' and type(name) == 'string' and name ~= '' and type(each) == 'number' and each > 0 then
        NyoTradesDB.deposits = type(NyoTradesDB.deposits) == 'table' and NyoTradesDB.deposits or {}
        NyoTradesDB.deposits[name] = each
        NyoTradesDB.deposit_hours = type(NyoTradesDB.deposit_hours) == 'table' and NyoTradesDB.deposit_hours or {}
        NyoTradesDB.deposit_hours[name] = type(hours) == 'number' and hours > 0 and hours or nil
    end
end

-- the postings (see the top)
local function postings()
    if type(NyoTradesDB) ~= 'table' then
        return {}
    end
    if type(NyoTradesDB.postings) ~= 'table' then
        NyoTradesDB.postings = {}
    end
    return NyoTradesDB.postings
end

-- the postings as they are, for reading only: none made by it
local NONE = {}
local function postings_read()
    return type(NyoTradesDB) == 'table' and type(NyoTradesDB.postings) == 'table' and NyoTradesDB.postings or NONE
end

-- a posting's line as its parts {at, who, auction, n, hours, deposit, back, ended, name}, or nil (also for
-- a line with no units, or a number of more than DIGITS digits: a line not written here)
local DIGITS = 15
local function parse_posting(line)
    local at, who, auction, n, hours, deposit, back, ended, name = strmatch(type(line) == 'string' and line or '',
        '^(%d+);([^;]*);(%d+);(%d+);(%d+);(%d+);(%d+);(%d+);(.+)$')
    if not at then
        return
    end
    for _, figure in ipairs({at, auction, n, hours, deposit, back, ended}) do
        if #figure > DIGITS then
            return
        end
    end
    if tonumber(n) >= 1 then
        return {at = tonumber(at), who = who, auction = tonumber(auction), n = tonumber(n), hours = tonumber(hours), deposit = tonumber(deposit),
            back = tonumber(back), ended = tonumber(ended), name = name}
    end
end

local function posting_line(p)
    return format('%d;%s;%d;%d;%d;%d;%d;%d;%s', p.at, p.who, p.auction, p.n, p.hours, p.deposit, p.back, p.ended, p.name)
end

-- the character as the journal writes it (Journal.lua)
local function character()
    return ns.journal_who and ns.journal_who() or '?'
end

-- The postings read, once per change of them: each with its place in the list (place).
local parsed_kept, parsed_key
local function parsed()
    local list = postings_read()
    local key = post_version .. ':' .. #list
    if parsed_key ~= key then
        parsed_kept, parsed_key = {}, key
        for i, line in ipairs(list) do
            local p = parse_posting(line)
            if p then
                p.place = i
                parsed_kept[#parsed_kept + 1] = p
            end
        end
    end
    return parsed_kept
end

-- a posting read changed: written back
local function store(p)
    local list = postings()
    if list[p.place] then
        list[p.place] = posting_line(p)
    end
    post_version = post_version + 1
    parsed_key = post_version .. ':' .. #list
end

-- old postings let go, and the oldest of too many (at login)
local function prune_postings()
    if NyoTradesDB.postings == nil then
        return
    end
    local list, oldest = postings(), ns.now() - POST_KEEP_DAYS * DAY
    local kept = {}
    for _, line in ipairs(list) do
        local p = parse_posting(line)
        if p and p.at >= oldest then
            kept[#kept + 1] = line
        end
    end
    for _ = 1, #kept - POST_MOST do
        tremove(kept, 1)
    end
    NyoTradesDB.postings = kept
    post_version = post_version + 1
end

-- An auction NyoTrades saw made (Sell.lua, once the game said so): n units of an item by its name, for
-- so many hours (0: not known), the deposit of all its units (copper; nil or 0: the game did not say),
-- the auction's ID. The deposit is also the item's last (ns.ledger_deposit), as before.
function ns.ledger_posted(name, n, hours, deposit, auction)
    if type(NyoTradesDB) ~= 'table' or type(name) ~= 'string' or name == '' or strmatch(name, '[\r\n]') or type(n) ~= 'number' or n < 1 then
        return
    end
    deposit = type(deposit) == 'number' and deposit > 0 and floor(deposit + .5) or 0
    hours = type(hours) == 'number' and hours > 0 and floor(hours) or 0
    local list = postings()
    list[#list + 1] = posting_line({at = floor(ns.now()), who = character(), auction = type(auction) == 'number' and auction > 0 and auction or 0,
        n = floor(n), hours = hours, deposit = deposit, back = 0, ended = 0, name = name})
    while #list > POST_MOST do
        tremove(list, 1)
    end
    post_version = post_version + 1
    if deposit > 0 then
        ns.ledger_deposit(name, deposit / n, hours > 0 and hours or nil)
    end
end

-- this character's posting of an auction by its ID, the newest, or nil
local function posting_of(id)
    if type(id) ~= 'number' or id <= 0 then
        return
    end
    local list, me = parsed(), character()
    for i = #list, 1, -1 do
        local p = list[i]
        if p.auction == id and p.who == me then
            return p
        end
    end
end

-- The game said an auction was taken down or ran out (Auctions.lua): its posting ended now.
function ns.ledger_ended(id)
    local p = posting_of(id)
    if p and p.ended == 0 then
        p.ended = floor(ns.now())
        store(p)
    end
end

-- What NyoTrades saw of an auction's posting, by its ID: {n, hours (0: not known), deposit (copper, all
-- its units; 0: not said)}; nil when it saw none (Selling.lua: what taking it down costs).
function ns.ledger_posting(id)
    local p = posting_of(id)
    return p and {n = p.n, hours = p.hours, deposit = p.deposit} or nil
end

-- The posting a mail of units of an item come back (sent then) is of: this character's, of that name,
-- with units not come back yet, made before the mail (SAME: a mail's time is that sure). By how it fits,
-- best first: it ended (the game said so) within FIT of the mail; it was to run out then (its time and
-- hours), unless it ended early (taken down: the game may tell of a run-out only at the next login, so
-- an end said later does not stand against it); else the newest still out that can have ended by then
-- (not one still running by its hours, nor one the game said ended only after the mail). Among those that fit alike: the one with just these units out,
-- then one with as many or more, then the oldest (the newest for the last kind). nil when none.
local function lay_on(item, n, sent)
    local me, best, best_fit, best_units = character()
    for _, p in ipairs(parsed()) do
        if p.who == me and p.name == item and p.back < p.n and p.at <= sent + SAME then
            local out = p.n - p.back
            local runs_out = p.hours > 0 and p.at + p.hours * 3600
            local fit = p.ended > 0 and abs(p.ended - sent) <= FIT and 1
                or runs_out and (p.ended == 0 or p.ended >= runs_out - FIT) and abs(runs_out - sent) <= FIT and 2
                or not (p.ended == 0 and runs_out and runs_out > sent + FIT or p.ended > sent + FIT) and 3 or nil
            local units = out == n and 1 or out > n and 2 or 3
            if fit and (not best or fit < best_fit or fit == best_fit and (units < best_units or units == best_units and fit == 3)) then
                best, best_fit, best_units = p, fit, units
            end
        end
    end
    return best
end

-- A pattern for one of the game's auction mail subjects ("Auction expired: %s"), its item's name caught
-- (as Trade Prince's core/ledger.lua).
local function subject_pattern(text)
    if type(text) ~= 'string' or text == '' then
        return
    end
    local escaped = gsub(text, '[%^%$%(%)%%%.%[%]%*%+%-%?]', '%%%0')
    return '^' .. (gsub(escaped, '%%%%s', '(.+)')) .. '$'
end

-- An auction's mail that brought its item back (run out or cancelled): the item's name and how many, or nil.
local function unsold(i, subject)
    local expired, cancelled = subject_pattern(AUCTION_EXPIRED_MAIL_SUBJECT), subject_pattern(AUCTION_REMOVED_MAIL_SUBJECT)
    if type(subject) ~= 'string' or not GetInboxItem
        or not (expired and strmatch(subject, expired) or cancelled and strmatch(subject, cancelled)) then
        return
    end
    local name, units = nil, 0
    for at = 1, ATTACHMENTS_MAX_RECEIVE or 16 do
        local item, _, _, n = GetInboxItem(i, at)
        if type(item) == 'string' and item ~= '' and (not name or item == name) then
            name, units = item, units + max(1, tonumber(n) or 1)
        end
    end
    if name then
        return name, units
    end
end

-- when the mails of the last reading were sent, by sign and the days left as the client gave them, for this
-- visit to the mailbox: should the client keep a mail's days left as they were when the box was opened, the
-- time worked out from them must not move on with the clock
local sent_of = {}

-- what an auction come back unsold lost: its posting (by lay_on; nil: none seen) and the deposit of its units,
-- else the item's last post's; 0 when neither is known
local function deposit_lost(item, n, sent)
    local posting = lay_on(item, n, sent)
    local deposits = type(NyoTradesDB.deposits) == 'table' and NyoTradesDB.deposits or {}
    local each = posting and posting.deposit > 0 and posting.deposit / posting.n or deposits[item]
    return type(each) == 'number' and floor(n * each + .5) or 0, posting
end

-- how far (seconds) a mail's time lies from its own line's at most as a rule: both are worked out from the same
-- days left, which the client gives as a rounded fraction, so they differ by a second or two
local OWN = 5

-- The mailbox read: every mail of a sale, and of an auction come back unsold, not written down yet is.
-- Which are is told over all mails at once, one mail a line: first each onto the line of its own time (OWN), the
-- nearest first; then those left, the oldest first onto the oldest line that fits (SAME). Taken as the box lists
-- them, a mail could use up the line of the next like one, and the last of several like sales sent within minutes
-- was written again; without the first round, the line of a sale whose mail is gone took the next one's mail, and
-- a new sale the line that left over.
local function read_mailbox()
    if not (GetInboxNumItems and GetInboxInvoiceInfo and GetInboxHeaderInfo) or type(NyoTradesDB) ~= 'table' then
        return
    end
    -- the sales known, by what they are of: {times}
    local known = {}
    for _, line in ipairs(entries()) do
        local kind, t, _, n, money, name = parse(line)
        if kind == 's' or kind == 'x' then
            -- (what came back unsold is told without its gold: the deposit known for it may have moved)
            local sign = kind == 's' and name .. ';' .. n .. ';' .. money or 'x;' .. name .. ';' .. n
            known[sign] = known[sign] or {}
            known[sign][#known[sign] + 1] = t
        end
    end
    for _, times in pairs(known) do
        sort(times)
    end
    -- whether a mail is known by its sign: a line of within SAME seconds of when it was sent (since: any of
    -- after then instead); a known one stands for one mail only (two like mails are two)
    local function seen(mail, since)
        local times = known[mail.sign] or {}
        for at, t in ipairs(times) do
            if t and (since and t >= since or not since and abs(t - mail.sent) < SAME) then
                times[at] = false
                return true
            end
        end
        return false
    end
    -- the mails that count, in the box's order: {sign, sent, n, name, money (a sale's; nil: come back
    -- unsold), emptied (a sale's gold taken already), at (its place)}
    local now, added, mails, sent_now = ns.now(), false, {}, {}
    local function mail_of(sign, days_left, one)
        local key = sign .. ';' .. format('%.12f', days_left)
        one.sign, one.sent, one.at = sign, sent_of[key] or floor(now - (MAIL_DAYS - days_left) * DAY), #mails + 1
        sent_now[key] = one.sent
        mails[#mails + 1] = one
    end
    for i = 1, GetInboxNumItems() or 0 do
        local kind, name, _, bid, _, _, cut, _, _, _, count = GetInboxInvoiceInfo(i)
        local _, _, _, subject, held, _, days_left = GetInboxHeaderInfo(i)
        if type(days_left) ~= 'number' then
            kind = false -- (when it was sent is not known: left for the next reading)
        end
        if kind == 'seller' and type(name) == 'string' and name ~= '' and type(bid) == 'number' then
            local n, money = max(1, tonumber(count) or 1), floor(bid - (tonumber(cut) or 0))
            if money > 0 then
                mail_of(name .. ';' .. n .. ';' .. money, days_left, {n = n, name = name, money = money, emptied = held == 0})
            end
        elseif kind == nil then
            local item, n = unsold(i, subject)
            if item then
                mail_of('x;' .. item .. ';' .. n, days_left, {n = n, name = item})
            end
        end
    end
    sent_of = sent_now
    local by_time = {}
    for i, mail in ipairs(mails) do
        by_time[i] = mail
    end
    sort(by_time, function(a, b)
        if a.sent ~= b.sent then
            return a.sent < b.sent
        end
        return a.at < b.at
    end)
    local told, near = {}, {}
    for i, mail in ipairs(by_time) do
        -- (one come back whose deposit is not known is not written, and stands for no line)
        if mail.money or deposit_lost(mail.name, mail.n, mail.sent) > 0 then
            told[#told + 1] = mail
            for at, t in ipairs(known[mail.sign] or {}) do
                if abs(t - mail.sent) <= OWN then
                    near[#near + 1] = {mail = mail, order = i, at = at, gap = abs(t - mail.sent)}
                end
            end
        end
    end
    sort(near, function(a, b)
        if a.gap ~= b.gap then
            return a.gap < b.gap
        elseif a.order ~= b.order then
            return a.order < b.order
        end
        return a.at < b.at
    end)
    for _, one in ipairs(near) do
        local times = known[one.mail.sign]
        if not one.mail.known and times[one.at] then
            one.mail.known, times[one.at] = true, false
        end
    end
    for _, mail in ipairs(told) do
        mail.known = mail.known or seen(mail)
    end
    -- (a sale's mail emptied already may stay with fewer days left, so its time is no more to be told: any
    -- like line left over of the days a mail lives is its own)
    for _, mail in ipairs(by_time) do
        if mail.emptied and not mail.known then
            mail.known = seen(mail, now - MAIL_DAYS * DAY)
        end
    end
    for _, mail in ipairs(mails) do
        if mail.known then
            -- (written down before)
        elseif mail.money then
            write('s', mail.sent, 0, mail.n, mail.money, mail.name)
            added = true
        else
            -- (the posting it is of, by its own deposit; else the item's last post's)
            local lost, posting = deposit_lost(mail.name, mail.n, mail.sent)
            if lost > 0 and (mail.known == false or not seen(mail)) then
                write('x', mail.sent, 0, mail.n, lost, mail.name)
                added = true
                if posting then
                    posting.back = min(posting.n, posting.back + mail.n)
                    store(posting)
                end
            end
        end
    end
    if added then
        redraw()
    end
end

-- For NyoTrades Mail (an addon of its own, its window in the place of the game's mailbox): the mailbox
-- read now, as at every change of it (before each mail it empties, so that no sale is missed); and
-- what a mail of the auction house's is, by its invoice, else by its subject: {kind ("sold", "pending" (sold,
-- the gold comes in a later mail), "bought", "expired", "cancelled", "outbid"), name (the item's), n (units;
-- nil: not said), price (what was paid, all units), deposit, cut (copper), hour, minute (pending: when the
-- gold is due)}; nil for any other mail. Nothing is written by it.
ns.mail_read = read_mailbox
local INVOICES = {seller = 'sold', seller_temp_invoice = 'pending', buyer = 'bought'}
function ns.mail_kind(i)
    if not (GetInboxInvoiceInfo and GetInboxHeaderInfo) then
        return
    end
    local kind, name, _, bid, _, deposit, cut, _, hour, minute, count = GetInboxInvoiceInfo(i)
    if INVOICES[kind] then
        return {kind = INVOICES[kind], name = type(name) == 'string' and name or '', n = max(1, tonumber(count) or 1), price = tonumber(bid) or 0,
            deposit = tonumber(deposit) or 0, cut = tonumber(cut) or 0, hour = tonumber(hour), minute = tonumber(minute)}
    end
    local subject = select(4, GetInboxHeaderInfo(i))
    if type(subject) ~= 'string' then
        return
    end
    for _, known in ipairs({{'expired', AUCTION_EXPIRED_MAIL_SUBJECT}, {'cancelled', AUCTION_REMOVED_MAIL_SUBJECT}, {'outbid', AUCTION_OUTBID_MAIL_SUBJECT}}) do
        local pattern = subject_pattern(known[2])
        local item = pattern and strmatch(subject, pattern)
        if item then
            local _, units = unsold(i, subject)
            return {kind = known[1], name = item, n = units}
        end
    end
end

-- The auction house's mails emptied, one after another: a click on the button over the mailbox. A mail
-- is the house's when it has an invoice (a sale, a purchase won) or brings an auction back unsold; what
-- it holds is written down first (read_mailbox). The game takes a mail's gold and items a moment after
-- it is asked: the next is asked for TAKE_PAUSE seconds later, from the box as it is then. A mail that
-- is still as it was when it was asked for (the bags are full) ends it.
local TAKE_PAUSE = .5
local collecting

local function house_mail(i)
    local _, _, _, subject, money, cod, _, items = GetInboxHeaderInfo(i)
    money, items = tonumber(money) or 0, tonumber(items) or 0
    if (tonumber(cod) or 0) > 0 or money + items == 0 then
        return
    end
    local kind = GetInboxInvoiceInfo(i)
    if kind == 'seller' or kind == 'buyer' or unsold(i, subject) then
        return tostring(subject) .. ';' .. money .. ';' .. items, money
    end
end

local function collect_step()
    local run = collecting
    if not run then
        return
    end
    read_mailbox()
    for i = GetInboxNumItems() or 0, 1, -1 do
        local sign, money = house_mail(i)
        if sign then
            if run.last == i .. ';' .. sign then
                collecting = nil
                ns.say(format(ns.L.MAIL_STUCK, run.mails))
                return
            end
            run.last, run.mails, run.gold = i .. ';' .. sign, run.mails + 1, run.gold + money
            AutoLootMailItem(i)
            C_Timer.After(TAKE_PAUSE, function()
                if collecting == run then
                    collect_step()
                end
            end)
            return
        end
    end
    collecting = nil
    ns.say(run.mails > 0 and format(ns.L.MAIL_COLLECTED, run.mails, ns.money(run.gold)) or ns.L.MAIL_NOTHING)
end

function ns.mail_collect()
    if collecting or not (AutoLootMailItem and GetInboxNumItems and GetInboxInvoiceInfo and GetInboxHeaderInfo) then
        return
    end
    collecting = {mails = 0, gold = 0}
    collect_step()
end

-- the button, over the mailbox's window (made when the mailbox is first opened)
local collect_button
local function mail_shown()
    if collect_button or not MailFrame then
        return
    end
    collect_button = CreateFrame('Button', nil, MailFrame, 'UIPanelButtonTemplate')
    collect_button:SetSize(190, 22)
    collect_button:SetPoint('BOTTOMRIGHT', MailFrame, 'TOPRIGHT', 0, 2)
    collect_button:SetText('NyoTrades: ' .. ns.L.MAIL_COLLECT)
    collect_button:SetScript('OnClick', ns.mail_collect)
    collect_button.collects = true
end

-- What the player sold most often in the last days: {name, id (nil when it was only ever sold: a sale
-- has no more than the name), trades (the sales written down)}, the most first.
local frequent_kept, frequent_key
function ns.ledger_frequent(days)
    local key = days .. ':' .. version
    if frequent_key ~= key then
        local since, by, list = ns.now() - days * DAY, {}, {}
        for _, line in ipairs(entries()) do
            local kind, t, _, _, _, name = parse(line)
            if kind == 's' and t >= since and not strmatch(name, '^#') then
                local row = by[name]
                if not row then
                    row = {name = name, trades = 0}
                    by[name], list[#list + 1] = row, row
                end
                row.trades = row.trades + 1
            end
        end
        -- (which item a name is, by any purchase of it ever written down)
        for _, line in ipairs(entries()) do
            local kind, _, id, _, _, name = parse(line)
            if kind == 'b' and id > 0 and by[name] then
                by[name].id = id
            end
        end
        sort(list, function(a, b)
            if a.trades ~= b.trades then
                return a.trades > b.trades
            end
            return a.name < b.name
        end)
        frequent_kept, frequent_key = list, key
    end
    return frequent_kept
end

-- What became of the player's auctions of the last days, by the mails read: {sold (the units that sold),
-- back (the units that came back unsold: run out or cancelled), lost (the deposits those cost, where
-- known)}. Only what the mailbox showed while NyoTrades was there.
local sales_kept, sales_key
function ns.ledger_sales(days)
    local key = days .. ':' .. version
    if sales_key ~= key then
        local since = ns.now() - days * DAY
        local sales = {sold = 0, back = 0, lost = 0}
        for _, line in ipairs(entries()) do
            local kind, t, _, n, money = parse(line)
            if kind == 's' and t >= since then
                sales.sold = sales.sold + n
            elseif kind == 'x' and t >= since then
                sales.back, sales.lost = sales.back + n, sales.lost + money
            end
        end
        sales_kept, sales_key = sales, key
    end
    return sales_kept
end

-- What became of an item's postings since its last sale written down (by name, every character's, as the
-- ledger): {posted (the postings NyoTrades saw made since), back (the mails of units come back unsold
-- since), lost (the deposits those cost)}; nil when none came back since. Worked out for every item at
-- once, once per change of the ledger or the postings (Selling.lua's sentence at the Sell tab).
local returns_kept, returns_key
function ns.ledger_returns(name)
    local list = entries()
    local key = version .. ':' .. #list .. ':' .. post_version .. ':' .. #postings_read()
    if returns_key ~= key then
        local last, by = {}, {}
        for _, line in ipairs(list) do
            local kind, t, _, _, _, item = parse(line)
            if kind == 's' and t > (last[item] or -1) then
                last[item] = t
            end
        end
        for _, line in ipairs(list) do
            local kind, t, _, _, money, item = parse(line)
            if kind == 'x' and t > (last[item] or -1) then
                local row = by[item] or {posted = 0, back = 0, lost = 0}
                by[item] = row
                row.back, row.lost = row.back + 1, row.lost + money
            end
        end
        for _, p in ipairs(parsed()) do
            local row = by[p.name]
            if row and p.at > (last[p.name] or -1) then
                row.posted = row.posted + 1
            end
        end
        returns_kept, returns_key = by, key
    end
    return type(name) == 'string' and returns_kept[name] or nil
end

-- What was bought and sold in the last days (nil: in all that is kept), an item a row: {name, id (nil
-- when it was only ever sold), bought, spent, sold, earned, profit, flip and own (the profit's two parts:
-- on units that were bought, and on the player's own), kind ("flip", "own", "mixed"; nil when none sold),
-- lost (the deposits of what came back unsold), roi (a flip's profit in percent of what its units cost,
-- nil without one), bare and bare_profit (units sold of made lots whose materials' cost is known only in
-- part, and the profit on them: in the profit as it is, said apart; nil without)}, the most profit first.
-- Second value: the sums {spent, earned, profit, flip, own, lost, bare, bare_profit}.
-- The profit is the book's (oldest lot first, as Results.lua's purchases): what the sales of the days
-- brought, less what their units cost on the lots they came from (units no lot had cost nothing), less
-- the deposits lost in the days. A sale belongs to the days it was made in, whenever its lot was bought;
-- so the sums of every span, every purchase's share in it and the curve of it agree.
-- (kept for the few spans asked for again and again, the start page's day and week among them, until
-- the ledger changes: making it anew at every drawing leaves a heap of rubbish behind)
local kept, kept_count, kept_version, MOST_KEPT = {}, 0, nil, 4
function ns.ledger_rows(days)
    if kept_version ~= version or kept_count >= MOST_KEPT and not kept[days or 'all'] then
        kept, kept_count, kept_version = {}, 0, version
    end
    local had = kept[days or 'all']
    if had then
        return had[1], had[2]
    end
    local since = days and ns.now() - days * DAY or 0
    local rows = {}
    local totals = {spent = 0, earned = 0, profit = 0, flip = 0, own = 0, lost = 0, bare = 0, bare_profit = 0}
    for name, item in pairs(book().items) do
        local row = {name = name, id = item.id, bought = 0, spent = 0, sold = 0, earned = 0, lost = 0, flip = 0, own = 0}
        for _, buy in ipairs(item.buys) do
            if buy.at >= since then
                row.bought, row.spent = row.bought + buy.n, row.spent + buy.money
            end
        end
        for _, sale in ipairs(item.sells) do
            if sale.at >= since then
                row.sold, row.earned = row.sold + sale.n, row.earned + sale.money
            end
        end
        for _, x in ipairs(item.deposits) do
            if x.at >= since then
                row.lost = row.lost + x.money
            end
        end
        -- (what the lots' units sold in the days made, less their deposits lost in the days: the flip;
        -- the rest of the sales, less the deposits on no lot: the player's own)
        local matched, cost = 0, 0
        for _, lot in ipairs(item.lots) do
            for _, share in ipairs(lot.shares) do
                if share.at >= since then
                    row.flip, matched, cost = row.flip + share.gold - share.cost, matched + share.n, cost + share.cost
                    if lot.bare then
                        -- (sold of a made lot whose materials' cost is known only in part: said, not changed)
                        row.bare, row.bare_profit = (row.bare or 0) + share.n, (row.bare_profit or 0) + share.gold - share.cost
                    end
                end
            end
            for _, x in ipairs(lot.lost) do
                if x.at >= since then
                    row.flip = row.flip - x.money
                end
            end
        end
        for _, part in ipairs(item.own) do
            if part.at >= since then
                row.own = row.own + part.gold
            end
        end
        for _, x in ipairs(item.lost) do
            if x.at >= since then
                row.own = row.own - x.money
            end
        end
        if row.bought > 0 or row.sold > 0 or row.lost > 0 then
            row.profit = row.flip + row.own
            row.roi = cost > 0 and floor(row.flip / cost * 100 + .5) or nil
            row.kind = row.sold > 0 and (matched == row.sold and 'flip' or matched == 0 and 'own' or 'mixed') or nil
            totals.spent, totals.earned, totals.profit = totals.spent + row.spent, totals.earned + row.earned, totals.profit + row.profit
            totals.flip, totals.own, totals.lost = totals.flip + row.flip, totals.own + row.own, totals.lost + row.lost
            totals.bare, totals.bare_profit = totals.bare + (row.bare or 0), totals.bare_profit + (row.bare_profit or 0)
            rows[#rows + 1] = row
        end
    end
    sort(rows, function(a, b)
        if a.profit ~= b.profit then
            return a.profit > b.profit
        end
        return a.name < b.name
    end)
    kept[days or 'all'], kept_count = {rows, totals}, kept_count + 1
    return rows, totals
end

ns.on_login(function()
    -- (the saved table is made here when this is the first to want it: Window\Core.lua keeps the same one)
    NyoTradesDB = type(NyoTradesDB) == 'table' and NyoTradesDB or {}
    prune()
    prune_postings()
    frame = CreateFrame('Frame')
    for _, event in ipairs({'MAIL_INBOX_UPDATE', 'MAIL_SHOW', 'MAIL_CLOSED'}) do
        frame:RegisterEvent(event)
    end
    frame:SetScript('OnEvent', function(_, event)
        if event == 'MAIL_SHOW' then
            sent_of = {}
            mail_shown()
        elseif event == 'MAIL_CLOSED' then
            collecting, sent_of = nil, {}
        else
            read_mailbox()
        end
    end)
end)

ns.ledger_hits, ns.ledger_rows = ns.timed('hits', ns.ledger_hits), ns.timed('rows', ns.ledger_rows)
