"""WoW Retail as a source of auctions: the same names as forever.py (game.py says what they are).

Retail has realms, and several realms can share one auction house: a connected realm, whose number the
API names it by. A house here is one connected realm: its key is "Realm-<connected realm number>" (what
the addon looks it up by; never a realm's name), and it carries the numbers of all its realms (the
addon finds its house by the game's realm number, GetRealmID). Both factions share the house.

A house has two lists, as on Forever, but the stackable goods are the region's, one list for every
realm of it (/data/wow/auctions/commodities: some 100 MB of JSON, near a million auctions): read once a
look (Retail.fetch keeps it for every house of the region) and never held whole (api.Api.stream).

Gear differs by its bonus IDs and modifiers (item level, sockets, crafted quality): one price per item
ID is wrong for it. So far only plain auctions are kept (plain): no bonus_lists, no modifiers, no pet's
fields; the rest is dropped as it is read, and how many were is printed as a count. The fields of the
answers are as Blizzard documents them, not checked against a live answer yet: a field that is missing
or not as expected makes an auction not taken, never a failure.
"""

import re
from array import array
from collections import namedtuple

import api

GAME = "retail"

# percent the auction house keeps of a sale
CUT = 5
# how long an auction runs, in hours, by the number the game knows its duration under (1, 2, 3)
HOURS = (12, 24, 48)
# the game as texts for an AI provider name it (the region only, never a realm: no AI is asked for
# Retail yet)
TITLE = "WoW Retail"
REALMS = {"en": "the realms of WoW Retail", "de": "die Realms von WoW Retail"}

# the regions whose API this source asks (China has its own, not served)
REGIONS = api.REGIONS
# what an auction's number and quantity may be at most (Listed keeps them as 64-bit numbers)
MOST_WHOLE = 2 ** 63 - 1

# key: what the addon looks a house up by, "Realm-1403"; realms: the numbers of the realms that share it
House = namedtuple("House", "id key realms")
KEY = re.compile(r"Realm-([1-9][0-9]{0,9})", re.ASCII)
# the highest number a connected realm or a realm may have here (the store keeps it as an INTEGER)
MOST_ID = 2 ** 31 - 1

KINDS = ("items", "commodities")
# an auction's time left as the API names it, kept as a small code; any other value is unknown (None)
TIME_LEFT = {"SHORT": 1, "MEDIUM": 2, "LONG": 3, "VERY_LONG": 4}
# the time left code's bounds, seconds: Blizzard's documented classes (SHORT under 30 min, MEDIUM 30 min
# to 2 h, LONG 2 to 12 h, VERY_LONG over 12 h), VERY_LONG at most 48 h, Retail's longest listing
TIME_LEFT_SECONDS = {1: (0, 1800), 2: (1800, 7200), 3: (7200, 43200), 4: (43200, 172800)}

# the item's fields that make an auction not plain (any field whose name starts with "pet_" too)
NOT_PLAIN = ("bonus_lists", "modifiers")


def _number(value):
    """a whole number from 1 to MOST_ID, else None"""
    if isinstance(value, int) and not isinstance(value, bool) and 0 < value <= MOST_ID:
        return value
    return None


def house(entry):
    """A house as markets.py gives it ({"id": 1403, "realms": [1403, 1404]}) as a House, its realms
    sorted, without doubles; None when the number is none (a realm number that is none is left out)."""
    if not isinstance(entry, dict):
        return None
    number = _number(entry.get("id"))
    if number is None:
        return None
    given = entry.get("realms")
    realms = sorted({r for r in given if _number(r) is not None}) if isinstance(given, (list, tuple)) else []
    return House(number, f"Realm-{number}", tuple(realms))


def house_id(key):
    """the store's number of a house the addon names "Realm-1403"; None when it is no such key"""
    found = KEY.fullmatch(key) if isinstance(key, str) else None
    return found and _number(int(found[1]))


def house_words(house):
    """a house as texts for an AI provider would name it: never a realm, nor its number"""
    return "a Retail auction house"


