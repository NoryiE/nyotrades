"""What came of the addon's advice, and what its rules' values could be. Shown only ("shadow"): nothing
here is applied; rules.json stays the only way a value reaches the addon.

The addon writes down what the player decided at the auction house and what came of it (Journal.lua:
NyoTradesDB.journal), and the sales and returned auctions it read from the mailbox (Ledger.lua:
NyoTradesDB.ledger). The game writes those at logout and /reload into the addon's saved settings,
WTF/Account/<account>/SavedVariables/NyoTrades.lua (config.json "saved_variables": another path, or a
list of them). That file is only ever read here. Its journal and ledger lines are kept in the store
(the addon lets old ones go), each as often as one reading had it. Its NyoTradesDB.stamp (a number the
addon makes anew at every logout and /reload; older addons write none) is told back to the addon once
the reading is kept whole (Learner.stamps, Companion.lua's read.stamps): so the addon can tell that its
last writing was taken in.

A journal line is "kind;time;character;house;id;key;units;price" and ";name=value" extras (Journal.lua
says them all). Read here: u (the usual price), l (the cheapest another listed it at), hr (a posting's
hours: 2, 8 or 24, 0 not known), h (older lines' hours, a wrong figure: 12, 24, 48 for what were 2, 8, 24
hours; mapped, never rewritten: real_hours), d, t
(a deal's price and trust), and n, w: the units the item sold a day as the advice went by them, to a
tenth (Window.lua's ware.sold: "buy more", "sells fast / sells / hardly sells"), and whose figure (f
Forever AH, t TradeSkillMaster). Older lines have no n; nothing of them bears on the rules that need it.
Of a (the advice word) only "jump" is read: a posting or purchase made into a price jump bears on no rule
(APART).
A posting (p) may carry the chance to sell shown at the click: k (whole percent that all its units sell
within its hours), m what it rested on (d the house's days, f its week's flow, t TSM's figure; a later
addon writes l for single items judged from followed auctions), f the units listed ahead, and what the
model worked it out from, each in hundredths: gd the units a day it started from before chance_sold
(d, f: units that left the house a day; t: TSM's sold figure, not scaled by chance_sold), pd the units
posted a day, pf the price factor (100: not over usual by more than lone_over; under 100 it is, and the
chance is capped at chance_mid too), tw the weight of the listing's window against an even day (100:
even, or a listing of 24 hours); and, optional, of basis d: sp the house days' own spread (absent or
0: none). For d and f it is worked out again exactly (chance_of):
    s = hr/24 * tw/100
    D = gd/100 * chance_sold/100 * s * pf/100
    Q = f + n + chance_under/100 * pd/100 * s
    spread = max(chance_spread, sp)/100 with sp (a whole number from 0 on), else chance_spread/100
    chance = 0 when D <= 0; else l = 100 / (1 + e^(-1.702 * ln(D/Q) / spread)), and when
    Q <= 100 the middle one of l, 100 * P(Q, D) (the counting chance: gamma_share) and 50, else l;
    at most chance_most, and at most chance_mid when pf < 100.
The addon shows the three durations' chances non-decreasing (a thing sold within 2 hours has sold within
8), so in a flooded queue the k written can be a little over what the line's keys work out again.
The same names on other kinds of line are those kinds' own (a tip's k is its sort), so they are read
only after the line's kind.
A "t" line is a tip the companion's page named while it was shown: id the auction's (a tip on an own
auction) else 0, key the item (of a recipe: its product), units and price as the tip had them; k its
sort (sell, down, undercut, dear, deal, craft, unlearned, buyup, reset), v 1 said in the words / 0 only
in a list, o percent over usual, e what it said it brings in copper (sell: all its units after the cut;
deal, buyup: the profit of all its units; reset: that profit if the new price holds; craft, unlearned:
the profit of one making), r a deal's trust, f units listed under the auction (buyup: under the price to
sell at, the stock ahead). Of buyup and reset (Buyup.lua) the units are those advised and the price the
one up to which to buy (the dearest tier's); c the cost of all, s the price to sell or list again at, b
(reset) the result should the price fall back to usual (under 0 a loss), n, w sold a day and whose
figure (as with b and p lines), g percent of the gold it binds, m 1 a wall was flagged (buyup). A sort
not known here is passed over. The addon writes the same tip once a day, again only when its figure moved.

    postings   a posting (p) and its end, by the auction's ID at the same house: sold (s), taken down
               (c), gone at its end (x: run out, unless it sold and its gold was fetched before the list
               was read again) or before it (g: taken as sold). The ledger settles x and g where it can:
               a sale of the item's name, of the units left and at the posted price less the cut, between
               the posting and its end, is a sale; a mail that brought those units back is a run out (x)
               or a taking down (g). What it cannot settle stays uncertain, never a hit nor a miss; so
               does a posting whose auction ID the game did not say (no end can be told).
    purchases  a purchase (b) followed into the postings of the same item at the same house after it,
               first bought first posted; units that came back (taken down, run out) go up again with the
               next posting. Units posted beyond what was bought are the player's own and not followed.
               Settled when all its units sold, or SELL_DAYS after it (as the addon's ledger judges deals);
               uncertain when some went with an uncertain posting by then.
    came back  for "hold": whether an item's market price on its house came back to the usual price noted
               within BACK_DAYS after a day a purchase or posting found it under usual, one verdict per
               item, house and day; only where the day's own market was down too (the store's daily
               markets; kept once judged for good, as those days are not kept for ever: Store.came_back)
    chance     a posting with its chance (k) is judged (chance_outcome): 1 all its units sold (a sale is
               always within the listing), 0 run out (the ledger's mail brought the rest back); taken
               down, open, uncertain, sold only in part (PART_SOLD is no 1) and lines APART are not.
               Shown in bands by the rules' values now (chance_bands: low under chance_mid, high from
               chance_high), every basis. chance_sold is suggested only from judged postings of basis d
               or f with gd, pd, pf and tw (calibrate: the chance_sold within its bounds for which the
               chances worked out again add up to the postings that sold; CHANCE_EACH of each outcome)
    evidence   per rule what bears on its value (METHODS); a rule without is "not measurable yet" (REASONS)
    suggest    per rule a value: none under FEW outcomes; else a quarter of the way (STEP) from its value
               now towards what the outcomes point to, within its bounds (Rules.lua), pairs in order
    tips       one episode per sort, character, house and item while it is given day after day (a day
               without it ends one). Followed, as far as the journal shows it, from its first tip to
               FOLLOW_HOURS after its last; nothing seen while that window still runs is unknown, not "not
               followed" (the record's "over" counts the episodes whose window is over). A posting follows
               one tip at most: a mend tip's re-posting first, then sell, then craft (_FOLLOW_ORDER):
                 sell        a posting (p) of the item by the character at the house
                 deal        a purchase (b) of it
                 down, undercut, dear   a taking down (c) of the auction named; what came of it is the
                             next posting of the item within FOLLOW_HOURS of the taking down (none: unknown)
                 craft       a posting of the product; it may be of units not made (bought, or made
                             before): the journal does not show a making. None: unknown, not "not followed"
                 unlearned   never seen: learning a recipe is not in the journal (unknown)
                 buyup       purchases (b) of it in the window, each at the up-to price at most (UPTO_SLACK)
                             of the tip's latest line before it; followed from BUYUP_PART of the units
                             advised (fewer: neither followed nor not, a stray unit says nothing); more than
                             BOUGHT_MORE times them is "bought more"
                 reset       the same, followed only from RESET_PART of the units advised (fewer: no reset)
               A purchase is counted by every buying tip (deal, buyup, reset) whose own test it passes, and
               judged by each tip's own rule: no buying tip goes unfollowed because another took it (a deal
               comes out as it would without the others). Within one sort a purchase follows one tip.
               What came of a followed one is the outcome of that posting or purchase (sold / not sold /
               uncertain / open), and for sell and deal whether it brought what the tip said (SELL_SLACK,
               DEAL_SHARE); its hit is None until that is known. A buyup or reset is judged once its window
               is over (more may still be bought) and all its purchases settled (SELL_DAYS, as the deals):
               under PART_SOLD of the units bought sold, it did not sell (a miss: it was said to sell in
               days); else by the units sold, their sales less the cut against their cost. A buyup's hit:
               that made DEAL_SHARE of the profit said for so many units (by the line each purchase
               followed); a reset's: no loss (deposits not counted), and where its price to list again at
               is known, whether it held (sold at REACHED of it) or fell (under it, no loss). A purchase's
               sales are the ledger's as for the deals, matched first bought first sold, with their known
               limits (no character, no house; stock held before the journal began may be credited to a
               later purchase). One not followed is counted only: what would have come of it is not
               guessed. The record: per sort, and per sort and item for the TIP_ITEMS items of each sort
               tipped most.

The addon's names of characters and accounts are in the journal's lines and stay in the store: nothing
worked out here carries them. The characters' stock (NyoTradesDB.stock, Stock.lua: what each holds and
its gold) is read too (read_stock) and kept by file and the character's number: its name is never read.
"""

import bisect
import collections
import json
import math
import re
import time
import unicodedata
from pathlib import Path

import game
import markets
from store import DAILY_READ_DAYS, DAY as _DAY, Store

HERE = Path(__file__).resolve().parent
RULES_LUA = HERE.parent / "Rules.lua"
CONFIG = HERE / "config.json"
# Forever's game folder (_forever_): fetcher, NyoTrades, AddOns, Interface; Forever's beside it when the
# program runs in Retail's folder (markets.forever_places): its saved settings are Forever's
ROOT = markets.forever_places(HERE)[1]

DAY = 86400
# outcomes that bear on a rule: under FEW no value is suggested for it, ENOUGH are enough to go by (the
# addon's Companion tab says the same figures)
FEW, ENOUGH = 30, 100
# of the way from a rule's value now to what its outcomes point to: the most one evaluation moves
STEP = 0.25

