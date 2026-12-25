"""One list of auctions as one line per item.

The market price is what a buyer pays for a modest amount now: the middle unit price of the cheapest
5% of the units listed (at least one unit). With thousands of units a single cheap listing does not
move it; with a handful it is the cheapest listing itself. It is an asking price: nothing here says
what sold.
"""

from collections import defaultdict, namedtuple
from math import ceil

CHEAP_SHARE = 0.05

# market, low: copper per unit; units: how many are listed; listings: in how many auctions
Line = namedtuple("Line", "market low units listings")


def summarize(rows):
    """rows of (item key, unit price, quantity) -> {item key: Line}"""
    by_item = defaultdict(list)
    for key, price, quantity in rows:
        by_item[key].append((price, quantity))
    return {key: _line(listings) for key, listings in by_item.items()}


def summarize_tiers(tiers):
    """{item key: {unit price: [units, listings]}} (a list as retail.py keeps it, its auctions summed by
    price as they are read) -> {item key: Line}, the same lines summarize gives for the list's rows"""
    lines = {}
    for key, at_price in tiers.items():
        prices = sorted(at_price)
        units = sum(at_price[price][0] for price in prices)
        middle = ceil(max(1, ceil(units * CHEAP_SHARE)) / 2)
        market, seen = prices[-1], 0
        for price in prices:
            seen += at_price[price][0]
            if seen >= middle:
                market = price
                break
        lines[key] = Line(market, prices[0], units, sum(at_price[price][1] for price in prices))
    return lines


def _line(listings):
    listings.sort()
    units = sum(quantity for _, quantity in listings)
    # the unit in the middle of the cheapest share, counted from the cheapest
    middle = ceil(max(1, ceil(units * CHEAP_SHARE)) / 2)
    market = listings[-1][0]
    seen = 0
    for price, quantity in listings:
        seen += quantity
        if seen >= middle:
            market = price
            break
    return Line(market, listings[0][0], units, len(listings))
