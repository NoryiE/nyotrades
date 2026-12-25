"""WoW Forever as a source of auctions.

Forever has no realms: a character plays under a ruleset ("mode"), and each mode has three auction
houses, the Alliance's, the Horde's and Blackwater's (neutral). The API lists all fifteen houses under
every ruleset and answers the same for a house whichever ruleset is in the path (seen 2026-12-05), so
which house belongs to which mode is not in its answers. The table below is from what it does say:
the houses' names give the side; 112, 115 and 118 are empty, as Hardcore, which has not opened;
TradeSkillMaster's data for a Normal Alliance character matches house 111. The Roleplay rows are
community reports, not checked.

A source gives fetch.py three things: resolve (a house of config.json as a House), KINDS (the lists
a house has) and fetch (one list as rows). Another game is another module with the same three.
"""

from collections import namedtuple

GAME = "forever"

# What else of the game the companion goes by (game.py picks the game; another game's module has the
# same names). The addon's own figures stand in its Game.lua.
# percent the auction house keeps of a sale
CUT = 5
# how long an auction runs, in hours, by the number the game knows its duration under (1, 2, 3)
HOURS = (2, 8, 24)
# the game as texts for an AI provider name it
TITLE = "WoW Forever"
REALMS = {"en": "the realms of WoW Forever", "de": "die Realms von WoW Forever"}

MODES = ("Normal", "PvP", "Roleplay", "Roleplay PvP", "Hardcore")
SIDES = ("Alliance", "Horde", "Blackwater")

# the ruleset in a request's path; Hardcore has none yet, and any ruleset answers for every house
RULESETS = {"PvP": 1, "Normal": 2, "Roleplay": 3, "Roleplay PvP": 15}

HOUSES = {
    ("PvP", "Alliance"): 110, ("Normal", "Alliance"): 111, ("Hardcore", "Alliance"): 112,
    ("PvP", "Horde"): 113, ("Normal", "Horde"): 114, ("Hardcore", "Horde"): 115,
    ("PvP", "Blackwater"): 116, ("Normal", "Blackwater"): 117, ("Hardcore", "Blackwater"): 118,
    ("Roleplay", "Alliance"): 119, ("Roleplay", "Horde"): 120, ("Roleplay", "Blackwater"): 121,
    ("Roleplay PvP", "Alliance"): 123, ("Roleplay PvP", "Horde"): 124, ("Roleplay PvP", "Blackwater"): 125,
}

# key: what the addon looks a house up by, "Normal-Alliance"
House = namedtuple("House", "id key mode side")

# the lists of a house: gear and other single items, and stackable goods
KINDS = ("items", "commodities")
# an auction's time left as the API names it, kept as a small code (lives.TIME_LEFT has their bounds);
# any other value is unknown (None)
TIME_LEFT = {"SHORT": 1, "MEDIUM": 2, "LONG": 3, "VERY_LONG": 4}
# the time left code's bounds, seconds (lives.TIME_LEFT):
# Blizzard's documented classes (SHORT under 30 min, MEDIUM 30 min to 2 h, LONG 2 to 12 h, VERY_LONG
# over 12 h), VERY_LONG at most 24 h: this client's longest listing (its auctions run 2, 8 or 24 h). The
# classes' own bounds are still not checked against this client (Classic's LONG is 2 to 8 h), and LONG's
# upper bound is left as it is: a shorter real class only makes fewer lives expired and more unknown, none
# bought. (VERY_LONG's upper bound is never reached by a gap of MOST_GAP or less: it changes no fate.)
TIME_LEFT_SECONDS = {1: (0, 1800), 2: (1800, 7200), 3: (7200, 43200), 4: (43200, 86400)}


def house(entry):
    """A house of config.json ({"mode": "Normal", "side": "Alliance"}) as a House; None when it is no
    known one."""
    if not isinstance(entry, dict):
        return None
    mode, side = entry.get("mode"), entry.get("side")
    number = HOUSES.get((mode, side))
    return None if number is None else House(number, f"{mode}-{side}", mode, side)


def house_id(key):
    """the store's number of a house the addon names "Normal-Alliance"; None when it is no known one"""
    mode, _, side = (key if isinstance(key, str) else "").rpartition("-")
    return HOUSES.get((mode, side))