# The method's own thresholds. Each is an estimate, to be held against what comes of it.
SELL_SHARE = 0.6    # estimate: "sell" may be said up to where postings priced there or over still sold this often
DEAR_SHARE = 0.5    # estimate: an auction's price is "dear" (orange) from where half or fewer of those so priced sold
FAR_SHARE = 0.25    # estimate: "too dear all the same" from where a quarter or fewer sold
SURE_SHARE = 0.9    # estimate: a price to post at is warned of under where nearly all so priced sold anyway
PAID_SHARE = 0.6    # estimate: a buying price is a good one where purchases at it or under paid off this often
GOOD_SHARE = 0.7    # estimate: a deal is "good" from the trust at which this many deals reached their price
MAYBE_SHARE = 0.4   # estimate: it "may be" one from where this many did
REACHED = 0.9       # estimate: a deal reached its price when its units brought this much of what it said
SIDE_LEAST = 10     # estimate: outcomes needed on a threshold's side for that threshold to count
SELL_DAYS = 3       # as Ledger.lua's STALE_DAYS: units bought and not sold in so many days count as unsold
PRICE_SLACK = 0.02  # estimate: a mail's gold may differ by this share from the posted price less the cut
CUT = game.CURRENT.CUT / 100  # the share of a sale the auction house keeps (Ledger.lua's CUT)
SAME = 180          # seconds: a mail's time is told this closely (Ledger.lua's SAME)
FAST_SHARE = 0.5    # estimate: "sells fast" from the units a day at which postings sold within a day this often
OK_SHARE = 0.6      # estimate: "sells" from the units a day at which postings sold at all (before they went) this often
BACK_DAYS = 7       # estimate: days after a line within which a price under usual is to come back
BACK_LEVEL = 0.95   # estimate: it came back when a day's market reached this share of the usual price noted
BACK_KNOWN = 4      # estimate: days of those with a market it takes to say it did not come back
BACK_SHARE = 0.6    # estimate: "hold" from where prices that far under usual came back this often
CANCEL_LATE = 0.5   # estimate: an auction taken down unsold after this share of its time had its chance: not sold
PART_SOLD = 0.5     # estimate: an auction that sold part and then went counts as sold from this share of its units
# What came of the tips (Journal.lua's t lines). Each an estimate.
TIP_SORTS = ("sell", "down", "undercut", "dear", "deal", "craft", "unlearned", "buyup", "reset")
MEND_SORTS = ("down", "undercut", "dear")
BUY_SORTS = ("buyup", "reset")  # tips to buy up to a price (Buyup.lua): followed by the units bought
FOLLOW_HOURS = 24   # estimate: a posting, purchase or taking down this long after a tip at most followed it
SELL_SLACK = 0.05   # estimate: a sell tip brought what it said when the units sold for this share under it at most
DEAL_SHARE = 0.5    # estimate: a deal tip brought what it said when its units made this share of the profit said
TIP_ITEMS = 30      # the items of each sort the record carries at most: those tipped most
UPTO_SLACK = 0.02   # estimate (as PRICE_SLACK): a purchase at this share over a buy-up's up-to price still followed it
BOUGHT_MORE = 1.25  # estimate: a buy-up or reset was bought clearly beyond what it said from this many times its units
BUYUP_PART = 0.25   # estimate: a buy-up is followed from this share of its units bought (less says nothing either way)
RESET_PART = 0.7    # estimate: a reset is followed only when this share of its units was bought (half a reset is none)
# Advice words (a=) whose lines bear on no rule: a price jump ("jump": an item selling fast whose cheapest
# listing stands at three times usual or more) is posted far over usual and sells or not by whether the
# jump lasts, not by its price against usual or its units a day; it would pull the rules ordinary items
# go by. Its postings and purchases are still followed (tips, what came of a purchase's units).
APART = ("jump",)

# The method per rule: (what bears on it, which side of a threshold is held against the share, the
# share, which threshold is taken). What bears on it:
#   post  postings settled, by their price against the usual price noted at posting: a hit is a sale
#         (one that sold part and went: PART_SOLD of its units or more), a miss one that ran out (or sold
#         less), or one taken down with nothing sold after CANCEL_LATE of its time was up; one taken down
#         sooner is the player's choice, and left out
#   buy   purchases settled, by their price against the usual price noted; a hit is one whose units
#         brought, less the cut, what they cost
#   deal  purchases of a deal settled, by the trust noted; a hit is one that reached its price (REACHED)
# Thresholds are whole numbers within the rule's bounds; "over": the outcomes at the threshold or over
# it, "under": at it or under. Taken:
#   highest  the highest threshold whose side has SIDE_LEAST outcomes and the share or more hits
#   lowest   the lowest such
#   falls    the lowest threshold whose side has SIDE_LEAST outcomes and fewer hits than the share
# In words:
#   sell_over    the furthest over usual at which postings priced there or dearer still sold SELL_SHARE
#   own_dear     the least over usual from which postings so priced or dearer sold under DEAR_SHARE
#   own_far      the same with FAR_SHARE
#   post_low     the dearest price against usual (the nearest to it) at which postings priced there or
#                cheaper still sold SURE_SHARE: under it a price gives away what would have sold anyway
#   buy_under    the dearest price against usual at which purchases there or cheaper paid off PAID_SHARE
#   seek_cheap   the same (the search's green says what "buy more" says)
#   seek_dear    the least over usual from which purchases there or dearer paid off under PAID_SHARE
#   sells_fast   the least units a day (noted with the posting) from which postings sold within a day
#                FAST_SHARE of the time. Within a day is told by the ledger's sale or by a sale seen within
#                a day of posting; one seen later may have sold sooner or not: left out. A posting that
#                went unsold (run out; taken down late) did not sell within a day.
#   sells_ok     the least units a day from which postings sold at all (as the "post" evidence) OK_SHARE
#   buy_sold     the least units a day (noted with the purchase) from which purchases paid off PAID_SHARE
#   hold_under   the nearest to usual (the highest) price against usual at which market prices found that
#                far under usual or further came back (BACK_LEVEL) within BACK_DAYS BACK_SHARE of the time:
#                the claim "hold" makes (a price far under usual comes back)
#   trust_good   the least trust from which deals reached their price GOOD_SHARE of the time
#   trust_maybe  the same with MAYBE_SHARE
#   chance_sold  "chance": the postings judged for their chance (chance_points), and "calibrate": the
#                value for which the chances worked out again (chance_of) add up to those that sold
# Outcomes that point nowhere (no threshold with enough on its side) leave the value as it is.
METHODS = {
    "sell_over": ("post", "over", SELL_SHARE, "highest"),
    "own_dear": ("post", "over", DEAR_SHARE, "falls"),
    "own_far": ("post", "over", FAR_SHARE, "falls"),
    "post_low": ("post", "under", SURE_SHARE, "highest"),
    "buy_under": ("buy", "under", PAID_SHARE, "highest"),
    "seek_cheap": ("buy", "under", PAID_SHARE, "highest"),
    "seek_dear": ("buy", "over", PAID_SHARE, "falls"),
    "trust_good": ("deal", "over", GOOD_SHARE, "lowest"),
    "trust_maybe": ("deal", "over", MAYBE_SHARE, "lowest"),
    "sells_fast": ("fast", "over", FAST_SHARE, "lowest"),
    "sells_ok": ("sold", "over", OK_SHARE, "lowest"),
    "buy_sold": ("bought", "over", PAID_SHARE, "lowest"),
    "hold_under": ("back", "under", BACK_SHARE, "highest"),
    "chance_sold": ("chance", None, None, "calibrate"),
}
# why a rule has nothing that bears on it yet, in a few words
REASONS = {
    "grows": "a market figure: no decision bears on it",
    "shrinks": "a market figure: no decision bears on it",
    "bait_share": "nothing tells bait after the fact",
    "bait_units": "nothing tells bait after the fact",
    "lone_over": "no outcome tells a lone seller's price",
    "lone_sellers": "no outcome tells a lone seller's price",
    "lone_units": "no outcome tells a lone seller's price",
    "lone_far": "no outcome tells a lone seller's price",
}
# the chance to sell shown at posting (Rules.lua's chance_*): of them only chance_sold is measured yet
CHANCE_RULES = ("chance_sold", "chance_under", "chance_spread", "chance_spread_tsm", "chance_high", "chance_mid", "chance_most")
REASONS.update({name: "the chance shown is not yet held against what came of the posting" for name in CHANCE_RULES if name not in METHODS})
# the same as codes, for the companion's page to say in its language (page.WORDS "reason.<code>")
REASON_CODES = {
    "grows": "market", "shrinks": "market", "bait_share": "bait", "bait_units": "bait",
    "lone_over": "lone", "lone_sellers": "lone", "lone_units": "lone", "lone_far": "lone",
    **{name: "chance" for name in CHANCE_RULES if name not in METHODS},
}
# What came of the chances (estimates): outcomes of each kind (sold, not sold) chance_sold needs besides
# FEW, so that the chances can add up to them from both sides; judged postings a band needs before it
# is shown (chance_bands); the bases worked out again with chance_sold (t goes by TSM's figure, not it);
# the keys a line needs for that
CHANCE_EACH = 5
CHANCE_BAND_LEAST = 5
CHANCE_BASES = ("d", "f")
CHANCE_KEYS = ("gd", "pd", "pf", "tw", "f")
CHANCE_BANDS = ("high", "mid", "low")
# the queue (units) up to which the counting chance (gamma_share) is taken into the chance, as the addon
CHANCE_COUNTED = 100
# the most terms gamma_share's series takes (as the addon): sane figures end long before
GAMMA_TERMS = 5000
# pairs kept in order as the addon's ns.rules_apply keeps them: (second, first), the second no further
# than the first, in this order
PAIRS = (("sells_ok", "sells_fast"), ("trust_maybe", "trust_good"), ("hold_under", "sell_over"), ("buy_under", "hold_under"))
# names Lua keeps for itself (no field may have one)
LUA_WORDS = frozenset(
    "and break do else elseif end false for function goto if in local nil not or repeat return then"
    " true until while".split()
)

Line = collections.namedtuple("Line", "kind at who house id key n price more text")
Entry = collections.namedtuple("Entry", "kind at id n money name house", defaults=(None,))


# --- the saved settings ---------------------------------------------------------------------------

_TOKEN = re.compile(
    r"""(?P<space>\s+|--[^\n]*)
      | (?P<string>"(?:[^"\\\n]|\\.|\\\n)*"|'(?:[^'\\\n]|\\.|\\\n)*')
      | (?P<odd>-?(?:inf|nan)(?:\(ind\))?(?![A-Za-z0-9_]))
      | (?P<number>-?(?:0[xX][0-9a-fA-F]+|(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?))
      | (?P<name>[A-Za-z_][A-Za-z0-9_]*)
      | (?P<sign>[{}\[\]=,;])""",
    re.X | re.S,
)
_ESCAPES = {"n": "\n", "t": "\t", "r": "\r", "a": "\a", "b": "\b", "f": "\f", "v": "\v", "\\": "\\", '"': '"', "'": "'", "\n": "\n"}
# tables nested deeper than this are no saved settings
_DEPTH = 64
# the addon's stamp is a whole number under this (as many digits as a Lua number keeps exactly)
STAMP_MOST = 2 ** 53


def _unquote(text):
    """a quoted string's text (a \\ddd is a byte, as Lua has it: the bytes are read as UTF-8)"""
    body, out, i = text[1:-1], bytearray(), 0
    while i < len(body):
        char = body[i]
        if char != "\\":
            out += char.encode("utf-8", errors="replace")
            i += 1
            continue
        nxt = body[i + 1]
        digits = re.match(r"\d{1,3}", body[i + 1:])
        if digits and int(digits[0]) < 256:
            out.append(int(digits[0]))
            i += 1 + len(digits[0])
        elif nxt in _ESCAPES:
            out += _ESCAPES[nxt].encode()
            i += 2
        else:
            raise ValueError(f"unknown escape \\{nxt}")
    return out.decode("utf-8", errors="replace")


def _tokens(text):
    tokens, at = [], 0
    while at < len(text):
        found = _TOKEN.match(text, at)
        if not found:
            raise ValueError(f"line {text.count(chr(10), 0, at) + 1}: unexpected {text[at]!r}")
        kind = found.lastgroup
        if kind != "space":
            tokens.append((kind, found.group()))
        at = found.end()
    return tokens


def read_lua(text):
    """The globals a file of saved settings sets, {name: value}: Lua's tables as dicts (fields without
    a key at 1, 2, ...), strings, numbers, true, false. Raises ValueError for anything else, or a file
    that ends early (half written): whatever goes wrong in reading it."""
    try:
        return _read_lua(text)
    except ValueError:
        raise
    except Exception as error:  # (a reading that fails in any other way is no reading either)
        raise ValueError(f"{type(error).__name__}: {error}") from error


