"""The jump log: each time a commodity's price stood at several times its usual price (a jump), written
down by itself per house in the store (table jump, store.py), from the companion's lists, and kept
store.KEEP_JUMP_DAYS. Who bought a market up is not asked: that it happened, how long it held and that
it can happen again is what the player sells into.

The rule is the addon's (Jumps.lua), the same wherever both can apply it:
  find()        Jumps.lua's find, line for line, on an item's daily markets as Data.lua carries them (the
                days of history_days up to the data's day): the base (the middle of the newest BASE_DAYS
                days that are no jump days, BASE_LEAST of them at least), the jump days (JUMP_TIMES the
                base and JUMP_LEAST copper over it), the runs, the new level of a run over JUMP_CAP days,
                the supply against the days before
  potential()   the flip potential of Jumps.lua's ns.jump_lines (0-100), on find's runs, as the game shows it
  sold_a_day()  Window\\GoodsTab.lua's sold_of: the lower of Forever AH's and TradeSkillMaster's figure
  buy_units()   how many units to stock: Buyup.lua's FLIP_GOLD_SHARE of the gold, at most what sells in
                its BUY_DAYS, less what is held
The constants are the addon's; a test reads them out of Jumps.lua and Buyup.lua and holds these to them.

The log itself (track) goes by the single lists, not by days, and so also sees a jump that holds hours:
  base      of a UTC day, once a day per house: find() on the daily markets up to the day before (the base
            the addon holds that day against; a run going on yesterday its own base). Items with under
            LEAST_KNOWN days with a price in the WINDOW before have none, and are not watched that day.
            Kept in memory (_BASES) by store file, house, day, history_days and the days filled in from
            Forever AH, under a lock (the page's threads and the look share the process)
  watched   every key of the commodities list (no ":" in it), whatever its kind; what is not a commodity
            is lives.py's
  opens     a list whose market is JUMP_TIMES the base or more, JUMP_LEAST copper over it, and with more
            than the rule lone_units units listed (a stray listing asks what it likes: Jumps.lua's jump_now)
  goes on   while lists stay over it: its last list, the highest market and when, the fewest units listed
  ends      after END_LOOKS lists in a row under it (its end the last list over it); an item not listed at
            all is no list under it (a run goes on over days without a price, as the addon's), but after
            GONE_SECONDS unlisted the jump is closed. Over it again within REOPEN_SECONDS of a closed
            jump's last list: that jump goes on (no second one counted; a jump of one list so becomes a
            real one when it comes back)
  new level a jump reaching into its JUMP_CAP + 1st UTC day is closed with level 1: no jump, counted nowhere
            (the addon's: its days ordinary days); the item rests while the day's base is still under
            JUMP_TIMES that jump's (the list rule and the daily one may cut a day apart, and their bases
            need not be the same figure: no base of the old level may open a "jump" on the new one), for
            JUMP_CAP + 1 days after it at most; a jump opens again once the daily rule has taken the level in
  one list  a jump of one list (looks 1) stays in the log and is counted nowhere
At the first start the log is filled once: the daily runs before the first list kept (coarse 1, whole
days, Forever AH's filled-in days too, as the game's Flip-Daten count them; one that holds through the
last of those days is left open, its last the end of that day, and the lists carry it on as any open
jump: one event, one line), then every commodities list
still kept, oldest first, FILL_SECONDS a look at most, written every FILL_COMMIT lists (so the page's
reads never wait long): what is left goes on at the next look. Each look after that reads only its own
new lists, one query a list (never one per item). Nothing of it ever fails a look (fetch.track_jumps).

The single lists (hourly, with snapshot) are kept store.KEEP_LIST_HOURS (48 hours), a list longer while something
still has to read it, never past config.json's hourly_days (7 days); what is older lives on in the table block
(store.py: per item and block of six hours by this computer's clock, kept KEEP_BLOCK_DAYS, 8: market, market_low,
market_high, low and low_high (the lowest and highest of the lists' cheapest-unit prices), units, units_low,
lists) and in daily (KEEP_DAILY_DAYS, 180). The readers of hourly and snapshot, and why 48 hours do:
  store.cut_lists         cuts them list by list, the oldest first; keeps a house's lists while fill_blocks has
                          blocks of it to make, a commodities list this log has not read (none before it began,
                          jump_mark; none after its mark: the first fill and a catching up after a failure), one
                          the day profile has not counted (profile_mark), and the newest of each house and kind;
                          list_cut: per house the newest list cut
  store._rate_week        once, on a store made before the week's ratios: all lines; long done on any store
  store.add_snapshot      writes them
  store._roll_day         the day of a new list from its lines; a late list into a day that lost lists to the
                          cut (list_cut) only adds lines for items the day has none of: the lines it has stay
  store._roll_block       the same for a block (fill_blocks makes none that starts before the oldest list)
  store.judge_offers      single lines up to JUDGE_AFTER (24 h) after an offer: the offers are judged before the
                          cut in the same run, so an offer is judged on lines no cut before it could reach
  store._add_week         the list just before (MOST_GAP, 2 h)
  store.count_look        the lists not counted yet: cut_lists keeps them till they are
  store.current           the newest lists
  store.sat               its lines back while its price held, on over its blocks before the cut (its docstring)
  Store.fine              the last 24 hours of lines, by clock hour (the app's and the game's fine history)
  store._blocks_wanted    the lists of the last 8 days kept, from the oldest kept on: blocks already made skipped
  mcp_server item, find, market_now, item_known   the newest lists, or whether a line is there (any line of
                          48 hours is a day of the 35 read too): what the tools give is as with 7 days kept
  jumps.track             its first fill (the lists kept) and the lists after its mark: kept till read
  stats.lists_day         the lists of the last 24 hours
"""

