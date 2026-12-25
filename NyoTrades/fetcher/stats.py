"""The market's statistics for the companion's page (page.py): one snapshot of every house, worked out
by the companion at its start and after every look (companion.market_stats), held by page.State and
served as JSON (GET /stats). The page's thread never reads the store.

What the addon is shown, the page is shown: the outlook's figures are export.outlook_figures', the very
dict Data.lua's h.outlook was written from when the companion wrote it in this run (fetch.market_seen,
while it is of the house's newest lists and of today), else worked out by the same function from the store opened read only (Store.read_only, as
mcp_server.py: never in the way of the companion's own writing), once for the same lists, figures and
day (CACHE). The weekly plans and the lives are read as Data.lua carries them (Store.plan_found,
Store.lives_found: the lines last written), never worked out again. Names are the store's
(store.names_of: the addon's names, of the key or of its item ID, else TradeSkillMaster's); none are fetched.
Units listed anew and gone are left open where not every kind of list the house has was measured long
enough (_measured: the store's sums would be of one kind only); no number that is not finite is sent.

    snapshot = {at, took (seconds), database (bytes of the store's file), free (bytes of it no table uses: what
             the cut lists freed, used again as the store grows), houses: [house], names {key: name}}
    house = {key, id, lists {items, commodities: when the newest list was made, or None}, lists_day
             (lists read in the last 24 hours), lists_held ({why: lists} older than the 48 hours still kept:
             Store.lists_held), at (the oldest of the newest lists), today (its UTC day),
             history {first (the first day of the day history the store keeps: its reach), own (days of
             the house's own lists of the DAILY_READ_DAYS read), keep (DAILY_READ_DAYS)}, known (items Forever AH's figures have), known_at,
             market (None before a list) {items, auctions, units, index7, index1 (percent up or down;
             None without enough), rising, falling, compared, posted, gone (units a day; None), rose,
             judged, first (the day number of the first of the 30 days), level (percent of the usual),
             supply, posted_days, gone_days (None for a day without), up, down [{key, change, market}],
             picks [{key, change, market, past, sold, from ("days": past the middle of its day history,
             "known": Forever AH's historical; sold is Forever AH's)}], trade [{key, change, market, sold}] (TRADE_SHOWN),
             times (percent up or down per slot of the week), busy (percent of the mean slot; raw: see
             outlook.times for what it may not say)},
             weekly (None before the plans were worked out) {at, weeks, least, since, days (7, percent),
             plans [{key, buy, sell, cycles, made, gain, cheap, dear (percent), cheap_weeks, dear_weeks,
             cheap_of, dear_of}]},
             lives (None before the house's item lists were followed) {at, since, days, keys, priced,
             firm, medium, low, seen, bought, ranout, flip_keys, flips_done, bases}}
Percent to a tenth; markets copper per unit; sold units a day to a tenth.
"""

import math
import os
import re
import sqlite3
import time

import export
import game
import lives
from store import DAILY_READ_DAYS, DAY, FLOW_DAYS, FLOW_LEAST, Store, _no_table, names_of

# the game this process serves (game.py)
THE_GAME = game.CURRENT
# the items that turn over most the page lists (of the outlook's MOST_TRADE)
TRADE_SHOWN = 20
# as the addon's start page says them (Window\TodayTab.lua): so many earlier picks judged before their
# record is said, so many items held against yesterday before how many rose and fell is said
PICKS_JUDGED, BREADTH_LEAST = 5, 200
# a house's figures as last worked out from the store, by what they were worked out from (the same
# lists, figures and day give the same); so many houses kept at most
CACHE, CACHE_KEPT = {}, 8
# the lines of Data.lua the weekly plans and the lives are read from (export._weekly_lines, _lives_lines)
WEEKLY_HEAD = re.compile(r'h\.weekly = \{weeks = (\d+), least = (\d+)(?:, since = (\d+), days = "([-0-9,]*)")?')
LIVES_HEAD = re.compile(r"h\.lives = \{days = (\d+), since = (\d+)")
ITEM_LINE = re.compile(r't\["([0-9:]+)"\]="([-0-9,]*)"')


def percent(ratio):
    """a ratio as percent up or down, to a tenth (1.05 is 5.0); None for none"""
    return None if ratio is None else round((ratio - 1) * 100, 1)


def tenths(value):
    """a figure in tenths of a percent, as Data.lua carries it, as percent; None for none"""
    return None if value is None else value / 10


def numbers(text):
    """"v1,,v3" as [v1, None, v3]; a value that is no whole number as none (one odd value never fails
    the snapshot)"""
    return [_whole(value) for value in text.split(",")] if text else []


def _whole(value):
    try:
        return int(value)
    except ValueError:
        return None