def _read_lua(text):
    tokens, at = _tokens(text), 0

    def take(kind=None, value=None):
        nonlocal at
        if at >= len(tokens):
            raise ValueError("the file ends early")
        token = tokens[at]
        if kind and token[0] != kind or value and token[1] != value:
            raise ValueError(f"unexpected {token[1][:20]!r}")
        at += 1
        return token

    def value(depth):
        kind, text = take()
        if kind == "string":
            return _unquote(text)
        if kind == "odd":
            # (what the game writes of a number that is none: no value)
            return None
        if kind == "number":
            number = int(text, 16) if text.lstrip("-")[:2].lower() == "0x" else float(text)
            if isinstance(number, float) and number.is_integer() and not re.search(r"[.eE]", text):
                number = int(number)
            return number
        if kind == "name" and text in ("true", "false", "nil"):
            return {"true": True, "false": False, "nil": None}[text]
        if (kind, text) == ("sign", "{"):
            if depth > _DEPTH:
                raise ValueError("tables nested too deep")
            table, next_index = {}, 1
            while True:
                if at < len(tokens) and tokens[at] == ("sign", "}"):
                    take()
                    return table
                if at < len(tokens) and tokens[at] == ("sign", "["):
                    take()
                    key = value(depth + 1)
                    if key is None or isinstance(key, dict):
                        raise ValueError("a key that is no string or number")
                    take("sign", "]")
                    take("sign", "=")
                    table[key] = value(depth + 1)
                elif at + 1 < len(tokens) and tokens[at][0] == "name" and tokens[at + 1] == ("sign", "="):
                    key = take()[1]
                    take()
                    table[key] = value(depth + 1)
                else:
                    table[next_index] = value(depth + 1)
                    next_index += 1
                if at < len(tokens) and tokens[at] in (("sign", ","), ("sign", ";")):
                    take()
                elif not (at < len(tokens) and tokens[at] == ("sign", "}")):
                    raise ValueError("the file ends early" if at >= len(tokens) else f"unexpected {tokens[at][1][:20]!r}")
        raise ValueError(f"unexpected {text[:20]!r}")

    found = {}
    while at < len(tokens):
        if tokens[at] == ("sign", ";"):
            take()
            continue
        name = take("name")[1]
        take("sign", "=")
        found[name] = value(0)
    return found


def as_list(table):
    """the strings of a Lua list (a table's fields 1, 2, ...), in order"""
    if not isinstance(table, dict):
        return []
    return [table[key] for key in sorted(k for k in table if isinstance(k, int)) if isinstance(table[key], str)]


def read_saved(text):
    """What the program needs of the addon's saved settings: {"journal": [lines], "ledger": [lines],
    "names": {item name: item key}, "stamp": the number the addon wrote with them (NyoTradesDB.stamp,
    new at every logout and /reload) or None, "stock": read_stock's (None: the addon wrote none)}.
    Raises ValueError when the file is no such settings."""
    db = read_lua(text).get("NyoTradesDB")
    if not isinstance(db, dict):
        raise ValueError("no NyoTradesDB in it")
    try:
        names = db.get("names") if isinstance(db.get("names"), dict) else {}
        return {
            "journal": [line for line in as_list(db.get("journal")) if parse_line(line)],
            "ledger": [line for line in as_list(db.get("ledger")) if parse_entry(line)],
            "names": {name: key for name, key in names.items() if isinstance(name, str) and isinstance(key, str) and item_of(key)},
            "stamp": _stamp(db.get("stamp")),
            "stock": read_stock(db.get("stock")),
            "facts": read_facts(db.get("item_facts")),
            "asked": read_asked(db.get("research_asked")),
            "kinds": read_kinds(db.get("kinds"), db.get("kind_names")),
        }
    except Exception as error:
        raise ValueError(f"{type(error).__name__}: {error}") from error


# --- the stock ------------------------------------------------------------------------------------
# What each character holds and its gold, as the addon writes them at logout (Stock.lua says it all):
# NyoTradesDB.stock["name-realm"] = {no, house, at, gold, class, level, bank_at, left, items, items_at},
# items a line a price key, "key;bags;bank;auctions;posted;verdict;price;usual;off;sold;by;sell_at;paid;
# trend;craft" (craft: the craft verdict where the key is a product of the character's recipes).
# The fields keep their places: an addon adds new ones only at the end, and the fields after STOCK_FIELDS
# are passed over here, so neither side breaks the other. The name a character is kept by is never read
# out: a character is its number (no) only.

# characters and lines a reading keeps at most (the addon writes 300 lines a character); letters of a
# class's name; the words the addon's verdict may be (Window\GoodsTab.lua's ns.advice_of); the trends
STOCK_CHARACTERS, STOCK_LINES, CLASS_MOST, LEVEL_MOST = 50, 400, 40, 1000
# days after which the addon lets another character's entry go (Stock.lua's KEEP_DAYS; the page says it)
STOCK_KEEP_DAYS = 90
STOCK_FIELDS = ("key", "bags", "bank", "auctions", "posted", "verdict", "price", "usual", "off", "sold", "by", "sell_at", "paid", "trend", "craft")
VERDICTS = ("sell", "fair", "hold", "buy", "lone", "jump")
# the craft verdict of a product of the character's recipes (Crafts.lua's ns.craft_verdict)
CRAFTS = ("pays", "unsold", "sell_mats", "loses", "noprice")
TRENDS = ("up", "flat", "down")
STOCK_KEY = re.compile(r"\d{1,10}(?::\d{0,10}){0,12}", re.ASCII)
_HUGE = 10 ** 15


def _count(value, low=0):
    """a whole number (written as such, or a figure that is one) from `low` on, None otherwise"""
    if isinstance(value, str):
        value = int(value) if re.fullmatch(r"-?\d{1,16}", value, re.ASCII) else None
    if isinstance(value, float) and math.isfinite(value) and value.is_integer():
        value = int(value)
    if isinstance(value, bool) or not isinstance(value, int) or not low <= value < _HUGE:
        return None
    return value


def plain_word(text, most=CLASS_MOST):
    """a short text as plain words: no control, format or private character, spaces made one, at most
    `most` letters; None when nothing is left or it is no text"""
    if not isinstance(text, str):
        return None
    kept = "".join(" " if c.isspace() else c for c in text if not unicodedata.category(c).startswith("C") or c.isspace())
    kept = " ".join(kept.split())[:most].strip()
    return kept or None


def stock_line(text):
    """One line of a character's stock as a dict of STOCK_FIELDS (a figure not known: None; sold in
    units a day); None when it is no such line (its key or its counts not as they should be)"""
    if not isinstance(text, str) or len(text) > 400:
        return None
    fields = (text.split(";") + [""] * len(STOCK_FIELDS))[:len(STOCK_FIELDS)]
    if not STOCK_KEY.fullmatch(fields[0]):
        return None
    counts = [_count(field) for field in fields[1:4]]
    if None in counts:
        return None
    sold = _count(fields[9])
    line = {"key": fields[0], "bags": counts[0], "bank": counts[1], "auctions": counts[2], "posted": _count(fields[4]),
            "verdict": fields[5] if fields[5] in VERDICTS else None, "price": _count(fields[6]), "usual": _count(fields[7]),
            "off": _count(fields[8], -_HUGE), "sold": sold / 10 if sold is not None else None,
            "by": fields[10] if fields[10] in ("f", "t") else None, "sell_at": _count(fields[11]), "paid": _count(fields[12]),
            "trend": fields[13] if fields[13] in TRENDS else None, "craft": fields[14] if fields[14] in CRAFTS else None}
    return line


def read_stock(stock):
    """The characters' stock as kept (NyoTradesDB.stock): a list of {"no", "house", "at", "gold",
    "class", "level", "bank_at", "left", "items", "items_at" (when the lines were written: `at` where
    the addon names no other time)} by number, without the names they were kept by;
    STOCK_CHARACTERS at most, each with STOCK_LINES lines at most (a line that is none is passed
    over). A character without a number, a time or its gold is passed over. None when the addon wrote
    no stock (an older addon)."""
    if not isinstance(stock, dict):
        return None
    found = {}
    for entry in stock.values():
        if not isinstance(entry, dict):
            continue
        no, at, gold = _count(entry.get("no"), 1), _count(entry.get("at"), 1), _count(entry.get("gold"))
        if no is None or at is None or gold is None or no in found:
            continue
        house, level = entry.get("house"), _count(entry.get("level"), 1)
        given = entry.get("items")
        items = [line for line in map(stock_line, given if isinstance(given, list) else as_list(given)) if line][:STOCK_LINES]
        found[no] = {"no": no, "house": house if isinstance(house, str) and re.fullmatch(r"[A-Za-z][A-Za-z -]{0,39}", house) else None,
                     "at": at, "gold": gold, "class": plain_word(entry.get("class")),
                     "level": level if level is not None and level <= LEVEL_MOST else None,
                     "bank_at": _count(entry.get("bank_at"), 1), "left": _count(entry.get("left")) or 0, "items": items,
                     # (when the lines were written, where a writing kept those of the one before: Stock.lua)
                     "items_at": _count(entry.get("items_at"), 1) or at}
    return [found[no] for no in sorted(found)][:STOCK_CHARACTERS]


# --- the game's facts of gear ------------------------------------------------------------------------
# NyoTradesDB.item_facts[key] = {f = "equip;class;subclass;item level;required level;quality;STAT=n,...",
# at = when the addon last saw it} (Facts.lua says it all). Read as everything from the saved settings:
# a key or field not as it should be drops the entry; the stats are cut at FACTS_STATS pairs; FACTS_MOST
# entries at most, the newest first.
FACTS_MOST, FACTS_STATS, FACTS_KEY_MOST = 400, 24, 60
FACTS_EQUIP = re.compile(r"(?:[A-Z0-9_]{1,30})?", re.ASCII)
# a piece's name kept with its facts: characters at most
FACTS_NAME_MOST = 120
FACTS_TOKEN = re.compile(r"[A-Z0-9_]{1,24}", re.ASCII)


def facts_line(text):
    """one entry's facts as their canonical line (the fields checked, the stats cut and kept in order);
    None when it is no such line"""
    if not isinstance(text, str) or len(text) > 400:
        return None
    fields = text.split(";")
    if len(fields) != 7 or not FACTS_EQUIP.fullmatch(fields[0]):
        return None
    numbers = [_count(field) if field != "" else "" for field in fields[1:6]]
    if None in numbers or any(n != "" and n > 100_000 for n in numbers):
        return None
    stats = []
    for pair in (fields[6].split(",") if fields[6] else []):
        token, _, value = pair.partition("=")
        number = _count(value, -10 ** 9)
        if FACTS_TOKEN.fullmatch(token) and number is not None and all(token != t for t, _ in stats):
            stats.append((token, number))
        if len(stats) >= FACTS_STATS:
            break
    return ";".join([fields[0]] + [str(n) for n in numbers] + [",".join(f"{t}={n}" for t, n in stats)])


