"""What TradeSkillMaster's public files say of a house's items and of the region's
(https://tradeskillmaster.com/public-data). Pricing data from TradeSkillMaster.

    {BASE}/{game}/{region}/realm/{house}/items.csv   a house: about every 3 hours
        itemId,name,marketValue,minBuyout,recent,historical,updatedAt
    {BASE}/{game}/{region}/region/items.csv          the region: about once a day
        itemId,name,marketValue,historical,avgSalePrice,saleRate,soldPerDay,updatedAt

Prices in copper; saleRate a share from 0 to 1, soldPerDay units a day over the region; updatedAt
one ISO time (UTC) for the whole file. The same figures TSM gives in the game (DBMarket, DBHistorical,
DBRecent, DBRegionSaleAvg, DBRegionSoldPerDay, DBRegionSaleRate), there for a player without TSM.

Its terms: each file downloaded at most once per update. So a file is asked for at most every
REALM_HOURS / REGION_HOURS, with the ETag and the time it carried (an answer 304: nothing new), and a
house without a file (Blackwater has none: 404) only once a day. The format may change or go: columns
are read by their names, a missing one is empty, a bad row is skipped, and nothing here is needed:
a file that cannot be read leaves what was read before, and the addon goes on without.
"""

import csv
import datetime
import http.client
import io
import math
import urllib.error
import urllib.request

BASE = "https://public-data.tradeskillmaster.com"
REALM_HOURS, REGION_HOURS, MISSING_HOURS = 3, 24, 24
# bytes a file may have at most (they have about half a megabyte)
MOST_BYTES = 20_000_000

# the columns read, by name: {column: field}
REALM = {"name": "name", "marketValue": "market", "minBuyout": "min_buyout", "recent": "recent", "historical": "historical"}
REGION = {"name": "name", "marketValue": "market", "historical": "historical", "avgSalePrice": "paid", "saleRate": "rate", "soldPerDay": "sold"}
# the fields that are shares or counts with decimals; every other but name is whole copper
DECIMAL = ("rate", "sold")
# the highest value a field may have (anything over it, below 0 or not finite is no value): copper,
# units sold a day, the share that sold
MOST = {"rate": 1, "sold": 10 ** 7}
MOST_COPPER = 10 ** 10


class Unavailable(Exception):
    pass


def slug(house):
    """what TSM calls a house in its paths: "normal-alliance" """
    return house.key.lower().replace(" ", "-")


def realm_url(game, region, house):
    return f"{BASE}/{game}/{region}/realm/{slug(house)}/items.csv"


def region_url(game, region):
    return f"{BASE}/{game}/{region}/region/items.csv"


def due(state, now, hours):
    """whether a file is to be asked for again: never asked, or asked `hours` ago (a file that was not
    there: MISSING_HOURS); state as Store.tsm_file gives it. Asked "later" than now (the clock was set
    back) counts as asked now: fetch.read_tsm keeps it so, and the file waits one interval at most."""
    if not state:
        return True
    wait = MISSING_HOURS if state["missing"] else hours
    return now - min(state["asked"], now) >= wait * 3600


def _open(request):
    return urllib.request.urlopen(request, timeout=120)


def ask(url, etag=None, modified=None, opener=_open):
    """(status, text, etag, modified): 200 with the file's text, 304 (not changed since the ETag or
    time given) or 404 (no such file) without. Raises Unavailable for anything else."""
    headers = {"User-Agent": "ah-fetcher/1.0", "Accept": "text/csv"}
    if etag:
        headers["If-None-Match"] = etag
    if modified:
        headers["If-Modified-Since"] = modified
    try:
        with opener(urllib.request.Request(url, headers=headers)) as response:
            body = response.read(MOST_BYTES + 1)
            if len(body) > MOST_BYTES:
                raise Unavailable("the file is too large")
            return 200, body.decode("utf-8-sig"), response.headers.get("ETag"), response.headers.get("Last-Modified")
    except urllib.error.HTTPError as error:
        error.close()  # (it holds the connection)
        if error.code in (304, 404):
            return error.code, None, etag, modified
        raise Unavailable(f"HTTP {error.code}") from error
    except (OSError, ValueError, http.client.HTTPException) as error:  # (no connection, a timeout, not UTF-8)
        raise Unavailable(f"{error}") from error


def _number(text, field):
    """a field's value: a finite number from 0 to its MOST (copper rounded to whole), else None"""
    try:
        value = float(text)
    except (TypeError, ValueError):
        return None
    if not (math.isfinite(value) and 0 <= value <= MOST.get(field, MOST_COPPER)):
        return None
    return value if field in DECIMAL else round(value)


def _time(text):
    try:
        return int(datetime.datetime.fromisoformat((text or "").strip().replace("Z", "+00:00")).timestamp())
    except (ValueError, OverflowError, OSError):
        return None


def parse(text, columns):
    """({item ID as text: {field: value or None}}, updatedAt as Unix seconds or None) of a file's text,
    columns REALM or REGION. A row without a whole item ID is skipped; a value that is missing, no
    number or out of bounds (_number) is None. Raises Unavailable when the file has no itemId column."""
    reader = csv.DictReader(io.StringIO(text))
    if "itemId" not in (reader.fieldnames or []):
        raise Unavailable("the file has no itemId column")
    rows, updated = {}, None
    try:
        for row in reader:
            item = (row.get("itemId") or "").strip()
            if not item.isdigit() or item.startswith("0"):
                continue
            entry = {}
            for column, field in columns.items():
                value = row.get(column)
                entry[field] = (value or None) if field == "name" else _number(value, field)
            rows[item] = entry
            at = _time(row.get("updatedAt"))
            updated = at if at and (updated is None or at > updated) else updated
    except csv.Error as error:
        raise Unavailable(f"{error}") from error
    return rows, updated