def finite(value):
    """a snapshot with every number JSON has no way to say (not finite) as None: the page's JSON stays
    whole whatever a figure came out as"""
    if isinstance(value, dict):
        return {key: finite(each) for key, each in value.items()}
    if isinstance(value, list):
        return [finite(each) for each in value]
    if isinstance(value, float) and not math.isfinite(value):
        return None
    return value


def snapshot(database, houses, now, history_days=30, seen=None):
    """The statistics of these houses ([(key, id)], config.json's: companion.config_houses) at `now`
    from the store at `database` (read only); history_days: config.json's, as Data.lua's history is
    taken; seen: fetch.market_seen (None: none). FileNotFoundError when there is no store yet; any
    other failure is the caller's (the companion: never a look's)."""
    began = time.perf_counter()
    store = Store.read_only(database)
    try:
        # (all reads in one read transaction, as mcp_server.reading: no list half read)
        store.db.execute("BEGIN")
        found = [_house(store, key, house, now, history_days, (seen or {}).get("houses", {}).get(key)) for key, house in houses]
        keys = set()
        for house in found:
            market, weekly = house["market"], house["weekly"]
            if market:
                keys.update(line["key"] for name in ("up", "down", "picks", "trade") for line in market[name])
            if weekly:
                keys.update(plan["key"] for plan in weekly["plans"])
        names = names_of(store.db, keys) if keys else {}
        # (the file's pages no table uses: freed by what was cut, used again as the store grows)
        free = store.db.execute("PRAGMA freelist_count").fetchone()[0] * store.db.execute("PRAGMA page_size").fetchone()[0]
    finally:
        store.close()
    try:
        size = os.path.getsize(database)
    except OSError:
        size = None
    return finite({"at": now, "took": round(time.perf_counter() - began, 3), "database": size, "free": free, "houses": found, "names": names})


def _house(store, key, house, now, history_days, given):
    today = now // DAY
    lists = {kind: store.last_snapshot(house, kind) for kind in THE_GAME.KINDS}
    first = store.first_day(house)
    out = {
        "key": key, "id": house, "lists": lists, "at": None, "today": today,
        "lists_day": store.db.execute("SELECT COUNT(*) FROM snapshot WHERE house = ? AND at > ?", (house, now - DAY)).fetchone()[0],
        "lists_held": store.lists_held(now).get(house, {}),
        # (first: the store's reach, the one figure here that goes back further than DAILY_READ_DAYS)
        "history": {"first": first, "own": len(store.own_days(house, today - DAILY_READ_DAYS + 1, today)), "keep": DAILY_READ_DAYS},
        "market": None, "weekly": _weekly(store, house), "lives": _lives(store, house),
        "known": store.db.execute("SELECT COUNT(*) FROM known WHERE house = ?", (house,)).fetchone()[0], "known_at": store.known_at(house),
    }
    read = [at for at in lists.values() if at]
    if not read:
        return out
    # (the figures Data.lua was written from only while they are of the newest lists and of today: a run
    # of the scheduled task meanwhile may have read newer ones)
    if given is not None and given.get("at") == min(read) and given.get("today") == today:
        figures, out["at"] = given, given["at"]
    else:
        figures, out["at"] = _worked_out(store, house, lists, today, now, history_days)
    out["market"] = _market(figures)
    _measured(store, house, [kind for kind, at in lists.items() if at], out["market"], today)
    return out


def _measured(store, house, kinds, market, today):
    """The units listed anew and gone left open (None) where not every kind of list the house has was
    measured FLOW_LEAST: Store.flow_days and Store.flow drop a kind measured too short whole, and such a
    day's sum would be of one kind only (half a market)"""
    first = market["first"]
    hours = store.flow_hours(house, first, today)
    for index, day in enumerate(range(first, today + 1)):
        if not all(hours.get(kind, {}).get(day, 0) >= FLOW_LEAST for kind in kinds):
            market["posted_days"][index] = market["gone_days"][index] = None
    week = range(today - FLOW_DAYS + 1, today + 1)
    if not all(sum(hours.get(kind, {}).get(day, 0) for day in week) >= FLOW_LEAST for kind in kinds):
        market["posted"] = market["gone"] = None


def _worked_out(store, house, lists, today, now, history_days):
    """(export.outlook_figures of the house as export.write would work them out now, the oldest of its
    newest lists); the same lists, figures and day: as worked out before (CACHE)"""
    mark = (str(store.db.execute("PRAGMA database_list").fetchone()[2]), house, tuple(lists.values()), store.known_at(house),
            today, history_days)
    if mark in CACHE:
        return CACHE[mark]
    current, at = store.current(house, THE_GAME.KINDS)
    # (the days Data.lua's history is taken over: export.write's)
    from_day = export.history_from(store, house, today, history_days)
    history = store.history(house, from_day, today)
    known = {row[0]: row[1:] for row in store.known(house)}
    figures = export.outlook_figures(store, house, current, history, today, known, store.flow(house, now), log=False)
    if len(CACHE) >= CACHE_KEPT:
        CACHE.clear()
    CACHE[mark] = (figures, at)
    return figures, at