import collections
import json
import math
import threading
import time
from pathlib import Path
from statistics import median

import learn
from store import DAILY_READ_DAYS, DAY, day_of

HERE = Path(__file__).resolve().parent
# rules.json: the values the companion gives the addon's rules (companion.RULES)
RULES_JSON = HERE / "rules.json"

# --- Jumps.lua's constants (a test holds them to its text) ---------------------------------------------
WINDOW = 30
LEAST_KNOWN, LEVEL_RECENT = 10, 3
BASE_DAYS, BASE_LEAST = 7, 4
JUMP_TIMES, JUMP_LEAST, JUMP_CAP = 3, 10, 7
SUPPLY_DAYS, SUPPLY_LEAST, SUPPLY_SHORT, SUPPLY_MORE = 3, 2, .75, 1.25
BACK_NEAR = 1.5
W_REPEAT, W_HELD, W_THIN, W_SELLS = 35, 10, 25, 30
REPEAT_FULL, HELD_FULL, THIN_DAYS = 3, 2, 7
INFLOW, INFLOW_MUCH, INFLOW_CUT, INFLOW_MUCH_CUT = 1.5, 2.5, 15, 30
QUIET_SHARE = .5
# --- Buyup.lua's (the same) ------------------------------------------------------------------------------
BUY_DAYS = 3
FLIP_GOLD_SHARE = .3
# the rules' values where Rules.lua cannot be read (its own defaults)
LONE_UNITS, SELLS_FAST = 5, 50

# --- the log's own (estimates) -----------------------------------------------------------------------------
# the kind of list watched
KIND = "commodities"
# lists in a row under the threshold that end a jump (one list under it is a dip, no end)
END_LOOKS = 2
# seconds an open jump's item may be unlisted before the jump is closed at its last list
GONE_SECONDS = 24 * 3600
# seconds after a closed jump's last list within which the price over the threshold again is the same
# jump going on (an estimate: the same buyer's stock listed in parts, or a list missed between)
REOPEN_SECONDS = 6 * 3600
# the fill's seconds a look at most, and the lists written in one go
FILL_SECONDS = 60
FILL_COMMIT = 50
# the days of history Data.lua carries where config.json names none (fetch.write_data's)
HISTORY_DAYS = 30
# a candidate: jumps (counted ones) in CANDIDATE_DAYS at least; the item page's weekdays and hours from
# PATTERN_LEAST counted jumps on
CANDIDATE_LEAST, CANDIDATE_DAYS, PATTERN_LEAST = 2, 90, 3
# the starts the pattern is worked out of at most (the newest); weekdays named at most, and the starts one
# needs to be named; the hours of the pattern's window
PATTERN_MOST, PATTERN_DAYS_MOST, PATTERN_DAY_LEAST, PATTERN_HOURS = 100, 2, 2, 6
# the days of the bases kept in memory at most (a day's for each house, and the fill's)
BASES_KEPT = 16

