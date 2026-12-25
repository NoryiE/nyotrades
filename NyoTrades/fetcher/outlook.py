"""An outlook on a house's market, from what the store holds: for the addon's start page.

Nothing here knows what will happen. It says what is: how prices stand against the days before, what
moved most, how much is listed, and which items are cheap against their own past while they sell and
were steady before (picks: candidates to buy and hold, on the plain guess that such a price comes back;
Store.judge_picks holds that guess against what came).
"""

import math
from statistics import median

import deals
from store import week_level

# an item counts as traded with so many units in so many auctions at so many copper or more, and where
# Forever AH knows it, so many leaving the lists a day
UNITS, LISTINGS, COPPER, SOLD = 10, 5, 20, 2
# the days a usual price is taken over, and how many of them must have one
WEEK, WEEK_LEAST = 7, 3
# a mover is so far from its usual price and leaves the lists so often a day (what hardly sells moves
# by one odd listing); so many are named each way. An index needs so many items to say anything
MOVED, MOVER_SOLD, MOST_MOVERS, INDEX_LEAST = 0.15, 10, 5, 200
# (and its week before was steady: the upper quarter at most so many times the lower. A price that
# jumps about every day has no usual one to move from)
MOVER_STEADY = 1.6
# while the store's own past of an item is short, Forever AH's stands in for it: its price over 60 days
# as the past price, steady when its market value of late is within this share of that
KNOWN_STEADY, KNOWN_DAYS = 0.25, 14
# a pick: the days before the last PICK_SKIP its past is taken over and how many must have a price; at
# most this share of that past's price; the past's upper quarter at most so many times its lower; so
# many leaving the lists a day; at most so many times as many listed anew as leave; so many copper or more
PICK_DAYS, PICK_SKIP, PICK_LEAST = 30, 3, 7
PICK_UNDER, PICK_STEADY, PICK_SOLD, PICK_RISING, PICK_COPPER, MOST_PICKS = 0.8, 1.4, 5, 1.25, 50, 8
# (under this share of its past it is no dip: the item lost its worth, or the two prices are not of the same thing)
PICK_FLOOR = 0.3
# what turns over most a day (its price times what leaves the lists a day), so many items: the addon
# picks the goods out of them and sorts them by the profession they come from, which only the game knows
MOST_TRADE = 600
# the level of prices day by day, over so many days: each traded item's price of a day against the
# middle of its own prices in those days (it needs so many of them), and of those the middle one
LEVEL_DAYS, LEVEL_LEAST = 30, 2
# against yesterday an item rose or fell when its price is this share off
BREADTH = 0.02


# The week in its slots (store.slot_of: the weekday and the quarter of the day): a slot counts for an
# item with so many lists read in it (one week gives six), an item with so many such slots. Its prices
# by the lists rated in a slot (so many of them too): each list's market against the item's level of
# the week before it (Store weekly), never the markets themselves, which a level falling or rising
# over the weeks would make dear early in the week and cheap late in it
SLOTS, SLOT_LISTS, SLOT_LEAST = 28, 8, 14