def read_facts(facts, now=None):
    """the facts as kept ({key: (line, seen, name or None)}), FACTS_MOST at most, the most recently seen
    first; a time ahead of `now` (the clock) cut to it; the name plain words of FACTS_NAME_MOST letters at
    most; {} when there are none (an older addon) or nothing reads"""
    if not isinstance(facts, dict):
        return {}
    now = int(time.time() if now is None else now)
    found = []
    for key, entry in facts.items():
        if not (isinstance(key, str) and len(key) <= FACTS_KEY_MOST and STOCK_KEY.fullmatch(key) and isinstance(entry, dict)):
            continue
        line, seen = facts_line(entry.get("f")), _count(entry.get("at"), 1)
        if line is not None and seen is not None:
            # (a name with markup characters in it is no name: the entry stays without one)
            name = plain_word(entry.get("n"), FACTS_NAME_MOST)
            found.append((min(seen, now), key, line, None if name and ("<" in name or ">" in name) else name))
    found.sort(key=lambda each: (-each[0], each[1]))
    return {key: (line, seen, name) for seen, key, line, name in found[:FACTS_MOST]}


# --- the kinds of the data's items (Kinds.lua) ------------------------------------------------------
# NyoTradesDB.kinds = {v = 1, [bucket] = "offset,class,sub,equip,quality,level;..."} (bucket = ID // 1000,
# equip an index into KIND_EQUIP); NyoTradesDB.kind_names = {["c"] or ["c.s"] = the game's name}. Read as
# everything from the saved settings: a line that is not as it should be is passed over; KINDS_MOST items,
# KIND_NAMES_MOST names (plain words of KIND_NAME_MOST letters) at most.
KIND_EQUIP = ("INVTYPE_HEAD", "INVTYPE_NECK", "INVTYPE_SHOULDER", "INVTYPE_BODY", "INVTYPE_CHEST", "INVTYPE_ROBE", "INVTYPE_WAIST",
              "INVTYPE_LEGS", "INVTYPE_FEET", "INVTYPE_WRIST", "INVTYPE_HAND", "INVTYPE_FINGER", "INVTYPE_TRINKET", "INVTYPE_CLOAK",
              "INVTYPE_WEAPON", "INVTYPE_SHIELD", "INVTYPE_2HWEAPON", "INVTYPE_WEAPONMAINHAND", "INVTYPE_WEAPONOFFHAND", "INVTYPE_HOLDABLE",
              "INVTYPE_RANGED", "INVTYPE_RANGEDRIGHT", "INVTYPE_THROWN", "INVTYPE_RELIC", "INVTYPE_TABARD", "INVTYPE_BAG", "INVTYPE_AMMO",
              "INVTYPE_QUIVER")
KINDS_MOST, KIND_NAMES_MOST, KIND_NAME_MOST = 60_000, 400, 60
KIND_LINE = re.compile(r"(\d{1,3}),(\d{1,2}),(\d{1,2}),(\d{1,2}|\?),(\d?),(\d{0,3})", re.ASCII)


def read_kinds(kinds, names=None):
    """({item ID: (class, sub, equip token or "", quality or None, level or None)}, {"c" or "c.s": name}) of
    the addon's block; ({}, {}) when there is none or nothing reads"""
    found = {}
    if isinstance(kinds, dict) and kinds.get("v") == 1:
        for bucket, text in kinds.items():
            if not (isinstance(bucket, int) and not isinstance(bucket, bool) and 0 <= bucket < 100_000 and isinstance(text, str)):
                continue
            for line in text[:200_000].split(";"):
                parts = KIND_LINE.fullmatch(line)
                if not parts or len(found) >= KINDS_MOST:
                    continue
                offset, klass, sub, equip, quality, level = parts.groups()
                klass, sub = int(klass), int(sub)
                quality = int(quality) if quality else None
                level = int(level) if level else None
                if klass > 30 or sub > 50 or (quality is not None and quality > 8) or (level is not None and level > 255):
                    continue
                # (an index 1 … len(KIND_EQUIP); "0", "00", "?" or one beyond: no place)
                token = KIND_EQUIP[int(equip) - 1] if equip != "?" and 1 <= int(equip) <= len(KIND_EQUIP) else ""
                found[str(bucket * 1000 + int(offset))] = (klass, sub, token, quality, level)
    told = {}
    if isinstance(names, dict):
        for key, name in names.items():
            if isinstance(key, str) and re.fullmatch(r"\d{1,2}(?:\.\d{1,2})?", key, re.ASCII) and len(told) < KIND_NAMES_MOST:
                name = plain_word(name, KIND_NAME_MOST)
                if name and "<" not in name and ">" not in name:
                    told[key] = name
    return found, told


# the asks for research from the game (Research.lua): NyoTradesDB.research_asked[item ID] = when asked; read
# as strictly as the facts: digits only, ASKED_MOST at most, the newest. The time is the ask's identity
# (the game holds it, the beat answers it): kept as it is, never cut; an ask whose time is no positive whole
# number, or more than a day ahead of this clock, is dropped
ASKED_MOST = 5


def read_asked(asked, now=None):
    """the asks as kept ({item ID: when asked}); {} when there are none or nothing reads"""
    if not isinstance(asked, dict):
        return {}
    now = int(time.time() if now is None else now)
    found = []
    for key, at in asked.items():
        at = _count(at, 1)
        if isinstance(key, str) and re.fullmatch(r"\d{1,10}", key, re.ASCII) and at is not None and at <= now + 86400:
            found.append((at, key))
    found.sort(key=lambda each: (-each[0], each[1]))
    return {key: at for at, key in found[:ASKED_MOST]}


def _stamp(value):
    """the addon's stamp as a whole number (one written as 1.8e+12 too), None when there is none or it
    is no whole number from 1 to under 2^53 (beyond that a number loses digits)"""
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    if isinstance(value, float) and not (math.isfinite(value) and value.is_integer()):
        return None
    return int(value) if 0 < value < STAMP_MOST else None


def saved_files(config=CONFIG, root=ROOT):
    """The addon's saved settings: config.json's "saved_variables" (a path or a list of them), else
    every account's NyoTrades.lua under the game's folder."""
    return saved_list(config, root)[0]


def saved_list(config=CONFIG, root=ROOT):
    """(saved_files' paths, sure): sure when config.json was read well and the list is not empty, so
    that a file not in it is no longer read (the stock of such a file may go: Store.keep_stock_files);
    a list of the fallback (config.json not readable) or an empty one is never sure. No config.json is
    no fault: every account's files are meant then (markets.read_config)"""
    try:
        read = markets.read_config(config)
        given, sure = read.get("saved_variables"), True
    except (OSError, ValueError, AttributeError):
        given, sure = None, False
    if isinstance(given, str):
        given = [given]
    if isinstance(given, list) and given and all(isinstance(each, str) and each for each in given):
        paths = [Path(each) for each in given]
    else:
        paths = sorted(root.glob("WTF/Account/*/SavedVariables/NyoTrades.lua"))
    return paths, sure and bool(paths)


# --- the lines ------------------------------------------------------------------------------------

def item_of(key):
    """an item key's item ID as text ("2770:1:2" is 2770), None when it is none"""
    found = re.fullmatch(r"(\d+)(?::[\d:]*)?", key or "")
    return found and found[1]


# a whole number in a line is no larger than this (times, IDs, units, copper): one that is, or under 0,
# makes the line no line (the store could not hold it)
MOST_WHOLE = 2 ** 40


def _whole(text):
    """a line's whole number from 0 to MOST_WHOLE; ValueError else"""
    number = int(text)
    if not 0 <= number <= MOST_WHOLE:
        raise ValueError(text)
    return number


def _word(text):
    return int(text) if re.fullmatch(r"-?\d{1,13}", text) else text


def parse_line(text):
    """A journal line as a Line (more: what was known then, {name: number or word}); None when it is none."""
    if not isinstance(text, str):
        return None
    parts = text.split(";")
    if len(parts) < 8 or parts[0] not in ("b", "p", "c", "s", "q", "x", "g", "t") or not parts[5]:
        return None
    try:
        at, number, units, price = _whole(parts[1]), _whole(parts[4]), _whole(parts[6]), _whole(parts[7])
    except ValueError:
        return None
    more = {}
    for extra in parts[8:]:
        name, sign, value = extra.partition("=")
        if sign:
            more[name] = _word(value)
    return Line(parts[0], at, parts[2], parts[3], number, parts[5], units, price, more, text)


# Older addons wrote a posting's hours as 12, 24 and 48 (h=); the game's auctions run 2, 8 and 24 hours.
# Their lines keep h and are read through this; newer ones write the real hours as hr.
_OLD_HOURS = {12: 2, 24: 8, 48: 24}


def real_hours(line):
    """a posting line's hours: hr when it is a number above 0, else the old h mapped (_OLD_HOURS), else None"""
    hours = line.more.get("hr")
    if isinstance(hours, int) and hours > 0:
        return hours
    old = line.more.get("h")
    return _OLD_HOURS.get(old) if isinstance(old, int) else None


def parse_entry(text):
    """A ledger line as an Entry; None when it is none. Two forms (Ledger.lua): "kind;time;id;units;
    copper;name", written before the lines had a house, and "kind@house;time;..." with the key of the
    auction house it was written at ("?": not known then). The character after the kind tells them apart,
    whatever the name holds. house: the key, None for a line without one or with "?". Kept, not used yet."""
    found = re.fullmatch(r"([bsxp])(?:@([^;]*))?;(\d+);(\d+);(\d+);(\d+);(.+)", text if isinstance(text, str) else "", re.S)
    if not found:
        return None
    try:
        return Entry(found[1], _whole(found[3]), _whole(found[4]), _whole(found[5]), _whole(found[6]), found[7],
                     found[2] if found[2] not in (None, "", "?") else None)
    except ValueError:
        return None


# --- outcomes -------------------------------------------------------------------------------------

def names_by_item(names, ledger):
    """{item ID as text: {names}}: the addon's names of items, and the ledger's purchases (they have both)"""
    by = {}
    for name, key in names.items():
        by.setdefault(item_of(key), set()).add(name)
    for entry in ledger:
        if entry.kind in ("b", "p") and entry.id > 0 and not entry.name.startswith("#"):
            by.setdefault(str(entry.id), set()).add(entry.name)
    return by


def off_usual(price, usual):
    """percent against usual, whole (as the addon rounds it); None without a usual price"""
    if not isinstance(usual, (int, float)) or usual <= 0:
        return None
    return math.floor((price / usual - 1) * 100 + 0.5)


def postings(lines, ledger=(), names=None):
    """Every posting with what came of it: [{line, end (Line or None), state, by, at (when it ended or
    sold, as far as it is known), hours, off, sold (units), hit}]. state: "sold", "out" (run out),
    "cancelled", "uncertain" or "open" (no end seen yet); by: "seen" (the journal says it), "ledger"
    (the ledger settled it) or None; hit: what it says for the price (posting_hit).
    An end (c, s, x, g) and a part sold (q) belong to the latest posting before them by the same
    character at the same house of the same item and auction ID (the game may give an ID again)."""
    by_name = names_by_item(names or {}, ledger)
    groups = {}
    for line in lines:
        if line.kind in ("p", "c", "s", "x", "g", "q") and line.id > 0:
            groups.setdefault((line.who, line.house, line.key, line.id), []).append(line)
    results, of = [], {}
    for line in lines:
        if line.kind == "p":
            result = {"line": line, "end": None, "state": "open", "by": None, "at": None, "hours": None,
                      "off": off_usual(line.price, line.more.get("u")), "sold": 0, "left": line.n, "hit": None,
                      "per_day": per_day(line.more)}
            # (the game did not say the auction's ID: nothing tells its end)
            if line.id <= 0:
                result["state"] = "uncertain"
            results.append(result)
            of[id(line)] = result
    for group in groups.values():
        last = None
        # (a posting before what came of it in the same second)
        for line in sorted(group, key=lambda line: (line.at, line.kind != "p")):
            if line.kind == "p":
                last = of[id(line)]
            elif last is not None and last["end"] is None:
                if line.kind == "q":
                    last["sold"] += line.n
                else:
                    _ended(last, line)
    _settle(results, ledger, by_name)
    for result in results:
        if result["state"] == "sold" and result["at"] is not None:
            result["hours"] = round((result["at"] - result["line"].at) / 3600, 1)
        result["hit"] = posting_hit(result)
    return results


