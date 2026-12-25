"""The offers in one list of auctions: units listed clearly under what the rest of an item's listings
ask, which could be bought and listed again.

An item's listings are split into a lot (its cheapest units) and the rest. The rest's market is the
middle unit price of the cheapest quarter of its units: hundreds listed just above the lot make that
the market, one odd listing above it does not. The lot is an offer when every unit of it, sold at that
market less the auction house's cut, still makes MIN_MARGIN. Of all the splits the one with the most
profit is kept.

What keeps a cheap market from passing as a lot: the lot is at most LOT_SHARE of the units listed
(more than that at a price is the price, so an item whose cheapest price alone has more is none), and
the rest has at least MIN_REST units (fewer are not a market). The rule follows Trade Prince's (its core/deal_rule.lua, rest_market; MIT licence), without
the sellers it counts, which the API does not give.

Nothing here knows what sells. The addon holds an offer against the item's usual price and TSM's
sale figures, and fits the lot to the player's gold.
"""

from collections import defaultdict, namedtuple
from math import ceil

import game

CUT = game.CURRENT.CUT  # percent: what a faction's auction house keeps of a sale
MIN_MARGIN = 5  # percent
LOT_SHARE = 0.25
REST_SHARE = 0.25
MIN_REST = 3
MAX_TIERS = 8

# rest: the market of the units above the lot, copper per unit; tiers: the lot as (unit price, units),
# cheapest first; profit: what the whole lot makes at that market, copper
Offer = namedtuple("Offer", "rest tiers profit")


def find(rows):
    """rows of (item key, unit price, quantity) -> {item key: Offer}, only items with one"""
    by_item = defaultdict(lambda: defaultdict(int))
    for key, price, quantity in rows:
        by_item[key][price] += quantity
    offers = {}
    for key, at_price in by_item.items():
        offer = _offer(sorted(at_price.items()))
        if offer:
            offers[key] = offer
    return offers


def _offer(tiers):
    total = sum(units for _, units in tiers)
    best = None
    lot_units = lot_cost = 0
    for k in range(1, min(len(tiers), MAX_TIERS + 1)):
        price, units = tiers[k - 1]
        lot_units += units
        lot_cost += price * units
        rest_units = total - lot_units
        if rest_units < MIN_REST or lot_units > total * LOT_SHARE:
            break
        rest = _market(tiers[k:], rest_units)
        net = rest * (100 - CUT) // 100
        if price * (100 + MIN_MARGIN) > net * 100:
            continue
        profit = lot_units * net - lot_cost
        if best is None or profit > best.profit:
            best = Offer(rest, tuple(tiers[:k]), profit)
    return best


def _market(tiers, units):
    middle = ceil(max(1, ceil(units * REST_SHARE)) / 2)
    seen = 0
    for price, count in tiers:
        seen += count
        if seen >= middle:
            return price
    return tiers[-1][0]