def house_fields(house):
    """what Data.lua's line of a house carries of it beside its id: the numbers of its realms"""
    return "realms = {" + ", ".join(str(r) for r in house.realms) + "}"


def house_table(houses=()):
    """the lines that list the houses given (Retail has no fixed list of them): key and realm numbers"""
    lines = ["key             realms"]
    for each in houses:
        lines.append(f"{each.key:<15} " + ", ".join(str(r) for r in each.realms))
    return lines


def plain(item):
    """whether an auction's item is a plain one: an item ID and none of what makes gear or a pet differ
    (NOT_PLAIN, pet_*); an empty list of bonus IDs counts as none"""
    if not isinstance(item, dict) or _number(item.get("id")) is None:
        return False
    for name, value in item.items():
        if (name in NOT_PLAIN or name.startswith("pet_")) and value not in (None, [], {}):
            return False
    return True


def item_key(item):
    """An item of the API as the key prices are kept under: the item ID (only plain items are kept)."""
    return str(item["id"])


def _whole(value):
    """a positive whole number up to MOST_WHOLE, else None"""
    return value if isinstance(value, int) and not isinstance(value, bool) and 0 < value <= MOST_WHOLE else None


class Listed:
    """{auction ID: (item key, quantity)} of a list as forever.listed gives it, kept as three arrays of
    whole numbers (some 24 bytes an auction, where a dict takes some 200): the region's commodities have
    near a million. items() as a dict's."""

    def __init__(self):
        self.ids, self.items_, self.quantities = array("q"), array("q"), array("q")

    def add(self, number, item, quantity):
        self.ids.append(number)
        self.items_.append(item)
        self.quantities.append(quantity)

    def __len__(self):
        return len(self.ids)

    def items(self):
        for number, item, quantity in zip(self.ids, self.items_, self.quantities):
            yield number, (str(item), quantity)

    def rows(self):
        """(auction ID, item key, quantity) a row, as Store.count_flows_bulk takes them"""
        for number, item, quantity in zip(self.ids, self.items_, self.quantities):
            yield number, str(item), quantity


class _List:
    """one list as it is read, an auction at a time (Retail.fetch): its plain auctions summed by item
    and price (tiers), by their auction IDs (listed) and, for an item list, each in full (lots); how
    many were dropped as not plain"""

    def __init__(self, kind):
        self.kind, self.tiers, self.listed, self.lots, self.dropped = kind, {}, Listed(), {} if kind == "items" else None, 0

    def __call__(self, auction):
        """one auction of the list taken in; one that is not plain, or whose number or quantity is none
        (missing, not a whole number, too large to keep) counted as dropped"""
        item = auction.get("item") if isinstance(auction, dict) else None
        if not plain(item):
            self.dropped += 1
            return
        given = auction.get("quantity")
        number, quantity = _whole(auction.get("id")), (1 if given is None else _whole(given))
        if number is None or quantity is None:
            self.dropped += 1
            return
        key = item["id"]
        self.listed.add(number, key, quantity)
        if self.kind == "commodities":
            price = _whole(auction.get("unit_price"))
        else:
            buyout, bid = _whole(auction.get("buyout")), _whole(auction.get("bid"))
            self.lots[number] = (str(key), buyout, bid, quantity, TIME_LEFT.get(auction.get("time_left")))
            # (a listing with only a bid has no price anyone can buy at)
            price = buyout // quantity if buyout else None
        if price:
            tier = self.tiers.setdefault(str(key), {}).setdefault(price, [0, 0])
            tier[0] += quantity
            tier[1] += 1

    def rows(self):
        """the list as rows of (item key, unit price, units): one row a price of an item (deals.find
        sums them so; market.summarize_tiers, not summarize, makes its lines: a row is no listing)"""
        return [(key, price, units) for key, at_price in self.tiers.items() for price, (units, _) in at_price.items()]


