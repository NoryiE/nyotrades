"""The lives of single auctions of gear and other single items (the "items" list, not commodities),
and what they say over weeks and months: how often an item comes up, at what prices pieces were really
taken, which asking prices probably ran out unsold, and which flips other players make (buy cheap, list
again dearer). Figures only, no sentences: the addon words them (and knows the item's quality, which
this program does not: nothing it reads names quality or item class).

How a life is followed (Store.add_lives, one set of statements a list, on a list really newer only):
an auction ID not seen before opens a life (first_at, its time left then: left_first; bid); one seen
again moves last_at, left_last and bid_last on (a changed quantity is noted: changed, and its price is
no more used); an open life whose ID is missing from the list ends, ended_at = that list's time, with
a fate:

    expired   it could have run out: the upper bound of its last time-left class (TIME_LEFT) is not
              longer than the gap between the list it was last in and this one, plus SLACK
    taken     it went with more time left than that gap (the lower bound of its class is longer than
              the gap plus SLACK): bought or cancelled. The API cannot tell the two apart.
    unknown   the gap is longer than MOST_GAP (store.py), the list before is not the one it was last in
              (the first list after a pause), its class is unknown, or the gap falls inside its class
              (it may have run out, it may not)
Then a taken life is refined:
    reposted  a fresh auction of the same key came up in the same or the next list at its unit price
              or under it (up to REPOST_MARGIN over): the seller took it down and listed it again
              cheaper (an undercut); or, in the very list it vanished from, exactly one fresh auction
              of the key came up, of the same quantity, at its price or dearer, while it was the only
              one of the key to go (a swap one for one: taken down and listed again dearer). A buyer
              who lists one of his own, or a flipper who buys and lists again within the same hour,
              looks the same and is counted so: on busy keys real purchases are undercounted, and
              flips relisted within the hour are never seen.
    bought    otherwise, once the next list is read: probably bought. Still not sure: a seller may
              cancel and keep the piece, or list it later. Players say sellers of gear seldom cancel
              and mostly let an auction run out; that is what makes the guess usable, and repetition
              (trust below) what makes a finding believable.
A taken life whose next list came too late stays taken (never bought). A life without a buyout cannot
be bought early (only bid on, which ends at its expiry), so it stays taken: followed, never priced. A
life opened by a list whose list before was MOST_GAP or less earlier is fresh: it was posted between
the two; the first list (and the first after a pause) opens lives that were up before, so their time on
the list is not known and they are no new auction for repost, flip or appearance. An ID ended and then
seen again (a list that missed it) is opened again, its fate forgotten, unless it was folded already
(then it is let be: counted once).

Ran out (ranout): of the expired, only those safest to call unsold: last seen SHORT (under 30 minutes
left) and with the same bid as when first seen (a bid that changed was placed by someone, and an
auction with a bid at its end goes to the bidder). Even so a piece can have been bought in its last
minutes: "probably ran out".

The API names no seller, so nothing here knows who posted, bought, cancelled or relisted: a repost by
"the seller" is the same item key coming up again, a flip is the same item key coming up dearer.
Gear is kept by item key ("id" or "id:bonus…", forever.item_key): two pieces of the same key with other
stats not in the key look the same here.

A probable flip (pair): a bought life at unit price P1 followed by a fresh auction of the same key that
came up in a later list (first_at after the buy's end, FLIP_HOURS or less after it) whose price after
the cut (CUT) is FLIP_RISE percent over P1 or more, while no other auction of the key at that price or
dearer was up in that list (else the new one just joins the market there: any seller does that). The
buys are taken in the order they ended, each with the earliest such auction not in a flip yet; no
auction is in two flips, as the buy of one and the sell of another neither. When that second auction
later ends bought, the flip is probably completed (its wait: from its first list to its end). A key
posted more than FLIP_POSTS_DAY times a day on the mean is common: dearer auctions after a sale come up
by chance there, so its findings carry no flips at all.

Kept (Store.compact_lives): full lives only while needed (KEEP_ROWS: pairing, refinement, the check of
what was up); each ended life is folded once, FOLD_AFTER_DAYS after its end, into its key's day
(life_day: appearances, counted as lives open; bought prices and waits; ran-out count and prices), and
flips are kept as their own rows. Findings are made from those plus the lives not folded yet: the same
figures as from all lives (the Lives tests hold the two against each other). They cover KEEP_FOUND_DAYS
whole UTC days back from today, or from the first day followed when later (span_start).

Findings have a minimum of evidence (MIN_*, estimates; under it none) and a trust 0-100 (trust()) that
grows with repetition (cases, distinct days) and agreement (prices close together), as the addon's deals
have one (its Rules.lua's trust_good 70, trust_maybe 40): FIRM and MAYBE name the same steps. Variants
of one piece (the same item ID with other bonus IDs) are pooled into a finding of the plain ID
(base_finding), only when their prices agree (POOL_SPREAD), never across item IDs.

Every time is the server's list time (Unix seconds), not the moment a thing happened: an end lies
between last_at and ended_at, a posting between the list before and first_at, so waits are to the
hour at best.
"""