def _ended(result, end):
    """a posting's end, as the journal says it"""
    line, sold = result["line"], min(result["sold"], result["line"].n)
    result.update(end=end, at=end.at, sold=sold, left=line.n - sold)
    if end.kind == "s":
        result.update(state="sold", by="seen", sold=line.n, left=0)
    elif end.kind == "c":
        result.update(state="cancelled", by="seen")
    elif sold and sold >= PART_SOLD * line.n:
        # (enough of it was seen to sell, at its price: sold, whatever became of the rest)
        result.update(state="sold", by="seen")
    else:
        # (run out or sold: the ledger may tell, of the units left)
        result["state"] = "uncertain"


def posting_hit(post):
    """what a posting says for its price: True sold, False not sold (run out; taken down unsold after
    CANCEL_LATE of its time), None nothing (open, uncertain, taken down sooner or after a part sold)"""
    state = post["state"]
    if state == "sold":
        return True
    if state == "out":
        return False
    line, end = post.get("line"), post.get("end")
    if state == "cancelled" and line and end and not post.get("sold"):
        hours = real_hours(line)
        if hours and end.at - line.at >= CANCEL_LATE * hours * 3600:
            return False
    return None


def _settle(results, ledger, by_name):
    """x and g settled by the ledger, each mail used once: the seen sales take theirs first.
    A known limit: a ledger line names no character (Ledger.lua: kind, time, item ID, units, gold, name;
    the mailbox is the account's), and older lines no house either (newer ones carry it, not used here
    yet), so a mail is told by the item's name, the units, the price and the time alone: another
    character's like auction ending at the same time may take it."""
    sales = _index(entry for entry in ledger if entry.kind == "s")
    back = _index(entry for entry in ledger if entry.kind == "x")

    def find(index, result, units, priced):
        line = result["line"]
        low, high = line.at - SAME, result["end"].at + SAME
        net = line.price * units * (1 - CUT)
        best = None
        for name in by_name.get(item_of(line.key), ()):
            mails = index.get((name, units))
            if not mails:
                continue
            times, entries, used = mails
            for i in range(bisect.bisect_left(times, low), bisect.bisect_right(times, high)):
                if used[i] or priced and abs(entries[i].money - net) > net * PRICE_SLACK + 1:
                    continue
                if best is None or times[i] < best[0][0][best[1]]:
                    best = (mails, i)
                break
        if best is None:
            return None
        best[0][2][best[1]] = True
        return best[0][1][best[1]]

    ended = sorted((r for r in results if r["end"] is not None), key=lambda r: (r["state"] != "sold", r["end"].at))
    for result in ended:
        if result["state"] == "sold" and result["end"].kind == "s":
            find(sales, result, result["line"].n, True)
        elif result["state"] == "uncertain":
            sale = find(sales, result, result["left"], True)
            if sale:
                result.update(state="sold", by="ledger", at=sale.at, sold=result["line"].n, left=0)
            elif find(back, result, result["left"], False):
                result.update(state="out" if result["end"].kind == "x" else "cancelled", by="ledger")


def _index(entries):
    """ledger mails by (name, units): [times], [entries] in time order, [used]"""
    index = {}
    for entry in sorted(entries, key=lambda entry: entry.at):
        mails = index.setdefault((entry.name, entry.n), ([], [], []))
        mails[0].append(entry.at)
        mails[1].append(entry)
        mails[2].append(False)
    return index


def purchases(lines, posts, now):
    """Every purchase with what came of it: [{line, state ("settled", "uncertain", "open"), sold (units
    sold in SELL_DAYS), brought (what they were posted at, together), off (price against usual), trust,
    said (the deal's price for one), reached (True/False: a deal's units brought REACHED of what it said;
    None when no deal or not settled), paid (True/False: they brought, less the cut, what they cost)}]."""
    results, events = [], []
    for line in lines:
        if line.kind == "b":
            said = line.more.get("d")
            result = {"line": line, "state": "open", "sold": 0, "brought": 0, "unknown": 0,
                      "off": off_usual(line.price, line.more.get("u")),
                      "trust": line.more.get("t") if isinstance(line.more.get("t"), int) else None,
                      "said": said if isinstance(said, int) and said > 0 else None, "reached": None, "paid": None,
                      "per_day": per_day(line.more)}
            results.append(result)
            events.append((line.at, 0, (line.house, line.key), "b", result))
    for post in posts:
        line = post["line"]
        events.append((line.at, 1, (line.house, line.key), "p", post))
        if post["state"] in ("cancelled", "out"):
            events.append((post["end"].at, 2, (line.house, line.key), "back", post))
    pools, given = {}, {}
    for _, _, item, kind, what in sorted(events, key=lambda e: (e[0], e[1])):
        pool = pools.setdefault(item, collections.deque())
        if kind == "b":
            pool.append([what, what["line"].n])
        elif kind == "p":
            want, share = what["line"].n, []
            while want and pool:
                lot = pool[0]
                take = min(want, lot[1])
                share.append([lot[0], take])
                lot[1] -= take
                want -= take
                if not lot[1]:
                    pool.popleft()
            # (the units it sold go to the lots in the order they were taken; the rest may come back)
            sold, back = what["sold"], []
            for bought, units in share:
                mine = min(units, sold)
                sold -= mine
                _units_went(bought, what, mine, units - mine)
                back.append([bought, units - mine])
            given[id(what)] = back
        else:
            # (what came back goes up again first)
            for bought, units in reversed(given.get(id(what), [])):
                if units:
                    pool.appendleft([bought, units])
    for result in results:
        _judge(result, now)
    return results


def _units_went(bought, post, sold, rest):
    """units of a purchase went up with a posting, `sold` of them sold: what came of them by the end of
    its SELL_DAYS. A posting's end is when the addon saw it, not when it sold: a sale seen after that
    end, of a posting put up before it, may have come in time or not (unknown); so may a posting still
    up, or uncertain. What was put up after the end did not sell in time."""
    deadline = bought["line"].at + SELL_DAYS * DAY
    line = post["line"]
    if line.at > deadline:
        return
    if sold:
        if post["at"] is not None and post["at"] <= deadline:
            bought["sold"] += sold
            bought["brought"] += sold * line.price
        elif post["by"] != "ledger":
            bought["unknown"] += sold
    # (the rest: back in the pool when taken down or run out; else of an end not known)
    if rest and post["state"] in ("sold", "uncertain", "open"):
        bought["unknown"] += rest


def _judge(result, now):
    line = result["line"]
    if result["sold"] < line.n:
        if now < line.at + SELL_DAYS * DAY:
            return
        if result["unknown"]:
            result["state"] = "uncertain"
            return
    result["state"] = "settled"
    if result["said"]:
        result["reached"] = result["brought"] >= REACHED * line.n * result["said"]
    result["paid"] = result["brought"] * (1 - CUT) >= line.n * line.price


# --- tips -----------------------------------------------------------------------------------------

def tip_events(lines):
    """The tips (t lines of a sort known) as episodes, in time order: the same tip (sort, character, house,
    item) given on one day or on days one after another is one, from its first tip to its last; a day
    without it between two starts a new one. [{sort, who, house, key, day (its first), at (its first
    tip), last (its last), ids (the auctions named), said (one was said in the words, not only listed),
    units, price, expect (e=; the first's), lines (each line's {at, units, price, expect, relist (s=: a
    buy-up's price to sell or list again at)}, in time order: a buy-up's figures may move within one)}]"""
    def positive(value):
        return value if isinstance(value, int) and value > 0 else None

    events, running = [], {}
    for line in sorted((line for line in lines if line.kind == "t"), key=lambda line: line.at):
        sort = line.more.get("k")
        if sort not in TIP_SORTS:
            continue
        mark = (sort, line.who, line.house, line.key)
        event = running.get(mark)
        if event is None or line.at // _DAY - event["last"] // _DAY > 1:
            event = running[mark] = {
                "sort": sort, "who": line.who, "house": line.house, "key": line.key, "day": line.at // _DAY, "at": line.at,
                "last": line.at, "ids": set(), "said": False, "units": line.n, "price": line.price,
                "expect": positive(line.more.get("e")), "lines": [],
            }
            events.append(event)
        event["lines"].append({"at": line.at, "units": line.n, "price": line.price, "expect": positive(line.more.get("e")),
                               "relist": positive(line.more.get("s"))})
        event["last"] = line.at
        event["said"] = event["said"] or line.more.get("v") == 1
        if line.id > 0:
            event["ids"].add(line.id)
    return events


def _outcome(post):
    """a posting's outcome in a tip's words: "sold", "not sold" (run out; taken down unsold late),
    "open", else "uncertain" (as the journal and ledger leave it, or taken down early: the player's choice)"""
    hit = post.get("hit", posting_hit(post))
    if hit is True:
        return "sold"
    if hit is False:
        return "not sold"
    return "open" if post["state"] == "open" else "uncertain"


# the order in which the sorts take what followed them: a mend tip's taking down and the posting after it
# first (that posting belongs to the auction's story), then deals and sell tips, then recipes (a posting
# of the product is a recipe's only sign, and the weakest). Purchases are not shared out between the
# sorts: the page names the deals among what is worth buying up, so one item is often a deal, a buy-up and
# a reset at once, and the player who buys it follows each whose test the purchase passes. Each sort keeps
# its own count of what was taken (within a sort a purchase follows one tip), so a deal comes out the same
# with or without a buy-up beside it.
_FOLLOW_ORDER = {"down": 0, "undercut": 0, "dear": 0, "deal": 1, "sell": 1, "buyup": 1, "reset": 1, "craft": 2, "unlearned": 2}