# The weekly plan (week_plan): per item its market of each UTC day (the store's day history, by the UTC
# day as all of it; not the slots' local clock, which the day history does not keep) against the level
# of the PLAN_WINDOW days centred on it (store.week_level: the mean of their logarithms, odd days held
# in): each weekday once, so the level has no weekday of its own and follows the price as it falls or
# rises. A day without a market on all of them (those within three days of either end, and next to a
# day without one) is left out, not taken against fewer days: a level short of a weekday leans to the
# others. A weekday's ratio is thus against the mean of the week: a dip on two days lifts the other
# five a little (15 % on the weekend: the weekdays some 5 % over, the weekend 11 % under)
PLAN_WINDOW = 7
# a weekday counts for an item with so many weeks that have a ratio for it
PLAN_WEEKS = 3
# a day really was under (over) its level when its ratio was this share off it; the cheap (dear) day
# stands when its middle ratio is that far off and it was so in this share of its weeks at least (and in
# PLAN_WEEKS of them): with three weeks in all of them, with four in three
PLAN_EDGE, PLAN_SHARE = 0.05, 0.75
# and the day must stand clear of how the item's days stray (_clear): of seven weekdays the cheapest is
# always somewhat under, and on noise alone, days straying by 6 %, one item in five finds a weekday 5 %
# under in 3 of 4 weeks. The mean of the logarithms of the day's ratios so many times its standard
# error off the level (the spread of each weekday's weeks about their mean, all weekdays pooled, which
# needs so many to tell it by). Made-up noise of 2-8 % a day then gives a plan to some 1 item in 1000
# with three weeks, 1 in 2500 with four; a 15 % weekend dip on days straying 4 % is found in 19 of 20
# items with four weeks, 10 % in 2 of 5: a weak pattern is missed rather than a false one told
PLAN_CLEAR, PLAN_FREE = 5, 10
# a cycle (bought at the cheap day's market, sold at the dear day's after the house's cut, deals.CUT)
# made it with this share over its cost (the addon's deals ask as much)
PLAN_MARGIN = 0.10
# only items that leave the lists so many units a day (Forever AH's sold, else the store's flow of gone)
# and whose middle market over the days is so many copper at least, as the picks ask; so many at most,
# those that stand on most weeks first, then by the middle gain times what turns over a day (price
# times units), then by what turns over
PLAN_SOLD, PLAN_COPPER, PLAN_MOST = PICK_SOLD, PICK_COPPER, 300


def traded(current):
    """the items of what is listed now that count as traded"""
    return {
        item for item, (market, _, units, listings) in current.items()
        if ":" not in item and units >= UNITS and listings >= LISTINGS and market >= COPPER
    }


def _slots(rows, items):
    """{item: {slot: (mean ratio to its level or None, units gone per list)}} of the slots read enough"""
    by = {}
    for item, slot, lists, market, gone, rated, ratio in rows:
        if lists >= SLOT_LISTS and market > 0 and (items is None or item in items):
            price = ratio / rated / 1000 if rated >= SLOT_LISTS and ratio > 0 else None
            by.setdefault(item, {})[slot] = (price, gone / lists)
    return by


def _priced(slots):
    """{slot: the item's price there against its mean over the slots}, with SLOT_LEAST slots rated; else {}"""
    priced = {slot: price for slot, (price, _) in slots.items() if price is not None}
    if len(priced) < SLOT_LEAST:
        return {}
    usual = sum(priced.values()) / len(priced)
    return {slot: price / usual for slot, price in priced.items()}


def times(rows, items=None):
    """rows: (item, slot, lists read, sum of their markets, sum of the units gone, lists rated, sum of
    their ratios in thousandths) of the store's week (Store.week_rows); items: the items to go by (None:
    all). Returns (level, busy), each a value per slot of the week or None without enough: how prices
    stand in that slot against the item's own mean over the week (by the lists rated: each against the
    level of the week before it, moved to its time of day; the middle item's), and how much leaves the
    lists in it against the mean slot.

    busy is the units gone of every list summed over all the weeks read, not taken against a level:
    the store keeps no day by day level of what it measures there (the net fall of units between two
    lists; the daily flow counts units gone by the auctions' numbers, cancelled and run out ones too,
    another measure whose share of it moves with how much is posted). So a slot whose weeks were read
    while more was sold stands high for that alone: were the turnover to fall 20 % a week, Monday
    would read some 11 % over Sunday. busy may tell where a large gap lies (a slot two or three times
    another's), not name a weekday or time of day for a difference of tens of percent, nor say that
    more sells now than before"""
    ratios, left, counted = {}, {}, {}
    for slots in _slots(rows, items).values():
        if len(slots) < SLOT_LEAST:
            continue
        for slot, ratio in _priced(slots).items():
            ratios.setdefault(slot, []).append(ratio)
        for slot, (_, gone) in slots.items():
            left[slot] = left.get(slot, 0) + gone
            counted[slot] = counted.get(slot, 0) + 1
    level = [median(ratios[slot]) if len(ratios.get(slot, ())) >= INDEX_LEAST else None for slot in range(SLOTS)]
    read = [slot for slot in range(SLOTS) if counted.get(slot, 0) >= INDEX_LEAST]
    mean = sum(left[slot] for slot in read) / len(read) if read else 0
    busy = [left[slot] / mean if slot in read and mean > 0 else None for slot in range(SLOTS)]
    return level, busy