import bisect
import heapq
from statistics import median, quantiles

import game

DAY = 86400
# the API's time left of an auction as the code kept (forever.TIME_LEFT) and its bounds, seconds: the
# game's (forever.TIME_LEFT_SECONDS says why they are what they are)
TIME_LEFT = game.CURRENT.TIME_LEFT_SECONDS
SHORT = 1
# seconds of slack on the time left (list times are the server's, rounded; an estimate)
SLACK = 600
# percent a new auction may ask over the vanished one and still count as its repost (an estimate)
REPOST_MARGIN = 5
# a flip: the relist within so many hours of the buy, asking so many percent more after the cut
# (percent the auction house keeps: deals.CUT); fresh postings a day over which a key is common and
# carries no flips; estimates
FLIP_HOURS = 24
FLIP_RISE = 15
CUT = game.CURRENT.CUT
FLIP_POSTS_DAY = 2
# days the findings cover (whole UTC days back from today; it can be raised: the day rows are small)
KEEP_FOUND_DAYS = 120
# days after its end a life is folded into its key's day (reopenings of a list that missed it come
# within hours), and days full lives are kept after their end, by fate (pairing needs a day and a bit;
# expired ones a month, for a later look); open ones are kept while open, and dropped when not seen for
# KEEP_FOUND_DAYS (their house is no more read)
FOLD_AFTER_DAYS = 1
KEEP_ROWS = {"unknown": 3, "taken": 3, "reposted": 3, "bought": 3, "expired": 30}
# minimum evidence, estimates: ends bought on so many different (UTC) days before any price (trust
# then says how little that is); fresh ones of them before a time on the list; completed flips before
# a flip finding; ran-out auctions within RANOUT_BAND percent of each other before a price that keeps
# running out; distinct lists an item came up in before its mean gap is told
MIN_BOUGHT, MIN_BOUGHT_DAYS = 2, 2
MIN_WAITS = 2
MIN_FLIPS_DONE = 2
MIN_RANOUT, RANOUT_BAND = 2, 5
MIN_SEEN = 2
# flips whose buy and sell prices are both within so many percent of the finding's middles are
# similar: they back it (flip_similar); an estimate
FLIP_SIMILAR = 20
# variants of one item ID are pooled only when the spread of their bought prices (quartiles, of the
# middle) is this or less (an estimate: one piece with other endings trades within about a third)
POOL_SPREAD = 0.35
# trust (0-100): see trust(). Cases and distinct days at which the evidence counts in full; the
# spread at which prices count as not agreeing at all; what disagreeing prices leave of the evidence.
# Steps: FIRM and over firm, MAYBE and over medium, under it low (the addon's trust_good, trust_maybe)
TRUST_CASES, TRUST_DAYS = 10, 7
TRUST_FLIP_CASES, TRUST_FLIP_DAYS = 6, 5
TRUST_SPREAD = 0.5
TRUST_FLOOR = 0.5
FIRM, MAYBE = 70, 40
# a key's figures in Data.lua, by position (export.py); a pooled item ID's
FIELDS = ("seen", "seen_gap_h", "bought", "bought_days", "mid", "low", "high", "trust", "wait_h", "ranout", "ranout_low",
          "ranout_trust", "flips_done", "flip_similar", "flip_buy", "flip_sell", "flip_wait_h", "flip_trust")
BASE_FIELDS = ("keys", "seen", "seen_gap_h", "bought", "bought_days", "mid", "low", "high", "trust")
# the fields that make a key worth carrying (a finding of prices); the rest only go with one
PRICED = ("mid", "flip_buy", "ranout_low")

