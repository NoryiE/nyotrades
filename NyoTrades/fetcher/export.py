"""Data.lua: what the addon reads at login and /reload.

    NyoTradesData = {schema, made, region, game, houses = {["Normal-Alliance"] = {...}}}
    game "forever" (houses by "Normal-Alliance") or "retail" (houses by "Realm-<connected realm number>",
    written into the Retail game's folder, bounded by retail_caps, without TSM's or Forever AH's figures)
    a house: id, mode, side (Forever's; a Retail house: realms = {the numbers of the realms that share it},
             which the addon finds its house by, GetRealmID),
             at        when its lists were made (Unix seconds)
             histFrom  the day number (Unix time / 86400, whole) of the first day of every history
             items[key] = "market,low,units,listings|d1,d2,..."
             deals     {"key|rest|price,units;price,units|sat", ...}: the offers of its lists (deals.py), the
                       most profitable first; rest is the market of the listings above the lot, the
                       pairs the lot's units by price, cheapest first; sat the hours the item has
                       been listed at the lot's mean unit price or under it (Store.sat); after it,
                       where the item's earlier offers were judged (Store.judge_offers), "|took/judged":
                       for how many of them the price held. With neither, both are left off; sat is
                       there whenever the record is
             knownAt   when Forever AH's figures were read (Unix seconds); not there without them
             known[id] = "market,historical,sold,days,vendor": what Forever AH knows of the item
                       (known.py); sold in tenths a day
             tsmAt, tsmRegionAt   the updatedAt of TradeSkillMaster's file of the house and of the
                       region's (Unix seconds); there with tsm only
             tsm[id] = "market,mean,recent,paid,sold,rate": what TradeSkillMaster's public files say
                       of the item (tsm.py; pricing data from TradeSkillMaster), the figures the addon
                       otherwise asks TSM in the game for: market value, historical and recent of the
                       house, copper; what sold for, copper, how many sold a day and the share of
                       auctions that sold, in thousandths, of the region. Empty where a file has
                       nothing or the figure rounds to 0 (a share under 0.0005): to the addon 0 and
                       nothing are the same, as TSM's own figures count only over 0; the empty
                       ones at the end left off. Only items the house has in items,
                       and only for a house with a file of its own (Blackwater has none)
             flow[key] = "posted,gone": the units of the item listed anew a day and the units gone a
                       day (sold, cancelled or run out), in tenths, over the last days (Store.flow);
                       only items with either, and not there before enough was measured
             more[key] = "u1,…,u30|posted,gone|t0,…,t27|b0,…,b27": more of the MORE items that turn
                       over most a day, for their supply and demand over time: the units listed
                       on each of the last 30 days (today the last; empty for a day without); the
                       units listed anew and gone a day in the week before the last (in tenths; as
                       flow, which is of the last week; empty where not measured); and per slot of
                       the week (as times and busy of the outlook) the item's price against its own
                       mean (each list taken against the item's level of the week before it, so a
                       level falling over the weeks makes no weekday cheap) and what leaves the
                       lists of it against its mean slot, in tenths of a percent (both empty without
                       enough lists read; the prices all empty while fewer than outlook.SLOT_LEAST
                       slots have enough lists rated). What leaves the lists is not taken against
                       a level (outlook.times says what it may not be used to say)
             outlook   the market as a whole (outlook.py): index7, index1 (the middle traded item's price
                       against its usual of the week before and against yesterday, in tenths of a
                       percent up or down; not there without enough to say), items, auctions,
                       posted, gone (units a day over all items, where measured), rose, judged (of
                       the picks of earlier days that could be judged, how many rose: Store.judge_picks),
                       up, down {"key,change,market"} (what moved most against its usual price, the
                       change in tenths of a percent), picks {"key,change,market,past,sold"} (what is
                       cheap against its own past, sells and was steady; sold in tenths a day),
                       trade {"key,change,market,sold"} (what turns over most a day, the most
                       first; the change against the week before empty where there is none yet),
                       level "v1,v2,…" (how prices stood on each of the last 30 days, today the last,
                       in tenths of a percent of their usual over those days; empty without enough),
                       rising, falling, compared (of the traded items with a price yesterday, how many
                       rose and fell since), supply "v1,v2,…" (the units listed over all items on
                       each of the last 30 days, today the last; empty for a day without a list),
                       postedDays, goneDays "v1,v2,…" (the units listed anew and gone on each of
                       those days, where measured long enough), times, busy "v0,…,v27" (per slot of
                       the week, Monday's night the first and four a day, by the fetcher's clock:
                       prices against the week's mean, each list against its item's level of the
                       week before it and moved to its time of day, and what leaves the lists
                       against the mean slot, in tenths of a percent; empty without enough lists
                       read and rated). busy is not taken against a level: see outlook.times for
                       what it may not be used to say
             weekly    the weekly plans (outlook.week_plan has the rules; worked out once a UTC day):
                       {weeks, least, since, days, items = {[key] = "v1,…"}}, there for every house
                       with a day history, items empty when none qualifies. Days are UTC days, and
                       only days of the house's own lists (a day the companion did not run, filled
                       in from Forever AH, counts as a day without a market)
                       weeks: the whole weeks of days the findings rest on (days with a ratio: each
                       against the level of the 7 days centred on it, all 7 the house's own, so the
                       first and last 3 days have none); least: the weeks a weekday needs
                       (outlook.PLAN_WEEKS); since: the day number of the first day used (the
                       first of the last 35 days, yesterday the last, with a list of the house's
                       own; not there without one); days "v1,…,v7": Monday first, of the items
                       that sell enough and cost enough (below) the middle one's middle ratio of
                       that weekday, in tenths of a percent up or down from its level (empty
                       without enough items)
                       items[key], by position, whole numbers, empty where there is none, empty
                       ones at the end left off:
                        1 buy          the cheap weekday (1 Monday, 7 Sunday), only where it stands
                        2 sell         the dear weekday (of the others), only where it stands
                        3 cycles       only where both stand: past buys on the buy weekday with a
                                       market then and on the first sell day after (1 to 6 days)
                        4 made         of them, those that made PLAN_MARGIN (10 %) after the cut
                        5 gain         the middle gain of the cycles after the cut, tenths of a
                                       percent (may be under 0); empty without a cycle
                        6 cheap, 7 dear   the middle ratio of the buy (sell) weekday to its level,
                                       tenths of a percent up or down, each only where its day
                                       stands (the level is the mean of the week: a dip on two
                                       days lifts the other five a little, a 15 % weekend dip
                                       reads -110 there and +48 on the other days)
                        8 cheapWeeks, 9 dearWeeks   the weeks the buy (sell) day was
                                       outlook.PLAN_EDGE (5 %) or more under (over) its level
                       10 cheapOf, 11 dearOf   the weeks with a ratio for those weekdays
                       A day stands with its middle ratio 5 % under (over) the level, in at least
                       PLAN_WEEKS and 3/4 of its weeks so, and clear of how the item's days stray
                       (outlook.PLAN_CLEAR). Only one side standing ("Saturdays are clearly cheap")
                       is told without a plan: the other day would be the chance extreme of the
                       days left, and its gain would be told too high; so cycles, made and gain
                       only with both. A key is there only where a side stands; it is missing
                       also while weeks is under least, for an item leaving the lists under
                       outlook.PLAN_SOLD (5) units a day (Forever AH's sold, else the store's flow
                       of units gone: export.plan_sold), with a middle market under
                       outlook.PLAN_COPPER (50) copper, and beyond the outlook.PLAN_MOST (300) kept
                       (those standing on most weeks first). So a missing key says nothing of the
                       item's week: the addon tells "no clear pattern" only where weeks >= least
                       and it knows the item sells and costs enough, and never more than that
             lives     what the lives of single auctions of its item list say (lives.py has the rules
                       and what each figure stands on; worked out every LIVES_HOURS), not there before
                       its first item list was followed:
                       {days, since, items = {[key] = "v1,…"}, bases = {[id] = "v1,…"}}
                       since: when the program began to follow them (Unix seconds); days: the whole UTC
                       days the findings cover (today the last; from since's day, at most
                       lives.KEEP_FOUND_DAYS)
                       items[key], by position (lives.FIELDS), whole numbers, empty where there is no
                       finding, empty ones at the end left off:
                        1 seen         new auctions seen posted
                        2 seen_gap_h   mean hours between the lists they came up in
                        3 bought       auctions probably bought (bought?)
                        4 bought_days  on so many UTC days
                        5 mid, 6 low, 7 high   middle, lower and upper quartile of their unit prices
                        8 trust        of 3-7, 0-100
                        9 wait_h       middle hours on the list before bought
                       10 ranout       auctions that probably ran out unsold (last seen under 30 min
                                       left, no bid placed)
                       11 ranout_low   the lowest unit price at which they repeatedly did
                       12 ranout_trust of 11
                       13 flips_done   probable flips by others completed (bought, listed again dearer,
                                       bought again)
                       14 flip_similar flips, done or not, at prices like theirs
                       15 flip_buy, 16 flip_sell   middle unit prices of the completed ones
                       17 flip_wait_h  middle hours the dearer auction stood before bought
                       18 flip_trust   of 13-17
                       Only keys with 5, 11 or 15 (LIVES_ITEMS, those that stand on most), and of the
                       others LIVES_SEEN with 2 (those posted most). bases[id], by position
                       (lives.BASE_FIELDS): 1 keys (variants with a sale), 2 seen, 3 seen_gap_h,
                       4 bought, 5 bought_days, 6 mid, 7 low, 8 high, 9 trust, as above, of the item
                       ID's variants pooled, only where their prices agree (LIVES_BASES). Prices copper
                       per unit; trust 70 and over firm, 40 and over medium, else low
             dailyFrom the day number (Unix time / 86400, UTC) of the first of the DAILY_DAYS days of
                       daily, today the last: its own, not histFrom
             dailyHours {items = "h1,…", commodities = "h1,…"}: per day from dailyFrom, the tenths of an
                       hour that kind of list was measured (lists MOST_GAP or less apart; the seconds
                       between two lists count to the UTC day of the later one); empty for a day
                       measured under DAILY_SECONDS (never 0), empty ones at the end left off. Today's
                       is so far
             daily[key] = "k|u1,…|p1,…|g1,…": per day from dailyFrom (today the last, so far), empty
                       ones at the end of each part left off: k the kind of list ("i" items, "c"
                       commodities); u the units listed (the day's mean of its lists; empty without
                       one; the whole part empty for the items of more, whose first part has the same
                       days); p the units listed anew, g the units gone (sold, cancelled or run out) in
                       the hours dailyHours names for k: empty where that day is empty there, 0 where
                       measured and none went. For the DAILY_ITEMS items of items with most listed
                       anew and gone in the days measured, DAILY_LEAST at least
    key      the item ID, or "id:bonus" for gear with a random ending
    market, low, units, listings   as listed now (market.Line); empty when the item is not listed now
    d1, d2…  the market of each day from histFrom on, empty for a day without one; days at the end
             without one are left off

Everything is text the addon splits only for the item it is asked about, so loading the file costs the
game no more than reading it. The items are written in blocks, each a function of its own: Lua allows
one function only so many constants.
"""