class Retail:
    """The source of one region: fetch as forever.Forever's, and after it tiers (the list summed by item
    and price: market.summarize_tiers), listed (Listed), lots (an item list's auctions in full, as
    forever.lots) and dropped (auctions not plain). One source a look: the region's commodities are read
    once and given to every house of it."""

    name = GAME
    KINDS = KINDS

    def __init__(self, api, region):
        if region not in REGIONS:
            raise ValueError(f"Unknown region {region!r}: one of {', '.join(REGIONS)}.")
        self.api, self.region = api, region
        self.namespace = f"dynamic-{region}"
        self.tiers = self.listed = self.lots = None
        self.dropped = 0
        # the region's commodities as read in this look: (rows, modified, the list, the time asked with);
        # an ApiError when that failed; None before
        self._commodities = None
        # the time the region's commodities are asked with (ask_commodities); False: each house's own
        self._region_since = False

    def ask_commodities(self, sinces):
        """the times of the newest commodities list each house of this look has (None: none yet): the
        region's list is asked for once, with the oldest, and each house then gets what its own entitles
        it to"""
        sinces = list(sinces)
        self._region_since = None if not sinces or None in sinces else min(sinces)

    def resolve(self, entry):
        """A house as markets.py gives it ({"id", "realms"}) as a House."""
        found = house(entry)
        if found is None:
            raise ValueError("Unknown connected realm: its number is a whole number from 1 on.")
        return found

    def fetch(self, house, kind, modified_since=None):
        """One list of a house. Returns (rows, modified): rows of (item key, unit price in copper, units),
        one a price of an item, and when the server made the list (Unix seconds). rows is None when the
        server has nothing newer than modified_since. The commodities are the region's: read once a look
        (with the time ask_commodities gave, else with the first house's), each house getting what its
        own modified_since entitles it to; asked for again only for a house older than the time asked
        with, when that brought nothing new (ask_commodities makes that never happen)."""
        self.tiers = self.listed = self.lots = None
        self.dropped = 0
        if kind == "commodities":
            cached = self._commodities
            if isinstance(cached, Exception):
                # (a region's list that failed, in any way (no memory too), fails every house of this look
                # alike: not asked for again, near 100 MB a time)
                raise cached.with_traceback(None)
            if cached is None or (cached[0] is None and not _covered(modified_since, cached[3])):
                asked = modified_since if self._region_since is False else self._region_since
                try:
                    cached = self._read("/data/wow/auctions/commodities", kind, asked)
                except Exception as error:
                    # (kept without its trace and what it came of: the trace's frames would hold the list
                    # read so far for the rest of the look)
                    self._commodities = error.with_traceback(None)
                    self._commodities.__context__ = self._commodities.__cause__ = None
                    raise
                self._commodities = cached
            rows, modified, found, asked = cached
            if rows is None:
                return None, modified_since if _covered(modified_since, asked) else modified
            if _covered(modified_since, modified):
                # (the list is no newer than what this house has)
                return None, modified_since
        elif kind == "items":
            rows, modified, found, _ = self._read(f"/data/wow/connected-realm/{house.id}/auctions", kind, modified_since)
            if rows is None:
                return None, modified
        else:
            raise ValueError(f"Unknown kind {kind!r}")
        self.tiers, self.listed, self.lots, self.dropped = found.tiers, found.listed, found.lots, found.dropped
        if found.dropped:
            # (a count only: no realm's name, the house by its number)
            print(f"{house.key} {kind}: {found.dropped} auctions left out (not plain)")
        return rows, modified

    def _read(self, path, kind, since):
        """(rows or None, modified, the list read, since) of one list asked for"""
        found = _List(kind)
        count, modified = self.api.stream(path, self.namespace, found, modified_since=since)
        return (None if count is None else found.rows()), modified, found, since


def _covered(since, at):
    """whether a house that has lists up to `since` has nothing to get of a list of `at`"""
    return since is not None and at is not None and at <= since


# the source of this game, as fetch.py makes it (game.py: every game's module has one)
SOURCE = Retail