# the columns of a jump, in the table's order
COLUMNS = ("item", "start", "last", "ended", "base", "peak", "peak_at", "looks", "under", "units_before", "units_start",
           "units_low", "coarse", "level")

_BASES = collections.OrderedDict()
_BASES_LOCK = threading.Lock()


def find(markets, first, today, units=None):
    """Jumps.lua's find of one item, line for line: markets {day: price} (a day without one left out), first
    the first day of the series (Data.lua's histFrom), today its last (the data's day), units {day: units
    listed} for the supply (None: nothing said of it). {"known", "few", "base" (the data's day's), "now" (the
    run that holds today), "runs" (those reaching into the WINDOW, oldest first: day, till_day, days, factor,
    base, peak, peak_day, prices, next, now, listed, was, inflow, supply), "next_base" (the base the day
    after today is held against: the run's going on through today, else the newest ordinary days')}"""
    last = today - first + 1
    known, runs, run, prev, plain = 0, [], None, None, []

    def base():
        tail = plain[-BASE_DAYS:]
        return median(tail) if len(tail) >= BASE_LEAST else None

    for place in range(max(1, last - WINDOW - BASE_DAYS + 1), last + 1):
        price = markets.get(first + place - 1)
        if price and price > 0:
            known += place > last - WINDOW
            # (a run goes on over days without a price: the day before with a price was its last)
            going = run is not None and run["till"] == prev
            b = run["base"] if going else base()
            up = b is not None and price >= JUMP_TIMES * b and price >= b + JUMP_LEAST
            if up and going and place - run["place"] + 1 > JUMP_CAP:
                # (held over JUMP_CAP days: a new level, no jump; its days ordinary days)
                plain.extend(run["prices"])
                plain.append(price)
                runs.pop()
                run = None
            elif up and going:
                run["till"] = place
                if price > run["peak"]:
                    run["peak"], run["peak_place"] = price, place
                run["prices"].append(price)
            elif up:
                run = {"place": place, "till": place, "peak": price, "peak_place": place, "base": b, "prices": [price], "next": None}
                runs.append(run)
            else:
                if going and place == run["till"] + 1:
                    run["next"] = price / run["base"]
                run = None
                plain.append(price)
            prev = place
    # (the day after's: before the data's day leaves the ordinary days below)
    next_base = run["base"] if run is not None and run["till"] == prev else base()
    # (the data's day's base: of the ordinary days before it; a run cut at the cap counts as such days)
    price = markets.get(today)
    if price and price > 0 and not (run is not None and run["till"] == last) and plain:
        plain.pop()
    j = {"known": known, "few": False, "base": base(), "now": None, "runs": [], "next_base": next_base}
    if known < LEAST_KNOWN:
        j.update(few=True, base=None, next_base=None)
        return j
    kept = []
    for r in runs:
        if r["till"] > last - WINDOW:
            kept.append(r)
            r.update(days=r["till"] - r["place"] + 1, factor=math.floor(r["peak"] / r["base"]), now=r["till"] == last,
                     day=first + r["place"] - 1, till_day=first + r["till"] - 1, peak_day=first + r["peak_place"] - 1)
            if r["now"]:
                j["now"] = r
            listed = units.get(r["day"]) if units else None
            r["listed"], r["was"], r["inflow"], r["supply"] = listed, supply_before(units, r["day"]), None, None
            if listed is not None and r["was"] and r["was"] > 0:
                r["inflow"] = listed / r["was"]
                r["supply"] = "short" if r["inflow"] < SUPPLY_SHORT else "more" if r["inflow"] >= SUPPLY_MORE else "same"
    j["runs"] = kept
    return j


def supply_before(units, day):
    """what was listed before a day, as Jumps.lua takes it: the middle of the SUPPLY_DAYS newest days with
    a figure of the BASE_DAYS before it (SUPPLY_LEAST of them at least), else None"""
    before = []
    for back in range(1, BASE_DAYS + 1):
        was = units.get(day - back) if units and len(before) < SUPPLY_DAYS else None
        if was is not None:
            before.append(was)
    return median(before) if len(before) >= SUPPLY_LEAST else None