def item_times(rows, items):
    """rows as for times; items: the items wanted. Returns {item: (level, busy)} for those with enough
    slots read: per slot of the week the item's price against its own mean over the week (by the lists
    rated, as for times; None for every slot with fewer than SLOT_LEAST slots rated), and what leaves
    the lists of it in that slot against its mean slot (None for a slot not read enough)."""
    out = {}
    for item, slots in _slots(rows, items).items():
        if len(slots) < SLOT_LEAST:
            continue
        priced = _priced(slots)
        left = sum(gone for _, gone in slots.values()) / len(slots)
        out[item] = (
            [priced.get(slot) for slot in range(SLOTS)],
            [slots[slot][1] / left if slot in slots and left > 0 else None for slot in range(SLOTS)],
        )
    return out


def _held(times, of):
    """whether a day was off its level in enough of its weeks (PLAN_WEEKS, PLAN_SHARE)"""
    return times >= max(PLAN_WEEKS, math.ceil(PLAN_SHARE * of - 1e-9))


def _stray(by):
    """how far an item's days stray from their weekday's mean, as a standard deviation of the logarithms
    of their ratios (each weekday's weeks about their own mean, pooled over every weekday with two or
    more); None with fewer than PLAN_FREE to tell it by (their count less one a weekday)"""
    squares, free = 0.0, 0
    for ratios in by.values():
        logs = [math.log(ratio) for ratio in ratios]
        mean = sum(logs) / len(logs)
        squares += sum((value - mean) ** 2 for value in logs)
        free += len(logs) - 1
    return math.sqrt(squares / free) if free >= PLAN_FREE else None


def _clear(ratios, stray):
    """whether a weekday's ratios stand PLAN_CLEAR standard errors off the level"""
    mean = abs(sum(math.log(ratio) for ratio in ratios) / len(ratios))
    return stray is not None and mean >= PLAN_CLEAR * stray / math.sqrt(len(ratios))


def weekday(day):
    """the weekday of a day number (Unix time / 86400; UTC): 1 Monday to 7 Sunday"""
    return (day + 3) % 7 + 1