# a life as Store.life_rows gives it: price copper per unit (None without a buyout or when its quantity
# changed); ended_at, fate None while open; fresh 1 when its posting was seen; safe 1 when an expired
# end counts as ran out (see above)
#     (id, item, price, first_at, ended_at, fate, fresh, safe)
ID, ITEM, PRICE, FIRST, ENDED, FATE, FRESH, SAFE = range(8)
# a key's evidence (evidence()): {"bought": [(price, day, wait or None)], "ranout": [(price or None,
#     day)], "flips": [(buy price, sell price, buy day, done, wait or None)], "seen": [new auctions,
#     lists they came up in, first such list, last]}
# the SQL of a life's unit price and of an expired end counting as ran out (as the rows above); {0}: the
# table's name and a dot, or nothing
PRICE_SQL = "CASE WHEN {0}buyout > 0 AND {0}changed = 0 THEN {0}buyout / {0}quantity END"
SAFE_SQL = "({0}left_last = %d AND ({0}bid_last IS NULL OR {0}bid_last = {0}bid))" % SHORT


def evidence():
    return {"bought": [], "ranout": [], "flips": [], "seen": [0, 0, None, None]}


def span_start(since, today):
    """the first day the findings cover: KEEP_FOUND_DAYS back, or the first day followed"""
    return max(since // DAY, today - KEEP_FOUND_DAYS + 1)


def trust(cases, days, spread, full_cases=TRUST_CASES, full_days=TRUST_DAYS):
    """0-100: how far repetition backs a finding. evidence = the mean of (cases - 1) / (full_cases - 1)
    and (days - 1) / (full_days - 1), each at most 1; agree = 1 - spread / TRUST_SPREAD, at least 0;
    trust = 100 * evidence * (TRUST_FLOOR + (1 - TRUST_FLOOR) * agree), rounded. One case, or all on
    one day, adds nothing of its kind: a single case is 0, never firm."""
    if cases < 2:
        return 0
    weight = (min(1, (cases - 1) / (full_cases - 1)) + min(1, (max(days, 1) - 1) / (full_days - 1))) / 2
    agree = max(0.0, 1 - max(0.0, spread) / TRUST_SPREAD)
    return round(100 * weight * (TRUST_FLOOR + (1 - TRUST_FLOOR) * agree))


def step(value):
    """a trust as its step: "firm", "medium" or "low" """
    return "firm" if value >= FIRM else "medium" if value >= MAYBE else "low"


def quartiles(values):
    """(lower quartile, middle, upper quartile), the inclusive way (within the values)"""
    values = sorted(values)
    if len(values) == 1:
        return values[0], values[0], values[0]
    low, mid, high = quantiles(values, n=4, method="inclusive")
    return low, mid, high


def spread(values):
    """(upper quartile - lower quartile) / middle; 0 for fewer than two"""
    if len(values) < 2:
        return 0.0
    low, mid, high = quartiles(values)
    return (high - low) / mid if mid else 0.0


def dear_enough(buy, sell):
    return sell * (100 - CUT) >= buy * (100 + FLIP_RISE)


def pair(buys, rows, used):
    """Probable flips: [(buy, sell)] as rows, for these buys (bought lives with a price, of one key),
    taken in the order they ended, each with the earliest fresh auction of rows that came up in a
    later list within FLIP_HOURS, dear enough, with no other auction of rows at its price or dearer up
    in that list, and not in a flip yet (used: IDs in flips already; those paired here are added).
    rows must hold every life of the key up in that time (the check of what was up)."""
    sells = sorted((r for r in rows if r[FRESH] and r[PRICE]), key=lambda r: (r[FIRST], r[ID]))
    times = [r[FIRST] for r in sells]
    priced = sorted((r for r in rows if r[PRICE]), key=lambda r: (r[FIRST], r[ID]))
    starts = [r[FIRST] for r in priced]
    found = []
    for buy in sorted(buys, key=lambda r: (r[ENDED], r[ID])):
        if buy[ID] in used:
            continue
        low = bisect.bisect_right(times, buy[ENDED])
        high = bisect.bisect_right(times, buy[ENDED] + FLIP_HOURS * 3600)
        for sell in sells[low:high]:
            if sell[ID] in used or not dear_enough(buy[PRICE], sell[PRICE]):
                continue
            at = sell[FIRST]
            crowded = any(
                o[PRICE] >= sell[PRICE] and (o[ENDED] is None or o[ENDED] > at) and o[ID] != sell[ID]
                for o in priced[:bisect.bisect_right(starts, at)]
            )
            if crowded:
                continue
            used.update((buy[ID], sell[ID]))
            found.append((buy, sell))
            break
    return found


def flip_evidence(buy, sell):
    """(buy price, sell price, buy day, done, wait) of a pair"""
    done = sell[FATE] == "bought"
    return buy[PRICE], sell[PRICE], buy[ENDED] // DAY, done, sell[ENDED] - sell[FIRST] if done else None


def add_ended(ev, row):
    """an ended life's part of its key's evidence (its fate's: bought, ran out)"""
    day = row[ENDED] // DAY
    if row[FATE] == "bought" and row[PRICE]:
        ev["bought"].append((row[PRICE], day, row[ENDED] - row[FIRST] if row[FRESH] else None))
    elif row[FATE] == "expired" and row[SAFE]:
        ev["ranout"].append((row[PRICE], day))


def add_seen(ev, n, lists, first, last):
    seen = ev["seen"]
    seen[0] += n
    seen[1] += lists
    seen[2] = first if seen[2] is None else min(seen[2], first)
    seen[3] = last if seen[3] is None else max(seen[3], last)


def evidence_from_rows(rows, start_day):
    """{key: evidence} from full lives (all of them, as if never compacted): the same as
    Store.lives_evidence gives from the folded days, the flips kept and the lives not folded yet"""
    by_item = {}
    for row in rows:
        by_item.setdefault(row[ITEM], []).append(row)
    found = {}
    for item, mine in by_item.items():
        ev = evidence()
        lists = set()
        for row in mine:
            if row[ENDED] is not None and row[ENDED] // DAY >= start_day:
                add_ended(ev, row)
            if row[FRESH] and row[FIRST] // DAY >= start_day:
                add_seen(ev, 1, 0, row[FIRST], row[FIRST])
                lists.add(row[FIRST])
        ev["seen"][1] = len(lists)
        buys = [r for r in mine if r[FATE] == "bought" and r[PRICE]]
        ev["flips"] = [flip_evidence(b, s) for b, s in pair(buys, mine, set()) if b[ENDED] // DAY >= start_day]
        if ev["bought"] or ev["ranout"] or ev["flips"] or ev["seen"][0]:
            found[item] = ev
    return found


def _priced(bought):
    """the price fields of bought evidence, {} under the minimum"""
    days = {day for _, day, _ in bought}
    if len(bought) < MIN_BOUGHT or len(days) < MIN_BOUGHT_DAYS:
        return {}
    prices = [price for price, _, _ in bought]
    low, mid, high = quartiles(prices)
    return {"bought": len(bought), "bought_days": len(days), "mid": round(mid), "low": round(low), "high": round(high),
            "trust": trust(len(bought), len(days), spread(prices))}


def _seen(seen):
    found = {}
    if seen[0]:
        found["seen"] = seen[0]
        if seen[1] >= MIN_SEEN:
            found["seen_gap_h"] = round((seen[3] - seen[2]) / (seen[1] - 1) / 3600)
    return found


def common(ev, days):
    """whether a key was posted more than FLIP_POSTS_DAY times a day on the mean over the days covered"""
    return ev["seen"][0] > FLIP_POSTS_DAY * max(1, days)


def finding(ev, days):
    """What a key's evidence says over the `days` covered (fields as FIELDS; those without a finding
    left out); None when it says nothing (no finding and never seen posted). Prices copper per unit,
    waits whole hours, counts of guesses ("bought" is bought?)."""
    found = _priced(ev["bought"])
    if found:
        waits = [wait for _, _, wait in ev["bought"] if wait is not None]
        if len(waits) >= MIN_WAITS:
            found["wait_h"] = round(median(waits) / 3600)
    if ev["ranout"]:
        found["ranout"] = len(ev["ranout"])
        priced = sorted((price, day) for price, day in ev["ranout"] if price)
        for at, (price, _) in enumerate(priced):
            band = [p for p in priced[at:] if p[0] * 100 <= price * (100 + RANOUT_BAND)]
            if len(band) >= MIN_RANOUT:
                found["ranout_low"] = price
                found["ranout_trust"] = trust(len(band), len({day for _, day in band}), spread([p for p, _ in band]))
                break
    made = ev["flips"]
    done = [f for f in made if f[3]]
    if len(done) >= MIN_FLIPS_DONE and not common(ev, days):
        buy_mid = median(f[0] for f in done)
        sell_mid = median(f[1] for f in done)
        # (flips not completed yet back it too, when their prices are like its)
        similar = [f for f in made if abs(f[0] - buy_mid) * 100 <= buy_mid * FLIP_SIMILAR and abs(f[1] - sell_mid) * 100 <= sell_mid * FLIP_SIMILAR]
        scatter = (spread([f[0] for f in made]) + spread([f[1] for f in made])) / 2
        found.update(flips_done=len(done), flip_similar=len(similar), flip_buy=round(buy_mid), flip_sell=round(sell_mid),
                     flip_wait_h=round(median(f[4] for f in done) / 3600),
                     flip_trust=trust(len(similar), len({f[2] for f in similar}), scatter, TRUST_FLIP_CASES, TRUST_FLIP_DAYS))
    found.update(_seen(ev["seen"]))
    if not found:
        return None
    return {name: found[name] for name in FIELDS if name in found}


def base_finding(evs):
    """A pooled finding of the variants of one item ID ({key: evidence}, keys "id" and "id:…" of one
    ID only): the bought prices of all its keys together (fields as BASE_FIELDS; keys: how many keys had
    a bought end), only when 2 keys or more had one, the minimum is reached and their prices agree
    (spread POOL_SPREAD or less); None otherwise. Appearances summed (lists of two keys counted apart)."""
    bought = [b for ev in evs.values() for b in ev["bought"]]
    keys = sum(1 for ev in evs.values() if ev["bought"])
    if keys < 2 or spread([price for price, _, _ in bought]) > POOL_SPREAD:
        return None
    found = _priced(bought)
    if not found:
        return None
    found["keys"] = keys
    pooled = evidence()
    for ev in evs.values():
        if ev["seen"][0]:
            add_seen(pooled, *ev["seen"])
    found.update(_seen(pooled["seen"]))
    return {name: found[name] for name in BASE_FIELDS if name in found}


def base_of(item):
    return item.split(":")[0]


def order(item):
    """the order keys are read in, those of one item ID together"""
    base = base_of(item)
    return (int(base) if base.isdigit() else -1, base, item)


def rank(found):
    """how much a finding stands on, to rank by (the most first): the ends and flips it counts, then
    the new auctions it came up with"""
    return (found.get("bought", 0) + found.get("ranout", 0) + found.get("flips_done", 0), found.get("seen", 0))


def findings(stream, days, most=None, most_seen=None, most_bases=None):
    """({key: finding}, {item ID: pooled finding}) of (key, evidence) as Store.lives_evidence gives them
    (all keys of one item ID one after another; days: the days covered). Kept: keys with a finding of
    prices (PRICED), the `most` that stand on most; of the rest, keys with a mean gap (seen_gap_h), the
    `most_seen` that came up most; pooled IDs, the `most_bases` with most bought (None: all). Bounded
    while read: no more is held than the bounds and one item ID's keys."""
    priced, seen_only, bases = [], [], []

    def keep(heap, bound, score, key, value):
        entry = (score, key, value)
        if bound is None:
            heap.append(entry)
        elif bound > 0:
            if len(heap) < bound:
                heapq.heappush(heap, entry)
            elif entry[:2] > heap[0][:2]:
                heapq.heapreplace(heap, entry)

    def close(base, evs):
        for key, ev in evs.items():
            found = finding(ev, days)
            if not found:
                continue
            if any(name in found for name in PRICED):
                keep(priced, most, rank(found), key, found)
            elif "seen_gap_h" in found:
                keep(seen_only, most_seen, found["seen"], key, found)
        pooled = base_finding(evs)
        if pooled:
            keep(bases, most_bases, pooled["bought"], base, pooled)

    base, evs = None, {}
    for key, ev in stream:
        if base_of(key) != base:
            if evs:
                close(base, evs)
            base, evs = base_of(key), {}
        evs[key] = ev
    if evs:
        close(base, evs)
    return {key: value for _, key, value in priced + seen_only}, {key: value for _, key, value in bases}


def fate_sql():
    """the fate of an open life that is missing from the list, as SQL (Store.add_lives): :at the list's
    time, :prev the list before's, :near 1 when that is MOST_GAP or less earlier"""
    cases = ["WHEN :near = 0 OR last_at != :prev THEN 'unknown'"]
    for code, (low, high) in sorted(TIME_LEFT.items()):
        cases.append(f"WHEN left_last = {code} AND {high} <= :at - last_at + {SLACK} THEN 'expired'")
        cases.append(f"WHEN left_last = {code} AND {low} > :at - last_at + {SLACK} THEN 'taken'")
    return "CASE " + " ".join(cases) + " ELSE 'unknown' END"