def bases_on(daily, day, history_days=HISTORY_DAYS):
    """{item: (base, units listed before)} for the lists of a UTC day, of daily ({item: (markets, units)},
    read_daily): find() on the series Data.lua carried the day before (history_days up to it), its next
    base; the items without one (too few days) left out"""
    found = {}
    for item, (markets, units) in daily.items():
        j = find(markets, day - history_days, day - 1)
        if j["next_base"] is not None:
            found[item] = (j["next_base"], supply_before(units, day))
    return found


def read_daily(store, house, from_day, to_day, items=None):
    """{item: ({day: market}, {day: units})} of a house's daily lines from_day to to_day, keys without an
    ending only (items: of these only, None: all)"""
    found = {}
    query = "SELECT item, day, market, units FROM daily WHERE house = ? AND day >= ? AND day <= ? AND item NOT LIKE '%:%'"
    if items is None:
        parts = [None]
    else:
        keys = sorted(set(items))
        parts = [keys[start:start + 400] for start in range(0, len(keys), 400)]
    for part in parts:
        if part == []:
            continue
        sql, args = (query, (house, from_day, to_day)) if part is None else (
            query + f" AND item IN ({','.join('?' * len(part))})", (house, from_day, to_day, *part))
        for item, day, market, units in store.db.execute(sql, args):
            each = found.setdefault(item, ({}, {}))
            each[0][day] = market
            each[1][day] = units
    return found


def _bases(store, house, days, history_days):
    """{day: bases_on} for these days, kept in memory (_BASES) by the store's file, the house, the day,
    history_days and how many items were filled in from Forever AH (fill_days adds earlier days); those
    not kept worked out from one read of the daily lines"""
    where = store.db.execute("PRAGMA database_list").fetchone()[2]
    filled = store.db.execute("SELECT COUNT(*) FROM filled WHERE house = ?", (house,)).fetchone()[0]
    sign = lambda day: (where, house, day, history_days, filled)  # noqa: E731
    found, missing = {}, []
    with _BASES_LOCK:
        for day in days:
            if sign(day) in _BASES:
                _BASES.move_to_end(sign(day))
                found[day] = _BASES[sign(day)]
            else:
                missing.append(day)
    if missing:
        # (none before the DAILY_READ_DAYS read, the newest list's day taken as today)
        daily = read_daily(store, house, max(min(missing) - history_days, max(missing) - DAILY_READ_DAYS), max(missing) - 1)
        made = {day: bases_on(daily, day, history_days) for day in missing}
        with _BASES_LOCK:
            for day, bases in made.items():
                _BASES[sign(day)] = bases
            while len(_BASES) > BASES_KEPT:
                _BASES.popitem(last=False)
        found.update(made)
    return found


def _row(house, j):
    return (house,) + tuple(j[name] for name in COLUMNS)


def _begin(store, house, history_days):
    """The log begun for a house: the daily runs before the first commodities list kept (coarse), and its
    mark. False when there is no such list yet."""
    db = store.db
    since = db.execute("SELECT MIN(at) FROM snapshot WHERE house = ? AND kind = ?", (house, KIND)).fetchone()[0]
    if since is None:
        return False
    end = day_of(since) - 1
    # (none before the DAILY_READ_DAYS read, the newest list's day taken as today)
    reach = day_of(store.last_snapshot(house, KIND)) - DAILY_READ_DAYS
    first = end - history_days + 1
    current, _ = store.current(house, (KIND,))
    daily = read_daily(store, house, max(first, reach), end, [key for key in current if ":" not in key])
    rows = []
    for item, (markets, units) in daily.items():
        for r in find(markets, first, end, units)["runs"]:
            lows = [units[day] for day in range(r["day"], r["till_day"] + 1) if day in units]
            # (one that holds through the last coarse day is left open: the lists carry it on as one event)
            rows.append({"item": item, "start": r["day"] * DAY, "last": (r["till_day"] + 1) * DAY - 1,
                         "ended": None if r["now"] else (r["till_day"] + 1) * DAY,
                         "base": round(r["base"]), "peak": r["peak"], "peak_at": r["peak_day"] * DAY, "looks": len(r["prices"]), "under": 0,
                         "units_before": None if r["was"] is None else round(r["was"]), "units_start": r["listed"],
                         "units_low": min(lows) if lows else None, "coarse": 1, "level": 0})
    oldest = db.execute("SELECT MIN(day) FROM daily WHERE house = ? AND day >= ?", (house, reach)).fetchone()[0]
    coarse_from = max(oldest, first) * DAY if oldest is not None and oldest <= end else None
    with db:
        db.executemany(f"INSERT OR IGNORE INTO jump VALUES ({','.join('?' * (len(COLUMNS) + 1))})", (_row(house, j) for j in rows))
        db.execute("INSERT OR REPLACE INTO jump_mark VALUES (?, ?, ?, 0, ?, 0)", (house, since, since - 1, coarse_from))
    return True