def week_plan(history, first, last, sold, own=None):
    """The weekly plans (PLAN_WINDOW and the rest above): history {item: {day: market}}, of which the
    days first to last are taken (whole UTC days), and of those only the days in own (None: all; the
    days of the house's own lists, Store.own_days: a day the companion did not run holds another
    source's market, filled in, and is a day without one here); sold {item: units leaving the lists a
    day}. Returns (weeks, plans, days): weeks the whole weeks of days with a ratio (each day with all of
    its window, of own days);
    plans {item: {buy, sell (weekdays, 1 Monday), cheap, dear (the middle ratio of those weekdays to
    their level), cheap_weeks, dear_weeks (the weeks they were PLAN_EDGE under or over it), cheap_of,
    dear_of (the weeks with a ratio for them), cycles, made, gain (the middle gain after the cut; None
    without a cycle), sold, price (the middle market of the days), evidence (the weeks of the day that
    stands; of both, the more)}}, only for the items whose cheap or dear day stands (PLAN_EDGE,
    PLAN_SHARE, PLAN_CLEAR), the PLAN_MOST that stand on most. Of a side that does not stand all is
    None (buy, cheap, cheap_weeks, cheap_of; or sell, dear, dear_weeks, dear_of), and cycles, made, gain
    are None unless both stand: picked from the days left, the other day would be their chance extreme
    and its gain told too high; days, per weekday from Monday, the middle traded
    item's middle ratio (None without INDEX_LEAST items).

    The cycles are tested on the markets themselves, not the ratios: bought on every cheap weekday from
    first on, sold the dear weekday after it (1 to 6 days later, to last), both with a market; a level
    that fell meanwhile counts against it, as it would have in the game."""
    half = PLAN_WINDOW // 2
    rated_days = range(first + half, last - half + 1)
    if own is not None:
        rated_days = [day for day in rated_days if all(d in own for d in range(day - half, day + half + 1))]
    weeks = len(rated_days) // 7
    plans, profile = {}, {}
    for item, days in history.items():
        if sold.get(item, 0) < PLAN_SOLD:
            continue
        days = {day: market for day, market in days.items() if first <= day <= last and market > 0 and (own is None or day in own)}
        if not days or median(days.values()) < PLAN_COPPER:
            continue
        by = {}
        for day in rated_days:
            window = [days.get(d) for d in range(day - half, day + half + 1)]
            if None not in window:
                by.setdefault(weekday(day), []).append(days[day] / week_level(window))
        counted = {wd: ratios for wd, ratios in by.items() if len(ratios) >= PLAN_WEEKS}
        for wd, ratios in counted.items():
            profile.setdefault(wd, []).append(median(ratios))
        if len(counted) < 2:
            continue
        middle = {wd: median(ratios) for wd, ratios in counted.items()}
        # (as far as written, tenths of a percent: of days as cheap the first of the week, of days as
        # dear the soonest after it, the price level moving least in between)
        cheap = min(middle, key=lambda wd: (round(middle[wd], 3), wd))
        dear = max((wd for wd in middle if wd != cheap), key=lambda wd: (round(middle[wd], 3), -((wd - cheap) % 7)))
        under = sum(1 for ratio in counted[cheap] if ratio <= 1 - PLAN_EDGE)
        over = sum(1 for ratio in counted[dear] if ratio >= 1 + PLAN_EDGE)
        stray = _stray(by)
        low = middle[cheap] <= 1 - PLAN_EDGE and _held(under, len(counted[cheap])) and _clear(counted[cheap], stray)
        high = middle[dear] >= 1 + PLAN_EDGE and _held(over, len(counted[dear])) and _clear(counted[dear], stray)
        if not (low or high):
            continue
        plan = {
            "buy": None, "sell": None, "cheap": None, "dear": None, "cheap_weeks": None, "dear_weeks": None,
            "cheap_of": None, "dear_of": None, "cycles": None, "made": None, "gain": None,
            "sold": sold[item], "price": median(days.values()), "evidence": max(under if low else 0, over if high else 0),
        }
        # (only the side that stands: the other day would be the chance extreme of the days left)
        if low:
            plan.update(buy=cheap, cheap=middle[cheap], cheap_weeks=under, cheap_of=len(counted[cheap]))
        if high:
            plan.update(sell=dear, dear=middle[dear], dear_weeks=over, dear_of=len(counted[dear]))
        if low and high:
            after = (dear - cheap) % 7
            gains = [
                days[day + after] * (100 - deals.CUT) / 100 / days[day] - 1
                for day in days if weekday(day) == cheap and day + after in days
            ]
            plan.update(cycles=len(gains), made=sum(1 for gain in gains if gain >= PLAN_MARGIN), gain=median(gains) if gains else None)
        plans[item] = plan
    best = sorted(plans, key=lambda item: (
        -plans[item]["evidence"], -(plans[item]["gain"] or 0) * plans[item]["price"] * plans[item]["sold"],
        -plans[item]["price"] * plans[item]["sold"], item))
    plans = {item: plans[item] for item in best[:PLAN_MOST]}
    days = [median(profile[wd]) if len(profile.get(wd, ())) >= INDEX_LEAST else None for wd in range(1, 8)]
    return weeks, plans, days


def turned(current, known, most):
    """the items listed now that turn over most a day (price times what leaves the lists a day, by
    Forever AH), so many at most, the most first"""
    by = sorted(
        ((-current[item][0] * sold, item) for item, (_, _, sold, _, _) in known.items() if item in current and sold > 0)
    )
    return [item for _, item in by[:most]]


def most_turned(current, known, most):
    """those items as a set"""
    return set(turned(current, known, most))


