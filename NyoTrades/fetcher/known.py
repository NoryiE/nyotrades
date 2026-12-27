"""What Forever AH (https://forever-ah.com/api/) knows of a house's items: its market value and how
much of an item goes a day. Read as a whole list per house, a few times a day: these are figures of
weeks, which an hour does not move.

Source: Forever AH, from Blizzard's Battle.net API. Free, no key; it asks for about one request a
second, and answers 503 when busy. Nothing here is needed: a house whose list cannot be read keeps
the one it has, and without any the addon judges by TradeSkillMaster alone.

    market      "market_value": a 14-day mean of each day's 10th-percentile price, the newer days counting more
    historical  "historical_value": the same over 60 days
    sold        "sold_per_day": the auctions that left the hourly lists with two hours or more to run.
                Cancelled ones count too, so it runs high: good to tell what goes from what does not,
                not as a number of sales
    days        "days_seen": on how many days the item was listed
    vendor      the item's "sell_price": what a vendor gives for it by Blizzard's item data. A hint only:
                the addon asks the game itself before it calls anything a deal by it
"""

import calendar
import json
import time
import urllib.error
import urllib.request
from collections import namedtuple

BASE = "https://forever-ah.com/v1"
PAGE = 200
PAUSE = 1.2  # seconds between requests
TRIES = 6
BUSY_WAIT = 10  # seconds after a 503 or 429 that names no wait, times the try
MOST_WAIT = 60
WAIT_STEP = 5  # seconds at most between two looks at stop() while it waits for a further try
ANSWER_WAIT = 30  # seconds for an answer: a page is about 130 KB and comes in a second

Known = namedtuple("Known", "market historical sold days vendor", defaults=(0,))


class Unavailable(Exception):
    pass


class Stopped(Unavailable):
    """the reading was given up because stop() said so, not for want of an answer"""


def _get(path):
    request = urllib.request.Request(BASE + path, headers={"User-Agent": "ah-fetcher/1.0", "Accept": "application/json"})
    with urllib.request.urlopen(request, timeout=ANSWER_WAIT) as response:
        return json.load(response)


def _wait(seconds, sleep, stop):
    """the wait before a further try, in steps of WAIT_STEP: given up (Stopped) once stop(), asked before each
    step and after the last, says so"""
    while seconds > 0:
        if stop():
            raise Stopped
        sleep(min(WAIT_STEP, seconds))
        seconds -= WAIT_STEP
    if stop():
        raise Stopped


def _ask(path, get, sleep, stop=lambda: False):
    for attempt in range(1, TRIES + 1):
        sleep(PAUSE)
        try:
            return get(path)
        except urllib.error.HTTPError as error:
            if error.code not in (429, 500, 502, 503, 504) or attempt == TRIES:
                raise Unavailable(f"Forever AH: {error.code} for {path}") from error
            wait = error.headers.get("Retry-After") if error.headers else None
            _wait(min(MOST_WAIT, int(wait) if wait and wait.isdigit() else BUSY_WAIT * attempt), sleep, stop)
        except (OSError, ValueError) as error:  # (no connection, a timeout, an answer that is not JSON)
            if attempt == TRIES:
                raise Unavailable(f"Forever AH: {error} for {path}") from error
            _wait(BUSY_WAIT * attempt, sleep, stop)


def house_key(region, house_id, get=_get, sleep=time.sleep, stop=lambda: False):
    """What Forever AH calls a house in its paths."""
    for house in _ask("/houses", get, sleep, stop):
        if house.get("region") == region and house.get("house_id") == house_id and house.get("house_type") == "real":
            return house.get("house_key")
    raise Unavailable(f"Forever AH has no house {house_id} in {region}")


def history(key, item, since, get=_get, sleep=time.sleep, stop=lambda: False):
    """An item's days in a house (by house_key) from the Unix time since on: [(day number, market,
    low, units)], the day number as the store's (Unix time / 86400). The market is Forever AH's
    "p10_unit", the price of the unit a tenth up the listings: near our own (the middle of the cheapest
    twentieth), a little over it where the cheap end is thin."""
    start = time.strftime("%Y-%m-%dT00:00:00Z", time.gmtime(since))
    answer = _ask(f"/houses/{key}/items/{item}/history?resolution=day&from={start}", get, sleep, stop)
    days = []
    for point in answer.get("points") or []:
        try:
            day = calendar.timegm(time.strptime(point["ts"][:10], "%Y-%m-%d")) // 86400
            market = int(point.get("p10_unit") or point.get("min_unit") or 0)
            if market > 0:
                days.append((day, market, int(point.get("min_unit") or market), int(point.get("quantity") or 0)))
        except (KeyError, TypeError, ValueError):
            continue
    return days


def read(region, house_id, get=_get, sleep=time.sleep, stop=lambda: False, part=None):
    """{item ID as text: Known} of a house. Raises Unavailable when the list cannot be read whole, Stopped
    once stop() says so (asked before each page and in the waits for a further try). part: a dict the
    caller keeps, empty at first: what was read of the list so far ("key", "offset", "total", "known"),
    from which a reading that was given up goes on when it is given again."""
    part = {} if part is None else part
    if "key" not in part:
        part.update(key=house_key(region, house_id, get, sleep, stop), offset=0, total=None, known={})
    key, known = part["key"], part["known"]
    while part["total"] is None or part["offset"] < part["total"]:
        if stop():
            raise Stopped
        page = _ask(f"/houses/{key}/market?limit={PAGE}&offset={part['offset']}", get, sleep, stop)
        rows, part["total"] = page.get("rows") or [], page.get("total") or 0
        if not rows:
            break
        for row in rows:
            stats, item = row.get("stats") or {}, row.get("item") or {}
            if item.get("item_id") is not None and stats.get("market_value"):
                known[str(item["item_id"])] = Known(
                    int(stats["market_value"]),
                    int(stats.get("historical_value") or 0),
                    round(stats.get("sold_per_day") or 0, 1),
                    int(stats.get("days_seen") or 0),
                    int(item.get("sell_price") or 0),
                )
        part["offset"] += len(rows)
    return known