def _write(store, house, changed, at, read, done):
    with store.db:
        store.db.executemany(f"INSERT OR REPLACE INTO jump VALUES ({','.join('?' * (len(COLUMNS) + 1))})",
                             (_row(house, j) for j in changed.values()))
        store.db.execute("UPDATE jump_mark SET at = ?, read = ?, done = ? WHERE house = ?", (at, read, int(done), house))


def track(store, house, history_days=HISTORY_DAYS, lone_units=LONE_UNITS, until=None, clock=time.monotonic):
    """The house's commodities lists not read into the log yet, oldest first (the first time: the log begun,
    _begin, and every list still kept), till `until` by `clock` (None: all). Returns how many were read."""
    db = store.db
    mark = db.execute("SELECT at, read FROM jump_mark WHERE house = ?", (house,)).fetchone()
    if mark is None:
        if not _begin(store, house, history_days):
            return 0
        mark = db.execute("SELECT at, read FROM jump_mark WHERE house = ?", (house,)).fetchone()
    done_at, read = mark
    # (as count_look tells them: a time both kinds of list have, its commodities told by their auctions)
    pending = db.execute(
        "SELECT s.at, EXISTS (SELECT 1 FROM snapshot o WHERE o.house = s.house AND o.at = s.at AND o.kind != s.kind)"
        " FROM snapshot s WHERE s.house = ? AND s.kind = ? AND s.at > ? ORDER BY s.at", (house, KIND, done_at)).fetchall()
    if not pending:
        with db:
            db.execute("UPDATE jump_mark SET done = 1 WHERE house = ? AND done = 0", (house,))
        return 0
    names = ", ".join(COLUMNS)
    opened, recent, levelled = {}, {}, {}
    for row in db.execute(f"SELECT {names} FROM jump WHERE house = ? AND ended IS NULL", (house,)):
        j = dict(zip(COLUMNS, row))
        opened[j["item"]] = j
    first = pending[0][0]
    for row in db.execute(f"SELECT {names} FROM jump WHERE house = ? AND ended >= ? AND coarse = 0 AND level = 0", (house, first - REOPEN_SECONDS)):
        j = dict(zip(COLUMNS, row))
        if j["item"] not in recent or j["last"] > recent[j["item"]]["last"]:
            recent[j["item"]] = j
    # (an item whose newest jump became a new level rests while the day's base is still under JUMP_TIMES that
    # jump's, the height that was a jump over it: the list rule and the daily one may cut a day apart, on bases
    # that need not be the same figure, and no base of the old level may open a "jump" on the new one)
    for item, base in db.execute(
            "SELECT j.item, j.base FROM jump j WHERE j.house = ? AND j.level = 1 AND j.ended >= ? AND NOT EXISTS"
            " (SELECT 1 FROM jump k WHERE k.house = j.house AND k.item = j.item AND k.start > j.start) ORDER BY j.start",
            (house, first - (JUMP_CAP + 1) * DAY)):
        levelled[item] = base
    by_day = _bases(store, house, sorted({day_of(at) for at, _ in pending}), history_days)
    changed, own, count = {}, None, 0

    def over(j, at, price, units):
        j["last"], j["looks"], j["under"] = at, j["looks"] + 1, 0
        if price > j["peak"]:
            j["peak"], j["peak_at"] = price, at
        j["units_low"] = units if j["units_low"] is None else min(j["units_low"], units)
        if day_of(at) - day_of(j["start"]) + 1 > JUMP_CAP:
            # (held into a day past the cap: a new level, no jump; the item rests till the day's base has risen to it)
            j["ended"], j["level"] = at, 1
            del opened[j["item"]]
            levelled[j["item"]] = j["base"]

    for at, shared in pending:
        if until is not None and count and clock() >= until:
            break
        day = day_of(at)
        bases = by_day.get(day, {})
        if shared and own is None:
            own = store._kind_items(house, KIND)
        seen = set()
        for item, price, units in db.execute("SELECT item, market, units FROM hourly WHERE house = ? AND at = ?", (house, at)):
            if ":" in item or (shared and own and item not in own):
                continue
            seen.add(item)
            j = opened.get(item)
            info = bases.get(item)
            if j is None and item in levelled and (info is None or info[0] < JUMP_TIMES * levelled[item]):
                continue
            base = j["base"] if j is not None else info and info[0]
            if not base:
                continue
            up = price >= JUMP_TIMES * base and price >= base + JUMP_LEAST and units > lone_units
            if j is not None:
                if up:
                    over(j, at, price, units)
                else:
                    j["under"] += 1
                    if j["under"] >= END_LOOKS:
                        j["ended"] = at
                        del opened[item]
                        recent[item] = j
                changed[item, j["start"]] = j
            elif up:
                j = recent.get(item)
                if j is not None and at - j["last"] <= REOPEN_SECONDS:
                    # (over it again soon after: the same jump goes on)
                    j["ended"], j["under"] = None, 0
                    del recent[item]
                else:
                    j = {"item": item, "start": at, "last": at, "ended": None, "base": round(base), "peak": price, "peak_at": at,
                         "looks": 0, "under": 0, "units_before": None if info[1] is None else round(info[1]),
                         "units_start": units, "units_low": units, "coarse": 0, "level": 0}
                    levelled.pop(item, None)
                opened[item] = j
                over(j, at, price, units)
                changed[item, j["start"]] = j
        for item, j in list(opened.items()):
            if item not in seen and at - j["last"] > GONE_SECONDS:
                j["ended"] = at
                del opened[item]
                changed[item, j["start"]] = j
        count, read, done_at = count + 1, read + 1, at
        if count % FILL_COMMIT == 0:
            _write(store, house, changed, done_at, read, False)
            changed = {}
    _write(store, house, changed, done_at, read, count == len(pending))
    return count