def follow_tips(events, posts, bought, lines, now):
    """What came of each tip episode (tip_events), set in it: over (its window, FOLLOW_HOURS after its
    last tip, has passed by `now`), followed (True; False: not within its window, once it is over; None:
    cannot be told: a window still running with nothing yet, a recipe without a posting, unlearned
    always), by (the line that followed it), outcome ("sold", "not sold", "uncertain", "open"; None when
    not followed or nothing to judge by) and hit (True: it came about as the tip said, False: not, None:
    not followed or not known). A posting follows one tip at most, whatever its sort (_FOLLOW_ORDER, then
    the earliest); a purchase or taking down one tip of its sort (a purchase may so follow a deal, a
    buyup and a reset each)."""
    window = FOLLOW_HOURS * 3600
    by_post, by_buy, by_cancel = (collections.defaultdict(list) for _ in range(3))
    for post in posts:
        line = post["line"]
        by_post[(line.who, line.house, line.key)].append(post)
    for buy in bought:
        line = buy["line"]
        by_buy[(line.who, line.house, line.key)].append(buy)
    for line in lines:
        if line.kind == "c":
            by_cancel[(line.who, line.house, line.key)].append(line)
    used = set()

    def first(found, low, high, group, at, fits=lambda _: True):
        for thing in sorted(found, key=at):
            if low <= at(thing) <= high and (group, id(thing)) not in used and fits(thing):
                used.add((group, id(thing)))
                return thing
        return None

    of_post, of_buy = (lambda post: post["line"].at), (lambda buy: buy["line"].at)
    for event in sorted(events, key=lambda e: (_FOLLOW_ORDER[e["sort"]], e["at"], e["sort"], e["key"])):
        sort, item = event["sort"], (event["who"], event["house"], event["key"])
        low, high = event["at"], event["last"] + window
        event.update(over=now > high, followed=None, by=None, outcome=None, hit=None)
        # (nothing seen: not followed only once its window is over)
        missed = False if event["over"] else None
        said_each = event["expect"] / event["units"] if event["expect"] and event["units"] > 0 else None
        if sort in ("sell", "craft"):
            post = first(by_post[item], low, high, "post", of_post)
            if post is None:
                event["followed"] = missed if sort == "sell" else None
                continue
            event.update(followed=True, by=post["line"], outcome=_outcome(post))
            hit = post.get("hit", posting_hit(post))
            if hit and sort == "sell" and said_each:
                hit = post["line"].price * (1 - CUT) >= (1 - SELL_SLACK) * said_each
            event["hit"] = hit
        elif sort == "deal":
            buy = first(by_buy[item], low, high, "buy", of_buy)
            if buy is None:
                event["followed"] = missed
                continue
            event.update(followed=True, by=buy["line"])
            if buy["state"] != "settled":
                event["outcome"] = buy["state"]
                continue
            n = buy["line"].n
            event["outcome"] = "sold" if buy["sold"] >= n else "not sold"
            made = buy["brought"] * (1 - CUT) - n * buy["line"].price
            event["hit"] = bool(buy["paid"]) and (said_each is None or made >= DEAL_SHARE * said_each * n)
        elif sort in MEND_SORTS:
            cancel = first(by_cancel[item], low, high, "cancel", lambda line: line.at, lambda line: line.id in event["ids"])
            if cancel is None:
                event["followed"] = missed
                continue
            event.update(followed=True, by=cancel)
            # (what came of it: the item posted again soon after; none, and it cannot be told)
            post = first(by_post[item], cancel.at, cancel.at + window, "post", of_post)
            if post is not None:
                event.update(outcome=_outcome(post), hit=post.get("hit", posting_hit(post)))
        elif sort in BUY_SORTS:
            _follow_buying(event, by_buy[item], low, high, used, missed)
    return events


def _follow_buying(event, found, low, high, used, missed):
    """A buy-up or reset tip (follow_tips): the purchases of the item in its window that no tip of its
    sort took before, each at the up-to price at most (UPTO_SLACK) of the tip's latest line at or before it
    (a tip's figures may move within an episode). The units advised are those of the line the first of
    them answered. Followed from BUYUP_PART (buyup; fewer: None, a stray unit says nothing) or RESET_PART
    (reset; fewer: no reset, not followed once the window is over) of them. Set in it besides: bought (the
    units), more (True: over BOUGHT_MORE times the units advised), result (of one judged: "unsold" under
    PART_SOLD of the units bought sold, a miss; else a reset's "held" (sold at REACHED of the price to list
    again at, no loss), "fell" (under it, no loss) or "lost"; a reset's None where its lines have no price
    to list again at, a buyup's None). No loss: the sales less the cut cover the cost of the units sold;
    deposits are not in the journal and not counted."""
    sort = event["sort"]

    def answered(at):
        latest = None
        for line in event["lines"]:
            if line["at"] > at:
                break
            latest = line
        return latest

    taken = []
    for buy in sorted(found, key=lambda buy: buy["line"].at):
        line = buy["line"]
        tip = answered(line.at) if low <= line.at <= high and (sort, id(buy)) not in used else None
        if tip and line.price <= tip["price"] * (1 + UPTO_SLACK):
            taken.append((buy, tip))
    units = sum(buy["line"].n for buy, _ in taken)
    advised = taken[0][1]["units"] if taken else event["units"]
    event.update(bought=units, more=None, result=None)
    if not taken:
        event["followed"] = missed
        return
    if units < (RESET_PART if sort == "reset" else BUYUP_PART) * advised:
        event["followed"] = missed if sort == "reset" else None
        return
    used.update((sort, id(buy)) for buy, _ in taken)
    event.update(followed=True, by=taken[0][0]["line"], more=units > BOUGHT_MORE * advised if advised > 0 else None)
    states = {buy["state"] for buy, _ in taken}
    # (while its window runs more may be bought; a purchase not settled may still sell: not judged yet)
    if not event["over"] or states != {"settled"}:
        event["outcome"] = "open" if not event["over"] or "open" in states else "uncertain"
        return
    sold = sum(buy["sold"] for buy, _ in taken)
    if sold < PART_SOLD * units:
        # (it was said to sell in a few days: too little did)
        event.update(outcome="not sold", hit=False, result="unsold")
        return
    event["outcome"] = "sold"
    # (by the units sold: their sales less the cut, as with the deals, against what they cost)
    made = sum(buy["brought"] * (1 - CUT) - buy["sold"] * buy["line"].price for buy, _ in taken)
    if sort == "buyup":
        # (the profit each line said for one unit, times the units sold of the purchases that answered it)
        said = [tip["expect"] / tip["units"] * buy["sold"] if tip["expect"] and tip["units"] > 0 else None for buy, tip in taken]
        event["hit"] = made >= 0 and (None in said or made >= DEAL_SHARE * sum(said))
        return
    event["hit"] = made >= 0
    if made < 0:
        event["result"] = "lost"
    elif all(tip["relist"] for _, tip in taken):
        reached = sum(buy["brought"] for buy, _ in taken) >= sum(REACHED * tip["relist"] * buy["sold"] for buy, tip in taken)
        event["result"] = "held" if reached else "fell"


def tip_record(events):
    """the record of the tips: ({sort: {n (given: episodes), over (of them, their window over: only
    those can have been not followed), followed, settled (followed, and their hit known), hit (share of
    settled that came about; None without); of buyup and reset also bought_more (of the followed, those
    bought over BOUGHT_MORE times the units advised) and unsold (of the settled, those under PART_SOLD of
    whose units sold), of reset also held, fell and lost (of the settled: the price held; sold under it
    without a loss; a loss; held and fell only where the price to list again at is known)}}, {"sort:item":
    the same} of the TIP_ITEMS items of each sort given most: one sort's items do not push out another's)"""
    def tally(group):
        judged = [event["hit"] for event in group if event["followed"] and event["hit"] is not None]
        record = {"n": len(group), "over": sum(bool(event.get("over")) for event in group),
                  "followed": sum(event["followed"] is True for event in group), "settled": len(judged),
                  "hit": round(sum(judged) / len(judged), 4) if judged else None}
        sort = group[0]["sort"]

        def results(name):
            return sum(event["followed"] is True and event.get("result") == name for event in group)

        if sort in BUY_SORTS:
            record["bought_more"] = sum(event["followed"] is True and event.get("more") is True for event in group)
            record["unsold"] = results("unsold")
        if sort == "reset":
            record.update(held=results("held"), fell=results("fell"), lost=results("lost"))
        return record

    sorts, items = collections.defaultdict(list), collections.defaultdict(list)
    for event in events:
        sorts[event["sort"]].append(event)
        items[(event["sort"], f"{event['sort']}:{event['key']}")].append(event)
    most = sorted(items.items(), key=lambda pair: (-len(pair[1]), pair[0][1]))
    kept, of_sort = [], collections.Counter()
    for (sort, name), group in most:
        if of_sort[sort] < TIP_ITEMS:
            of_sort[sort] += 1
            kept.append((name, group))
    return {sort: tally(sorts[sort]) for sort in TIP_SORTS if sorts[sort]}, {name: tally(group) for name, group in kept}


# --- evidence and suggestions ---------------------------------------------------------------------

def per_day(more):
    """the units a day noted with a line (n=), a number from 0 on; None without"""
    try:
        value = float(more.get("n"))
    except (TypeError, ValueError):
        return None
    return value if math.isfinite(value) and 0 <= value <= MOST_WHOLE else None


def within_a_day(post):
    """Whether a posting sold within a day of going up: True, False, or None when it cannot be told.
    The time a sale was seen bounds it from above only (seen within a day: it sold within a day; seen
    later: cannot be told); the ledger's sale tells its time. Unsold, it did not sell within a day only
    when it was up for a day or more: run out after an auction of 24 hours, the longest (real_hours),
    taken down a day or more after it went up. Shorter, a day had not passed: cannot be told."""
    hit = post.get("hit", posting_hit(post))
    line, end = post.get("line"), post.get("end")
    if hit is False:
        if post["state"] == "out":
            hours = real_hours(line) if line else None
            return False if hours and hours * 3600 >= _DAY else None
        # (taken down: when the journal says it was; one the ledger told of was taken down before it was seen gone)
        if post["state"] == "cancelled" and post.get("by") == "seen" and end and end.at - line.at >= _DAY:
            return False
        return None
    if hit is not True or post.get("at") is None:
        return None
    took = post["at"] - line.at
    if post.get("by") == "ledger":
        return took <= _DAY
    return True if took <= _DAY else None


def _chance_k(k):
    """whether a line's k is a chance: a whole percent from 0 to 100 (0 too: a forecast of 0 %)"""
    return isinstance(k, int) and not isinstance(k, bool) and 0 <= k <= 100


def chance_outcome(post):
    """What came of a posting with a chance (k, from 0 to 100: 0 is a forecast of 0 % and judged like any
    other): 1 all its units sold (a sale is always within the listing), 0 run out (the ledger's mail
    brought the rest back), None not judged: no k, taken down, open, uncertain, sold only in part
    (PART_SOLD is no 1), or a line APART. A 0 needs the ledger's mail, so unsold postings without it stay
    unjudged and the share sold among the judged ones runs high."""
    line = post.get("line")
    if not line or not _chance_k(line.more.get("k")) or line.more.get("a") in APART:
        return None
    if post["state"] == "sold" and post.get("sold", 0) >= line.n:
        return 1
    if post["state"] == "out":
        return 0
    return None


def gamma_share(a, x):
    """P(a, x), the regularized lower incomplete gamma function: the chance that the a-th sale has come
    when x sales are expected; worked out as the addon works it out (its series, the same cut-offs)"""
    # (written so that a NaN fails each test: none reaches the series, which would never end on one; and
    # the series stops after GAMMA_TERMS terms whatever comes)
    if not (x > 0):
        return 0.0
    if not (a > 0):
        return 0.0
    if x >= a + 12 * math.sqrt(a) + 12:
        return 1.0
    term = total = 1 / a
    for k in range(1, GAMMA_TERMS + 1):
        term *= x / (a + k)
        total += term
        if term < total * 1e-10:
            break
    return min(1.0, total * math.exp(a * math.log(x) - x - math.lgamma(a)))


def chance_of(line, rules, sold=None):
    """The chance (percent, a float) of a posting of basis d or f worked out again as the addon works it
    out (the formula above) from its line (gd, pd, pf, tw, f, its units, real_hours) and the rules'
    values ({name: value}; sold: a chance_sold instead of theirs). None for another basis, a line of no
    units, or when the line lacks any of them (or one is no whole number from 0 on); None too for a
    damaged line whose figures cannot be worked with (NaN, inf, a number too large): never a failure."""
    try:
        chance = _chance_of(line, rules, sold)
    except (OverflowError, ValueError, ZeroDivisionError):
        return None
    return chance if chance is None or math.isfinite(chance) else None