def house_words(house):
    """a house as texts for an AI provider name it, as "Normal Alliance" """
    return f"{house.mode} {house.side}"


def house_fields(house):
    """what Data.lua's line of a house carries of it beside its id: its mode and side"""
    return f'mode = "{house.mode}", side = "{house.side}"'


def house_table():
    """the lines that list every house: mode, side and the store's number"""
    lines = ["mode            side          id"]
    for (mode, side), number in sorted(HOUSES.items(), key=lambda entry: entry[1]):
        lines.append(f"{mode:<15} {side:<13} {number}")
    return lines


class Forever:
    name = GAME
    KINDS = KINDS

    def __init__(self, api, region):
        self.api = api
        self.namespace = f"dynamic-{GAME}-{region}"

    def resolve(self, entry):
        """A house of config.json ({"mode": "Normal", "side": "Alliance"}) as a House."""
        mode, side = entry.get("mode"), entry.get("side")
        if (mode, side) not in HOUSES:
            raise ValueError(
                f"Unknown house {entry}: mode is one of {', '.join(MODES)}; side one of {', '.join(SIDES)}."
            )
        return House(HOUSES[mode, side], f"{mode}-{side}", mode, side)

    def fetch(self, house, kind, modified_since=None):
        """One list of a house. Returns (rows, modified): rows of (item key, unit price in copper,
        quantity), and when the server made the list (Unix seconds). rows is None when the server has
        nothing newer than modified_since."""
        ruleset = RULESETS.get(house.mode, RULESETS["Normal"])
        path = f"/data/wow/ruleset/{ruleset}/auctions/{house.id}"
        if kind == "commodities":
            path += "/commodities"
        data, modified = self.api.get(path, self.namespace, modified_since=modified_since)
        # (the same list by its auctions, for what was listed and what went since the list before:
        # Store.add_flow)
        self.listed = self.lots = None
        if data is None:
            return None, modified
        self.listed = listed(data.get("auctions", ()))
        # (an item list by its auctions in full, for their lives: Store.add_lives)
        if kind == "items":
            self.lots = lots(data.get("auctions", ()))
        return list(_rows(data.get("auctions", ()), kind)), modified


# the source of this game, as fetch.py makes it (game.py: every game's module has one)
SOURCE = Forever


def item_key(item):
    """An item of the API as the key prices are kept under: the item ID, and for gear with a random
    ending ("of the Eagle") the ending's bonus ID after it, "8213:12719". The same item has one price
    per ending."""
    bonus = item.get("bonus_lists")
    if bonus:
        return f"{item['id']}:" + ":".join(str(b) for b in sorted(bonus))
    return str(item["id"])


def listed(auctions):
    """{auction ID: (item key, quantity)}: every auction of a list by the number the server gives it.
    An auction keeps its number while it is up; of a commodity's the quantity shrinks as it is bought."""
    return {a["id"]: (item_key(a["item"]), a.get("quantity") or 1) for a in auctions if "id" in a}


def lots(auctions):
    """{auction ID: (item key, buyout, bid, quantity, time left code)} of an item list: buyout and bid
    copper for the whole auction (None when not given or not a positive whole number), the time left as
    TIME_LEFT's code (None when the API names another or none)"""
    found = {}
    for a in auctions:
        if "id" not in a or "item" not in a:
            continue
        money = [a.get(name) if isinstance(a.get(name), int) and not isinstance(a.get(name), bool) and a.get(name) > 0 else None
                 for name in ("buyout", "bid")]
        quantity = a.get("quantity") if isinstance(a.get("quantity"), int) and a.get("quantity") > 0 else 1
        found[a["id"]] = (item_key(a["item"]), money[0], money[1], quantity, TIME_LEFT.get(a.get("time_left")))
    return found


def _rows(auctions, kind):
    for auction in auctions:
        quantity = auction.get("quantity") or 1
        if kind == "commodities":
            price = auction.get("unit_price")
        else:
            # (a listing with only a bid has no price anyone can buy at)
            price = auction.get("buyout")
            price = price // quantity if price else None
        if price and price > 0:
            yield item_key(auction["item"]), price, quantity