def track_all(store, houses, history_days=HISTORY_DAYS, lone_units=LONE_UNITS, seconds=FILL_SECONDS, clock=time.monotonic, said=print):
    """track for each house (their IDs), all of them together for `seconds` at most. A house that fails stops
    none of the others: `said` gets a line naming its place in the list and the kind of error only (never its
    key: a house's may hold a realm's name). Returns the lists read."""
    until, read = clock() + seconds, 0
    for place, house in enumerate(houses, 1):
        try:
            read += track(store, house, history_days, lone_units, until, clock)
        except Exception as error:
            said(f"Jump log of house {place} not written: {type(error).__name__}")
    return read


def rules_now(rules_lua=None, rules_json=None):
    """the addon's rules as it has them ({name: value}): Rules.lua's with the values rules.json gives (as
    the companion hands them over), kept in bounds; {} where Rules.lua cannot be read"""
    try:
        rules = learn.read_rules_lua(rules_lua or learn.RULES_LUA)
    except (OSError, ValueError):
        return {}
    try:
        given = json.loads(Path(rules_json or RULES_JSON).read_text(encoding="utf-8-sig"))
    except (OSError, ValueError):
        given = {}
    return learn.values_now(rules, given if isinstance(given, dict) else {})


def sold_a_day(known_sold, tsm_sold):
    """Window\\GoodsTab.lua's sold_of: Forever AH's figure (it counts what leaves the lists), TradeSkillMaster's
    region figure where that is lower or the only one; None without either"""
    sold = known_sold
    if tsm_sold is not None and (sold is None or tsm_sold < sold):
        sold = tsm_sold
    return sold