def _chance_of(line, rules, sold):
    """chance_of without its guard against what cannot be worked with"""
    if line.more.get("m") not in CHANCE_BASES or line.n <= 0:
        return None
    figures = [line.more.get(name) for name in CHANCE_KEYS]
    hours = real_hours(line)
    if not hours or any(not isinstance(value, int) or isinstance(value, bool) or value < 0 for value in figures):
        return None
    made, posted, price, weight, ahead = figures
    share = rules["chance_sold"] if sold is None else sold
    span = hours / 24 * weight / 100
    demand = made / 100 * share / 100 * span * price / 100
    queue = ahead + line.n + rules["chance_under"] / 100 * posted / 100 * span
    if not (math.isfinite(demand) and math.isfinite(queue)) or not (queue > 0):
        return None
    if demand <= 0:
        return 0.0
    # (a demand far under the queue makes the power huge: e^700 is near the largest float, the chance 0)
    # (the house days' own spread, sp, where the line has one: the larger of it and the rule's)
    own, spread = line.more.get("sp"), rules["chance_spread"]
    if isinstance(own, int) and not isinstance(own, bool) and own >= 0:
        spread = max(spread, own)
    power = -1.702 * math.log(demand / queue) / (spread / 100)
    chance = 100 / (1 + math.exp(min(power, 700)))
    if queue <= CHANCE_COUNTED:
        chance = sorted((chance, 100 * gamma_share(queue, demand), 50))[1]
    chance = min(chance, rules["chance_most"])
    if price < 100:
        chance = min(chance, rules["chance_mid"])
    return chance


def calibrate(found, rules, low, high):
    """The chance_sold from low to high for which the chances of the postings found ([(line, outcome)],
    each of basis d or f with its keys: chance_of) worked out again add up to those that sold, to a tenth;
    the bound itself when even it does not reach that (their sum grows with chance_sold). A posting the
    rules cannot work out (chance_of None at either bound: then at every value between, as only its
    demand moves with chance_sold) is left out of the sum and of those that sold alike; None when none is
    left."""
    found = [(line, outcome) for line, outcome in found
             if chance_of(line, rules, low) is not None and chance_of(line, rules, high) is not None]
    if not found:
        return None
    sold = sum(outcome for _, outcome in found)

    def total(share):
        return sum(chance_of(line, rules, share) for line, _ in found) / 100

    if total(low) >= sold:
        return low
    if total(high) <= sold:
        return high
    for _ in range(50):
        middle = (low + high) / 2
        if total(middle) < sold:
            low = middle
        else:
            high = middle
    return round((low + high) / 2, 1)


def chance_points(posts):
    """[(line, outcome)] of the judged postings chance_sold is measured by: basis d or f with every key
    chance_of needs, and units (those with k alone count in the bands only; calibrate leaves out what the
    rules of now cannot work out)"""
    probe = {"chance_sold": 70, "chance_under": 30, "chance_spread": 40, "chance_most": 90, "chance_mid": 40}
    return [(post["line"], outcome) for post in posts
            if (outcome := chance_outcome(post)) is not None and post["line"].n > 0 and chance_of(post["line"], probe) is not None]


def chance_bands(posts, now):
    """Per band of the chance shown (high from chance_high, mid from chance_mid, low under it: the rules'
    values now), of the postings with a chance, every basis: judged (n), sold, mean_k (the chances shown,
    whole; None without), cancelled (taken down by the player: not judged). [] without those rules."""
    if not all(name in now for name in ("chance_high", "chance_mid")):
        return []
    bands = {band: {"band": band, "n": 0, "sold": 0, "k": 0, "cancelled": 0} for band in CHANCE_BANDS}
    for post in posts:
        line = post.get("line")
        if not line or not _chance_k(line.more.get("k")) or line.more.get("a") in APART:
            continue
        k = line.more["k"]
        band = bands["high" if k >= now["chance_high"] else "mid" if k >= now["chance_mid"] else "low"]
        outcome = chance_outcome(post)
        if outcome is not None:
            band["n"] += 1
            band["sold"] += outcome
            band["k"] += k
        elif post["state"] == "cancelled":
            band["cancelled"] += 1
    return [{"band": b["band"], "n": b["n"], "sold": b["sold"], "mean_k": math.floor(b["k"] / b["n"] + 0.5) if b["n"] else None,
             "cancelled": b["cancelled"]} for b in bands.values()]


def hold_events(lines):
    """{"house;item;day": (price against usual, usual)} of the days a purchase or posting found an item's
    price under usual: a purchase by its price, a posting by the cheapest another listed it at (its own
    price is the player's choice). Lines of one item, house and day are one event: its lowest price.
    A line of an advice word APART is none."""
    found = {}
    for line in lines:
        if line.more.get("a") in APART:
            continue
        price = line.price if line.kind == "b" else line.more.get("l") if line.kind == "p" else None
        usual = line.more.get("u")
        off = off_usual(price, usual) if isinstance(price, int) and price > 0 else None
        if off is None or off >= 0:
            continue
        key = f"{line.house};{line.key};{line.at // _DAY}"
        if key not in found or off < found[key][0]:
            found[key] = (off, usual)
    return found


def came_back(markets, day, usual, today):
    """Whether a price found under usual on `day` came back: {day: market} of that day and the BACK_DAYS
    after it (a market of 0 is none). None, left out, when the day's own market was not under BACK_LEVEL
    of `usual` (a cheap listing alone, bait, that left the market as it was: nothing to come back from)
    or the day has none. True when a day after reached BACK_LEVEL of `usual`; False when none did, the
    days are over (the last one whole: today after it) and BACK_KNOWN of them have a market; None else
    (not over yet, or too little history: judged again later)."""
    first = markets.get(day)
    if not first or first <= 0 or first >= BACK_LEVEL * usual:
        return None
    days = [market for at, market in markets.items() if day < at <= day + BACK_DAYS and market > 0]
    if any(market >= BACK_LEVEL * usual for market in days):
        return True
    if today > day + BACK_DAYS and len(days) >= BACK_KNOWN:
        return False
    return None


def house_id(key):
    """the store's number of a house the addon names "Normal-Alliance"; None when it is no known one"""
    return game.CURRENT.house_id(key)


def judge_backs(store, lines, now):
    """{"house;item;day": True/False} of what came back (came_back), those judged before as kept and
    those that can be judged now. Kept for good: what came back, and what did not with its days over and
    BACK_KNOWN of them known (came_back says no more); all else is judged again next time."""
    judged, new = store.came_back(), {}
    today = int(now) // _DAY
    for key, (_, usual) in hold_events(lines).items():
        house_key, item, day = key.rsplit(";", 2)
        house, day = house_id(house_key), int(day)
        if key in judged or house is None:
            continue
        # (no day before the DAILY_READ_DAYS read: the store keeps more for the app alone)
        verdict = came_back(store.markets(house, item, max(day, today - DAILY_READ_DAYS), day + BACK_DAYS), day, usual, today)
        if verdict is not None:
            new[key] = verdict
    if new:
        store.set_came_back(new)
    return {**judged, **new}


def points(kind, posts, bought, backs=None):
    """(x, hit) of the outcomes a kind of evidence has (METHODS); backs: [(price against usual, came
    back)] for the "back" kind. Postings and purchases whose line has an advice word APART bear on none."""
    def kept(things):
        return [thing for thing in things if not (thing.get("line") and thing["line"].more.get("a") in APART)]

    posts, bought = kept(posts), kept(bought)
    if kind == "chance":
        return chance_points(posts)
    if kind == "fast":
        return [(p["per_day"], hit) for p in posts if p.get("per_day") is not None and (hit := within_a_day(p)) is not None]
    if kind == "sold":
        return [(p["per_day"], hit) for p in posts if p.get("per_day") is not None and (hit := p.get("hit", posting_hit(p))) is not None]
    if kind == "bought":
        return [(b["per_day"], bool(b["paid"])) for b in bought if b["state"] == "settled" and b.get("per_day") is not None]
    if kind == "back":
        return list(backs or [])
    if kind == "post":
        return [(p["off"], hit) for p in posts if p.get("off") is not None and (hit := p.get("hit", posting_hit(p))) is not None]
    if kind == "buy":
        return [(b["off"], bool(b["paid"])) for b in bought if b["state"] == "settled" and b.get("off") is not None]
    return [(b["trust"], b["reached"]) for b in bought
            if b["state"] == "settled" and b.get("reached") is not None and b.get("trust") is not None]


def threshold(found, low, high, side, share, take):
    """the threshold the outcomes point to (METHODS' words), a whole number from low to high; None when
    none has SIDE_LEAST outcomes on its side that say so"""
    fitting = []
    for at in range(math.ceil(low), math.floor(high) + 1):
        group = [hit for x, hit in found if (x >= at if side == "over" else x <= at)]
        if len(group) < SIDE_LEAST:
            continue
        holds = sum(group) / len(group) >= share
        if holds == (take != "falls"):
            fitting.append(at)
    if not fitting:
        return None
    return max(fitting) if take == "highest" else min(fitting)


def in_order(values):
    """the pairs kept in order as ns.rules_apply keeps them"""
    values = dict(values)
    for second, first in PAIRS:
        if second in values and first in values:
            values[second] = min(values[second], values[first])
    return values


def values_now(rules, given):
    """each rule's value as the addon has it with these values given (rules.json): kept in bounds, pairs in order"""
    now = {}
    for name, default, low, high, _ in rules:
        value = (given or {}).get(name)
        ok = isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)
        now[name] = max(low, min(high, value)) if ok else default
    return in_order(now)


def step(now, target, low, high):
    """a quarter of the way (STEP) from now to target, kept in bounds, to a tenth"""
    if target is None:
        return now
    return max(low, min(high, round(now + (target - now) * STEP, 1)))


def suggest(rules, now, posts, bought, backs=None):
    """{rule: {value (suggested, None when not), n (outcomes bearing on it), hit (their share of hits,
    None without), why ("ok", "few": under FEW, "none": not measurable yet), target}}"""
    found = {}
    for name, _, low, high, _ in rules:
        method = METHODS.get(name)
        if not method:
            found[name] = {"value": None, "n": 0, "hit": None, "why": "none", "target": None}
            continue
        kind, side, share, take = method
        these = points(kind, posts, bought, backs)
        hit = round(sum(h for _, h in these) / len(these), 2) if these else None
        hits = sum(h for _, h in these)
        if len(these) < FEW or take == "calibrate" and min(hits, len(these) - hits) < CHANCE_EACH:
            found[name] = {"value": None, "n": len(these), "hit": hit, "why": "few", "target": None}
            continue
        if take == "calibrate":
            target = calibrate(these, now, low, high)
        else:
            target = threshold(these, low, high, side, share, take)
        found[name] = {"value": step(now[name], target, low, high), "n": len(these), "hit": hit, "why": "ok", "target": target}
    # (pairs in order among the values suggested; a rule without one stays at its value now)
    ordered = in_order({name: entry["value"] if entry["value"] is not None else now[name] for name, entry in found.items()})
    for name, entry in found.items():
        if entry["value"] is not None:
            entry["value"] = ordered[name]
    return found


# --- the whole ------------------------------------------------------------------------------------