def _market(figures):
    look = figures["look"]
    rounded = lambda values: [None if value is None else round(value) for value in values]
    return {
        "items": look["items"], "auctions": look["auctions"], "units": figures["units"],
        "index7": percent(look["index7"]), "index1": percent(look["index1"]),
        "rising": look["rising"], "falling": look["falling"], "compared": look["compared"],
        "posted": look["posted"], "gone": look["gone"], "rose": figures["rose"], "judged": figures["judged"],
        "first": figures["first"],
        "level": [None if ratio is None else round(ratio * 100, 1) for ratio in look["level"]],
        "supply": rounded(figures["supply"]), "posted_days": rounded(figures["posted"]), "gone_days": rounded(figures["gone"]),
        "up": [{"key": item, "change": percent(ratio), "market": market} for item, ratio, market in look["up"]],
        "down": [{"key": item, "change": percent(ratio), "market": market} for item, ratio, market in look["down"]],
        "picks": [{"key": item, "change": percent(ratio), "market": market, "past": past, "sold": round(sold, 1),
                   "from": look.get("pick_from", {}).get(item)} for item, ratio, market, past, sold in look["picks"]],
        "trade": [{"key": item, "change": percent(ratio), "market": market, "sold": round(sold, 1)}
                  for item, ratio, market, sold in look["trade"][:TRADE_SHOWN]],
        "times": [percent(value) for value in figures["times"]],
        "busy": [None if value is None else round(value * 100) for value in figures["busy"]],
    }


def _weekly(store, house):
    """the weekly plans as Data.lua carries them (Store.plan_found); None before they were worked out"""
    kept = store.plan_found(house)
    if not kept:
        return None
    head = WEEKLY_HEAD.search(kept[1])
    if not head:
        return None
    plans = []
    for key, text in ITEM_LINE.findall(kept[1]):
        values = (numbers(text) + [None] * 11)[:11]
        buy, sell, cycles, made, gain, cheap, dear, cheap_weeks, dear_weeks, cheap_of, dear_of = values
        plans.append({"key": key, "buy": buy, "sell": sell, "cycles": cycles, "made": made, "gain": tenths(gain),
                      "cheap": tenths(cheap), "dear": tenths(dear), "cheap_weeks": cheap_weeks, "dear_weeks": dear_weeks,
                      "cheap_of": cheap_of, "dear_of": dear_of})
    return {
        "at": kept[0], "weeks": int(head[1]), "least": int(head[2]), "since": int(head[3]) if head[3] else None,
        "days": [tenths(value) for value in numbers(head[4])] if head[4] else [None] * 7, "plans": plans,
    }


def _lives(store, house):
    """what the lives of single auctions say, summed over the keys Data.lua carries (Store.lives_found:
    those that stand on most, export.LIVES_ITEMS and LIVES_SEEN at most); None before the house's item
    lists were followed. Only sums of what the findings carry: bought counts only keys with a price
    found (lives.MIN_BOUGHT on MIN_BOUGHT_DAYS), seen only the new auctions of those keys"""
    try:
        kept = store.lives_found(house)
    except sqlite3.OperationalError as error:
        # (a store made before the lives has no such table; any other error, locked or not read, is one)
        if not _no_table(error):
            raise
        return None
    head = LIVES_HEAD.search(kept[1]) if kept else None
    if not head:
        return None
    found = {"at": kept[0], "since": int(head[2]), "days": int(head[1]), "keys": 0, "priced": 0, "firm": 0, "medium": 0, "low": 0,
             "seen": 0, "bought": 0, "ranout": 0, "flip_keys": 0, "flips_done": 0, "bases": 0}
    part = None
    for line in kept[1].split("\n"):
        if line.startswith("t = h.lives."):
            part = line[len("t = h.lives."):]
            continue
        item = ITEM_LINE.fullmatch(line)
        if not item:
            continue
        if part == "bases":
            found["bases"] += 1
            continue
        values = dict(zip(lives.FIELDS, numbers(item[2])))
        found["keys"] += 1
        for name in ("seen", "bought", "ranout", "flips_done"):
            found[name] += values.get(name) or 0
        if values.get("mid") is not None:
            found["priced"] += 1
            found[lives.step(values.get("trust") or 0)] += 1
        if values.get("flips_done"):
            found["flip_keys"] += 1
    return found