def potential(j, sold, listed, sells_fast=SELLS_FAST):
    """Jumps.lua's flip potential (0-100) of find's j (to the data's day), with what sells a day and what
    is listed now; None where the game says "too few data" (too few days, or either figure missing)"""
    if j is None or j["few"] or sold is None or listed is None:
        return None
    runs = j["runs"]
    thin = max(0, min(1, (THIN_DAYS - listed / sold) / (THIN_DAYS - 1))) if sold > 0 else 0
    sells = min(1, sold / sells_fast)
    score = W_THIN * thin + W_SELLS * sells
    if runs:
        held = sum(r["days"] for r in runs)
        last = runs[-1]
        inflow = last["inflow"]
        cut = INFLOW_MUCH_CUT if inflow is not None and inflow >= INFLOW_MUCH else INFLOW_CUT if inflow is not None and inflow >= INFLOW else 0
        score += W_REPEAT * min(len(runs), REPEAT_FULL) / REPEAT_FULL + W_HELD * min(held / len(runs), HELD_FULL) / HELD_FULL - cut
    else:
        score *= QUIET_SHARE
    return max(0, min(100, math.floor(score + .5)))


def buy_units(gold, price, sold, held):
    """units to stock: FLIP_GOLD_SHARE of the gold at this price, at most what sells in BUY_DAYS (where that
    is known), less what is held, never under 0; None without gold or a price"""
    if gold is None or not price:
        return None
    units = math.floor(FLIP_GOLD_SHARE * gold / price)
    if sold is not None:
        units = min(units, math.floor(sold * BUY_DAYS))
    return max(0, units - (held or 0))


def counted(j):
    """whether a jump of the log counts (to the 30 and 90 days, the typical figures, the item page's
    pattern): no new level, and coarse or seen in more than one list"""
    return not j["level"] and (j["coarse"] or j["looks"] >= 2)