import math
import os
import re
import time

import game
import lives
import outlook
from store import DAILY_READ_DAYS

SCHEMA = 1
BLOCK = 5000
# so many items get more written of them (their supply day by day, their week): those that turn over most
MORE = 3000
REPLACE_TRIES = 5
# the item keys with a finding of prices, the keys only seen coming up and the pooled item IDs the
# lives carry at most (lives.findings: those that stand on most)
LIVES_ITEMS = 3000
LIVES_SEEN = 500
LIVES_BASES = 1000
# what a key the lives or the daily flow write may be (any other is left out: it goes into Lua's text)
KEY = re.compile(r"[0-9:]+")
# the days of the daily flow (the outlook's, as h.more's units listed, which it leaves to h.more); the
# items it carries at most; the units listed anew and gone an item needs in them; the seconds a day must
# have been measured to say anything (estimates)
DAILY_DAYS = outlook.LEVEL_DAYS
DAILY_ITEMS = 3000
DAILY_LEAST = 3
DAILY_SECONDS = 3600
# hours the last lives worked out stand in for ones that could not be (then they are left out)
LIVES_STALE_HOURS = 48
# hours what the lives say is kept before it is worked out anew (seconds over months of lives: as
# Forever AH's figures, fetch.KNOWN_HOURS; findings over months move little in hours)
LIVES_HOURS = 6
# the weekly plans are worked out once a UTC day: they stand on whole days up to yesterday, and nothing
# new comes in a day (what turns over a day moves them little); the last worked out stands in for ones
# that could not be, LIVES_STALE_HOURS
# the highest of TSM's figures written (tsm.py bounds what it reads far under this)
MOST_FIGURE = 10 ** 13