def read_rules_lua(path=RULES_LUA):
    """The addon's rules from Rules.lua's ns.RULES: [(name, default, least, most, kind or None)], in
    order. Raises ValueError when they cannot be read (the one place their bounds are written)."""
    text = Path(path).read_text(encoding="utf-8")
    block = re.search(r"ns\.RULES\s*=\s*\{(.*?)\n\}", text, re.S)
    if not block:
        raise ValueError("Rules.lua: no ns.RULES")
    entries = re.findall(r"\{\s*'([a-z_]+)'\s*,\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)\s*(?:,\s*'([a-z]+)'\s*)?\}", block[1])
    if not entries or len(entries) != block[1].count("{'"):
        raise ValueError("Rules.lua: its rules could not be read")
    number = lambda text: float(text) if "." in text else int(text)  # noqa: E731
    rules = [(name, number(a), number(b), number(c), kind or None) for name, a, b, c, kind in entries]
    if any(not low <= default <= high for _, default, low, high, _ in rules):
        raise ValueError("Rules.lua: a rule's value lies outside its bounds")
    return rules


def lua_name(name):
    """whether a name may stand as a field's name in Lua (letters and underscores, no word Lua keeps)"""
    return isinstance(name, str) and re.fullmatch(r"[a-z_]+", name) is not None and name not in LUA_WORDS


def evaluate(journal, ledger, names, rules, given, now, backs=None):
    """What came of the advice, from the lines kept: {"lua": the table for Companion.lua (learned),
    "page": what the companion's page shows}. journal and ledger: the lines as text."""
    lines = [line for line in map(parse_line, journal) if line]
    entries = [entry for entry in map(parse_entry, ledger) if entry]
    posts = postings(lines, entries, names)
    bought = purchases(lines, posts, now)
    current = values_now(rules, given)
    # (what came back, by the days lines found a price under usual: {"house;item;day": True/False}, judge_backs)
    back = [(off, backs[key]) for key, (off, _) in hold_events(lines).items() if key in (backs or {})]
    found = suggest(rules, current, posts, bought, back)
    count = collections.Counter(p["state"] for p in posts)
    settled = count["sold"] + count["out"] + count["cancelled"] + sum(b["state"] == "settled" for b in bought)
    uncertain = count["uncertain"] + sum(b["state"] == "uncertain" for b in bought)
    still = count["open"] + sum(b["state"] == "open" for b in bought)
    figures = {"at": int(now), "lines": len(lines), "decided": len(posts) + len(bought), "settled": settled,
               "uncertain": uncertain, "open": still, "sold": count["sold"], "out": count["out"], "cancelled": count["cancelled"]}
    tips, tip_items = tip_record(follow_tips(tip_events(lines), posts, bought, lines, now))
    lua = dict(figures, rules={
        name: {key: entry[key] for key in ("value", "n", "hit", "why") if entry[key] is not None}
        for name, entry in found.items() if lua_name(name)
    }, tips=tips, tip_items=tip_items)
    page = dict(figures, few=FEW, enough=ENOUGH, follow_hours=FOLLOW_HOURS, rules=[
        {"name": name, "now": current[name], "value": found[name]["value"], "n": found[name]["n"], "hit": found[name]["hit"],
         "why": found[name]["why"], "reason": REASONS.get(name), "reason_code": REASON_CODES.get(name)}
        for name, *_ in rules
    ], tips=[dict(sort=sort, **tips[sort]) for sort in TIP_SORTS if sort in tips],
        chance=chance_bands(posts, current), chance_least=CHANCE_BAND_LEAST)
    return {"lua": lua, "page": page}


def lua_string(text):
    """a text as a Lua string in double quotes: every byte that is not printable ASCII, a quote or a
    backslash as \\ddd (Lua 5.1 reads it so), so nothing in it can end the string"""
    return '"' + "".join(chr(byte) if 32 <= byte < 127 and byte not in (34, 92) else f"\\{byte:03d}" for byte in str(text).encode("utf-8")) + '"'


def tip_item_name(name):
    """whether a name is a tip record's "sort:item" (a sort known, an item key of digits and colons)"""
    sort, colon, key = name.partition(":") if isinstance(name, str) else ("", "", "")
    return bool(colon) and sort in TIP_SORTS and re.fullmatch(r"\d+(?::[\d:]*)?", key) is not None


def lua_table(learned):
    """the learned table as Lua's text (names checked; numbers whole or with their digits; words quoted;
    a tip record's "sort:item" as a ["..."] key, checked and quoted)"""
    def number(value):
        return str(value) if isinstance(value, int) else repr(float(value))

    def finite(value):
        return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)

    def tip(entry):
        fields = [f"{key} = {int(entry[key])}" for key in ("n", "over", "followed", "settled", "bought_more", "unsold", "held", "fell", "lost") if finite(entry.get(key))]
        if finite(entry.get("hit")):
            fields.append(f"hit = {number(entry['hit'])}")
        return "{" + ", ".join(fields) + "}"

    def rule(entry):
        fields = []
        for key in ("value", "n", "hit"):
            value = entry.get(key)
            if isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value):
                fields.append(f"{key} = {number(value)}")
        if entry.get("why") in ("ok", "few", "none"):
            fields.append(f'why = "{entry["why"]}"')
        return "{" + ", ".join(fields) + "}"

    head = ", ".join(
        f"{key} = {int(learned[key])}" for key in ("at", "lines", "decided", "settled", "uncertain", "open", "sold", "out", "cancelled")
        if isinstance(learned.get(key), (int, float)) and math.isfinite(learned[key])
    )
    rules = ", ".join(f"{name} = {rule(entry)}" for name, entry in sorted((learned.get("rules") or {}).items()) if lua_name(name))
    text = "{" + head + (", " if head else "") + "rules = {" + rules + "}"
    if isinstance(learned.get("tips"), dict):
        tips = ", ".join(f"{name} = {tip(entry)}" for name, entry in sorted(learned["tips"].items())
                         if lua_name(name) and name in TIP_SORTS and isinstance(entry, dict))
        text += ", tips = {" + tips + "}"
    if isinstance(learned.get("tip_items"), dict):
        items = ", ".join(f"[{lua_string(name)}] = {tip(entry)}" for name, entry in sorted(learned["tip_items"].items(), key=lambda pair: str(pair[0]))
                          if tip_item_name(name) and isinstance(entry, dict))
        text += ", tip_items = {" + items + "}"
    return text + "}"


class Learner:
    """Reads the addon's saved settings when they changed, keeps their lines in the store, and works
    out what came of the advice anew: at the first run, when a file changed, or the values given. The
    store is opened only then."""

    def __init__(self, database, rules_lua=RULES_LUA, config=CONFIG, root=ROOT):
        self.database, self.rules_lua, self.config, self.root = database, rules_lua, config, root
        self.seen = {}  # {file: (its modification time, its size) when it was last read}
        self.given = None
        # the last reading kept: {"at": when (whole seconds), "saved": the newest modification time of the
        # files read then (whole seconds, rounded down), "lines": journal lines it added to the store,
        # "stamps": the stamps of all files taken in so far (self.stamps, by file)}; None before one
        self.read = None
        # {file: the stamp (NyoTradesDB.stamp) of its last reading kept whole}; a file whose last such
        # reading had none has none here
        self.stamps = {}
        # the files (as text) the last run found changed and did not take in: held, or not kept (read
        # again when asked: they are not marked as seen). A file that does not read is not among them.
        self.pending = set()
        # the saved files (as text) the store was last told it reads (Store.keep_stock_files); None: not yet
        self.known = None
        # {file: a mark of the kinds of items it gave when they were last kept}: the same again is not written
        self.kinds_seen = {}

    def run(self, given, now, force=False):
        """(the evaluation or None when nothing changed, [lines for the window])"""
        notes, changed = [], force or self.given is None or dict(given) != self.given
        files = []
        # (every saved file read now: the stock of one no longer among them goes, Store.add_saved; only
        # with a list that is sure, saved_list: an empty one or the fallback's deletes nothing)
        paths, sure = saved_list(self.config, self.root)
        known = [str(path) for path in paths]
        told = sure and self.known != sorted(known)
        changed = changed or told
        # (a file that left the list is read again should it come back, changed or not)
        for path in [path for path in self.seen if path not in paths]:
            del self.seen[path]
        for path in paths:
            try:
                state = path.stat()
            except OSError:
                continue
            mark = (state.st_mtime_ns, state.st_size)
            if self.seen.get(path) != mark:
                files.append((path, mark))
        # (each changed file is pending till it is taken in, or found not to read)
        self.pending = {str(path) for path, _ in files}
        if not (changed or files):
            return None, notes
        store = Store(self.database)
        try:
            # (the journal lines known before: what a reading adds is told; none kept, nothing told)
            had, kept = (len(store.journal()) if files else 0), []
            for path, mark in files:
                try:
                    text = path.read_bytes().decode("utf-8-sig", errors="replace")
                except OSError:
                    notes.append("The addon's saved settings are held just now: read again shortly.")
                    continue
                changed = True
                try:
                    saved = read_saved(text)
                except Exception as error:  # (read_saved says ValueError; anything else is no reading either)
                    # (a file that does not read is not read again until it changes; what went wrong is
                    # told by its kind only: the message may quote the file, and so a character's name)
                    self.seen[path] = mark
                    self.pending.discard(str(path))
                    notes.append(f"The addon's saved settings could not be read ({type(error).__name__}): what was read before stays.")
                    continue
                # (the kinds of items only when they differ from what this file gave last: up to KINDS_MOST rows)
                kinds = saved.get("kinds") or ({}, {})
                kinds_mark = hash((tuple(sorted(kinds[0].items())), tuple(sorted(kinds[1].items()))))
                try:
                    # (the characters' stock by the file it came from: a file's replaces what it had)
                    store.add_saved(saved["journal"], saved["ledger"], saved["names"], saved.get("stock"), str(path), known if sure else None,
                                    facts=saved.get("facts"), asked=saved.get("asked"),
                                    kinds=None if self.kinds_seen.get(str(path)) == kinds_mark else kinds)
                except Exception as error:  # (nothing of it kept: read again shortly)
                    notes.append(f"The addon's saved settings could not be kept ({type(error).__name__}): read again shortly.")
                    continue
                self.kinds_seen[str(path)] = kinds_mark
                if sure:
                    self.known = sorted(known)
                # (only once all of it is kept)
                self.seen[path] = mark
                self.pending.discard(str(path))
                kept.append(mark[0])
                if saved.get("stamp") is None:
                    self.stamps.pop(str(path), None)
                else:
                    self.stamps[str(path)] = saved["stamp"]
            # (the files read changed, sure, and no reading told the store: told in its own transaction; a
            # store that cannot be written just now leaves the list not kept, tried again at the next run)
            if told and self.known != sorted(known):
                try:
                    store.keep_stock_files(known)
                    self.known = sorted(known)
                except Exception as error:
                    notes.append(f"The addon's saved settings could not be kept ({type(error).__name__}): read again shortly.")
            journal = store.journal()
            if kept:
                self.read = {"at": int(now), "saved": max(kept) // 10**9, "lines": max(0, len(journal) - had),
                             "stamps": [stamp for _, stamp in sorted(self.stamps.items())]}
            backs = judge_backs(store, [line for line in map(parse_line, journal) if line], now)
            report = evaluate(journal, store.ledger(), store.names(), read_rules_lua(self.rules_lua), given, now, backs)
        finally:
            store.close()
        self.given = dict(given)
        return report, notes