def pattern(starts, clock=time.localtime):
    """When an item's jumps mostly start, by this computer's clock (as hours.py counts the hours of the day:
    time.localtime, and the game's date() on the same computer reads the same): {"days": the weekdays (1
    Monday ... 7 Sunday) with the most starts, PATTERN_DAY_LEAST at least, PATTERN_DAYS_MOST of them at most
    (more as good: none named), "from": the first hour of the PATTERN_HOURS in a row with the most starts,
    where they hold more than half of them (of the equally good windows one after the other the middle one,
    over midnight too; None: no time of day stands out)}; None under PATTERN_LEAST starts. Of the newest
    PATTERN_MOST starts given. The app's item page and the game say this, worked out here only."""
    starts = sorted(starts, reverse=True)[:PATTERN_MOST]
    if len(starts) < PATTERN_LEAST:
        return None
    days, hours = [0] * 8, [0] * 24
    for at in starts:
        local = clock(at)
        days[local.tm_wday + 1] += 1
        hours[local.tm_hour] += 1
    most = max(days)
    top = [day for day in range(1, 8) if days[day] == most]
    sums = [sum(hours[(hour + k) % 24] for k in range(PATTERN_HOURS)) for hour in range(24)]
    best = max(sums)
    first = None
    if best >= 2 and best * 2 > len(starts):
        first = sums.index(best)
        for hour in range(24):
            if sums[hour] == best and sums[(hour - 1) % 24] != best:
                length = 1
                while length < 24 and sums[(hour + length) % 24] == best:
                    length += 1
                first = (hour + (length - 1) // 2) % 24
                break
    return {"days": top if most >= PATTERN_DAY_LEAST and len(top) <= PATTERN_DAYS_MOST else [], "from": first}


def _rows(db, sql, args):
    """the rows of a query; none from a store made before its table"""
    try:
        return db.execute(sql, args).fetchall()
    except Exception as error:
        if "no such" not in str(error):
            raise
        return []


def house_findings(store, house, now, region, history_days=HISTORY_DAYS, sells_fast=SELLS_FAST):
    """What the log says of a house now, the one rule for the app's Flips view (mcp_server.flip_rows) and
    the game (companion.flips_found): {"at" (its newest commodities list), "current" (store.current of
    them), "log" (every jump, COLUMNS), "mark" ({since, begin, done, read, total}; None before the log),
    "building" (the log being built the first time: done false), "sold" ({item: a day, as the addon
    takes it}), "figures" ({item: of its counted jumps in CANDIDATE_DAYS (one at least): j30, j90, factor
    (their middle factor, to a tenth), hours and minutes (their middle length), last (the newest of them, a jump),
    pattern (of all its counted jumps of single lists), running (a jump open now), price and listed (now;
    None unlisted), base (today's: bases_on, else the newest jump's), dev (percent), potential (of a
    candidate only), cand (a candidate: CANDIDATE_LEAST jumps, none running, listed now under BACK_NEAR
    times the base)})}. On a read-only store; a store without the log's tables has none."""
    db = store.db
    today = now // DAY
    current, at = store.current(house, (KIND,))
    log = [dict(zip(COLUMNS, row)) for row in _rows(db, f"SELECT {', '.join(COLUMNS)} FROM jump WHERE house = ?", (house,))]
    mark = _rows(db, "SELECT since, at, read, coarse_from, done FROM jump_mark WHERE house = ?", (house,))
    if mark:
        since, done_at, read, coarse_from, done = mark[0]
        waiting = db.execute("SELECT COUNT(*) FROM snapshot WHERE house = ? AND kind = ? AND at > ?", (house, KIND, done_at)).fetchone()[0]
        # (still building: the fill not finished, or more lists waiting than the one a look has just written)
        mark = {"since": since, "begin": min(since, coarse_from) if coarse_from is not None else since,
                "done": bool(done) and waiting <= 1, "read": read, "total": read + waiting}
    else:
        mark = None
    items = {j["item"] for j in log}
    daily = read_daily(store, house, max(today - history_days, today - DAILY_READ_DAYS), today, items)
    bases = bases_on(daily, today, history_days)
    known_sold = {item: sold for item, sold in _rows(db, "SELECT item, sold FROM known WHERE house = ?", (house,)) if item in items}
    tsm_sold = {item: sold for item, sold in _rows(db, "SELECT item, sold FROM tsm_region WHERE region = ?", (region,)) if item in items}
    sold = {item: sold_a_day(known_sold.get(item), tsm_sold.get(item)) for item in items}
    by_item = {}
    for j in log:
        by_item.setdefault(j["item"], []).append(j)
    figures = {}
    for item, its in by_item.items():
        near = sorted((j for j in its if counted(j) and j["start"] >= now - CANDIDATE_DAYS * DAY), key=lambda j: j["start"])
        if not near:
            continue
        running = any(j["ended"] is None and not j["level"] for j in its)
        price, listed = (current[item][0], current[item][2]) if item in current else (None, None)
        base = bases[item][0] if item in bases else near[-1]["base"]
        cand = (not running and price is not None and len(near) >= CANDIDATE_LEAST and bool(base) and price < BACK_NEAR * base)
        score = None
        if cand:
            markets, units = daily.get(item, ({}, {}))
            score = potential(find(markets, today - history_days + 1, today, units), sold[item], listed, sells_fast)
        figures[item] = {
            "j30": sum(j["start"] >= now - WINDOW * DAY for j in near), "j90": len(near),
            "factor": round(median(math.floor(j["peak"] / j["base"]) for j in near), 1),
            "hours": round(median(j["last"] - j["start"] for j in near) / 3600, 1),
            "minutes": round(median(j["last"] - j["start"] for j in near) / 60), "last": near[-1],
            "pattern": pattern([j["start"] for j in its if counted(j) and not j["coarse"]]),
            "running": running, "price": price, "listed": listed, "base": base,
            "dev": round((price / base - 1) * 100, 1) if price is not None and base else None, "potential": score, "cand": cand}
    return {"at": at, "current": current, "log": log, "mark": mark, "building": mark is not None and not mark["done"],
            "sold": sold, "figures": figures}


def beat_text(f):
    """an item's figures (house_findings') as the game reads them (Flips.lua), whole numbers by commas:
    j30, j90, factor x 10, minutes (the middle length), the newest jump's start, factor, minutes, whether it
    runs (1), whether it is coarse (1), the pattern's weekdays as digits (empty: none), its window's first
    hour (empty: none), candidate (1), base (copper; empty: none)"""
    last, shape = f["last"], f["pattern"] or {}
    first = shape.get("from")
    return ",".join(str(v) for v in (
        f["j30"], f["j90"], round(f["factor"] * 10), f["minutes"], last["start"], math.floor(last["peak"] / last["base"]),
        round((last["last"] - last["start"]) / 60), int(last["ended"] is None), int(bool(last["coarse"])),
        "".join(str(day) for day in shape.get("days") or ()), "" if first is None else first, int(f["cand"]),
        "" if not f["base"] else round(f["base"])))