def write(path, store, source, houses, region, now, history_days, most_deals=600, with_tsm=True, seen=None):
    """Writes path anew for these houses (with_tsm: with TradeSkillMaster's figures). Returns {house
    key: items written}. seen: a dict that gets, per house key, the figures h.outlook was written from
    (outlook_figures, with at and today), for the companion's page"""
    return write_parts(path, [(store, house) for house in houses], source, region, now, history_days, most_deals, with_tsm, seen)


# a Retail Data.lua's bounds, so that it stays near Forever's some 8 MB with MOST_REALMS (markets.py) realms:
# the items (h.items) of all its houses together and of one house at most, and per house the items h.more,
# h.daily and h.lives carry at most (Forever's: MORE, DAILY_ITEMS, LIVES_ITEMS, no bound on the items)
RETAIL_ITEMS, RETAIL_HOUSE_ITEMS = 24_000, 12_000
RETAIL_MORE = RETAIL_DAILY = RETAIL_LIVES = 1_500


def retail_caps(houses):
    """the bounds of a Retail Data.lua of so many houses: {"items", "more", "daily", "lives"}"""
    return {"items": min(RETAIL_HOUSE_ITEMS, RETAIL_ITEMS // max(1, houses)), "more": RETAIL_MORE, "daily": RETAIL_DAILY, "lives": RETAIL_LIVES}


def chosen_items(store, house, current, history, now, most_deals, most):
    """the item keys of a house a bounded Data.lua carries (most at most): those with an offer first (the
    most profitable first), then those that turn over most a day in copper (units gone a day, the store's
    flow, times the market), then those with most units listed; the rest is left out"""
    offers = [item for item, _, _ in store.offers(house, most_deals)]
    flows = store.flow(house, now)

    def turnover(item):
        line = current.get(item)
        return (flows[item][1] if item in flows else 0) * (line[0] if line else 0)

    rest = sorted(set(current) | set(history), key=lambda item: (-turnover(item), -(current[item][2] if item in current else 0), item))
    return set(list(dict.fromkeys(offers + rest))[:most])


def write_parts(path, parts, source, region, now, history_days, most_deals=600, with_tsm=True, seen=None, caps=None):
    """Writes path anew for these houses, each of its own store ([(store, house)]: Forever's all of one,
    Retail's one a realm). caps (retail_caps; None: no bound, as Forever's): what each house carries at
    most. The house's line names it by the game's house_fields. Returns {house key: items written}."""
    today = now // 86400
    counts = {}
    out = [
        "-- Written by NyoTrades' fetcher; made anew on every run. Do not edit.",
        f'NyoTradesData = {{schema = {SCHEMA}, made = {now}, region = "{region}", game = "{source.name}", houses = {{}}}}',
    ]
    profile = game.GAMES.get(source.name, game.CURRENT)
    for store, house in parts:
        current, at = store.current(house.id, source.KINDS)
        if at is None:
            continue
        from_day = history_from(store, house.id, today, history_days)
        history = store.history(house.id, from_day, today)
        keep = None if caps is None else chosen_items(store, house.id, current, history, now, most_deals, caps["items"])
        items = _items(current, history, from_day, today, keep)
        counts[house.key] = len(items)
        out += [
            "do",
            f'local h = {{id = {house.id}, {profile.house_fields(house)}, at = {at}, histFrom = {from_day}, items = {{}}}}',
            f'NyoTradesData.houses["{house.key}"] = h',
            "local t, block = h.items",
        ]
        # (not "(function() ... end)()": at the start of a line Lua 5.1 reads that as a call of the line before)
        for start in range(0, len(items), BLOCK):
            out.append("block = function()")
            out += [f't["{key}"]="{value}"' for key, value in items[start:start + BLOCK]]
            out.append("end")
            out.append("block()")
        out.append("h.deals = {")
        record = store.record(house.id)
        for item, rest, tiers in store.offers(house.id, most_deals):
            sat = store.sat(house.id, item, _mean(tiers))
            if item in record:
                out.append(f'"{item}|{rest}|{tiers}|{sat}|{record[item][0]}/{record[item][1]}",')
            else:
                out.append(f'"{item}|{rest}|{tiers}|{sat}",' if sat else f'"{item}|{rest}|{tiers}",')
        out.append("}")
        known = store.known(house.id)
        if known:
            out += [f"h.knownAt = {store.known_at(house.id)}", "h.known = {}", "t = h.known"]
            for start in range(0, len(known), BLOCK):
                out.append("block = function()")
                out += [
                    f't["{item}"]="{value},{historical},{round(sold * 10)},{days},{vendor}"'
                    for item, value, historical, sold, days, vendor in known[start:start + BLOCK]
                ]
                out.append("end")
                out.append("block()")
        # (TSM's figures are an extra: a store that cannot give them leaves them out, never the file)
        try:
            figures = _tsm(store, house.id, region, items) if with_tsm else []
            realm, whole = (store.tsm_file(f"realm {house.id}"), store.tsm_file(f"region {region}")) if figures else (None, None)
        except Exception:
            figures = []
        if figures:
            out += [f"h.{name} = {state['updated']}" for name, state in (("tsmAt", realm), ("tsmRegionAt", whole))
                    if state and isinstance(state["updated"], int) and 0 < state["updated"] < 2 ** 40]
            out += ["h.tsm = {}", "t = h.tsm"]
            for start in range(0, len(figures), BLOCK):
                out.append("block = function()")
                out += [f't["{item}"]="{value}"' for item, value in figures[start:start + BLOCK]]
                out.append("end")
                out.append("block()")
        flows = store.flow(house.id, now)
        found = outlook_figures(store, house.id, current, history, today, {row[0]: row[1:] for row in known}, flows)
        if seen is not None:
            seen[house.key] = dict(found, at=at, today=today)
        look = found["look"]
        fields = [f"items = {look['items']}", f"auctions = {look['auctions']}", f"rose = {found['rose']}", f"judged = {found['judged']}"]
        fields += [f"{name} = {look[name]}" for name in ("rising", "falling", "compared")]
        fields += [f"{name} = {round((look[name] - 1) * 1000)}" for name in ("index7", "index1") if look[name] is not None]
        fields += [f"{name} = {look[name]}" for name in ("posted", "gone") if look[name] is not None]
        for name in ("up", "down"):
            moved = ", ".join(f'"{item},{round((ratio - 1) * 1000)},{market}"' for item, ratio, market in look[name])
            fields.append(f"{name} = {{{moved}}}")
        picked = ", ".join(
            f'"{item},{round((ratio - 1) * 1000)},{market},{usual},{round(sold * 10)}"' for item, ratio, market, usual, sold in look["picks"]
        )
        fields.append(f"picks = {{{picked}}}")
        traded = ", ".join(
            f'"{item},{"" if ratio is None else round((ratio - 1) * 1000)},{market},{round(sold * 10)}"' for item, ratio, market, sold in look["trade"]
        )
        fields.append(f"trade = {{{traded}}}")
        level = ",".join("" if ratio is None else str(round(ratio * 1000)) for ratio in look["level"])
        fields.append(f'level = "{level}"')
        supply = ",".join("" if units is None else str(units) for units in found["supply"])
        fields.append(f'supply = "{supply}"')
        for name, part in (("postedDays", "posted"), ("goneDays", "gone")):
            text = ",".join("" if units is None else str(round(units)) for units in found[part])
            fields.append(f'{name} = "{text}"')
        for name, slots in (("times", found["times"]), ("busy", found["busy"])):
            text = ",".join("" if value is None else str(round(value * 1000)) for value in slots)
            fields.append(f'{name} = "{text}"')
        out.append("h.outlook = {" + ", ".join(fields) + "}")
        out += _weekly(store, house.id, now, known, flows)
        flow = [(item, round(posted * 10), round(gone * 10)) for item, (posted, gone) in sorted(flows.items())]
        flow = [line for line in flow if (line[1] or line[2]) and (keep is None or line[0] in keep)]
        if flow:
            out += ["h.flow = {}", "t = h.flow"]
            for start in range(0, len(flow), BLOCK):
                out.append("block = function()")
                out += [f't["{item}"]="{posted},{gone}"' for item, posted, gone in flow[start:start + BLOCK]]
                out.append("end")
                out.append("block()")
        if caps is None:
            more = _more(store, house.id, current, {row[0]: row[1:] for row in known}, today)
        else:
            more = [line for line in _more(store, house.id, current, {row[0]: row[1:] for row in known}, today, caps["more"]) if line[0] in keep]
        if more:
            out += ["h.more = {}", "t = h.more"]
            for start in range(0, len(more), BLOCK):
                out.append("block = function()")
                out += [f't["{item}"]="{value}"' for item, value in more[start:start + BLOCK]]
                out.append("end")
                out.append("block()")
        out += _daily(store, house.id, {key for key, _ in items}, today, {item for item, _ in more}, DAILY_ITEMS if caps is None else caps["daily"])
        # (the lives are an extra: a store that cannot give them leaves them out, never the file)
        try:
            out += _lives(store, house.id, now, LIVES_ITEMS if caps is None else caps["lives"])
        except Exception as error:
            print(f"Lives not written: {type(error).__name__}")
        out.append("end")
    _replace(path, out)
    return counts


def _replace(path, out):
    """the file's lines written beside it, then put in its place (never a half-written file)"""
    temporary = path.with_suffix(".tmp")
    try:
        temporary.write_text("\n".join(out) + "\n", encoding="utf-8", newline="\n")
    except BaseException:
        # (a disk that is full leaves no half a file behind)
        try:
            temporary.unlink(missing_ok=True)
        except OSError:
            pass
        raise
    # (Windows refuses while the game is reading the file, at login and /reload: a few tries)
    for attempt in range(REPLACE_TRIES):
        try:
            os.replace(temporary, path)
            break
        except PermissionError:
            if attempt == REPLACE_TRIES - 1:
                raise
            time.sleep(2)


def history_from(store, house, today, history_days):
    """histFrom: the first day of a house's history in Data.lua, history_days up to today, none before the
    house's first daily line of the DAILY_READ_DAYS read (the store keeps more for the app alone)"""
    first = store.first_day(house, today - DAILY_READ_DAYS)
    return max(today - history_days + 1, first if first is not None else today)


def outlook_figures(store, house, current, history, today, known, flows, log=True):
    """What h.outlook carries of a house, as numbers (the companion's page shows the same; stats.py):
    {look (outlook.make's), rose, judged (Store.pick_record), first (the day number of the first of the
    LEVEL_DAYS days, today the last), supply, posted, gone (per day of those: the units listed over all
    items, listed anew and gone, Store.supply and Store.flow_days; None for a day without), times, busy
    (outlook.times), units (the units listed now over all items)}. known: {item: (market, historical,
    sold, days, vendor)}; log: the day's picks written down (Store.log_picks; not on a store read only)"""
    look = outlook.make(current, history, today, known, flows)
    if log:
        store.log_picks(house, today, look["picks"])
    rose, judged = store.pick_record(house)
    first = today - outlook.LEVEL_DAYS + 1
    days = range(first, today + 1)
    listed = store.supply(house, first, today)
    moved = store.flow_days(house, first, today)
    level, busy = outlook.times(store.week_rows(house, outlook.SLOT_LISTS), outlook.traded(current))
    return {
        "look": look, "rose": rose, "judged": judged, "first": first,
        "supply": [listed.get(day) for day in days],
        "posted": [moved[day][0] if day in moved else None for day in days],
        "gone": [moved[day][1] if day in moved else None for day in days],
        "times": level, "busy": busy, "units": sum(line[2] for line in current.values()),
    }


def _more(store, house, current, known, today, most=None):
    """[(item, text)] for the items that turn over most (most of them: MORE when not given): see
    more[key] in the file's head"""
    items = outlook.most_turned(current, known, MORE if most is None else most)
    if not items:
        return []
    first = today - outlook.LEVEL_DAYS + 1
    units = store.units_days(house, first, today, items)
    before = store.flow_span(house, today - 13, today - 7)
    week = outlook.item_times(store.week_rows(house, outlook.SLOT_LISTS), items)
    lines = []
    for item in sorted(items):
        days = units.get(item, {})
        listed = ",".join(str(days.get(day, "")) for day in range(first, today + 1))
        flow = f"{round(before[item][0] * 10)},{round(before[item][1] * 10)}" if item in before else ""
        level, busy = week.get(item, ((), ()))
        slots = [",".join("" if value is None else str(round(value * 1000)) for value in part) for part in (level, busy)]
        lines.append((item, f"{listed}|{flow}|{slots[0]}|{slots[1]}"))
    return lines


def _lives(store, house, now, most=None):
    """the lines of h.lives (see the file's head); none before the house's first item list was followed.
    Worked out every LIVES_HOURS; what fails is said in a line, and the last worked out is written.
    most: the item keys with a finding at most (LIVES_ITEMS when not given)"""
    since = store.lives_since(house)
    if since is None:
        return []
    kept = store.lives_found(house)
    if kept and 0 <= now - kept[0] < LIVES_HOURS * 3600:
        return kept[1].split("\n")
    try:
        lines = _lives_lines(store, house, since, now, most)
    except Exception as error:
        print(f"Lives not worked out: {type(error).__name__}")
        return kept[1].split("\n") if kept and 0 <= now - kept[0] < LIVES_STALE_HOURS * 3600 else []
    store.set_lives_found(house, now, "\n".join(lines))
    return lines


def _lives_lines(store, house, since, now, most=None):
    today = now // 86400
    start = lives.span_start(since, today)
    days = today - start + 1
    items, bases = lives.findings(store.lives_evidence(house, start), days, LIVES_ITEMS if most is None else most, LIVES_SEEN, LIVES_BASES)
    lines = [f"h.lives = {{days = {days}, since = {since}, items = {{}}, bases = {{}}}}"]
    for name, found, fields in (("items", items, lives.FIELDS), ("bases", bases, lives.BASE_FIELDS)):
        keys = [key for key in sorted(found) if KEY.fullmatch(key)]
        if keys:
            lines.append(f"t = h.lives.{name}")
        for first in range(0, len(keys), BLOCK):
            lines.append("block = function()")
            lines += [f't["{key}"]="{_positions(found[key], fields)}"' for key in keys[first:first + BLOCK]]
            lines.append("end")
            lines.append("block()")
    return lines


def plan_span(store, house, today):
    """(first, last, own) of the days the weekly plans are taken over: yesterday the last (today is
    not over), the first the first of the DAILY_READ_DAYS read with a list of the house's own
    (Store.own_days: not a day filled in for a few items from elsewhere), own all such days; first None
    without one"""
    last = today - 1
    own = store.own_days(house, today - DAILY_READ_DAYS, last)
    return (min(own) if own else None), last, own


def plan_sold(known, flows):
    """{item: units leaving the lists a day}: Forever AH's sold where it knows the item (known: the
    store's rows), else the units gone a day of the store's flow (flows: Store.flow)"""
    sold = {item: gone for item, (_, gone) in flows.items()}
    sold.update((row[0], row[3]) for row in known)
    return sold


def _weekly(store, house, now, known, flows):
    """the lines of h.weekly (see the file's head), worked out once a UTC day; what fails is said in
    a line, and the last worked out is written (LIVES_STALE_HOURS)"""
    kept = store.plan_found(house)
    if kept and kept[0] // 86400 == now // 86400 and kept[0] <= now:
        return kept[1].split("\n")
    try:
        lines = _weekly_lines(store, house, now, known, flows)
    except Exception as error:
        print(f"Weekly plans not worked out: {type(error).__name__}")
        return kept[1].split("\n") if kept and 0 <= now - kept[0] < LIVES_STALE_HOURS * 3600 else []
    store.set_plan_found(house, now, "\n".join(lines))
    return lines


def _weekly_lines(store, house, now, known, flows):
    first, last, own = plan_span(store, house, now // 86400)
    if first is None:
        return [f"h.weekly = {{weeks = 0, least = {outlook.PLAN_WEEKS}, items = {{}}}}"]
    history = store.history(house, first, last)
    weeks, plans, days = outlook.week_plan(history, first, last, plan_sold(known, flows), own)
    profile = ",".join("" if ratio is None else str(round((ratio - 1) * 1000)) for ratio in days)
    lines = [f'h.weekly = {{weeks = {weeks}, least = {outlook.PLAN_WEEKS}, since = {first}, days = "{profile}", items = {{}}}}']
    keys = [key for key in sorted(plans) if KEY.fullmatch(key)]
    if keys:
        lines.append("t = h.weekly.items")
    for start in range(0, len(keys), BLOCK):
        lines.append("block = function()")
        lines += [f't["{key}"]="{plan_text(plans[key])}"' for key in keys[start:start + BLOCK]]
        lines.append("end")
        lines.append("block()")
    return lines


def plan_text(plan):
    """a weekly plan as h.weekly.items carries it (see the file's head)"""
    def change(ratio):
        return None if ratio is None else round((ratio - 1) * 1000)
    gain = None if plan["gain"] is None else round(plan["gain"] * 1000)
    values = (plan["buy"], plan["sell"], plan["cycles"], plan["made"], gain, change(plan["cheap"]), change(plan["dear"]),
              plan["cheap_weeks"], plan["dear_weeks"], plan["cheap_of"], plan["dear_of"])
    text = ["" if value is None else str(value) for value in values]
    while text and not text[-1]:
        text.pop()
    return ",".join(text)


def _positions(found, fields):
    """a finding as whole numbers by position, empty where there is none, empty ones at the end left off"""
    text = [str(int(found[name])) if name in found else "" for name in fields]
    while text and not text[-1]:
        text.pop()
    return ",".join(text)


def _daily(store, house, items, today, more=(), most=None):
    """the lines of h.daily and its head (see the file's head): per item of the price series with
    DAILY_LEAST units listed anew and gone in the days measured long enough, the DAILY_ITEMS (most, when
    given) with most; the units listed left out for the items of h.more (more: those), which has them"""
    most = DAILY_ITEMS if most is None else most
    first = today - DAILY_DAYS + 1
    days = range(first, today + 1)
    hours = store.flow_hours(house, first, today)
    # (a day measured under DAILY_SECONDS says nothing yet: left empty, today too)
    measured = {kind: {day for day, seconds in each.items() if seconds >= DAILY_SECONDS} for kind, each in hours.items()}
    series = store.flow_series(house, first, today)
    moved = {
        item: sum(p + g for day, (p, g) in flows.items() if day in measured.get(kind, ()))
        for item, (kind, flows) in series.items() if item in items and KEY.fullmatch(item)
    }
    keep = sorted((item for item, n in moved.items() if n >= DAILY_LEAST), key=lambda item: (-moved[item], item))[:most]
    if not keep:
        return []
    units = store.units_days(house, first, today, set(keep) - set(more))

    def joined(values):
        values = list(values)
        while values and values[-1] == "":
            values.pop()
        return ",".join(values)

    head = ", ".join(
        f'{kind} = "' + joined(str(round(hours[kind][day] / 360)) if day in measured.get(kind, ()) else "" for day in days) + '"'
        for kind in ("items", "commodities")
    )
    lines = [f"h.dailyFrom = {first}", f"h.dailyHours = {{{head}}}", "h.daily = {}", "t = h.daily"]
    keep.sort()
    for start in range(0, len(keep), BLOCK):
        lines.append("block = function()")
        for item in keep[start:start + BLOCK]:
            kind, flows = series[item]
            listed = units.get(item, {})
            parts = [joined(str(listed.get(day, "")) for day in days)]
            for part in (0, 1):
                parts.append(joined(
                    (str(flows[day][part]) if day in flows else "0") if day in measured.get(kind, ()) else "" for day in days
                ))
            lines.append(f't["{item}"]="{kind[0]}|{"|".join(parts)}"')
        lines.append("end")
        lines.append("block()")
    return lines


def _tsm(store, house, region, items):
    """[(item, text)] of TSM's figures for the plain items of items: see tsm[id] in the file's head"""
    figures = store.tsm_figures(house, region)
    lines = []
    for item, _ in items:
        row = figures.get(item)
        if row is None:
            continue
        text = [_figure(v, 1) for v in row[:4]] + [_figure(v, 1000) for v in row[4:]]
        while text and not text[-1]:
            text.pop()
        if text:
            lines.append((item, ",".join(text)))
    return lines


def _figure(value, scale):
    """a stored figure times scale as whole digits; empty for none, 0 after rounding, or anything no
    file could rightly hold (not a finite number, over MOST_FIGURE): what the store has is never trusted"""
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return ""
    if not (math.isfinite(value) and 0 < value <= MOST_FIGURE / scale):
        return ""
    whole = round(value * scale)
    return str(whole) if whole > 0 else ""


def _mean(tiers):
    """The mean unit price of a lot given as "price,units;…", rounded down."""
    pairs = [tuple(int(v) for v in tier.split(",")) for tier in tiers.split(";")]
    return sum(price * units for price, units in pairs) // sum(units for _, units in pairs)


def _items(current, history, from_day, today, keep=None):
    """[(key, text)] of h.items, of the keys in keep (None: all)"""
    items = []
    for key in sorted(current.keys() | history.keys()):
        if keep is not None and key not in keep:
            continue
        now = ",".join(str(v) for v in current[key]) if key in current else ",,,"
        days = history.get(key, {})
        series = [str(days[day]) if day in days else "" for day in range(from_day, today + 1)]
        while series and not series[-1]:
            series.pop()
        items.append((key, now + "|" + ",".join(series)))
    return items