def _quartiles(values):
    values = sorted(values)
    return values[len(values) // 4], values[(3 * len(values)) // 4]


def make(current, history, today, known=None, flow=None, goods=None):
    """current: {item: (market, low, units, listings)}; history: {item: {day: market}}; known: {item:
    (market, historical, sold a day, days, vendor)} of Forever AH; flow: {item: (posted a day, gone a
    day)}; goods: the items that are goods (stackable wares; None: all are). Returns {index7, index1 (the middle traded item's price against its usual of the week before
    and against yesterday, as a ratio; None without enough), items, auctions, posted, gone (units a day
    over all items; None when not measured), up, down ([(item, ratio, market)]), picks ([(item, ratio,
    market, past price, sold a day)]), trade ([(item, ratio against its usual of the week before or
    None, market, sold a day)]: the goods that turn over most, the most first), level (a ratio for each of the last LEVEL_DAYS days, today the last:
    how prices stood that day against their usual over those days; None for a day without enough),
    rising, falling, compared (of the traded items with a price yesterday, how many rose and fell since),
    pick_from ({item: "days" or "known"} of the picks: the past price is the middle of the store's day history
    (PICK_LEAST of them), else Forever AH's historical; sold a day is Forever AH's either way)}."""
    known, flow = known or {}, flow or {}
    week, day, movers, picks, trade = [], [], [], [], []
    pick_from = {}
    ratios = {}
    for item, (market, _, units, listings) in current.items():
        if ":" in item or units < UNITS or listings < LISTINGS or market < COPPER:
            continue
        sold = known[item][2] if item in known else None
        if sold is not None and sold < SOLD:
            continue
        days = history.get(item, {})
        past = {d: days[d] for d in range(today - LEVEL_DAYS + 1, today + 1) if d in days and days[d] > 0}
        if len(past) >= LEVEL_LEAST:
            usual = median(past.values())
            for d, price in past.items():
                ratios.setdefault(d, []).append(price / usual)
        if today - 1 in days and days[today - 1] > 0:
            day.append(market / days[today - 1])
        before = [days[d] for d in range(today - WEEK, today) if d in days and days[d] > 0]
        ratio = None
        if len(before) >= WEEK_LEAST:
            ratio = market / median(before)
            week.append(ratio)
            low, high = _quartiles(before)
            if abs(ratio - 1) >= MOVED and high <= low * MOVER_STEADY and (sold is not None and sold >= MOVER_SOLD or not known):
                movers.append((item, ratio, market))
        if sold is not None and (goods is None or item in goods):
            trade.append((item, ratio, market, sold))
        if sold is None or sold < PICK_SOLD or market < PICK_COPPER:
            continue
        past = [days[d] for d in range(today - PICK_DAYS, today - PICK_SKIP + 1) if d in days and days[d] > 0]
        own = len(past) >= PICK_LEAST
        if own:
            usual = median(past)
            low, high = _quartiles(past)
            steady = high <= low * PICK_STEADY
        else:
            theirs, usual, _, seen, _ = known[item]
            steady = usual > 0 and seen >= KNOWN_DAYS and abs(theirs / usual - 1) <= KNOWN_STEADY
        posted, gone = flow.get(item, (0, 0))
        if steady and usual * PICK_FLOOR <= market <= usual * PICK_UNDER and posted <= max(gone, 1) * PICK_RISING:
            picks.append((item, market / usual, market, round(usual), sold))
            pick_from[item] = "days" if own else "known"
    movers.sort(key=lambda m: (m[1], m[0]))
    down = [m for m in movers if m[1] < 1][:MOST_MOVERS]
    up = [m for m in reversed(movers) if m[1] > 1][:MOST_MOVERS]
    # (the further under its past and the more it sells, the better; what sells in hundreds is not ten times as good)
    picks.sort(key=lambda p: (-(1 - p[1]) * min(p[4], 200) ** 0.5, p[0]))
    trade.sort(key=lambda t: (-t[2] * t[3], t[0]))
    return {
        "index7": median(week) if len(week) >= INDEX_LEAST else None,
        "index1": median(day) if len(day) >= INDEX_LEAST else None,
        "items": len(current),
        "auctions": sum(line[3] for line in current.values()),
        "posted": round(sum(f[0] for f in flow.values())) if flow else None,
        "gone": round(sum(f[1] for f in flow.values())) if flow else None,
        "up": up,
        "down": down,
        "picks": picks[:MOST_PICKS],
        "trade": trade[:MOST_TRADE],
        "rising": sum(1 for ratio in day if ratio >= 1 + BREADTH),
        "falling": sum(1 for ratio in day if ratio <= 1 - BREADTH),
        "compared": len(day),
        "pick_from": {item: pick_from[item] for item, *_ in picks[:MOST_PICKS]},
        "level": [
            median(ratios[d]) if len(ratios.get(d, ())) >= INDEX_LEAST else None
            for d in range(today - LEVEL_DAYS + 1, today + 1)
        ],
    }
