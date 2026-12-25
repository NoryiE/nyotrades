-- The journal: what the player decided at the auction house and what came of it, a line each, for the
-- companion (fetcher/companion.py) to hold the addon's advice against. No window here, and nothing
-- reads it in the game.
--
-- NyoTradesDB.journal, a list of lines "kind;time;character;house;id;key;units;price" and after them
-- what was known then as ";name=value" (prices are copper for one unit):
--   b  bought. id: the item's. d, t, v: what a deal said to sell it at, its trust and verdict (a
--      purchase that was a deal); u: the usual price; a: the advice on the item; n, w: the units it sold
--      a day as the advice went by them, to a tenth ("buy more", "sells fast / sells / hardly sells":
--      Window\GoodsTab.lua's ware.sold), and whose figure that was (f Forever AH, t TradeSkillMaster).
--      Last, for a purchase made from a row of the addon (Window\DealsTab.lua; none for a plain search):
--      o where it came from (deal: the mass goods' list, gear: the gear list, plan: a lot of the shopping
--      plan, vendor: a deal of any list whose units go to a vendor, snipe: a hit on the Snipes tab); r the
--      deal's risk words then, by commas (Deals.lua's and Gear.lua's deal.risks; none: not written); g the
--      kind of the item's price level then (Level.lua: falling, steady, ...; not written where unknown or
--      short); x (a snipe hit) the price for one it was judged to resell at (a snipe's is never d: the
--      companion would take it for a deal's); y (a gear deal) the longer end of the wait it named, in days
--      (Gear.lua's deal.wait). Lines written before these came have none of them; learn.py passes over all
--      five.
--   p  posted. id: the auction's (0 when the game did not say). hr: for how many hours (2, 8 or 24; 0
--      not known); u: the usual price; l: the cheapest another listed it at; a: the advice; n, w: as
--      with b. Older lines say h instead of hr: a wrong figure (the durations taken as 12, 24 and 48
--      hours where they are 2, 8 and 24), read as 12 = 2, 24 = 8, 48 = 24 (ns.journal_hours; learn.py's
--      real_hours). Those lines are never written anew: the companion keeps every line it has seen.
--      k, m, f: the chance to sell the Sell tab said for the price and hours posted (Chance.lua), only
--      where it said one: k the percent (whole, before it was rounded to tens for the words), m what it
--      rests on (d the house's days, f its week, l the auctions of its own key the companion followed, p
--      those of its item ID's variants pooled, t TSM's figure of the region), f the units listed at the
--      price or under it then, the player's own too. Lines before these came have none of them.
--      gd, pd, pf, tw: after f, on every line with k, the figures k was worked out from, in hundredths,
--      rounded: gd the units gone a day the model started from, before chance_sold (d, f: the house's
--      gone; t: TSM's sold; l, p: the auctions bought a day, after the correction for the hours measured,
--      p's divided by its variants), pd the units posted a day it used, pf the price factor, tw the
--      auction's share of a day's sales against an even day (s / (hr / 24): 100 where no curve of the
--      day says otherwise). With s = hr / 24 x tw / 100, share = chance_sold / 100 for d and f, else 1:
--        D = gd / 100 x share x s x pf / 100;  Q = f + units + chance_under / 100 x pd / 100 x s
--        l = 100 / (1 + e^(-1.702 x ln(D / Q) / spread));  g = 100 x P(Q, D) (the regularized lower
--        incomplete gamma function);  k = the middle one of l, g and 50 where Q <= 100, else l (0 where
--        D <= 0), at most chance_most, at most chance_mid where the price was held down (d, f, t: a price
--        factor under 1, outside a price jump; l, p: a price from which auctions ran out)
--      spread: chance_spread / 100 for f; for d max(chance_spread, sp) / 100, sp (after tw, on d lines
--      only) the days' own spread in hundredths before the rule's least; chance_spread_tsm / 100 for t,
--      l and p. Hundredths make figures under about 0.05 a day coarse on the line (such chances read as
--      under 5 % anyway). k is never under a shorter duration's chance (Chance.lua): where many are
--      posted it can stand a little over what the line's own figures give. Lines before these came have
--      none of the five.
--   (n and w came later: older lines have neither, nor has a line of an item with no such figure)
--   c  taken down. id: the auction's. f: units others listed under it; r: what the list said of it
--      (ns.auction_advice's rank); s: the seconds it had left. (A g or x line becomes one when the game
--      says it was taken down only after the list was read without it.)
--   s  seen sold in the list of the player's auctions. id: the auction's
--   q  an auction's units fell while it was up (a part of a trade good's auction sold). units: by how many
--   x  gone from the list at or after its end: run out, unless it sold and its gold was fetched before the
--      list was read again; to be held against the ledger's sales. e: when it was to end
--   g  gone from the list before its end without being seen sold or taken down: taken as sold (its
--      gold was fetched before the list was read again)
--   t  a tip the companion's page named while it was shown (Advisor.lua's page.tips; Window\AdvisorTab.lua notes them
--      once the words are drawn). id: the auction's for a tip on an own auction, else 0. key: the item (of
--      a recipe: its product); units and price: as the tip had them (price: copper for one: the market
--      price to sell at, the auction's, a deal's buying price, a recipe product's price). k: its sort, sell
--      (a good of the bags), down / undercut / dear (an own auction: take it down, undercut, too dear),
--      deal, craft (a learned recipe that pays), unlearned (a recipe not learned that would); v: 1 said
--      in the words, 0 only in a list at the right; o: percent over usual (sell, dear); e: what the tip
--      said it brings in copper (sell: all its units after the cut; deal: the profit of all its units;
--      craft, unlearned: the profit of one making); r: a deal's trust; f: units listed under the auction
--      (down, undercut).
--      buyup (worth buying up, Buyup.lua's list) and reset (a market reset): units: those advised; price:
--      the one up to which to buy (the dearest tier's unit price). c: the cost of them all; s: the price to
--      sell at (reset: to list again at); e: the profit said (reset: if the new price holds); b (reset):
--      what it brings should the price fall back to usual, under 0 a loss; n, w: as with b lines, the
--      units it sells a day as the advice went by them, and whose figure; g: percent of the gold it binds;
--      f (buyup): units others and the player list under the price to sell at (the stock ahead; none: 0);
--      m (buyup): 1 when a wall over it was flagged.
--      j (craft, unlearned): the tip rests on a chain (Chains.lua: a material made instead of bought),
--      the makings in a row, the recipe's own included (2 and more); none for a recipe all bought.
--      (fetcher/learn.py reads the names it knows and passes over others: j changes nothing there yet)
--      snipe (worth putting on the snipe list, SnipeTips.lua) and snipeadd (the player put it there with
--      the page's click): units: the estimate of what a snipe buys (the player's own purchases' middle,
--      else a guess, cut to the gold), not advice to buy so many; price: the target suggested; e: what those
--      units leave after the cut; n, w (snipe): as with b lines. learn.py passes over both sorts for now.
--      The same tip (sort, house, item, auction) is written once a day, and a second time that day only
--      when its figure (e, else f, else o, else the price) moved by TIP_CHANGE or more; never more than
--      TIP_LINES a day. Tips have a cap of their own (MOST_TIPS) and do not count towards MOST: they never
--      crowd decisions out. At both caps the journal is some 11400 lines, about 1.5 MB of the saved
--      settings (6000 decisions of about 130 bytes there, 5400 tips of about 110 to 150).
-- The auctions that are up are kept by character in NyoTradesDB.journal_open ([character][auction ID] =
-- {key, n, price, ends, sold}), across sessions: what became of one shows at a later visit.
local _, ns = ...

local format, floor, ipairs, pairs, tostring, type, tremove, concat = format, floor, ipairs, pairs, tostring, type, tremove, table.concat

local KEEP_DAYS, MOST, DAY = 180, 6000, 86400
-- seconds: an auction gone this long before its end at most has run out (the list is read at visits)
local END_SLACK = 900
-- Tip lines kept at most (the newest), apart from MOST: TIPS_A_DAY for the KEEP_DAYS the lines are kept.
-- The page can name about that many a day now (an estimate: a few in the words, five rows each of the
-- lists of goods, auctions, recipes, deals and buy-ups, and up to four snipe suggestions with a click
-- on one or so, SnipeTips.lua); MOST is the decisions' cap, not theirs.
local TIPS_A_DAY = 30
local MOST_TIPS = TIPS_A_DAY * KEEP_DAYS
-- a tip already written today is written again when its figure moved by this share (an estimate), and
-- not more than TIP_LINES times a day in all
local TIP_CHANGE, TIP_LINES = .2, 2

local journal, mine, who
local dealt = {} -- [key] = what a deal said of an item just bought, until the purchase is written
local came = {} -- [key] = where a purchase being made came from (o, r, g, x), until it is written
local went = {} -- [auction ID] = the index of the g or x line written for it, this session (a late cancel rewrites it)
local tipped -- ["sort;house;key;id"] = {day, figure, lines (written that day)} of the tips this character was last given (from the journal at first use)

-- a line's end: the names and values that are there
local function known(...)
    local said = {}
    for i = 1, select('#', ...), 2 do
        local name, value = select(i, ...)
        if value ~= nil and value ~= '' then
            said[#said + 1] = ';' .. name .. '=' .. tostring(type(value) == 'number' and floor(value + .5) or value)
        end
    end
    return concat(said)
end

-- the old h's wrong figure, by the real hours it stood for (Forever's: Game.lua, old_hours; nil in a
-- game that never had it, Retail, where 12, 24 and 48 are real durations: nothing is repaired there)
local OLD_HOURS = ns.game.old_hours

-- The real hours of a posting line by its end (";name=value..."): hr where it is over 0, else the old h
-- read by OLD_HOURS, else nil (not known).
local function real_hours(more)
    local hours = tonumber(strmatch(more or '', ';hr=(%d+)'))
    if hours and hours > 0 then
        return hours
    end
    return OLD_HOURS and OLD_HOURS[tonumber(strmatch(more or '', ';h=(%d+)'))] or nil
end
ns.journal_hours = real_hours

local function write(kind, id, key, n, price, more)
    if not journal then
        return
    end
    journal[#journal + 1] = format('%s;%d;%s;%s;%s;%s;%d;%d%s', kind, ns.now(), who, ns.house_key and ns.house_key() or '?',
        tostring(id or 0), tostring(key), n or 1, floor((price or 0) + .5), more or '')
    -- (a decision is news for the companion until the next reload: Reload.lua; a tip only notes what was shown)
    if kind ~= 't' and ns.record_added then
        ns.record_added()
    end
end

-- the advice on an item, the units it sells a day as the advice went by them (to a tenth, as text)
-- and whose figure that is: what is written after a=, n= and w=
local function advice(key)
    if not ns.advice_of then
        return nil
    end
    local said, sold, by = ns.advice_of(key)
    -- (whose figure it is only with the figure: no w= without n=)
    local figure = type(sold) == 'number' and sold == sold and tostring(floor(sold * 10 + .5) / 10) or nil
    return said, figure, figure and by or nil
end

local function lowest(key)
    local reading = ns.live and ns.live(key)
    return reading and reading.tiers[1] and reading.tiers[1][1] or nil
end

-- the lines, for the tests
function ns.journal_lines()
    return journal
end

-- the character as the journal writes it ("name-realm"; nil before the login): the ledger's postings too
function ns.journal_who()
    return who
end

-- what a deal said of an item that is being bought (Window\DealsTab.lua, before the purchase is written)
function ns.journal_deal(key, sell, trust, verdict)
    dealt[key] = known('d', type(sell) == 'number' and sell or nil, 't', trust, 'v', verdict)
end

-- Where an item that is being bought came from (Window\DealsTab.lua, before the purchase is written):
-- from ('deal', 'gear', 'plan', 'vendor', 'snipe'), the risk words then (a list; none: nil), the price
-- level's kind then (nil where none), for a snipe hit the price for one it was judged to resell at, for
-- a gear deal the longer end of the wait it named in days (nil: none).
-- Only plain words are written (a line's ";" and "=" never get in).
function ns.journal_from(key, from, risks, level, expect, wait)
    local words = {}
    for _, word in ipairs(type(risks) == 'table' and risks or {}) do
        if type(word) == 'string' and strmatch(word, '^%a+$') then
            words[#words + 1] = word
        end
    end
    local function plain(word)
        return type(word) == 'string' and strmatch(word, '^%a+$') and word or nil
    end
    came[key] = known('o', plain(from), 'r', words[1] and concat(words, ',') or nil, 'g', plain(level),
        'x', type(expect) == 'number' and expect >= 1 and expect or nil, 'y', type(wait) == 'number' and wait >= 1 and wait or nil)
end

-- units of an item were bought for so much together (Search.lua)
-- (where it came from last: what the companion reads stays as it was, at the same place)
function ns.journal_bought(id, key, n, total)
    key, n = key or tostring(id), n or 1
    local said, sold, by = advice(key)
    write('b', id, key, n, total / (n > 0 and n or 1), (dealt[key] or '') .. known('u', ns.usual_price and ns.usual_price(key), 'a', said, 'n', sold, 'w', by)
        .. (came[key] or ''))
    dealt[key], came[key] = nil, nil
end

-- an item of the bags went up (Sell.lua): the auction's ID as the game says it, how many, the price of
-- one, for how many hours; the chance to sell the side said for it (k, m, f, and the figures it went by:
-- gd, pd, pf, tw; see the top; nil: none)
function ns.journal_posted(id, key, n, price, hours, chance, basis, ahead, figures)
    local said, sold, by = advice(key)
    local function hundredths(value)
        return type(value) == 'number' and value == value and value * 100 or nil
    end
    figures = chance and type(figures) == 'table' and figures or {}
    write('p', id, key, n, price, known('hr', hours, 'u', ns.usual_price and ns.usual_price(key), 'l', lowest(key), 'a', said, 'n', sold, 'w', by)
        .. (chance and known('k', chance, 'm', basis, 'f', ahead, 'gd', hundredths(figures.gd), 'pd', hundredths(figures.pd),
            'pf', hundredths(figures.pf), 'tw', hundredths(figures.tw), 'sp', basis == 'd' and hundredths(figures.sp) or nil) or ''))
    if mine and type(id) == 'number' and id > 0 then
        mine[id] = {key = key, n = n, price = price, ends = ns.now() + hours * 3600}
    end
end

-- What the journal's line of a post says of an auction NyoTrades posted, by the auction's ID: {n (units
-- posted), hours (the real ones: ns.journal_hours; nil where the line has none, or 0)}; nil when it has
-- no such line of this character at this house (posted elsewhere, or the line is gone; an ID is the
-- game's, and another character's or house's may be the same number). Read anew only when the journal has grown (Selling.lua: what taking
-- it down costs).
local posts_of, posts_counted
function ns.journal_post(id)
    if not (journal and type(id) == 'number' and id > 0) then
        return nil
    end
    local house = ns.house_key and ns.house_key() or '?'
    local counted = #journal .. ';' .. tostring(who) .. ';' .. house
    if posts_counted ~= counted then
        posts_of, posts_counted = {}, counted
        for _, line in ipairs(journal) do
            local char, home, auction, n, more = strmatch(line, '^p;%d+;([^;]*);([^;]*);(%d+);[^;]+;(%d+);%d+(.*)$')
            if auction and auction ~= '0' and char == who and (home == house or home == '?' or house == '?') then
                posts_of[tonumber(auction)] = {n = tonumber(n), hours = real_hours(more)}
            end
        end
    end
    return posts_of[id]
end

-- an auction was taken down (Auctions.lua): by its ID, and the auction as the list had it (nil when
-- it was taken down elsewhere and the list does not have it)
function ns.journal_cancelled(id, auction)
    local kept = mine and mine[id]
    if not (auction or kept) then
        -- (the list was read without it first: what was written of it as gone was a taking down)
        local at = went[id]
        went[id] = nil
        if at and journal and type(journal[at]) == 'string' and strmatch(journal[at], '^[gx];') then
            journal[at] = 'c' .. journal[at]:sub(2)
            -- (a line changed is news for the companion too: counted as one entry, Reload.lua)
            if ns.record_added then
                ns.record_added()
            end
        end
        return
    end
    local ahead, rank
    if auction and ns.auction_advice then
        ahead, rank = ns.auction_advice(auction, true), select(2, ns.auction_advice(auction, 'before'))
    end
    write('c', id, auction and auction.key or kept.key, auction and auction.count or kept.n, auction and auction.price or kept.price,
        known('f', ahead, 'r', rank, 's', auction and ns.auction_left and ns.auction_left(auction)))
    if mine then
        mine[id] = nil
    end
end

-- The player's auctions were read whole (Auctions.lua): what sold since, what lost units, and what is
-- gone from the list. skipped: {[auction ID] = true} of those the list left out (still there), or nil.
function ns.journal_owned(list, skipped)
    if not mine then
        return
    end
    local now, there = ns.now(), {}
    -- (the game may list one auction ID twice in a read: two sales of it, or a sold part beside the rest
    -- still up. Folded first, an ID once. While any entry of it is up it is up, with the units of its
    -- entries up only: the drop of its units writes the part sold ('q', below), the sold entries beside
    -- it write nothing. Only when none is up any more and one is sold is it sold: its sold entries' units
    -- summed, at their price for one (the whole divided by the units); sold once, it stays so. So exactly
    -- one 's' line an auction ID ever, which the fetcher reads as the whole posting sold: learn.py.)
    local folded, order = {}, {}
    for _, auction in ipairs(list) do
        local one = folded[auction.id]
        if not one then
            one = {id = auction.id, key = auction.key, count = 0, price = auction.price, up = false, left = auction.left, sold_n = 0, sold_total = 0}
            folded[auction.id], order[#order + 1] = one, one
        end
        if auction.sold then
            one.sold_n = one.sold_n + auction.count
            one.sold_total = one.sold_total + (auction.total or auction.price * auction.count)
        else
            if not one.up then
                one.price, one.left = auction.price, auction.left
            end
            one.up, one.count = true, one.count + auction.count
        end
    end
    for _, one in ipairs(order) do
        one.sold = not one.up and one.sold_n > 0
        if one.sold then
            one.count, one.price = one.sold_n, floor(one.sold_total / one.sold_n + .5)
        end
    end
    for _, auction in ipairs(order) do
        local kept = mine[auction.id]
        there[auction.id] = true
        if kept and kept.sold then
            -- (written as sold already: nothing more of it)
        elseif auction.sold then
            if not (kept and kept.sold) then
                write('s', auction.id, auction.key, auction.count, auction.price)
                mine[auction.id] = {key = auction.key, n = auction.count, price = auction.price, sold = true}
            end
        else
            if kept and not kept.sold and auction.count < kept.n then
                write('q', auction.id, auction.key, kept.n - auction.count, auction.price)
            end
            mine[auction.id] = {key = auction.key, n = auction.count, price = auction.price,
                ends = auction.left and now + floor(auction.left) or kept and kept.ends or nil}
        end
    end
    -- (one being taken down is not gone yet: the game's word that it was comes after)
    for id, kept in pairs(mine) do
        if not (there[id] or skipped and skipped[id] or ns.auction_cancelling and ns.auction_cancelling(id)) then
            if not kept.sold then
                write(kept.ends and now >= kept.ends - END_SLACK and 'x' or 'g', id, kept.key, kept.n, kept.price, known('e', kept.ends))
                went[id] = journal and #journal
            end
            mine[id] = nil
        end
    end
end

-- a tip line's figure, the one a change of which makes it a tip anew: what it said it brings, else the
-- units listed under the auction, else the percent over usual, else the price
local function figure_of(e, f, o, price)
    return tonumber(e) or tonumber(f) or tonumber(o) or tonumber(price) or 0
end

-- The tips the companion's page named, as it was shown (Window\AdvisorTab.lua, once its words are drawn):
-- {{sort, key, id, units, price, off, expect, trust, ahead, said, and of a buy-up or reset cost, sell,
-- back, sold, by, share (percent), wall}} (Advisor.lua's page.tips). Each is written once a day, and
-- a second time that day when its figure moved by TIP_CHANGE (TIP_LINES a day at most).
function ns.journal_tips(tips)
    if not journal or type(tips) ~= 'table' then
        return
    end
    if not tipped then
        -- (what this character was given before, across sessions: the newest of each, and how many lines that day)
        tipped = {}
        for _, line in ipairs(journal) do
            local at, char, home, id, key, price, more = strmatch(line, '^t;(%d+);([^;]*);([^;]*);(%d+);([^;]+);%d+;(%d+)(.*)$')
            local sort = more and strmatch(more, ';k=(%a+)')
            if sort and char == who then
                local sign, day = sort .. ';' .. home .. ';' .. key .. ';' .. id, floor(tonumber(at) / DAY)
                local was = tipped[sign]
                tipped[sign] = {day = day, lines = was and was.day == day and was.lines + 1 or 1,
                    figure = figure_of(strmatch(more, ';e=(%-?%d+)'), strmatch(more, ';f=(%-?%d+)'), strmatch(more, ';o=(%-?%d+)'), price)}
            end
        end
    end
    local today, house = floor(ns.now() / DAY), ns.house_key and ns.house_key() or '?'
    for _, tip in ipairs(tips) do
        local key, id = tostring(tip.key), floor(tonumber(tip.id) or 0)
        -- (an item key is digits and colons: nothing else is written into a line)
        if type(tip.sort) == 'string' and strmatch(tip.sort, '^%a+$') and strmatch(key, '^%d[%d:]*$') then
            local price = floor((tonumber(tip.price) or 0) + .5)
            -- (sold a day to a tenth, as text; whose figure only with it)
            local sold = type(tip.sold) == 'number' and tip.sold == tip.sold and tostring(floor(tip.sold * 10 + .5) / 10) or nil
            local more = known('k', tip.sort, 'v', tip.said and 1 or 0, 'o', tip.off, 'e', tip.expect, 'r', tip.trust, 'f', tip.ahead,
                'c', tip.cost, 's', tip.sell, 'b', tip.back, 'n', sold, 'w', sold and tip.by or nil, 'g', tip.share, 'm', tip.wall and 1 or nil,
                'j', tip.chain)
            local figure = figure_of(strmatch(more, ';e=(%-?%d+)'), strmatch(more, ';f=(%-?%d+)'), strmatch(more, ';o=(%-?%d+)'), price)
            -- (the same item tipped at another house is another tip)
            local sign = tip.sort .. ';' .. house .. ';' .. key .. ';' .. id
            local was = tipped[sign]
            local again = was and was.day == today
            if not again or was.lines < TIP_LINES and math.abs(figure - was.figure) >= TIP_CHANGE * math.max(math.abs(was.figure), 1) then
                write('t', id, key, floor(tonumber(tip.units) or 1), price, more)
                tipped[sign] = {day = today, figure = figure, lines = again and was.lines + 1 or 1}
            end
        end
    end
end

-- Once (NyoTradesDB.hours_fixed): what was saved by the durations' wrong figure (12, 24, 48 hours where
-- the game's are 2, 8, 24) is put right. The hours a deposit was kept for (NyoTradesDB.deposit_hours:
-- Ledger.lua) are read by OLD_HOURS, any other figure as not known (the deposit itself stays: it was
-- the game's). An auction watched (journal_open, every character's) ends at the latest its post's time
-- and real hours after its line, the newest by that character and ID with the old h: an end set from
-- the wrong hours is pulled in, one the game said since (Journal.lua, ns.journal_owned) is never later
-- and stays. One that has ended by then is written as gone at the next read of the list, as any other.
-- The journal's lines are never written anew (the companion keeps every line it has seen).
-- The flag is set before anything is changed, and the work runs protected: saved data broken in a way
-- not foreseen can neither stop the login (the login's callbacks run one after the other, unprotected:
-- NyoTrades.lua) nor have the repair run a second time (its mapping read twice would be wrong: 24 to 8,
-- then 8 to not known). What it could not reach stays as it was.
local function repair_hours(db)
    if type(db.deposit_hours) == 'table' then
        for name, hours in pairs(db.deposit_hours) do
            db.deposit_hours[name] = OLD_HOURS[hours]
        end
    end
    local ends_by = {} -- ["character;auction ID"] = the latest end by the real hours
    for _, line in ipairs(journal) do
        local at, char, auction, more = strmatch(line, '^p;(%d+);([^;]*);[^;]*;(%d+);[^;]+;%d+;%d+(.*)$')
        local real = more and not strmatch(more, ';hr=') and OLD_HOURS[tonumber(strmatch(more, ';h=(%d+)'))]
        if real then
            ends_by[char .. ';' .. auction] = tonumber(at) + real * 3600
        end
    end
    for char, open in pairs(db.journal_open) do
        if type(open) == 'table' then
            for id, kept in pairs(open) do
                local ends = type(kept) == 'table' and not kept.sold and type(kept.ends) == 'number' and ends_by[tostring(char) .. ';' .. tostring(id)]
                if ends and ends < kept.ends then
                    kept.ends = ends
                end
            end
        end
    end
end

local function fix_hours(db)
    if db.hours_fixed then
        return
    end
    db.hours_fixed = true
    -- (a game without the old figure: nothing to put right)
    if OLD_HOURS then
        pcall(repair_hours, db)
    end
end

ns.on_login(function()
    NyoTradesDB = type(NyoTradesDB) == 'table' and NyoTradesDB or {}
    local db = NyoTradesDB
    db.journal = type(db.journal) == 'table' and db.journal or {}
    db.journal_open = type(db.journal_open) == 'table' and db.journal_open or {}
    journal = db.journal
    who = (UnitName and UnitName('player') or '?') .. '-' .. (GetRealmName and GetRealmName() or '?')
    db.journal_open[who] = type(db.journal_open[who]) == 'table' and db.journal_open[who] or {}
    mine = db.journal_open[who]
    -- (old lines go, and the oldest of too many)
    -- (a hand-edited file may hold what is no line)
    for i = #journal, 1, -1 do
        if type(journal[i]) ~= 'string' then
            tremove(journal, i)
        end
    end
    -- (what was kept by the durations' wrong figure is put right once, before old lines go)
    fix_hours(db)
    local oldest = ns.now() - KEEP_DAYS * DAY
    -- (tips first, by their own cap: the oldest beyond MOST_TIPS go, and those older than KEEP_DAYS)
    local tips = 0
    for _, line in ipairs(journal) do
        if strmatch(line, '^t;') then
            tips = tips + 1
        end
    end
    local kept = 0
    for _, line in ipairs(journal) do
        local at = tonumber(strmatch(line, '^t;(%d+);'))
        local tip = strmatch(line, '^t;') ~= nil
        if tip then
            tips = tips - 1
        end
        if not (tip and (tips >= MOST_TIPS or not (at and at >= oldest))) then
            kept = kept + 1
            journal[kept] = line
        end
    end
    for i = #journal, kept + 1, -1 do
        journal[i] = nil
    end
    -- (then the decisions: the oldest of too many go, with the tips among them; tips are not counted)
    local left, drop = 0, 0
    for _, line in ipairs(journal) do
        if not strmatch(line, '^t;') then
            left = left + 1
        end
    end
    for i, line in ipairs(journal) do
        local at = tonumber(strmatch(line, '^%a;(%d+);'))
        if at and at >= oldest and left <= MOST then
            break
        end
        drop = i
        if not strmatch(line, '^t;') then
            left = left - 1
        end
    end
    for _ = 1, drop do
        tremove(journal, 1)
    end
end)
