"""The price history, in one SQLite file.

hourly   one line per item and list read (market.Line), kept KEEP_LIST_HOURS (48 hours; what is older lives
         on in block and daily), a list longer while something still has to read it (cut_lists: blocks of
         its house still to be made, the jump log or the day profile not past it), never longer than config.json's
         hourly_days (7 days when not given), and the newest list of each house and kind however old
daily    one line per item and day (UTC): the middle of that day's hourly markets, the lowest low,
         the mean units. Made again from hourly whenever a list of that day is added; a day some of whose
         lists were cut (list_cut) only gets lines for items it has none of. Kept KEEP_DAILY_DAYS; read
         DAILY_READ_DAYS back by all but the app's price history
block    one line per item and block of the day (block_of: BLOCK_HOURS from this computer's midnight; start
         the block's first second), from the hourly lines in it as _roll_day makes a day: market the middle
         of their markets, market_low and market_high the lowest and highest of them, low and low_high the
         lowest and highest of their cheapest-unit prices, units their mean units, units_low the fewest,
         lists how many. Made again from hourly whenever a list of that block is added (a late one too, but a
         block some of whose lists were cut only gets lines for items it has none of); the blocks of the lists
         kept before the table was there made by fill_blocks. Kept KEEP_BLOCK_DAYS
snapshot which lists were read, by the time the server made them; cut with their hourly lines, list by list.
         list_cut: per house the newest list cut (a day or block that starts no later has lost lists)
offer    the offers of the newest list of each house and kind (deals.Offer), its tiers as "price,units;…"
weekly   what an item does over the week: one line per item and slot of the week (slot_of: the weekday
         and the quarter of the day, by this computer's clock), summed over every list read in it and
         never dropped: n lists, the sum of their markets, and the sum of the units that went between
         one list and the next (a guess at what sold: units run out or cancelled go too, units listed
         meanwhile hide some, and an item gone from the list altogether is not counted); and of
         those lists the ones that had a level (rated) and the sum of their markets against it in
         thousandths (ratio): the level is the item's markets of the WEEK_LEVEL UTC days before the
         list's day taken together (week_level; Store._week_levels), each weekday once, so it follows
         the price level and has no weekday of its own; moved to the list's time of day by the level's
         own slope (level_at), so a steady fall makes no time of day cheap either. The markets alone mix the weeks: while an item's level falls
         20 % a week its Monday is some 11 % over its mean and its Sunday 10 % under, for the fall
         alone; the ratios do not (outlook.times). Columns that came later: lists counted before them
         are not rated, and their markets are kept for a look only (fetch.py week)
auction  the auctions of the newest list of each house and kind, by the server's number (auction_at: of
         which list)
picks    the outlook's picks (outlook.py), one line per item and day: its price then and the past
         price it was held against; later what came of it (judge_picks)
flow     per item and day, the units listed anew and the units gone between one list and the next
         (add_flow); flow_time: the seconds of each day so measured
tsm_realm, tsm_region   every row of TradeSkillMaster's newest file of a house and of the region
         (tsm.py), only the latest; tsm_file: when each file was asked for and read, its ETag and
         time for the next request, whether it was not there, and its updatedAt; tsm_mark: how often
         what was read of them changed ("changed") and how far Data.lua has that ("exported")
journal, ledger   the lines of the addon's journal and ledger (learn.py), in the order first seen, each
         with how often one reading had it at most (n), never dropped (the addon lets its own go);
         item_name: the addon's names of items; came_back: of a day an item's price was found under
         usual on a house ("house;item;day"), whether its market came back (learn.judge_backs); kept
         once judged for good, as the days it went by go
day_profile   what an item does by the hour of the day (count_look), the long memory: one line per
         house, item and kind of day (weekend 0: Monday to Friday, 1: Saturday and Sunday), its 24 hours
         packed in one text, "slot;slot;…" (hour 0 first), a slot empty or "n,units,priced,low,m,gone,posted"
         and, once any is rated, ",rated,ratio": n lists counted in that hour, the sum of their units
         listed, priced of them with a cheapest unit price and the sum of those prices; rated of those
         with a level (Store.level_at, as weekly's) and the sum of their cheapest prices against it, in
         thousandths (the prices alone mix days of a level that moved: hours.py goes by these); m of them that could tell what went (the list before
         was the one just before, MOST_GAP or less), the sum of the units gone and posted since it, by
         add_flows' auction numbers. After the 24 hours a 25th part, "days,day,gone_days,gone_day":
         the local days the item was counted on and the last of them, the days units of it went and
         the last of those (a line without it reads as 0). seen: the last list the item was in. Once
         an item's days reach AGE_DAYS, every sum and count of its line is halved (days too): old
         weeks fade, and the profile is a fading memory of roughly the last 2-4 months, not of all
         time. A line, a part or a number that does not read counts as empty, and the line is
         written whole again when it is next counted. One line per item and kind of day, not per
         hour: a 24th of the lines, and a list counted reads and writes each item's line once.
         Unlike weekly (7 days x 4 quarters, the net drop of units between hourly lines),
         this is 2 kinds of day x 24 hours with what the auctions' numbers say went and came. The hour
         is this computer's local time (time.localtime: summer time as Windows keeps it, nothing more;
         zoneinfo has no time zones on Windows without another package).
         profile_mark: per house and kind of list, the last list counted (each counted once), and how
         many lists and local days were counted, all and with what went measured
life     the lives of the auctions of the "items" lists (lives.py has what they mean): per house and
         auction ID its item key, buyout and bid (copper, the whole auction; None without; bid_last the
         bid when last seen), quantity, first_at, last_at (the first and last list it was in),
         left_first, left_last (its time left then, lives.TIME_LEFT's codes; None unknown), ended_at
         and fate (None while open), fresh (1: its posting was seen), changed (1: its quantity
         changed), folded (1: its fate is in life_day). Kept while open and, once ended, folded after
         lives.FOLD_AFTER_DAYS and dropped after lives.KEEP_ROWS (compact_lives).
         life_day: per house, item key and UTC day what the findings need of its lives, kept
         lives.KEEP_FOUND_DAYS: of the fresh lives opened that day (counted as they open) seen (how
         many), lists (in how many lists), seen_first, seen_last (the first and last such list); of those
         ended that day (folded) bought "price:wait;…" (unit price, copper; seconds on the list, empty
         when the posting was not seen), ranout (how many ran out) and ranout_prices "price;…".
         flip: the probable flips paired (lives.pair; pair_flips): the buy's and the sell's IDs,
         unit prices, the buy's end, the sell's first list, and its end and fate once folded.
         life_at: per house the last list followed, the first (since), and up to which end the bought
         lives are paired (paired); life_found: per house what Data.lua carries of them as last worked
         out, and when (export.LIVES_HOURS)
plan_found   per house what Data.lua carries of the weekly plans (outlook.week_plan) as last worked
         out, and when (once a UTC day: export._weekly)
jump     the jump log (jumps.py has the rules): per house, commodity and start (the first list over the
         threshold) its last list over it, ended (the list that closed it; None while it runs), the base it
         was held against, its peak and when, looks (lists over it), under (lists under it in a row since),
         units_before (listed the days before), units_start, units_low (at its start and the fewest while it
         held), coarse (1: of the daily lines, whole days), level (1: held past the cap, a new level). Kept
         KEEP_JUMP_DAYS after its last list, JUMP_ROWS_MOST at most (the oldest closed go first); an open
         one always. jump_mark: per house since (the first list of the log), at (the last list read into it),
         read (how many), coarse_from (the first day of its coarse part; None without), done (0 while lists
         kept wait to be read)
"""

import collections
import hashlib
import itertools
import json
import math
import re
import sqlite3
from pathlib import Path
from statistics import median
import time
from statistics import median

import lives

DAY = 86400
# copper: the unit prices under which offers are given room in Data.lua (Store.offers): 1g, 10s
PRICE_CLASSES = (10000, 1000)
# daily lines older than this are dropped (the app's price history shows them all)
KEEP_DAILY_DAYS = 180
# the days of daily lines everything but the app's price history and the store's reach on the page reads:
# the 35 the store kept before it kept 180, so that what they give (Data.lua, the AI's tools, the plans,
# the jump log) is as it was. Each such reader takes no day before today - DAILY_READ_DAYS
DAILY_READ_DAYS = 35
# the blocks of the day (block): hours each, by this computer's clock from its midnight (four a day; a
# day summer time begins or ends has one of 5 or 7 hours); days they are kept; seconds of a look the
# blocks of the lists kept before the table was there are made at most (fill_blocks); the hours and
# blocks of an item's fine history (Store.fine: the last 24 hours, the last 7 days)
BLOCK_HOURS = 6
KEEP_BLOCK_DAYS = 8
FILL_BLOCK_SECONDS = 60
FINE_HOURS = 24
FINE_BLOCKS = 28
# the single lists (hourly, snapshot): hours they are kept (older lives on in block and daily); seconds of a
# look at most that cut_lists cuts them (the first time after the change: some 5 days of lists, over a few
# looks); the kind of list the jump log reads (jumps.KIND: jumps imports this file)
KEEP_LIST_HOURS = 48
CUT_SECONDS = 60
JUMP_KIND = "commodities"
# {store file: {(house, start)}}: the blocks whose making by fill_blocks failed in this process (other than
# the store being locked), not tried again while it runs and not counted as waiting
BLOCKS_LEFT_OUT = {}
# the game's facts of gear (learn.read_facts): kept at most, days without being seen after which they go
FACTS_KEPT, FACTS_KEEP_DAYS = 400, 30
# the asks for research from the game kept at most, of a saved file (the addon holds 5) and of all
RESEARCH_ASKED_MOST, RESEARCH_ASKED_ALL = 5, 20
# the kinds of items kept (Kinds.lua): a net only, the ones seen longest ago go beyond it
ITEM_KINDS_MOST = 200_000
# the slots of a week: a day's quarters (night, morning, afternoon, evening), Monday's first
DAY_PARTS = 4
# the UTC days before a list's day whose markets make an item's level for the week's ratios (week_level):
# a week, each weekday once, and all of them must have a market (a level short of a weekday leans to the
# others). It lags: a lasting step of the price shows in the ratios of the week after it
WEEK_LEVEL = 7
# the level's slope is the week before against the week before that (each a whole week, all its days
# with a market of the store's own: 2 * WEEK_LEVEL), so a weekday pattern does not tilt it
# a market further than this factor from the middle of its week counts as this far for the level (one
# odd day moves it no more than that)
LEVEL_CLIP = 2
# seconds: two lists further apart than this say nothing of what went between them
MOST_GAP = 2 * 3600
# seconds after which an offer that has not changed is written down again; days the log is kept
LOG_AGAIN = 6 * 3600
# the days the flow of an item is taken over, the seconds that must have been measured in them for it
# to say anything, and the days its lines are kept
FLOW_DAYS = 7
FLOW_LEAST = 6 * 3600
KEEP_FLOW_DAYS = 35
# a pick is judged by the days after it, so many, of which so many must have a price; it came true
# when a day's market was so many percent of its price then; days its lines are kept
PICK_AFTER, PICK_DAYS_LEAST, PICK_ROSE, KEEP_PICK_DAYS = 3, 2, 110, 60
KEEP_LOG_DAYS = 45
# the jump log (jumps.py): days a closed jump is kept after its last list, and its lines at most (a net:
# a jump is rare, and the table must not grow without end)
KEEP_JUMP_DAYS = 180
JUMP_ROWS_MOST = 300_000
# an offer is judged by the hourly lines of this long after it (they are kept KEEP_LIST_HOURS, which must be
# longer: the offers are judged before the lists are cut in the same run, so an offer due since then still
# finds the lines of its day after it), at least so many of them; percent of the rest's market the price
# must have held
JUDGE_AFTER = 24 * 3600
JUDGE_LINES = 8
HELD = 90
# the day profile: hours of a day; numbers kept per hour (see day_profile above); days after which an
# item not listed since is dropped from it (an estimate: two months without a listing is gone from the
# market, and the table must not grow forever)
PROFILE_HOURS = 24
PROFILE_FIELDS = 7
# the numbers of an hour once rated (rated, ratio after the seven); an hour none of whose lists is rated
# is written with the seven only, as before them
PROFILE_RATED_FIELDS = 9
KEEP_PROFILE_DAYS = 60
# the parts of a day_profile line: the hours and the item's days; the numbers of that last part
PROFILE_PARTS = PROFILE_HOURS + 1
PROFILE_DAY_FIELDS = 4
# an item's days at which its line is halved, of weekdays and of weekend days: both about 11 weeks (5
# and 2 such days a week), so the line holds some 5 to 11 weeks in full and older ones fading (an
# estimate: long enough to see a pattern, short enough to follow a market that changes)
AGE_DAYS = (56, 22)
# a day_profile line as count_look writes it; any other is read leniently and written anew
PROFILE_LINE = re.compile(
    r"(?:\d+(?:,\d+){6}(?:,\d+,\d+)?)?(?:;(?:\d+(?:,\d+){6}(?:,\d+,\d+)?)?){23};\d+(?:,\d+){3}", re.ASCII
)

SCHEMA = """
CREATE TABLE IF NOT EXISTS snapshot(
    house INTEGER NOT NULL, kind TEXT NOT NULL, at INTEGER NOT NULL,
    PRIMARY KEY (house, kind, at)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS hourly(
    house INTEGER NOT NULL, item TEXT NOT NULL, at INTEGER NOT NULL,
    market INTEGER NOT NULL, low INTEGER NOT NULL, units INTEGER NOT NULL, listings INTEGER NOT NULL,
    PRIMARY KEY (house, item, at)) WITHOUT ROWID;
CREATE INDEX IF NOT EXISTS hourly_at ON hourly(house, at);
CREATE TABLE IF NOT EXISTS daily(
    house INTEGER NOT NULL, item TEXT NOT NULL, day INTEGER NOT NULL,
    market INTEGER NOT NULL, low INTEGER NOT NULL, units INTEGER NOT NULL,
    PRIMARY KEY (house, item, day)) WITHOUT ROWID;
CREATE INDEX IF NOT EXISTS daily_day ON daily(house, day);
CREATE TABLE IF NOT EXISTS block(
    house INTEGER NOT NULL, item TEXT NOT NULL, start INTEGER NOT NULL,
    market INTEGER NOT NULL, market_low INTEGER NOT NULL, market_high INTEGER NOT NULL,
    low INTEGER NOT NULL, low_high INTEGER NOT NULL, units INTEGER NOT NULL, units_low INTEGER NOT NULL, lists INTEGER NOT NULL,
    PRIMARY KEY (house, item, start)) WITHOUT ROWID;
CREATE INDEX IF NOT EXISTS block_start ON block(house, start);
CREATE TABLE IF NOT EXISTS list_cut(house INTEGER PRIMARY KEY, at INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS offer(
    house INTEGER NOT NULL, kind TEXT NOT NULL, item TEXT NOT NULL,
    rest INTEGER NOT NULL, tiers TEXT NOT NULL, profit INTEGER NOT NULL,
    PRIMARY KEY (house, kind, item)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS known(
    house INTEGER NOT NULL, item TEXT NOT NULL,
    market INTEGER NOT NULL, historical INTEGER NOT NULL, sold REAL NOT NULL, days INTEGER NOT NULL,
    PRIMARY KEY (house, item)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS known_at(house INTEGER PRIMARY KEY, at INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS filled(house INTEGER NOT NULL, item TEXT NOT NULL, PRIMARY KEY (house, item)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS offer_log(
    house INTEGER NOT NULL, item TEXT NOT NULL, at INTEGER NOT NULL,
    low INTEGER NOT NULL, mean INTEGER NOT NULL, rest INTEGER NOT NULL, units INTEGER NOT NULL,
    PRIMARY KEY (house, item, at)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS auction(
    house INTEGER NOT NULL, kind TEXT NOT NULL, id INTEGER NOT NULL, item TEXT NOT NULL, quantity INTEGER NOT NULL,
    PRIMARY KEY (house, kind, id)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS auction_at(
    house INTEGER NOT NULL, kind TEXT NOT NULL, at INTEGER NOT NULL, PRIMARY KEY (house, kind)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS flow(
    house INTEGER NOT NULL, kind TEXT NOT NULL, item TEXT NOT NULL, day INTEGER NOT NULL,
    posted INTEGER NOT NULL, gone INTEGER NOT NULL,
    PRIMARY KEY (house, kind, item, day)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS flow_time(
    house INTEGER NOT NULL, kind TEXT NOT NULL, day INTEGER NOT NULL, seconds INTEGER NOT NULL,
    PRIMARY KEY (house, kind, day)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS picks(
    house INTEGER NOT NULL, item TEXT NOT NULL, day INTEGER NOT NULL, price INTEGER NOT NULL, usual INTEGER NOT NULL,
    outcome TEXT, PRIMARY KEY (house, item, day)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS weekly(
    house INTEGER NOT NULL, item TEXT NOT NULL, slot INTEGER NOT NULL,
    n INTEGER NOT NULL, market INTEGER NOT NULL, gone INTEGER NOT NULL,
    rated INTEGER NOT NULL DEFAULT 0, ratio INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (house, item, slot)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS tsm_file(
    name TEXT PRIMARY KEY, asked INTEGER NOT NULL, checked INTEGER, etag TEXT, modified TEXT,
    missing INTEGER NOT NULL DEFAULT 0, updated INTEGER);
CREATE TABLE IF NOT EXISTS tsm_realm(
    house INTEGER NOT NULL, item TEXT NOT NULL, name TEXT,
    market INTEGER, min_buyout INTEGER, recent INTEGER, historical INTEGER,
    PRIMARY KEY (house, item)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS tsm_region(
    region TEXT NOT NULL, item TEXT NOT NULL, name TEXT,
    market INTEGER, historical INTEGER, paid INTEGER, rate REAL, sold REAL,
    PRIMARY KEY (region, item)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS tsm_mark(name TEXT PRIMARY KEY, n INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS journal(line TEXT NOT NULL UNIQUE, at INTEGER NOT NULL, n INTEGER NOT NULL DEFAULT 1);
CREATE TABLE IF NOT EXISTS ledger(line TEXT NOT NULL UNIQUE, at INTEGER NOT NULL, n INTEGER NOT NULL DEFAULT 1);
CREATE TABLE IF NOT EXISTS item_name(name TEXT PRIMARY KEY, item TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS came_back(event TEXT PRIMARY KEY, back INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS day_profile(
    house INTEGER NOT NULL, item TEXT NOT NULL, weekend INTEGER NOT NULL, seen INTEGER NOT NULL, slots TEXT NOT NULL,
    PRIMARY KEY (house, item, weekend)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS profile_mark(
    house INTEGER NOT NULL, kind TEXT NOT NULL, at INTEGER NOT NULL,
    looks INTEGER NOT NULL, days INTEGER NOT NULL, day INTEGER NOT NULL,
    measured INTEGER NOT NULL, measured_days INTEGER NOT NULL, measured_day INTEGER NOT NULL,
    PRIMARY KEY (house, kind)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS life(
    house INTEGER NOT NULL, id INTEGER NOT NULL, item TEXT NOT NULL, buyout INTEGER, bid INTEGER, bid_last INTEGER,
    quantity INTEGER NOT NULL, first_at INTEGER NOT NULL, last_at INTEGER NOT NULL, left_first INTEGER, left_last INTEGER,
    ended_at INTEGER, fate TEXT, fresh INTEGER NOT NULL, changed INTEGER NOT NULL DEFAULT 0, folded INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (house, id)) WITHOUT ROWID;
CREATE INDEX IF NOT EXISTS life_item ON life(house, item, fresh, first_at);
CREATE INDEX IF NOT EXISTS life_fate ON life(house, fate, ended_at);
CREATE TABLE IF NOT EXISTS life_at(
    house INTEGER PRIMARY KEY, at INTEGER NOT NULL, since INTEGER NOT NULL, paired INTEGER NOT NULL DEFAULT 0);
CREATE TABLE IF NOT EXISTS life_day(
    house INTEGER NOT NULL, item TEXT NOT NULL, day INTEGER NOT NULL,
    seen INTEGER NOT NULL DEFAULT 0, lists INTEGER NOT NULL DEFAULT 0, seen_first INTEGER, seen_last INTEGER,
    bought TEXT NOT NULL DEFAULT '', ranout INTEGER NOT NULL DEFAULT 0, ranout_prices TEXT NOT NULL DEFAULT '',
    PRIMARY KEY (house, item, day)) WITHOUT ROWID;
CREATE INDEX IF NOT EXISTS life_day_day ON life_day(day);
CREATE TABLE IF NOT EXISTS flip(
    house INTEGER NOT NULL, buy_id INTEGER NOT NULL, sell_id INTEGER NOT NULL, item TEXT NOT NULL,
    buy_price INTEGER NOT NULL, sell_price INTEGER NOT NULL, buy_at INTEGER NOT NULL, sell_first INTEGER NOT NULL,
    sell_ended INTEGER, sell_fate TEXT,
    PRIMARY KEY (house, buy_id)) WITHOUT ROWID;
CREATE INDEX IF NOT EXISTS flip_sell ON flip(house, sell_id);
CREATE INDEX IF NOT EXISTS flip_item ON flip(house, item);
CREATE TABLE IF NOT EXISTS life_found(house INTEGER PRIMARY KEY, at INTEGER NOT NULL, lines TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS plan_found(house INTEGER PRIMARY KEY, at INTEGER NOT NULL, lines TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS stock(
    file TEXT NOT NULL, no INTEGER NOT NULL, house TEXT, at INTEGER NOT NULL, gold INTEGER NOT NULL,
    class TEXT, level INTEGER, bank_at INTEGER, left_out INTEGER NOT NULL DEFAULT 0, items TEXT NOT NULL, items_at INTEGER,
    PRIMARY KEY (file, no)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS stock_files(file TEXT PRIMARY KEY) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS item_facts(key TEXT PRIMARY KEY, facts TEXT NOT NULL, seen INTEGER NOT NULL, name TEXT) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS item_kind(
    item TEXT PRIMARY KEY, class INTEGER NOT NULL, sub INTEGER NOT NULL, equip TEXT NOT NULL, quality INTEGER, level INTEGER,
    seen INTEGER NOT NULL DEFAULT 0) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS kind_name(key TEXT PRIMARY KEY, name TEXT NOT NULL) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS research_asked(file TEXT NOT NULL, id TEXT NOT NULL, at INTEGER NOT NULL, PRIMARY KEY (file, id)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS jump(
    house INTEGER NOT NULL, item TEXT NOT NULL, start INTEGER NOT NULL, last INTEGER NOT NULL, ended INTEGER,
    base INTEGER NOT NULL, peak INTEGER NOT NULL, peak_at INTEGER NOT NULL, looks INTEGER NOT NULL, under INTEGER NOT NULL,
    units_before INTEGER, units_start INTEGER, units_low INTEGER, coarse INTEGER NOT NULL, level INTEGER NOT NULL,
    PRIMARY KEY (house, item, start)) WITHOUT ROWID;
CREATE INDEX IF NOT EXISTS jump_open ON jump(house, ended);
CREATE INDEX IF NOT EXISTS jump_last ON jump(house, last);
CREATE TABLE IF NOT EXISTS jump_mark(
    house INTEGER PRIMARY KEY, since INTEGER NOT NULL, at INTEGER NOT NULL, read INTEGER NOT NULL, coarse_from INTEGER,
    done INTEGER NOT NULL);
"""


def day_of(at):
    return at // DAY


def week_level(markets):
    """the level of a week's daily markets (each weekday once): the mean of their logarithms, each
    market first held within LEVEL_CLIP of their middle. Not their middle: where a level falls and a
    weekday dips both, the middle of a week leans to one end of it (a 15 % weekend dip on a level
    falling 20 % a week makes the Tuesday after it look 7 % dear in every week); the mean of the
    logarithms of a level falling at a steady rate is the level of the week's middle day, and of the
    weekdays' own ups and downs their mean, the same in every week"""
    middle = median(markets)
    clipped = [min(max(market, middle / LEVEL_CLIP), middle * LEVEL_CLIP) for market in markets]
    return math.exp(sum(math.log(market) for market in clipped) / len(clipped))


def level_at(level, at):
    """an item's level ((level, slope): Store._week_levels) at the time of day of a list: the level of
    the week before is its middle day's at noon (a day's market is the middle of its lists); moved by its
    slope to the list's time of that day, so that under a steady rise or fall every time of day stands
    alike against it (without, at a fall of 20 % a week, the evening reads some 2.4 % under the night)"""
    value, slope = level
    return value * math.exp(slope * ((at % DAY) / DAY - 0.5))


def slot_of(at):
    """The slot of the week a time lies in, by this computer's clock: 0 is Monday's night."""
    local = time.localtime(at)
    return local.tm_wday * DAY_PARTS + local.tm_hour * DAY_PARTS // 24


def block_of(at):
    """the first second of the block of the day a time lies in, by this computer's clock (time.mktime of
    its local day and the block's first hour: on a day summer time begins or ends the block over the
    change is 5 or 7 hours long, and no reader converts anything)"""
    local = time.localtime(at)
    return int(time.mktime((local.tm_year, local.tm_mon, local.tm_mday, local.tm_hour // BLOCK_HOURS * BLOCK_HOURS, 0, 0, 0, 0, -1)))


def block_after(start):
    """the first second of the block after the one starting at `start` (7 hours on lands in it: a block is
    5, 6 or 7 hours long)"""
    return block_of(start + (BLOCK_HOURS + 1) * 3600)


def hour_of(at):
    """the first second of the clock hour a time lies in, by this computer's clock (its minutes and
    seconds off: right for an offset of half hours too)"""
    local = time.localtime(at)
    return at - local.tm_min * 60 - local.tm_sec


def profile_slot_of(at):
    """(weekend, hour, local day) of a time by this computer's clock: weekend 1 on Saturday and Sunday,
    the hour 0-23, the day as year * 1000 + day of the year (to tell one day from the next)"""
    local = time.localtime(at)
    return int(local.tm_wday >= 5), local.tm_hour, local.tm_year * 1000 + local.tm_yday


class Store:
    # the days the daily lines are kept (prune): KEEP_DAILY_DAYS, a Retail realm's store fewer
    keep_daily_days = KEEP_DAILY_DAYS

    def __init__(self, path, keep_daily_days=None):
        if keep_daily_days is not None:
            self.keep_daily_days = keep_daily_days
        path.parent.mkdir(parents=True, exist_ok=True)
        self.db = sqlite3.connect(path, timeout=60)
        self._renew_lives()
        self.db.executescript(SCHEMA)
        # (a column that came later: a database made before it gets it)
        if "vendor" not in [row[1] for row in self.db.execute("PRAGMA table_info(known)")]:
            self.db.execute("ALTER TABLE known ADD COLUMN vendor INTEGER NOT NULL DEFAULT 0")
        logged = [row[1] for row in self.db.execute("PRAGMA table_info(offer_log)")]
        for column, kind in (("sat", "INTEGER NOT NULL DEFAULT 0"), ("outcome", "TEXT"), ("realized", "INTEGER")):
            if column not in logged:
                self.db.execute(f"ALTER TABLE offer_log ADD COLUMN {column} {kind}")
        if "items_at" not in [row[1] for row in self.db.execute("PRAGMA table_info(stock)")]:
            self.db.execute("ALTER TABLE stock ADD COLUMN items_at INTEGER")
        # (the asks of an earlier make, without the saved file they came from: gone, the next reading brings them)
        if "file" not in [row[1] for row in self.db.execute("PRAGMA table_info(research_asked)")]:
            self.db.execute("DROP TABLE research_asked")
            self.db.executescript(SCHEMA)
        if "name" not in [row[1] for row in self.db.execute("PRAGMA table_info(item_facts)")]:
            self.db.execute("ALTER TABLE item_facts ADD COLUMN name TEXT")
        for table in ("journal", "ledger"):
            if "n" not in [row[1] for row in self.db.execute(f"PRAGMA table_info({table})")]:
                self.db.execute(f"ALTER TABLE {table} ADD COLUMN n INTEGER NOT NULL DEFAULT 1")
        # {(house, UTC day): {item: (level, slope)}} of the lists counted (_week_levels), of one day
        self._levels = {}
        self._rate_week()

    def _rate_week(self):
        """The week's ratios (rated, ratio) added to a store made before them, once: the lists counted
        before them stay unrated (their markets mixed the weeks and are not taken for the week's prices
        again), but the hourly lines still kept (KEEP_LIST_HOURS) are rated with their levels and added to
        their slots (n, market and gone as they were). In one transaction with the columns, the columns
        looked for again inside it: of two programs starting at once the second finds them there."""
        if {"rated", "ratio"} <= {row[1] for row in self.db.execute("PRAGMA table_info(weekly)")}:
            return
        self.db.commit()
        self.db.execute("BEGIN IMMEDIATE")
        try:
            have = {row[1] for row in self.db.execute("PRAGMA table_info(weekly)")}
            if {"rated", "ratio"} <= have:
                self.db.rollback()
                return
            for column in ("rated", "ratio"):
                if column not in have:
                    try:
                        self.db.execute(f"ALTER TABLE weekly ADD COLUMN {column} INTEGER NOT NULL DEFAULT 0")
                    except sqlite3.OperationalError as error:
                        if "duplicate column" not in str(error):
                            raise
            sums = {}
            for house, at in self.db.execute("SELECT DISTINCT house, at FROM hourly ORDER BY house, at").fetchall():
                levels, slot = self._week_levels(house, day_of(at)), slot_of(at)
                for item, market in self.db.execute("SELECT item, market FROM hourly WHERE house = ? AND at = ?", (house, at)):
                    if item in levels and market > 0:
                        each = sums.setdefault((house, item, slot), [0, 0])
                        each[0] += 1
                        each[1] += round(market * 1000 / level_at(levels[item], at))
            self.db.executemany(
                "UPDATE weekly SET rated = rated + ?, ratio = ratio + ? WHERE house = ? AND item = ? AND slot = ?",
                ((rated, ratio, house, item, slot) for (house, item, slot), (rated, ratio) in sums.items()),
            )
            self.db.commit()
        except BaseException:
            self.db.rollback()
            raise

    @classmethod
    def read_only(cls, path, timeout=5):
        """The store opened only to be read (mcp_server.py): sqlite's mode=ro and query_only, nothing
        made or added (no schema run), so nothing can be changed through it. FileNotFoundError when
        there is no store yet."""
        path = Path(path).resolve()
        if not path.is_file():
            raise FileNotFoundError("no store yet")
        store = cls.__new__(cls)
        store.db = sqlite3.connect(path.as_uri() + "?mode=ro", uri=True, timeout=timeout)
        store.db.execute("PRAGMA query_only = ON")
        return store

    def _renew_lives(self):
        """The tables of the lives (LIFE_TABLES) of an earlier make, whose columns are not those of
        SCHEMA, dropped all together (their indexes with them), so that SCHEMA makes them anew: what
        they held is days of lives, followed again from the next list. Said in a line. No other table
        is touched."""
        expected = _life_columns(sqlite3.connect(":memory:"), run=True)
        found = _life_columns(self.db)
        if all(columns == expected[table] for table, columns in found.items()):
            return
        with self.db:
            for table in LIFE_TABLES:
                self.db.execute(f"DROP TABLE IF EXISTS {table}")
        print("Lives of an earlier make dropped: they are followed anew from the next list.")

    def close(self):
        self.db.close()

    def last_snapshot(self, house, kind):
        """When the newest list read of a house was made; None when none was read."""
        return self.db.execute(
            "SELECT MAX(at) FROM snapshot WHERE house = ? AND kind = ?", (house, kind)
        ).fetchone()[0]

    def add_snapshot(self, house, kind, at, lines, offers=None):
        """A list read: its lines kept, its day made again, and its offers in place of those of the
        list before; then its block made again (roll_block: never this list's failure). False when it
        was already there."""
        with self.db:
            known = self.db.execute(
                "SELECT 1 FROM snapshot WHERE house = ? AND kind = ? AND at = ?", (house, kind, at)
            ).fetchone()
            if known:
                return False
            before = self.last_snapshot(house, kind)
            self.db.execute("INSERT INTO snapshot VALUES (?, ?, ?)", (house, kind, at))
            self.db.executemany(
                "INSERT OR REPLACE INTO hourly VALUES (?, ?, ?, ?, ?, ?, ?)",
                ((house, item, at, line.market, line.low, line.units, line.listings) for item, line in lines.items()),
            )
            # (a late list into a day some of whose lists were cut: the day's lines kept as they are, made of
            # all its lists; only an item without a line gets one, of what is left)
            self._roll_day(house, day_of(at), only_new=self._cut(house, day_of(at) * DAY))
            self._add_week(house, at, lines, before)
            newest = self.db.execute("SELECT MAX(at) FROM snapshot WHERE house = ? AND kind = ?", (house, kind)).fetchone()[0]
            if at == newest and offers is not None:
                self.db.execute("DELETE FROM offer WHERE house = ? AND kind = ?", (house, kind))
                self.db.executemany(
                    "INSERT INTO offer VALUES (?, ?, ?, ?, ?, ?)",
                    (
                        (house, kind, item, offer.rest, ";".join(f"{price},{units}" for price, units in offer.tiers), offer.profit)
                        for item, offer in offers.items()
                    ),
                )
                self._log_offers(house, at, offers)
        self.roll_block(house, at)
        return True

    def roll_block(self, house, at):
        """The block a list's time lies in made again from its hourly lines, in a transaction of its own
        after the list's: what goes wrong is a line naming the kind of error only, and the list stays (the
        block is made with the next list of it; a block with no line yet by fill_blocks)"""
        try:
            with self.db:
                start = block_of(at)
                # (a late list into a block some of whose lists were cut: as _roll_day's day, only the items
                # without a line get one)
                self._roll_block(house, start, only_new=self._cut(house, start))
        except Exception as error:
            print(f"Block not made: {type(error).__name__}")

    def _cut(self, house, start):
        """whether a day or block starting at `start` of a house has lost lists to cut_lists (list_cut)"""
        row = self.db.execute("SELECT at FROM list_cut WHERE house = ?", (house,)).fetchone()
        return row is not None and start <= row[0]

    def _roll_block(self, house, start, only_new=False):
        """a block's lines, all its items in one pass over its hourly lines (see block above); only_new: only
        for the items without a line (a block some of whose lists were cut)"""
        rows = self.db.execute(
            "SELECT item, market, low, units FROM hourly WHERE house = ? AND at >= ? AND at < ? ORDER BY item",
            (house, start, block_after(start)),
        )
        lines = []
        for item, group in itertools.groupby(rows, key=lambda row: row[0]):
            group = list(group)
            markets, lows, units = [row[1] for row in group], [row[2] for row in group], [row[3] for row in group]
            lines.append((house, item, start, round(median(markets)), min(markets), max(markets), min(lows), max(lows),
                          round(sum(units) / len(units)), min(units), len(group)))
        self.db.executemany(f"INSERT OR {'IGNORE' if only_new else 'REPLACE'} INTO block VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)", lines)

    def _where(self):
        """the store's file, as sqlite names it (what BLOCKS_LEFT_OUT is kept by)"""
        return self.db.execute("PRAGMA database_list").fetchone()[2]

    def _blocks_wanted(self, now):
        """[(house, start)] of the blocks of the last KEEP_BLOCK_DAYS that have hourly lines and no line of
        their own yet (the lists kept before the table was there), the newest first. Not a block starting
        before the house's oldest list kept (its first lists are gone, or the store began in it: remains,
        not a block), nor one whose making failed in this process (BLOCKS_LEFT_OUT)"""
        starts, since = {}, now - KEEP_BLOCK_DAYS * DAY
        oldest = dict(self.db.execute("SELECT house, MIN(at) FROM snapshot GROUP BY house"))
        left_out = BLOCKS_LEFT_OUT.get(self._where(), ())
        for house, at in self.db.execute("SELECT DISTINCT house, at FROM snapshot WHERE at >= ?", (since,)):
            # (a block starting before the days kept: prune would drop it again)
            start = block_of(at)
            if start >= since and start >= oldest[house] and (house, start) not in left_out:
                starts.setdefault((house, start), None)
        wanted = []
        for house, start in sorted(starts, key=lambda key: (-key[1], key[0])):
            if self.db.execute("SELECT 1 FROM block WHERE house = ? AND start = ? LIMIT 1", (house, start)).fetchone():
                continue
            if self.db.execute("SELECT 1 FROM hourly WHERE house = ? AND at >= ? AND at < ? LIMIT 1",
                               (house, start, block_after(start))).fetchone():
                wanted.append((house, start))
        return wanted

    def fill_blocks(self, now, seconds=FILL_BLOCK_SECONDS, clock=time.monotonic):
        """The blocks of the lists kept that have none yet made from their hourly lines, the newest first,
        each in a transaction of its own (the page's reads never wait long), `seconds` at most: the rest at
        the next call. Once all are made, a call only looks (the lists' times, a line each block). Returns
        how many were made. The store locked (sqlite3.OperationalError) ends the call (the next one goes
        on); any other failure of one block is a line with its kind only, the block left out for the rest
        of this process (BLOCKS_LEFT_OUT), and the fill goes on with the next."""
        began, made = clock(), 0
        for house, start in self._blocks_wanted(now):
            if clock() - began >= seconds:
                break
            try:
                with self.db:
                    self._roll_block(house, start)
            except sqlite3.OperationalError:
                raise
            except Exception as error:
                print(f"Block left out: {type(error).__name__}")
                BLOCKS_LEFT_OUT.setdefault(self._where(), set()).add((house, start))
                continue
            made += 1
        return made

    def blocks_waiting(self, house, now):
        """how many of a house's blocks fill_blocks has still to make (0 on a store without the table)"""
        try:
            return sum(each == house for each, _ in self._blocks_wanted(now))
        except sqlite3.OperationalError as error:
            if _no_table(error):
                return 0
            raise

    def fine(self, house, items):
        """An item's fine history, for many items of a house in one go (a query a few hundred items, none
        an item): (grid, {item: {"hours": [(at, market, low, high, units, lists)], "blocks": [(start, market,
        market_low, market_high, low, low_high, units, units_low, lists)]}}). grid: {"at": the house's
        newest list, "hours_from": the first of the FINE_HOURS clock hours up to its hour (each 3600
        seconds after the one before), "bounds": the FINE_BLOCKS blocks up to its block, each one's start
        and after the last the next one's}; None (and nothing found) before the house's first list. An
        hour's figures from the hourly lines in it as a block's (market their middle market, low and high
        the lowest and highest market, units their mean units); only hours and blocks with a list are
        there, the oldest first. A store without the block table (made before it, read only) has no
        blocks; one still filling (fill_blocks) the blocks made so far."""
        newest = self.db.execute("SELECT MAX(at) FROM snapshot WHERE house = ?", (house,)).fetchone()[0]
        if newest is None:
            return None, {}
        last = hour_of(newest)
        hours_from = last - (FINE_HOURS - 1) * 3600
        starts = [block_of(newest)]
        while len(starts) < FINE_BLOCKS:
            starts.insert(0, block_of(starts[0] - 1))
        grid = {"at": newest, "hours_from": hours_from, "bounds": starts + [block_after(starts[-1])]}
        keys = sorted(set(items))
        found = {key: {"hours": [], "blocks": []} for key in keys}
        hours = {}
        for first in range(0, len(keys), 400):
            part = keys[first:first + 400]
            marks = ",".join("?" * len(part))
            for item, at, market, units in self.db.execute(
                f"SELECT item, at, market, units FROM hourly WHERE house = ? AND at >= ? AND at <= ? AND item IN ({marks}) ORDER BY item, at",
                (house, hours_from, newest, *part),
            ):
                hours.setdefault((item, hour_of(at)), []).append((market, units))
            try:
                for row in self.db.execute(
                    f"SELECT item, start, market, market_low, market_high, low, low_high, units, units_low, lists FROM block"
                    f" WHERE house = ? AND start >= ? AND start <= ? AND item IN ({marks}) ORDER BY item, start",
                    (house, starts[0], starts[-1], *part),
                ):
                    found[row[0]]["blocks"].append(tuple(row[1:]))
            except sqlite3.OperationalError as error:
                if not _no_table(error):
                    raise
        for (item, at), lines in sorted(hours.items()):
            markets, units = [line[0] for line in lines], [line[1] for line in lines]
            found[item]["hours"].append((at, round(median(markets)), min(markets), max(markets), round(sum(units) / len(units)), len(lines)))
        return grid, found

    def _log_offers(self, house, at, offers):
        """Every offer written down when it is new or has changed (its cheapest price or the market of
        its rest), and again after LOG_AGAIN: (when, cheapest price, mean price of the lot, rest, units
        of the lot). With the hourly lines after it this says later what became of an offer: whether
        the cheap units went and the price held, or they lay there. What the deals are judged by can be
        held against that (not done yet: this only gathers)."""
        last = {
            item: (seen, low, rest)
            for item, seen, low, rest in self.db.execute(
                "SELECT item, MAX(at), low, rest FROM offer_log WHERE house = ? GROUP BY item", (house,)
            )
        }
        rows = []
        for item, offer in offers.items():
            low = offer.tiers[0][0]
            before = last.get(item)
            if before is None or before[1] != low or before[2] != offer.rest or at - before[0] >= LOG_AGAIN:
                units = sum(count for _, count in offer.tiers)
                mean = sum(price * count for price, count in offer.tiers) // units
                rows.append((house, item, at, low, mean, offer.rest, units, self.sat(house, item, mean)))
        self.db.executemany(
            "INSERT OR IGNORE INTO offer_log (house, item, at, low, mean, rest, units, sat) VALUES (?, ?, ?, ?, ?, ?, ?, ?)", rows
        )

    def add_flow(self, house, kind, at, listed):
        """A list by its auctions ({auction ID: (item, quantity)}, forever.listed) held against the one
        before: the units of the auctions that are new were listed since (posted), the units of those
        that are no more, and what a lasting auction has lost, went (gone: sold, cancelled or run out;
        nothing says which, but what a lasting auction lost was bought). Counted to the day of the
        list when the list before is the one kept and not long ago; the list is kept in its place
        either way. What was listed and went again between two lists is never seen: both are a
        little low. Returns (units posted, units gone), None when nothing could be counted."""
        flows = self.add_flows(house, kind, at, listed)
        if flows is None:
            return None
        return sum(f[0] for f in flows.values()), sum(f[1] for f in flows.values())

    def add_flows(self, house, kind, at, listed):
        """add_flow, returning what it counted by item: {item: [units posted, units gone]} (the day
        profile counts the same figures, count_look), None when nothing could be counted."""
        with self.db:
            before = self.db.execute("SELECT at FROM auction_at WHERE house = ? AND kind = ?", (house, kind)).fetchone()
            counted = None
            if before and before[0] < at <= before[0] + MOST_GAP:
                old = {
                    number: (item, quantity)
                    for number, item, quantity in self.db.execute(
                        "SELECT id, item, quantity FROM auction WHERE house = ? AND kind = ?", (house, kind)
                    )
                }
                flows = {}
                for number, (item, quantity) in listed.items():
                    was = old.get(number)
                    if was is None:
                        flows.setdefault(item, [0, 0])[0] += quantity
                    elif was[1] > quantity:
                        flows.setdefault(item, [0, 0])[1] += was[1] - quantity
                for number, (item, quantity) in old.items():
                    if number not in listed:
                        flows.setdefault(item, [0, 0])[1] += quantity
                day = day_of(at)
                self.db.executemany(
                    "INSERT INTO flow VALUES (?, ?, ?, ?, ?, ?) ON CONFLICT(house, kind, item, day)"
                    " DO UPDATE SET posted = posted + excluded.posted, gone = gone + excluded.gone",
                    ((house, kind, item, day, posted, gone) for item, (posted, gone) in flows.items()),
                )
                self.db.execute(
                    "INSERT INTO flow_time VALUES (?, ?, ?, ?) ON CONFLICT(house, kind, day)"
                    " DO UPDATE SET seconds = seconds + excluded.seconds",
                    (house, kind, day, at - before[0]),
                )
                counted = flows
            self.db.execute("DELETE FROM auction WHERE house = ? AND kind = ?", (house, kind))
            self.db.executemany(
                "INSERT INTO auction VALUES (?, ?, ?, ?, ?)",
                ((house, kind, number, item, quantity) for number, (item, quantity) in listed.items()),
            )
            self.db.execute("INSERT OR REPLACE INTO auction_at VALUES (?, ?, ?)", (house, kind, at))
        return counted

    def count_flows_bulk(self, house, kind, at, rows, keep=True):
        """add_flows for a list too large to hold as a dict (Retail's commodities: near a million
        auctions): rows of (auction ID, item key, quantity) (retail.Listed.rows) go into a temporary table,
        and what was listed anew and what went is worked out in SQL, the same as add_flows does in Python.
        keep: the flows kept in this store's flow lines (False: only counted, the region's list counted
        once and kept in each realm's store, keep_flows). A list no later than the one kept is not taken.
        Returns (flows, seconds): {item: [units posted, units gone]} and the seconds since the list before,
        (None, None) when nothing could be counted."""
        with self.db:
            before = self.db.execute("SELECT at FROM auction_at WHERE house = ? AND kind = ?", (house, kind)).fetchone()
            if before and at <= before[0]:
                return None, None
            self.db.execute("CREATE TEMP TABLE IF NOT EXISTS new_auction(id INTEGER PRIMARY KEY, item TEXT NOT NULL, quantity INTEGER NOT NULL)")
            self.db.execute("DELETE FROM temp.new_auction")
            self.db.executemany("INSERT OR REPLACE INTO temp.new_auction VALUES (?, ?, ?)", rows)
            counted = None, None
            if before and at <= before[0] + MOST_GAP:
                flows = {}
                for item, units in self.db.execute(
                        "SELECT n.item, SUM(n.quantity) FROM temp.new_auction n WHERE NOT EXISTS"
                        " (SELECT 1 FROM auction a WHERE a.house = ? AND a.kind = ? AND a.id = n.id) GROUP BY n.item", (house, kind)):
                    flows.setdefault(item, [0, 0])[0] += units
                for item, units in self.db.execute(
                        "SELECT n.item, SUM(a.quantity - n.quantity) FROM temp.new_auction n JOIN auction a"
                        " ON a.house = ? AND a.kind = ? AND a.id = n.id WHERE a.quantity > n.quantity GROUP BY n.item", (house, kind)):
                    flows.setdefault(item, [0, 0])[1] += units
                for item, units in self.db.execute(
                        "SELECT a.item, SUM(a.quantity) FROM auction a WHERE a.house = ? AND a.kind = ? AND NOT EXISTS"
                        " (SELECT 1 FROM temp.new_auction n WHERE n.id = a.id) GROUP BY a.item", (house, kind)):
                    flows.setdefault(item, [0, 0])[1] += units
                counted = flows, at - before[0]
                if keep:
                    self._keep_flows(house, kind, at, flows, at - before[0])
            self.db.execute("DELETE FROM auction WHERE house = ? AND kind = ?", (house, kind))
            self.db.execute("INSERT INTO auction SELECT ?, ?, id, item, quantity FROM temp.new_auction", (house, kind))
            self.db.execute("DELETE FROM temp.new_auction")
            self.db.execute("INSERT OR REPLACE INTO auction_at VALUES (?, ?, ?)", (house, kind, at))
        return counted

    def keep_flows(self, house, kind, at, flows, seconds):
        """flows counted elsewhere (count_flows_bulk with keep False: the region's commodities) kept in
        this store's flow lines, to the day of the list, as add_flows keeps its own"""
        with self.db:
            self._keep_flows(house, kind, at, flows, seconds)

    def _keep_flows(self, house, kind, at, flows, seconds):
        day = day_of(at)
        self.db.executemany(
            "INSERT INTO flow VALUES (?, ?, ?, ?, ?, ?) ON CONFLICT(house, kind, item, day)"
            " DO UPDATE SET posted = posted + excluded.posted, gone = gone + excluded.gone",
            ((house, kind, item, day, posted, gone) for item, (posted, gone) in flows.items()),
        )
        self.db.execute(
            "INSERT INTO flow_time VALUES (?, ?, ?, ?) ON CONFLICT(house, kind, day) DO UPDATE SET seconds = seconds + excluded.seconds",
            (house, kind, day, seconds),
        )

    def add_lives(self, house, at, lots):
        """An "items" list by its auctions ({auction ID: (item key, buyout, bid, quantity, time left
        code)}, forever.lots) taken into the lives of the auctions (lives.py has the rules): lives
        moved on, opened (the fresh counted into their key's day), ended with their fate, taken ones
        refined. Set-based: the list goes into a temporary table once and a few statements do the
        rest, all in one transaction (what fails leaves nothing). A list no later than the last
        followed is not taken (None); the first list of a house only opens lives. Returns {"opened",
        "ended"}."""
        with self.db:
            mark = self.db.execute("SELECT at FROM life_at WHERE house = ?", (house,)).fetchone()
            prev = mark[0] if mark else None
            if prev is not None and at <= prev:
                return None
            near = int(prev is not None and at - prev <= MOST_GAP)
            names = {"h": house, "at": at, "prev": prev if prev is not None else -1, "near": near, "day": day_of(at)}
            self.db.execute(
                "CREATE TEMP TABLE IF NOT EXISTS lot(id INTEGER PRIMARY KEY, item TEXT NOT NULL, buyout INTEGER, bid INTEGER,"
                " quantity INTEGER NOT NULL, left_code INTEGER)"
            )
            self.db.execute("DELETE FROM temp.lot")
            self.db.executemany(
                "INSERT OR REPLACE INTO temp.lot VALUES (?, ?, ?, ?, ?, ?)",
                ((number, item, buyout, bid, quantity, left) for number, (item, buyout, bid, quantity, left) in lots.items()),
            )
            moved = ("last_at = :at, left_last = lot.left_code, bid_last = lot.bid,"
                     " changed = (changed OR life.quantity != lot.quantity)")
            self.db.execute(
                f"UPDATE life SET {moved} FROM temp.lot AS lot WHERE life.house = :h AND life.id = lot.id AND life.fate IS NULL", names
            )
            # (an ended one that came back, a list having missed it: open again, unless folded already)
            self.db.execute(
                f"UPDATE life SET {moved}, ended_at = NULL, fate = NULL FROM temp.lot AS lot"
                " WHERE life.house = :h AND life.id = lot.id AND life.fate IS NOT NULL AND life.folded = 0",
                names,
            )
            # (the indexes named: on a store without statistics sqlite would walk the house's lives instead)
            ended = self.db.execute(
                f"UPDATE life INDEXED BY life_fate SET ended_at = :at, fate = {lives.fate_sql()} WHERE house = :h AND fate IS NULL AND last_at < :at",
                names,
            ).rowcount
            if near:
                self.db.execute(
                    "INSERT INTO life_day (house, item, day, seen, lists, seen_first, seen_last)"
                    " SELECT :h, item, :day, COUNT(*), 1, :at, :at FROM temp.lot l"
                    " WHERE NOT EXISTS (SELECT 1 FROM life x WHERE x.house = :h AND x.id = l.id) GROUP BY item"
                    " ON CONFLICT(house, item, day) DO UPDATE SET seen = seen + excluded.seen, lists = lists + 1,"
                    " seen_first = MIN(COALESCE(seen_first, excluded.seen_first), excluded.seen_first),"
                    " seen_last = MAX(COALESCE(seen_last, excluded.seen_last), excluded.seen_last)",
                    names,
                )
            opened = self.db.execute(
                "INSERT OR IGNORE INTO life (house, id, item, buyout, bid, bid_last, quantity, first_at, last_at, left_first, left_last, fresh)"
                " SELECT :h, id, item, buyout, bid, bid, quantity, :at, :at, left_code, left_code, :near FROM temp.lot",
                names,
            ).rowcount
            # (taken: reposted when a fresh auction of the key came up at its unit price or under it in
            # the list it ended in or the next, or when it was swapped one for one, at its price or
            # dearer, in the list it ended in; once the next was read, bought when neither)
            again = (
                "EXISTS (SELECT 1 FROM life n INDEXED BY life_item WHERE n.house = life.house AND n.item = life.item AND n.fresh = 1"
                " AND n.first_at IN ({}) AND n.buyout > 0"
                f" AND n.buyout * life.quantity * 100 <= life.buyout * n.quantity * {100 + lives.REPOST_MARGIN})"
            )
            fresh_here = "FROM life n INDEXED BY life_item WHERE n.house = life.house AND n.item = life.item AND n.fresh = 1 AND n.first_at = :at"
            swap = (
                f"(EXISTS (SELECT 1 {fresh_here} AND n.quantity = life.quantity AND n.buyout >= life.buyout)"
                f" AND (SELECT COUNT(*) {fresh_here}) = 1"
                " AND (SELECT COUNT(*) FROM life o INDEXED BY life_item WHERE o.house = life.house AND o.item = life.item AND o.ended_at = :at) = 1)"
            )
            self.db.execute(
                "UPDATE life INDEXED BY life_fate SET fate = 'reposted' WHERE house = :h AND fate = 'taken' AND ended_at = :at AND buyout > 0"
                f" AND ({again.format(':at')} OR {swap})",
                names,
            )
            if near:
                self.db.execute(
                    f"UPDATE life INDEXED BY life_fate SET fate = CASE WHEN {again.format(':prev, :at')} THEN 'reposted' ELSE 'bought' END"
                    " WHERE house = :h AND fate = 'taken' AND ended_at = :prev AND buyout > 0",
                    names,
                )
            self.db.execute(
                "INSERT INTO life_at (house, at, since) VALUES (?, ?, ?) ON CONFLICT(house) DO UPDATE SET at = excluded.at", (house, at, at)
            )
            self.db.execute("DELETE FROM temp.lot")
        return {"opened": opened, "ended": ended}

    def lives_since(self, house):
        """when the lives of a house were first followed (the first list taken); None before, or on a
        store made before them"""
        try:
            row = self.db.execute("SELECT since FROM life_at WHERE house = ?", (house,)).fetchone()
        except sqlite3.OperationalError as error:
            if not _no_table(error):
                raise
            return None
        return row and row[0]

    def compact_lives(self, now):
        """The lives kept small (lives.py, Kept), each house in one transaction: the bought lives whose
        FLIP_HOURS are over paired into flips (by their order of ending, never twice); the lives ended
        FOLD_AFTER_DAYS before the house's last list folded into their key's day (once: folded) and
        the flips' sells among them noted; folded lives dropped after KEEP_ROWS days of their fate,
        open ones not seen for KEEP_FOUND_DAYS, days and flips older than that."""
        first_day = day_of(now) - lives.KEEP_FOUND_DAYS + 1
        for house, at, paired in self.db.execute("SELECT house, at, paired FROM life_at").fetchall():
            with self.db:
                self._pair_flips(house, at, paired)
                self._fold(house, at - lives.FOLD_AFTER_DAYS * DAY)
                for fate, days in lives.KEEP_ROWS.items():
                    self.db.execute(
                        "DELETE FROM life INDEXED BY life_fate WHERE house = ? AND fate = ? AND ended_at < ? AND folded = 1",
                        (house, fate, now - days * DAY),
                    )
                self.db.execute(
                    "DELETE FROM life INDEXED BY life_fate WHERE house = ? AND fate IS NULL AND last_at < ?", (house, first_day * DAY)
                )
                self.db.execute("DELETE FROM flip WHERE house = ? AND buy_at < ?", (house, first_day * DAY))
        with self.db:
            self.db.execute("DELETE FROM life_day WHERE day < ?", (first_day,))

    LIFE_COLUMNS = (f"{{0}}id, {{0}}item, {lives.PRICE_SQL}, {{0}}first_at, {{0}}ended_at, {{0}}fate, {{0}}fresh,"
                    f" CASE WHEN {lives.SAFE_SQL} THEN 1 ELSE 0 END")

    def _key_rows(self, house, item, low, high):
        """the lives of a key up at any time from low to high (lives.pair's rows)"""
        return self.db.execute(
            f"SELECT {self.LIFE_COLUMNS.format('')} FROM life INDEXED BY life_item WHERE house = ? AND item = ?"
            " AND first_at <= ? AND (ended_at IS NULL OR ended_at > ?)",
            (house, item, high, low),
        ).fetchall()

    def _used(self, house, item):
        used = set()
        for buy, sell in self.db.execute("SELECT buy_id, sell_id FROM flip INDEXED BY flip_item WHERE house = ? AND item = ?", (house, item)):
            used.update((buy, sell))
        return used

    def _pairs(self, house, buys):
        """lives.pair for these buys, key by key, against the flips kept: [(buy, sell)]"""
        by_item = {}
        for buy in buys:
            by_item.setdefault(buy[1], []).append(buy)
        found = []
        for item, mine in sorted(by_item.items()):
            low, high = min(b[4] for b in mine), max(b[4] for b in mine) + lives.FLIP_HOURS * 3600
            found += lives.pair(mine, self._key_rows(house, item, low, high), self._used(house, item))
        return found

    def _bought_since(self, house, after, until=None, like=None):
        query = (f"SELECT {self.LIFE_COLUMNS.format('')} FROM life INDEXED BY life_fate WHERE house = :h AND fate = 'bought'"
                 f" AND ended_at > :after AND {lives.PRICE_SQL.format('')} IS NOT NULL")
        if until is not None:
            query += " AND ended_at <= :until"
        if like is not None:
            query += " AND (item = :id OR item LIKE :ids)"
        return self.db.execute(query, {"h": house, "after": after, "until": until, "id": like, "ids": f"{like}:%"}).fetchall()

    def _pair_flips(self, house, at, paired):
        """the bought lives ended after `paired` and FLIP_HOURS before the last list `at` paired and
        kept (every sell they could have came up by then)"""
        cutoff = at - lives.FLIP_HOURS * 3600
        if cutoff <= paired:
            return
        for buy, sell in self._pairs(house, self._bought_since(house, paired, cutoff)):
            row = self.db.execute("SELECT folded, ended_at, fate FROM life WHERE house = ? AND id = ?", (house, sell[0])).fetchone()
            ended, fate = (row[1], row[2]) if row and row[0] else (None, None)
            self.db.execute(
                "INSERT OR REPLACE INTO flip VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                (house, buy[0], sell[0], buy[1], buy[2], sell[2], buy[4], sell[3], ended, fate),
            )
        self.db.execute("UPDATE life_at SET paired = ? WHERE house = ?", (cutoff, house))

    def _fold(self, house, until):
        """the lives of a house ended before `until` and not folded yet folded into their key's day"""
        names = {"h": house, "until": until}
        due = "house = :h AND fate IN ('expired', 'taken', 'reposted', 'bought', 'unknown') AND ended_at < :until AND folded = 0"
        price, safe = lives.PRICE_SQL.format(""), lives.SAFE_SQL.format("")

        def join(column):
            return (f"CASE WHEN {column} = '' THEN excluded.{column} WHEN excluded.{column} = '' THEN {column}"
                    f" ELSE {column} || ';' || excluded.{column} END")

        self.db.execute(
            "INSERT INTO life_day (house, item, day, bought, ranout, ranout_prices) SELECT :h, item, ended_at / 86400,"
            f" COALESCE(group_concat(CASE WHEN fate = 'bought' AND {price} IS NOT NULL"
            f" THEN ({price}) || ':' || (CASE WHEN fresh = 1 THEN ended_at - first_at ELSE '' END) END, ';'), ''),"
            f" SUM(CASE WHEN fate = 'expired' AND {safe} THEN 1 ELSE 0 END),"
            f" COALESCE(group_concat(CASE WHEN fate = 'expired' AND {safe} AND {price} IS NOT NULL THEN {price} END, ';'), '')"
            f" FROM life INDEXED BY life_fate WHERE {due} GROUP BY item, ended_at / 86400"
            f" ON CONFLICT(house, item, day) DO UPDATE SET bought = {join('bought')}, ranout = ranout + excluded.ranout,"
            f" ranout_prices = {join('ranout_prices')}",
            names,
        )
        self.db.execute(
            "UPDATE flip SET sell_ended = l.ended_at, sell_fate = l.fate FROM life AS l WHERE flip.house = :h AND l.house = :h"
            " AND l.id = flip.sell_id AND l.folded = 0 AND l.fate IS NOT NULL AND l.ended_at < :until",
            names,
        )
        self.db.execute(f"UPDATE life INDEXED BY life_fate SET folded = 1 WHERE {due}", names)

    def lives_evidence(self, house, start_day, like=None, held=None):
        """(key, lives.evidence) of the keys of a house since start_day, those of one item ID together
        (lives.order): from the folded days (read in that order, one key at a time), the lives not
        folded yet, the flips kept and those of the bought lives not paired yet (both small: a day or
        two of lives). like: one item ID's keys only. held: a list given gets the most rows held at
        once appended (the lives not folded and one key's days), for a look at memory."""
        mine = " AND (item = :id OR item LIKE :ids)" if like is not None else ""
        names = {"h": house, "start": start_day * DAY, "day": start_day, "id": like, "ids": f"{like}:%"}
        extra = {}
        recent = self.db.execute(
            f"SELECT {self.LIFE_COLUMNS.format('')} FROM life INDEXED BY life_fate WHERE house = :h AND fate IN ('bought', 'expired')"
            f" AND ended_at >= :start AND folded = 0{mine}",
            names,
        ).fetchall()
        for row in recent:
            lives.add_ended(extra.setdefault(row[1], lives.evidence()), row)
        kept = self.db.execute(
            "SELECT f.item, f.buy_price, f.sell_price, f.buy_at, COALESCE(f.sell_fate, l.fate), COALESCE(f.sell_ended, l.ended_at),"
            f" f.sell_first FROM flip f INDEXED BY flip_item LEFT JOIN life l ON l.house = f.house AND l.id = f.sell_id"
            f" WHERE f.house = :h AND f.buy_at >= :start{mine.replace('item', 'f.item')}",
            names,
        ).fetchall()
        for item, buy, sell, buy_at, fate, ended, first in kept:
            done = fate == "bought"
            extra.setdefault(item, lives.evidence())["flips"].append((buy, sell, buy_at // DAY, done, ended - first if done else None))
        paired = self.db.execute("SELECT paired FROM life_at WHERE house = ?", (house,)).fetchone()
        for buy, sell in self._pairs(house, self._bought_since(house, paired[0] if paired else 0, like=like)):
            if buy[4] // DAY >= start_day:
                extra.setdefault(buy[1], lives.evidence())["flips"].append(lives.flip_evidence(buy, sell))
        waiting = sorted(extra, key=lives.order)
        most = len(recent)
        rows = self.db.execute(
            "SELECT item, day, seen, lists, seen_first, seen_last, bought, ranout, ranout_prices FROM life_day"
            f" WHERE house = :h AND day >= :day{mine} ORDER BY CAST(item AS INTEGER), item",
            names,
        )
        item, ev, count = None, None, 0
        for row in rows:
            if row[0] != item:
                if ev is not None:
                    yield from self._evidence_out(item, ev, extra, waiting)
                item, ev, count = row[0], lives.evidence(), 0
            count += 1
            most = max(most, len(recent) + count)
            _, day, seen, lists, first, last, bought, ranout, prices = row
            if seen:
                lives.add_seen(ev, seen, lists, first, last)
            for part in bought.split(";") if bought else ():
                price, _, wait = part.partition(":")
                ev["bought"].append((int(price), day, int(wait) if wait else None))
            priced = [int(p) for p in prices.split(";")] if prices else []
            ev["ranout"] += [(p, day) for p in priced] + [(None, day)] * (ranout - len(priced))
        if ev is not None:
            yield from self._evidence_out(item, ev, extra, waiting)
        for key in waiting:
            yield key, extra.pop(key)
        if held is not None:
            held.append(most)

    @staticmethod
    def _evidence_out(item, ev, extra, waiting):
        """a key's evidence with what else there is of it, after the keys before it that only that has"""
        while waiting and lives.order(waiting[0]) < lives.order(item):
            key = waiting.pop(0)
            yield key, extra.pop(key)
        if waiting and waiting[0] == item:
            waiting.pop(0)
            more = extra.pop(item)
            for name in ("bought", "ranout", "flips"):
                ev[name] += more[name]
        if ev["bought"] or ev["ranout"] or ev["flips"] or ev["seen"][0]:
            yield item, ev

    def lives_found(self, house):
        """(when, text) of what Data.lua carries of a house's lives as last worked out; None before"""
        return self.db.execute("SELECT at, lines FROM life_found WHERE house = ?", (house,)).fetchone()

    def set_lives_found(self, house, at, lines):
        with self.db:
            self.db.execute("INSERT OR REPLACE INTO life_found VALUES (?, ?, ?)", (house, at, lines))

    def life_rows(self, house):
        """every life of a house as lives.evidence_from_rows takes them (for a look, and the tests)"""
        return self.db.execute(f"SELECT {self.LIFE_COLUMNS.format('')} FROM life WHERE house = ?", (house,)).fetchall()

    def flow(self, house, now):
        """{item: (units listed anew a day, units gone a day)} over the last FLOW_DAYS, for the items of
        a kind whose lists were measured for FLOW_LEAST or longer in them."""
        since = day_of(now) - FLOW_DAYS + 1
        rows = self.db.execute(
            "SELECT f.item, SUM(f.posted) * 86400.0 / t.s, SUM(f.gone) * 86400.0 / t.s FROM flow f"
            " JOIN (SELECT kind, SUM(seconds) AS s FROM flow_time WHERE house = ? AND day >= ? GROUP BY kind) t"
            " ON t.kind = f.kind WHERE f.house = ? AND f.day >= ? AND t.s >= ? GROUP BY f.kind, f.item ORDER BY f.kind",
            (house, since, house, since, FLOW_LEAST),
        )
        # (an item in both kinds of list: the last kind by name, as flow_of takes it)
        return {item: (posted, gone) for item, posted, gone in rows}

    def flow_of(self, house, now, item):
        """flow's figures of one item, (units listed anew a day, units gone a day), or None: the same
        sums, by the table's key rather than over every item of the house"""
        since = day_of(now) - FLOW_DAYS + 1
        rows = self.db.execute(
            "SELECT SUM(f.posted) * 86400.0 / t.s, SUM(f.gone) * 86400.0 / t.s FROM flow f"
            " JOIN (SELECT kind, SUM(seconds) AS s FROM flow_time WHERE house = ? AND day >= ? GROUP BY kind) t"
            " ON t.kind = f.kind WHERE f.house = ? AND f.item = ? AND f.day >= ? AND t.s >= ? GROUP BY f.kind ORDER BY f.kind",
            (house, since, house, item, since, FLOW_LEAST),
        ).fetchall()
        # (an item in both kinds of list: the last kind by name, as flow keeps it)
        return tuple(rows[-1]) if rows else None

    def flow_span(self, house, from_day, to_day):
        """{item: (units listed anew a day, units gone a day)} over the days from_day to to_day, for
        the items of a kind whose lists were measured for FLOW_LEAST or longer in them."""
        rows = self.db.execute(
            "SELECT f.item, SUM(f.posted) * 86400.0 / t.s, SUM(f.gone) * 86400.0 / t.s FROM flow f"
            " JOIN (SELECT kind, SUM(seconds) AS s FROM flow_time WHERE house = ? AND day >= ? AND day <= ? GROUP BY kind) t"
            " ON t.kind = f.kind WHERE f.house = ? AND f.day >= ? AND f.day <= ? AND t.s >= ? GROUP BY f.kind, f.item",
            (house, from_day, to_day, house, from_day, to_day, FLOW_LEAST),
        )
        return {item: (posted, gone) for item, posted, gone in rows}

    def units_days(self, house, from_day, to_day, items):
        """{item: {day: units listed}} for these items over the days from_day to to_day; a day with
        nothing listed of an item (or one filled in from elsewhere, which has no units) is left out"""
        days = {}
        for item, day, units in self.db.execute(
            "SELECT item, day, units FROM daily WHERE house = ? AND day >= ? AND day <= ? AND units > 0", (house, from_day, to_day)
        ):
            if item in items:
                days.setdefault(item, {})[day] = units
        return days

    def flow_series(self, house, from_day, to_day):
        """{item: (kind, {day: (units listed anew, units gone)})} as counted (add_flows) on the days
        from_day to to_day, not made up to a whole day (flow_hours says how long each was measured);
        an item in both kinds of list by the kind with more"""
        found = {}
        for kind, item, day, posted, gone in self.db.execute(
            "SELECT kind, item, day, posted, gone FROM flow WHERE house = ? AND day >= ? AND day <= ?", (house, from_day, to_day)
        ):
            found.setdefault(item, {}).setdefault(kind, {})[day] = (posted, gone)
        series = {}
        for item, kinds in found.items():
            kind = max(kinds, key=lambda k: (sum(p + g for p, g in kinds[k].values()), k))
            series[item] = (kind, kinds[kind])
        return series

    def flow_hours(self, house, from_day, to_day):
        """{kind: {day: seconds measured}} (flow_time) on the days from_day to to_day"""
        hours = {}
        for kind, day, seconds in self.db.execute(
            "SELECT kind, day, seconds FROM flow_time WHERE house = ? AND day >= ? AND day <= ?", (house, from_day, to_day)
        ):
            hours.setdefault(kind, {})[day] = seconds
        return hours

    def flow_days(self, house, from_day, to_day):
        """{day: (units listed anew, units gone)} over all items, for the days from_day to to_day whose
        lists were measured for FLOW_LEAST or longer, made up to a whole day."""
        rows = self.db.execute(
            "SELECT f.day, SUM(f.posted) * 86400.0 / t.seconds, SUM(f.gone) * 86400.0 / t.seconds FROM flow f"
            " JOIN flow_time t ON t.house = f.house AND t.kind = f.kind AND t.day = f.day"
            " WHERE f.house = ? AND f.day >= ? AND f.day <= ? AND t.seconds >= ? GROUP BY f.day, f.kind",
            (house, from_day, to_day, FLOW_LEAST),
        )
        days = {}
        for day, posted, gone in rows:
            before = days.get(day, (0, 0))
            days[day] = (before[0] + posted, before[1] + gone)
        return days

    def week_rows(self, house, lists):
        """(item, slot, lists read, sum of their markets, sum of the units gone, lists rated, sum of
        their ratios in thousandths) of the week's slots with so many lists or more"""
        return self.db.execute(
            "SELECT item, slot, n, market, gone, rated, ratio FROM weekly WHERE house = ? AND n >= ?", (house, lists)
        )

    def plan_found(self, house):
        """(when, text) of what Data.lua carries of a house's weekly plans as last worked out; None
        before (or on a store made before them)"""
        try:
            return self.db.execute("SELECT at, lines FROM plan_found WHERE house = ?", (house,)).fetchone()
        except sqlite3.OperationalError as error:
            if not _no_table(error):
                raise
            return None

    def set_plan_found(self, house, at, lines):
        with self.db:
            self.db.execute("INSERT OR REPLACE INTO plan_found VALUES (?, ?, ?)", (house, at, lines))

    def log_picks(self, house, day, picks):
        """The outlook's picks of a day written down ([(item, ratio, market, past price, sold)]), each
        item once a day, as it was first picked."""
        with self.db:
            self.db.executemany(
                "INSERT OR IGNORE INTO picks (house, item, day, price, usual) VALUES (?, ?, ?, ?, ?)",
                ((house, item, day, market, usual) for item, _, market, usual, _ in picks),
            )

    def judge_picks(self, now):
        """What came of the picks of PICK_AFTER days ago and before, by the item's markets of the days
        after each: 'rose' when one of them was PICK_ROSE percent of the price then or more, 'not' when
        none was, 'lost' with too few days to say. Returns how many were judged."""
        today = day_of(now)
        due = self.db.execute(
            "SELECT house, item, day, price FROM picks WHERE outcome IS NULL AND day <= ?", (today - PICK_AFTER - 1,)
        ).fetchall()
        verdicts = []
        for house, item, day, price in due:
            markets = [
                market
                for (market,) in self.db.execute(
                    "SELECT market FROM daily WHERE house = ? AND item = ? AND day > ? AND day <= ? AND day >= ?",
                    (house, item, day, day + PICK_AFTER, today - DAILY_READ_DAYS),
                )
            ]
            if len(markets) < PICK_DAYS_LEAST:
                outcome = "lost"
            else:
                outcome = "rose" if max(markets) * 100 >= price * PICK_ROSE else "not"
            verdicts.append((outcome, house, item, day))
        with self.db:
            self.db.executemany("UPDATE picks SET outcome = ? WHERE house = ? AND item = ? AND day = ?", verdicts)
        return len(verdicts)

    def pick_record(self, house):
        """(rose, judged): of the house's picks that could be judged, how many came true."""
        rose, judged = self.db.execute(
            "SELECT SUM(outcome = 'rose'), COUNT(*) FROM picks WHERE house = ? AND outcome IN ('rose', 'not')", (house,)
        ).fetchone()
        return rose or 0, judged

    def judge_offers(self, now):
        """What became of the offers written down JUDGE_AFTER ago or longer, by the item's hourly lines
        of the JUDGE_AFTER after each (outcome, and realized: the middle of the cheapest prices after
        the lot went):
            sat   the item stayed listed at the lot's mean price or under it: nobody took it
            took  the cheap units went, and the cheapest after them was HELD of the rest's market or
                  more: bought then, the lot could be listed again as the offer said
            fell  they went, but the price after them stayed under that
            lost  too few lines to say (the item left the lists, or the fetcher did not run)
        Nothing here knows who bought or whether anything sold: it says whether the price an offer
        named was there afterwards. Returns how many were judged."""
        due = self.db.execute(
            "SELECT house, item, at, mean, rest FROM offer_log WHERE outcome IS NULL AND at <= ?", (now - JUDGE_AFTER,)
        ).fetchall()
        verdicts = []
        for house, item, at, mean, rest in due:
            lows = [
                low
                for (low,) in self.db.execute(
                    "SELECT low FROM hourly WHERE house = ? AND item = ? AND at > ? AND at <= ? ORDER BY at",
                    (house, item, at, at + JUDGE_AFTER),
                )
            ]
            if len(lows) < JUDGE_LINES:
                verdicts.append(("lost", None, house, item, at))
                continue
            gone = next((i for i, low in enumerate(lows) if low > mean), None)
            if gone is None:
                verdicts.append(("sat", None, house, item, at))
            else:
                realized = int(median(lows[gone:]))
                verdicts.append(("took" if realized * 100 >= rest * HELD else "fell", realized, house, item, at))
        with self.db:
            self.db.executemany(
                "UPDATE offer_log SET outcome = ?, realized = ? WHERE house = ? AND item = ? AND at = ?", verdicts
            )
        return len(verdicts)

    def record(self, house):
        """{item: (took, judged)}: of an item's offers that could be judged, how many the price held for."""
        return {
            item: (took, judged)
            for item, took, judged in self.db.execute(
                "SELECT item, SUM(outcome = 'took'), COUNT(*) FROM offer_log"
                " WHERE house = ? AND outcome IN ('took', 'fell', 'sat') GROUP BY item",
                (house,),
            )
        }

    def outcomes(self, house):
        """[(hours the offer had sat when written down, as a class; outcome; how many)], for a look at
        what the offers come to."""
        return self.db.execute(
            "SELECT CASE WHEN sat < 3 THEN '0-2 h' WHEN sat < 6 THEN '3-5 h' WHEN sat < 12 THEN '6-11 h' ELSE '12 h+' END,"
            " outcome, COUNT(*) FROM offer_log WHERE house = ? AND outcome IS NOT NULL GROUP BY 1, 2 ORDER BY MIN(sat), 2",
            (house,),
        ).fetchall()

    def _roll_day(self, house, day, only_new=False):
        # (only_new: a day some of whose lists were cut, only the items without a line get one)
        rows = self.db.execute(
            "SELECT item, market, low, units FROM hourly WHERE house = ? AND at >= ? AND at < ? ORDER BY item",
            (house, day * DAY, (day + 1) * DAY),
        )
        lines = []
        item, markets, lows, units = None, [], [], []

        def close_item():
            if item is not None:
                lines.append((house, item, day, round(median(markets)), min(lows), round(sum(units) / len(units))))

        for row in rows:
            if row[0] != item:
                close_item()
                item, markets, lows, units = row[0], [], [], []
            markets.append(row[1])
            lows.append(row[2])
            units.append(row[3])
        close_item()
        self.db.executemany(f"INSERT OR {'IGNORE' if only_new else 'REPLACE'} INTO daily VALUES (?, ?, ?, ?, ?, ?)", lines)

    def _add_week(self, house, at, lines, before):
        """A list read counted into its slot of the week; what went since the list before it (when
        that is the one just before, and not long ago) with it."""
        units_before = {}
        if before is not None and before < at <= before + MOST_GAP:
            units_before = dict(self.db.execute("SELECT item, units FROM hourly WHERE house = ? AND at = ?", (house, before)))
        slot = slot_of(at)
        levels = self._week_levels(house, day_of(at))
        rows = []
        for item, line in lines.items():
            rated = item in levels and line.market > 0
            rows.append((
                house, item, slot, line.market, max(0, units_before.get(item, 0) - line.units),
                int(rated), round(line.market * 1000 / level_at(levels[item], at)) if rated else 0,
            ))
        self.db.executemany(
            "INSERT INTO weekly VALUES (?, ?, ?, 1, ?, ?, ?, ?) ON CONFLICT(house, item, slot)"
            " DO UPDATE SET n = n + 1, market = market + excluded.market, gone = gone + excluded.gone,"
            " rated = rated + excluded.rated, ratio = ratio + excluded.ratio",
            rows,
        )

    def _week_levels(self, house, day):
        """{item: (level, slope)} for the lists of a UTC day: week_level of its daily markets of the
        WEEK_LEVEL days before, and the slope of the level a day (the log of that against week_level of
        the WEEK_LEVEL days before them, over WEEK_LEVEL), for the items with a market on all of those
        2 * WEEK_LEVEL days, each a day of the house's own (own_days: a day filled in from Forever AH is
        none). Read once a house and day."""
        if (house, day) in self._levels:
            return self._levels[house, day]
        first = day - 2 * WEEK_LEVEL
        own = self.own_days(house, first, day - 1)
        markets = {}
        for item, then, market in self.db.execute(
            "SELECT item, day, market FROM daily WHERE house = ? AND day >= ? AND day < ? AND market > 0", (house, first, day)
        ):
            if then in own:
                markets.setdefault(item, {})[then] = market
        levels = {}
        for item, days in markets.items():
            if len(days) == 2 * WEEK_LEVEL:
                recent = week_level([days[d] for d in range(day - WEEK_LEVEL, day)])
                before = week_level([days[d] for d in range(first, day - WEEK_LEVEL)])
                levels[item] = (recent, math.log(recent / before) / WEEK_LEVEL)
        self._levels = {key: kept for key, kept in self._levels.items() if key[1] == day}
        self._levels[house, day] = levels
        return levels

    def week(self, house, item):
        """{slot: (lists read, mean market, mean units gone per list)} of an item"""
        rows = self.db.execute("SELECT slot, n, market, gone FROM weekly WHERE house = ? AND item = ?", (house, item))
        return {slot: (n, round(market / n), gone / n) for slot, n, market, gone in rows}

    def count_look(self, house, kind, at, lines, flows=None):
        """A list read counted into the day profile (day_profile above), once: a list no later than
        the last counted of its house and kind is not counted again. Lists of the hourly lines not
        counted yet before it (the first time: those still kept, KEEP_LIST_HOURS; cut_lists keeps a list
        not counted yet) are counted first,
        oldest first, with their units and prices only (what went is known of the newest list only).
        lines: {item: market.Line}; flows: add_flows' of this list (None: what went is not known).
        The lines are read once and written once, all in one go with the mark: what fails leaves
        nothing behind. Returns how many lists were counted."""
        with self.db:
            mark = self.db.execute(
                "SELECT at, looks, days, day, measured, measured_days, measured_day FROM profile_mark WHERE house = ? AND kind = ?",
                (house, kind),
            ).fetchone()
            # (day 0: none yet)
            mark = list(mark) if mark else [None, 0, 0, 0, 0, 0, 0]
            if mark[0] is not None and at <= mark[0]:
                return 0
            earlier = self.db.execute(
                "SELECT s.at, EXISTS (SELECT 1 FROM snapshot o WHERE o.house = s.house AND o.at = s.at AND o.kind != s.kind)"
                " FROM snapshot s WHERE s.house = ? AND s.kind = ? AND s.at > ? AND s.at < ? ORDER BY s.at",
                (house, kind, -1 if mark[0] is None else mark[0], at),
            ).fetchall()
            rows, touched, own = {}, set(), None
            for then, shared in earlier:
                kept = {item: (units, low) for item, units, low in self.db.execute(
                    "SELECT item, units, low FROM hourly WHERE house = ? AND at = ?", (house, then)
                )}
                if shared:
                    # (the hourly lines have no kind: of a time both kinds of list have, those of this
                    # kind are told by the auctions of its newest list, and gear with an ending is
                    # always of "items"; an item in neither is left out of that list. Each kind takes
                    # its own, so nothing is counted twice and no list is lost)
                    own = self._kind_items(house, kind) if own is None else own
                    kept = {item: line for item, line in kept.items() if item in own or (kind == "items" and ":" in item)}
                self._profile_add(rows, touched, house, then, kept, None, mark)
            self._profile_add(rows, touched, house, at, {item: (line.units, line.low) for item, line in lines.items()}, flows, mark)
            self.db.executemany(
                "INSERT OR REPLACE INTO day_profile VALUES (?, ?, ?, ?, ?)",
                ((house, item, weekend, *_profile_row(rows[weekend][item])) for weekend, item in touched),
            )
            self.db.execute("INSERT OR REPLACE INTO profile_mark VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)", (house, kind, *mark))
        return len(earlier) + 1

    def _kind_items(self, house, kind):
        """the items of a kind's newest list (by its auctions, add_flows)"""
        return {item for (item,) in self.db.execute("SELECT DISTINCT item FROM auction WHERE house = ? AND kind = ?", (house, kind))}

    def _profile_lines(self, rows, house, weekend):
        """the day_profile lines of a house and kind of day, read once a count ({item: [seen, parts]},
        kept in rows); a line that does not read as count_look writes it is read leniently"""
        if weekend not in rows:
            rows[weekend] = {
                item: [seen, slots.split(";") if PROFILE_LINE.fullmatch(slots) else _profile_parts(slots)]
                for item, seen, slots in self.db.execute(
                    "SELECT item, seen, slots FROM day_profile WHERE house = ? AND weekend = ?", (house, weekend)
                )
            }
        return rows[weekend]

    def _profile_add(self, rows, touched, house, at, listed, flows, mark):
        """One list into its hour ({item: (units, cheapest unit price)}; flows as count_look's), into
        the lines read (rows; those changed noted in touched) and into the mark (a list: at, looks,
        days, day, measured, measured days, measured day). An item only gone, with no line yet, gets
        none: lines are of items listed."""
        weekend, hour, day = profile_slot_of(at)
        lines = self._profile_lines(rows, house, weekend)
        levels = self._week_levels(house, day_of(at))
        for item in listed.keys() | (flows or {}).keys():
            row = lines.get(item)
            if row is None:
                if item not in listed:
                    continue
                row = lines[item] = [at, _profile_parts("")]
            parts = row[1]
            n, units, priced, low, measured, gone, posted, rated, ratio = _hour_numbers(parts[hour])
            went = 0
            if item in listed:
                n += 1
                units += listed[item][0]
                if listed[item][1] > 0:
                    priced += 1
                    low += listed[item][1]
                    if item in levels:
                        rated += 1
                        ratio += round(listed[item][1] * 1000 / level_at(levels[item], at))
                row[0] = at
            if flows is not None:
                measured += 1
                came, went = flows.get(item, (0, 0))
                posted += came
                gone += went
            parts[hour] = _profile_slot((n, units, priced, low, measured, gone, posted, rated, ratio))
            days, last, gone_days, last_gone = _profile_numbers(parts[PROFILE_HOURS], PROFILE_DAY_FIELDS)
            if last != day:
                days, last = days + 1, day
            if went > 0 and last_gone != day:
                gone_days, last_gone = gone_days + 1, day
            parts[PROFILE_HOURS] = f"{days},{last},{gone_days},{last_gone}"
            if days >= AGE_DAYS[weekend]:
                _profile_age(parts)
            touched.add((weekend, item))
        mark[0] = at
        mark[1] += 1
        if mark[3] != day:
            mark[2], mark[3] = mark[2] + 1, day
        if flows is not None:
            mark[4] += 1
            if mark[6] != day:
                mark[5], mark[6] = mark[5] + 1, day

    def profile_seen(self, house):
        """How much the day profile has of a house: {days, looks, measured_days, measured_looks, at},
        each the larger of its two kinds of list (measured: what went could be told), at the last list
        counted (None: none). Works on a read-only store, and on one made before the day profile (all
        0); any other error (a store held too long) is the caller's."""
        try:
            rows = self.db.execute(
                "SELECT at, days, looks, measured_days, measured FROM profile_mark WHERE house = ?", (house,)
            ).fetchall()
        except sqlite3.OperationalError as error:
            if not _no_table(error):
                raise
            rows = []
        names = ("at", "days", "looks", "measured_days", "measured_looks")
        seen = {name: max((row[i] for row in rows), default=0) for i, name in enumerate(names)}
        seen["at"] = seen["at"] or None
        return seen

    def day_profile(self, house, item):
        """An item's day profile as plain data: profile_seen's figures of the house; "weekday",
        "weekend": 24 hours each (0 first), {looks, listed (mean units), priced (lists with a cheapest
        unit price), price (their mean; None without one), measured (lists that could tell what
        went), gone, posted (units a list; None when none could tell)}; "item_days", "gone_days":
        {"weekday": n, "weekend": n}, the local days the item was counted on and those units of it
        went on (halved with its line, AGE_DAYS). All empty when the item has none. Works on a
        read-only store; what does not read counts as empty."""
        profile = self.profile_seen(house)
        try:
            lines = dict(self.db.execute("SELECT weekend, slots FROM day_profile WHERE house = ? AND item = ?", (house, item)))
        except sqlite3.OperationalError as error:
            if not _no_table(error):
                raise
            lines = {}
        profile["item_days"], profile["gone_days"] = {}, {}
        for weekend, name in ((0, "weekday"), (1, "weekend")):
            parts = _profile_parts(lines.get(weekend))
            profile[name] = [_profile_hour(slot) for slot in parts[:PROFILE_HOURS]]
            days, _, gone_days, _ = _profile_numbers(parts[PROFILE_HOURS], PROFILE_DAY_FIELDS)
            profile["item_days"][name], profile["gone_days"][name] = days, gone_days
        return profile

    def house_profile(self, house):
        """A house's day profile as a whole, shaped as day_profile's, from all its items' lines: an
        hour's looks and measured the most any item has there (an item in every list has as many as the
        house counted), listed, gone and posted the sums over all items a list, gone_top and posted_top
        the largest one item's of them a list; no prices (priced 0: the price of a house says nothing);
        item_days, gone_days the most of any item. A rough shape, not a count: each line is halved on
        its own (AGE_DAYS), so the sums mix lines halved and not. Every line is read: seconds on a large
        store, for a look, not a glance. Works on a read-only store; what does not read counts as empty."""
        profile = self.profile_seen(house)
        # per kind of day and hour: most n, sum units, most m, sum gone, sum posted, top gone, top posted
        sums = {weekend: [[0, 0, 0, 0, 0, 0, 0] for _ in range(PROFILE_HOURS)] for weekend in (0, 1)}
        most_days = {0: [0, 0], 1: [0, 0]}
        try:
            rows = self.db.execute("SELECT weekend, slots FROM day_profile WHERE house = ?", (house,))
        except sqlite3.OperationalError as error:
            if not _no_table(error):
                raise
            rows = ()
        for weekend, text in rows:
            if weekend not in sums:
                continue
            parts = text.split(";") if isinstance(text, str) and PROFILE_LINE.fullmatch(text) else _profile_parts(text)
            hours = sums[weekend]
            for hour in range(PROFILE_HOURS):
                if parts[hour]:
                    n, units, _, _, measured, gone, posted, _, _ = _hour_numbers(parts[hour])
                    each = hours[hour]
                    if n > each[0]:
                        each[0] = n
                    each[1] += units
                    if measured > each[2]:
                        each[2] = measured
                    each[3] += gone
                    each[4] += posted
                    if gone > each[5]:
                        each[5] = gone
                    if posted > each[6]:
                        each[6] = posted
            days, _, gone_days, _ = _profile_numbers(parts[PROFILE_HOURS], PROFILE_DAY_FIELDS)
            most = most_days[weekend]
            most[0], most[1] = max(most[0], days), max(most[1], gone_days)
        profile["item_days"], profile["gone_days"] = {}, {}
        for weekend, name in ((0, "weekday"), (1, "weekend")):
            profile[name] = [
                {"looks": n, "listed": units / n if n else None, "priced": 0, "price": None, "measured": m,
                 "gone": gone / m if m else None, "posted": posted / m if m else None,
                 "gone_top": top_gone / m if m else None, "posted_top": top_posted / m if m else None}
                for n, units, m, gone, posted, top_gone, top_posted in sums[weekend]
            ]
            profile["item_days"][name], profile["gone_days"][name] = most_days[weekend]
        return profile

    def _houses_of(self, table):
        """the houses a table (its key beginning with house) has lines of, found by a skip over its key: one
        lookup a house, never a scan of its lines (a house no longer fetched is among them)"""
        houses, house = [], self.db.execute(f"SELECT MIN(house) FROM {table}").fetchone()[0]
        while house is not None:
            houses.append(house)
            house = self.db.execute(f"SELECT MIN(house) FROM {table} WHERE house > ?", (house,)).fetchone()[0]
        return houses

    def _old_lists(self, now, before=None):
        """[(house, at, why)] of the lists older than KEEP_LIST_HOURS (before: older than that time), the oldest first (a time both kinds of
        list have is one list: their hourly lines are one); why: None where it may go, else what keeps it:
        "newest" (the newest of its house and kind, however old), "blocks" (the house has blocks fill_blocks
        has still to make: _blocks_wanted, its blocks with lists and no line yet; or one left out after a
        failure in this process that still has lists and no line; a block of remains, of lists gone before
        it, holds nothing), "jumps" (a commodities list the jump log has not read: none of the house's
        before the log began, jump_mark, none after its mark), "profile" (not counted into the day profile
        yet: profile_mark of its house and kind)"""
        newest = set(self.db.execute("SELECT house, MAX(at) FROM snapshot GROUP BY house, kind"))
        # (a house whose blocks fill_blocks has still to make keeps all its old lists till they are made: cut
        # first, its oldest lists would make the block after theirs one fill_blocks takes for remains)
        filling = {house for house, _ in self._blocks_wanted(now)}
        # (and one with a block left out after a failure (BLOCKS_LEFT_OUT) that still has lists and no line: its
        # lists stay till the ceiling, as before the 48 hours, for a fill in a later process)
        for house, start in BLOCKS_LEFT_OUT.get(self._where(), ()):
            if (not self.db.execute("SELECT 1 FROM block WHERE house = ? AND start = ? LIMIT 1", (house, start)).fetchone()
                    and self.db.execute("SELECT 1 FROM hourly WHERE house = ? AND at >= ? AND at < ? LIMIT 1",
                                        (house, start, block_after(start))).fetchone()):
                filling.add(house)
        jumped = dict(self.db.execute("SELECT house, at FROM jump_mark"))
        counted = {(house, kind): at for house, kind, at in self.db.execute("SELECT house, kind, at FROM profile_mark")}
        found = []
        for house, at, kinds in self.db.execute(
            "SELECT house, at, GROUP_CONCAT(kind) FROM snapshot WHERE at < ? GROUP BY house, at ORDER BY at, house",
            (now - KEEP_LIST_HOURS * 3600 if before is None else before,),
        ).fetchall():
            kinds = kinds.split(",")
            if (house, at) in newest:
                why = "newest"
            elif house in filling:
                why = "blocks"
            elif JUMP_KIND in kinds and (house not in jumped or at > jumped[house]):
                why = "jumps"
            elif any((house, kind) not in counted or at > counted[house, kind] for kind in kinds):
                why = "profile"
            else:
                why = None
            found.append((house, at, why))
        return found

    def cut_lists(self, now, most_days, seconds=CUT_SECONDS, clock=time.monotonic):
        """The single lists older than KEEP_LIST_HOURS cut, list by list, the oldest first, each with its hourly
        lines in a transaction of its own (the page's reads never wait long), `seconds` at most: the rest at the
        next call. A list stays while something still has to read it (_old_lists' why), but never past
        most_days days (config.json's hourly_days: then it goes whatever holds it, as before the 48 hours); the
        newest of each house and kind always. list_cut keeps per house the newest list cut. Returns (cut,
        {why: lists kept for it}, lists that may go but wait for the next call)."""
        began, cut, held, waiting = clock(), 0, collections.Counter(), 0
        ceiling = now - _ceiling_days(most_days) * DAY
        # (most_days under the 48 hours: the ceiling wins, as before them)
        for house, at, why in self._old_lists(now, max(now - KEEP_LIST_HOURS * 3600, ceiling)):
            if why == "newest":
                continue
            if why and at >= ceiling:
                held[why] += 1
                continue
            if clock() - began >= seconds:
                waiting += 1
                continue
            with self.db:
                self.db.execute("DELETE FROM hourly WHERE house = ? AND at = ?", (house, at))
                self.db.execute("DELETE FROM snapshot WHERE house = ? AND at = ?", (house, at))
                self.db.execute("INSERT INTO list_cut VALUES (?, ?) ON CONFLICT(house) DO UPDATE SET at = MAX(at, excluded.at)", (house, at))
            cut += 1
        return cut, dict(held), waiting

    def lists_held(self, now):
        """{house: {why: lists}} of the lists older than KEEP_LIST_HOURS still kept (_old_lists), but the newest
        of each house and kind: why "blocks", "jumps", "profile", or "cut" (nothing holds it: cut at the next
        look); for the page. {} on a store without the tables (read only, made before them)"""
        try:
            found = {}
            for house, _, why in self._old_lists(now):
                if why != "newest":
                    found.setdefault(house, collections.Counter())[why or "cut"] += 1
            return {house: dict(counts) for house, counts in found.items()}
        except sqlite3.OperationalError as error:
            if _no_table(error):
                return {}
            raise

    def prune(self, now, hourly_days, seconds=CUT_SECONDS, clock=time.monotonic):
        """Old lines dropped: the single lists by cut_lists (KEEP_LIST_HOURS; hourly_days, config.json's, the
        days they are never kept past), the rest by their own keeping. The newest list of each house and
        kind stays however old it is: it is what is listed now, and what the next request asks the server
        for anything newer than. After the cut, house by house on the index hourly_at, every hourly and
        snapshot line older than the ceiling that is not of the house's newest lists goes, whatever
        _old_lists says (a line without its list too), as the prune before the 48 hours did. Returns
        cut_lists' (cut, held, waiting) and the kind of error that stopped the cut (None: none): a cut that
        fails stops none of the rest."""
        failed = None
        try:
            cut, held, waiting = self.cut_lists(now, hourly_days, seconds, clock)
        except Exception as error:
            cut, held, waiting, failed = 0, {}, 0, type(error).__name__
        ceiling = now - _ceiling_days(hourly_days) * DAY
        with self.db:
            for table in ("hourly", "snapshot"):
                for house in self._houses_of(table):
                    newest = [row[0] for row in self.db.execute("SELECT MAX(at) FROM snapshot WHERE house = ? GROUP BY kind", (house,))]
                    where = f"house = ? AND at < ? AND at NOT IN ({','.join('?' * len(newest))})"
                    last = self.db.execute(f"SELECT MAX(at) FROM {table} WHERE {where}", (house, ceiling, *newest)).fetchone()[0]
                    if last is not None:
                        self.db.execute(f"DELETE FROM {table} WHERE {where}", (house, ceiling, *newest))
                        # (what went is cut too: a late list into its day or block only adds)
                        self.db.execute("INSERT INTO list_cut VALUES (?, ?) ON CONFLICT(house) DO UPDATE SET at = MAX(at, excluded.at)", (house, last))
        with self.db:
            # (the two large tables a house at a time, on their indexes that begin with it: each house's
            # oldest lines, not a scan of the whole table)
            for house in self._houses_of("daily"):
                self.db.execute("DELETE FROM daily WHERE house = ? AND day < ?", (house, day_of(now) - self.keep_daily_days))
            for house in self._houses_of("block"):
                self.db.execute("DELETE FROM block WHERE house = ? AND start < ?", (house, now - KEEP_BLOCK_DAYS * DAY))
            self.db.execute("DELETE FROM offer_log WHERE at < ?", (now - KEEP_LOG_DAYS * DAY,))
            self.db.execute("DELETE FROM picks WHERE day < ?", (day_of(now) - KEEP_PICK_DAYS,))
            self.db.execute("DELETE FROM flow WHERE day < ?", (day_of(now) - KEEP_FLOW_DAYS,))
            self.db.execute("DELETE FROM flow_time WHERE day < ?", (day_of(now) - KEEP_FLOW_DAYS,))
            # (the day profile is the long memory, not cut at hourly_days or history_days: only what
            # was not listed for KEEP_PROFILE_DAYS goes)
            self.db.execute("DELETE FROM day_profile WHERE seen < ?", (now - KEEP_PROFILE_DAYS * DAY,))
            # (the jump log: what closed long ago, and over its net the oldest closed; an open jump stays)
            self.db.execute("DELETE FROM jump WHERE ended IS NOT NULL AND last < ?", (now - KEEP_JUMP_DAYS * DAY,))
            over = self.db.execute("SELECT COUNT(*) FROM jump").fetchone()[0] - JUMP_ROWS_MOST
            if over > 0:
                self.db.execute("DELETE FROM jump WHERE (house, item, start) IN"
                                " (SELECT house, item, start FROM jump WHERE ended IS NOT NULL ORDER BY last LIMIT ?)", (over,))
        self.compact_lives(now)
        return cut, held, waiting, failed

    def current(self, house, kinds):
        """What is listed now: {item: (market, low, units, listings)} from the newest list of each
        kind, and when the oldest of those lists was made (None when none was read)."""
        lines, oldest = {}, None
        for kind in kinds:
            at = self.last_snapshot(house, kind)
            if at is None:
                continue
            oldest = at if oldest is None else min(oldest, at)
            for row in self.db.execute(
                "SELECT item, market, low, units, listings FROM hourly WHERE house = ? AND at = ?", (house, at)
            ):
                lines[row[0]] = row[1:]
        return lines, oldest

    def offers(self, house, most):
        """The offers of a house's newest lists as (item, rest, tiers text), at most this many. A third
        of them are the most profitable of all, a third each the most profitable whose cheapest unit
        costs no more than PRICE_CLASSES say: the most profitable of all are dear, and a player with
        little gold could buy none of them."""
        each = max(1, most // (len(PRICE_CLASSES) + 1))
        found = {}
        for ceiling in (None,) + PRICE_CLASSES:
            # (tiers starts with the cheapest unit's price: CAST reads the digits before its comma)
            rows = self.db.execute(
                "SELECT item, rest, tiers, profit FROM offer WHERE house = ? AND (? IS NULL OR CAST(tiers AS INTEGER) <= ?)"
                " ORDER BY profit DESC, item",
                (house, ceiling, ceiling),
            )
            taken = 0
            for item, rest, tiers, profit in rows:
                if taken == each:
                    break
                if item not in found:
                    found[item] = (profit, rest, tiers)
                    taken += 1
        ranked = sorted(found.items(), key=lambda entry: (-entry[1][0], entry[0]))
        return [(item, rest, tiers) for item, (_, rest, tiers) in ranked]

    def sat(self, house, item, price):
        """For how many hours, up to the newest list, the item's cheapest unit has been at this price
        or under it without a break: what lies there that long, nobody takes at that price. The item's
        hourly lines walked back from its newest while their cheapest price is at the price or under it
        (a list without the item neither breaks nor extends the run); where that reaches its oldest line
        kept unbroken and lists before it were cut (list_cut), on over its blocks that start before that
        line and no later than the newest list cut, the newest first, while a block's highest cheapest
        price (low_high: every list of it that low) is at the price or under it (a block without the item
        neither breaks nor extends it). The hours from the start of the run's oldest block (else its
        oldest line) to the newest line, whole. Against the lines alone, as before lists were cut: up to a
        block's hours (6) more, as the run's oldest block counts from its start (some 20 minutes before its
        first list where the item was listed all along; up to 6 hours where the item first came up in the
        middle of that block); up to a block's hours (6) less where the run broke within the oldest
        block's lists that were cut (the whole block counts against it); at most KEEP_BLOCK_DAYS (8 days)
        back instead of the 7 the lines were kept. With no list cut, as before; so too on a store without
        the table list_cut (read only, made before it: nothing was cut there)."""
        newest = since = None
        broken = False
        for at, low in self.db.execute("SELECT at, low FROM hourly WHERE house = ? AND item = ? ORDER BY at DESC", (house, item)):
            if low > price:
                broken = True
                break
            newest = at if newest is None else newest
            since = at
        if newest is None:
            return 0
        try:
            cut = self.db.execute("SELECT at FROM list_cut WHERE house = ?", (house,)).fetchone()
        except sqlite3.OperationalError as error:
            if not _no_table(error):
                raise
            cut = None
        if not broken and cut is not None:
            for start, low_high in self.db.execute(
                "SELECT start, low_high FROM block WHERE house = ? AND item = ? AND start < ? AND start <= ? ORDER BY start DESC",
                (house, item, since, cut[0]),
            ):
                if low_high > price:
                    break
                since = start
        return (newest - since) // 3600

    def unfilled(self, house, items):
        """Those of these items whose earlier days were not asked of Forever AH yet, in their order."""
        done = {row[0] for row in self.db.execute("SELECT item FROM filled WHERE house = ?", (house,))}
        return [item for item in items if item not in done]

    def own_days(self, house, from_day, to_day):
        """the days from_day to to_day with lists of the house's own (supply's: a day filled in from
        Forever AH for a few items only is none). Of those days an item's market may still be Forever
        AH's where the house's lists did not have it that day (fill_days): the store does not tell the
        two apart; an item that sells as much as the weekly plans ask is in nearly every list. Read by the
        days' count of items only (the index holds them: no line itself is read), supply's rule"""
        rows = self.db.execute(
            "SELECT day, COUNT(*) FROM daily WHERE house = ? AND day >= ? AND day <= ? GROUP BY day", (house, from_day, to_day)
        ).fetchall()
        most = max((row[1] for row in rows), default=0)
        return {day for day, items in rows if items * 2 >= most}

    def fill_days(self, house, item, days):
        """An item's earlier days ((day, market, low, units), known.history) where the history has none
        of its own, and the item marked as asked for."""
        with self.db:
            self.db.executemany(
                "INSERT OR IGNORE INTO daily VALUES (?, ?, ?, ?, ?, ?)",
                ((house, item, day, market, low, units) for day, market, low, units in days),
            )
            self.db.execute("INSERT OR IGNORE INTO filled VALUES (?, ?)", (house, item))
        # (days filled in may give an item the level of the week it had not)
        self._levels = {}

    def set_known(self, house, at, known):
        """What Forever AH knows of a house's items ({item: known.Known}), in place of what it knew."""
        with self.db:
            self.db.execute("DELETE FROM known WHERE house = ?", (house,))
            self.db.executemany(
                "INSERT INTO known (house, item, market, historical, sold, days, vendor) VALUES (?, ?, ?, ?, ?, ?, ?)",
                ((house, item, k.market, k.historical, k.sold, k.days, k.vendor) for item, k in known.items()),
            )
            self.db.execute("INSERT OR REPLACE INTO known_at VALUES (?, ?)", (house, at))

    def known_at(self, house):
        """When that was read last; None when never."""
        row = self.db.execute("SELECT at FROM known_at WHERE house = ?", (house,)).fetchone()
        return row and row[0]

    def known(self, house):
        """[(item, market, historical, sold, days, vendor)] of a house, by item."""
        return self.db.execute(
            "SELECT item, market, historical, sold, days, vendor FROM known WHERE house = ? ORDER BY item", (house,)
        ).fetchall()

    def tsm_file(self, name):
        """What is known of asking for one of TSM's files ("realm <house id>", "region <region>"):
        {asked, checked (when it last answered with the file or "not changed"), etag, modified,
        missing (it was not there), updated (its updatedAt)}; None when never asked."""
        row = self.db.execute(
            "SELECT asked, checked, etag, modified, missing, updated FROM tsm_file WHERE name = ?", (name,)
        ).fetchone()
        return row and dict(zip(("asked", "checked", "etag", "modified", "missing", "updated"), row))

    def tsm_asked(self, name, at, checked=False, etag=None, modified=None, missing=False):
        """A file asked for at `at`: checked (it answered with nothing new), missing (it is not there:
        what was read of it goes), or neither (the request failed: all else stays)."""
        with self.db:
            self.db.execute(
                "INSERT INTO tsm_file (name, asked) VALUES (?, ?) ON CONFLICT(name) DO UPDATE SET asked = excluded.asked",
                (name, at),
            )
            if checked:
                self.db.execute(
                    "UPDATE tsm_file SET checked = ?, missing = 0, etag = COALESCE(?, etag), modified = COALESCE(?, modified) WHERE name = ?",
                    (at, etag, modified, name),
                )
            if missing:
                self.db.execute("UPDATE tsm_file SET missing = 1, etag = NULL, modified = NULL, updated = NULL WHERE name = ?", (name,))
                kind, _, key = name.partition(" ")
                if kind == "realm":
                    gone = self.db.execute("DELETE FROM tsm_realm WHERE house = ?", (int(key),)).rowcount
                else:
                    gone = self.db.execute("DELETE FROM tsm_region WHERE region = ?", (key,)).rowcount
                if gone:
                    self._tsm_changed()

    def set_tsm_realm(self, house, name, at, updated, etag, modified, rows):
        """A house's file read ({item: {field: value}}, tsm.REALM), in place of the one before."""
        with self.db:
            self.db.execute("DELETE FROM tsm_realm WHERE house = ?", (house,))
            self.db.executemany(
                "INSERT INTO tsm_realm VALUES (?, ?, ?, ?, ?, ?, ?)",
                ((house, item, r["name"], r["market"], r["min_buyout"], r["recent"], r["historical"]) for item, r in rows.items()),
            )
            self._tsm_read(name, at, updated, etag, modified)

    def set_tsm_region(self, region, name, at, updated, etag, modified, rows):
        """The region's file read ({item: {field: value}}, tsm.REGION), in place of the one before."""
        with self.db:
            self.db.execute("DELETE FROM tsm_region WHERE region = ?", (region,))
            self.db.executemany(
                "INSERT INTO tsm_region VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                ((region, item, r["name"], r["market"], r["historical"], r["paid"], r["rate"], r["sold"]) for item, r in rows.items()),
            )
            self._tsm_read(name, at, updated, etag, modified)

    def _tsm_read(self, name, at, updated, etag, modified):
        self.db.execute(
            "INSERT OR REPLACE INTO tsm_file (name, asked, checked, etag, modified, missing, updated) VALUES (?, ?, ?, ?, ?, 0, ?)",
            (name, at, at, etag, modified, updated),
        )
        self._tsm_changed()

    def _tsm_changed(self):
        self.db.execute("INSERT INTO tsm_mark VALUES ('changed', 1) ON CONFLICT(name) DO UPDATE SET n = n + 1")

    def tsm_change(self):
        """how often what was read of TSM's files changed (0: never), for set_tsm_exported"""
        row = self.db.execute("SELECT n FROM tsm_mark WHERE name = 'changed'").fetchone()
        return row[0] if row else 0

    def set_tsm_exported(self, change):
        """Data.lua was written with what was read up to that change (tsm_change before the writing)"""
        with self.db:
            self.db.execute("INSERT OR REPLACE INTO tsm_mark VALUES ('exported', ?)", (change,))

    def tsm_pending(self):
        """whether something read of TSM's files is not in Data.lua yet (its writing failed, or came not yet)"""
        row = self.db.execute("SELECT n FROM tsm_mark WHERE name = 'exported'").fetchone()
        return self.tsm_change() > (row[0] if row else 0)

    def tsm_figures(self, house, region):
        """{item: (market, mean, recent, paid, sold, rate)}: a house's file and the region's together
        (None where a file has nothing of the item), what the addon's ns.tsm serves. Empty for a house
        without a file of its own (Blackwater): the addon asks ns.tsm of the player's own house only."""
        realm = {
            item: row for item, *row in self.db.execute(
                "SELECT item, market, historical, recent FROM tsm_realm WHERE house = ?", (house,)
            )
        }
        if not realm:
            return {}
        whole = {
            item: row for item, *row in self.db.execute(
                "SELECT item, paid, sold, rate FROM tsm_region WHERE region = ?", (region,)
            )
        }
        none = [None] * 3
        return {item: tuple(realm.get(item, none) + whole.get(item, none)) for item in realm.keys() | whole.keys()}

    def add_facts(self, facts, now=None):
        """the game's facts of gear (learn.read_facts' {key: (line, seen)}) kept: an entry seen later than
        the one kept replaces it; then those not seen for FACTS_KEEP_DAYS days go, and the least recently
        seen past FACTS_KEPT (in the caller's transaction)"""
        now = int(time.time() if now is None else now)
        # (a time ahead of the clock is cut to it: it would never age, and would hold every later reading off;
        # a row of a time ahead kept before is cut likewise)
        self.db.execute("UPDATE item_facts SET seen = ? WHERE seen > ?", (now, now))
        self.db.executemany(
            "INSERT INTO item_facts (key, facts, seen, name) VALUES (?, ?, ?, ?) ON CONFLICT(key) DO UPDATE SET facts = excluded.facts,"
            " seen = excluded.seen, name = excluded.name WHERE excluded.seen >= item_facts.seen",
            ((key, each[0], min(int(each[1]), now), each[2] if len(each) > 2 else None) for key, each in (facts or {}).items()))
        self.db.execute("DELETE FROM item_facts WHERE seen < ?", (now - FACTS_KEEP_DAYS * DAY,))
        self.db.execute("DELETE FROM item_facts WHERE key NOT IN (SELECT key FROM item_facts ORDER BY seen DESC, key LIMIT ?)", (FACTS_KEPT,))

    def item_facts(self, item):
        """[(key, facts line, seen, name)] the store has of an item ID and its endings, the most recently seen
        first; [] from a store made before facts were kept"""
        try:
            return self.db.execute("SELECT key, facts, seen, name FROM item_facts WHERE key = ? OR key LIKE ? ORDER BY seen DESC, key",
                                   (item, f"{item}:%")).fetchall()
        except sqlite3.OperationalError as error:
            if "no such" not in str(error):
                raise
            return []

    def research_asked(self):
        """the asks for research from the game (learn.read_asked) of every saved file: [(item ID, when asked)],
        the newest first, an ID once (its newest ask), RESEARCH_ASKED_ALL at most; [] from a store made before
        they were kept"""
        try:
            found = {}
            for item, at in self.db.execute("SELECT id, at FROM research_asked ORDER BY at DESC, id"):
                found.setdefault(item, at)
            return list(found.items())[:RESEARCH_ASKED_ALL]
        except sqlite3.OperationalError as error:
            if "no such" not in str(error):
                raise
            return []

    def add_kinds(self, kinds, names=None, now=None):
        """the kinds of items the addon read (learn.read_kinds), kept (in the caller's transaction): a known
        quality or level is never replaced by an unknown one (two saved files: the one that knows more wins);
        the game's names of classes and subclasses beside them. A net, nothing else is pruned: over
        ITEM_KINDS_MOST rows, the ones seen longest ago go."""
        seen = int(time.time() if now is None else now)
        self.db.executemany(
            "INSERT INTO item_kind VALUES (?, ?, ?, ?, ?, ?, ?) ON CONFLICT(item) DO UPDATE SET class = excluded.class, sub = excluded.sub,"
            " equip = excluded.equip, quality = COALESCE(excluded.quality, item_kind.quality), level = COALESCE(excluded.level, item_kind.level),"
            " seen = excluded.seen",
            ((item, *each, seen) for item, each in (kinds or {}).items()))
        self.db.executemany("INSERT OR REPLACE INTO kind_name VALUES (?, ?)", (names or {}).items())
        over = self.db.execute("SELECT COUNT(*) FROM item_kind").fetchone()[0] - ITEM_KINDS_MOST
        if over > 0:
            self.db.execute("DELETE FROM item_kind WHERE item IN (SELECT item FROM item_kind ORDER BY seen, item LIMIT ?)", (over,))

    def item_kinds(self):
        """({item ID: (class, sub, equip, quality or None, level or None)}, {"c" or "c.s": the game's name});
        empty from a store made before kinds were kept"""
        try:
            kinds = {row[0]: tuple(row[1:]) for row in self.db.execute("SELECT item, class, sub, equip, quality, level FROM item_kind")}
            names = dict(self.db.execute("SELECT key, name FROM kind_name"))
        except sqlite3.OperationalError as error:
            if "no such" not in str(error):
                raise
            return {}, {}
        return kinds, names

    def add_saved(self, journal, ledger, names, stock=None, file=None, files=None, facts=None, asked=None, kinds=None):
        """What one reading of the addon's saved settings had, kept in one go (all or nothing): its
        journal and ledger lines (lists, a line as often as it is there), its names of items, and the
        characters' stock (learn.read_stock's list) in place of what that file (`file`, its path as text)
        had before; stock None (an older addon wrote none): what was kept of the file stays. files: the
        saved files the learner reads now (paths as text; None: not said): kept as such (stock_files), and
        the stock of any file not among them goes, a file no longer read counting nobody twice. facts: the
        game's facts of gear (add_facts; None: none)."""
        with self.db:
            # (always: a file without facts still lets the old ones age out)
            self.add_facts(facts or {})
            if kinds:
                self.add_kinds(*kinds)
            if asked is not None and file:
                # (the asks of this saved file as the game holds them now: an ask it dropped goes, another
                # file's stay; kept under a short hash of the file's path, never the path)
                handle = hashlib.sha1(str(file).encode("utf-8")).hexdigest()[:12]
                self.db.execute("DELETE FROM research_asked WHERE file = ?", (handle,))
                self.db.executemany("INSERT INTO research_asked VALUES (?, ?, ?)",
                                    [(handle, item, at) for item, at in sorted(asked.items(), key=lambda each: -each[1])[:RESEARCH_ASKED_MOST]])
            self._keep("journal", journal, _journal_stands_for)
            self._keep("ledger", ledger, _ledger_stands_for)
            self.db.executemany("INSERT OR REPLACE INTO item_name VALUES (?, ?)", names.items())
            if files is not None:
                self._stock_files(set(files) | ({file} if file else set()))
            if stock is not None and file:
                self.db.execute("DELETE FROM stock WHERE file = ?", (file,))
                self.db.executemany(
                    "INSERT INTO stock (file, no, house, at, gold, class, level, bank_at, left_out, items, items_at)"
                    " VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                    ((file, c["no"], c["house"], c["at"], c["gold"], c["class"], c["level"], c["bank_at"], c["left"],
                      json.dumps(c["items"], separators=(",", ":")), c.get("items_at") or c["at"]) for c in stock))

    def keep_stock_files(self, files):
        """the saved files the learner reads now kept as such, and the stock of every other file gone
        (in a transaction of its own: for when the files changed and none was read). An empty list is
        refused: nothing is deleted (a list empty for a moment never wipes every character's stock)."""
        with self.db:
            self._stock_files(set(files))

    def _stock_files(self, files):
        known = sorted(each for each in files if each)
        if not known:
            return
        self.db.execute("DELETE FROM stock_files")
        self.db.executemany("INSERT INTO stock_files VALUES (?)", ((each,) for each in known))
        self.db.execute(f"DELETE FROM stock WHERE file NOT IN ({','.join('?' * len(known))})", known)
        # (the asks of a saved file no longer read go with it: kept under the hash of its path, as add_saved keeps them)
        handles = [hashlib.sha1(each.encode("utf-8")).hexdigest()[:12] for each in known]
        self.db.execute(f"DELETE FROM research_asked WHERE file NOT IN ({','.join('?' * len(handles))})", handles)

    def stock(self):
        """The characters' stock as kept, by file and number: [{"character", "house", "at", "gold",
        "class", "level", "bank_at", "left", "items", "items_at"}]. "character" is the number as text
        while the learner reads one saved file; with more, "<file>.<number>", the file's number its place
        among the saved files the learner reads (stock_files, sorted; where it named none yet, among the
        files with rows), so a label does not shift when a file gains or loses its rows. Never the file
        nor a name. [] before the addon wrote one, and from a store made before the stock was kept."""
        try:
            rows = self.db.execute(
                "SELECT file, no, house, at, gold, class, level, bank_at, left_out, items, items_at FROM stock ORDER BY file, no").fetchall()
            files = [row[0] for row in self.db.execute("SELECT file FROM stock_files ORDER BY file")]
        except sqlite3.OperationalError as error:
            if "no such" not in str(error):
                raise
            return []
        files = files or sorted({row[0] for row in rows})
        # (a file with rows not among them, which add_saved does not leave: after them, in its order)
        files += sorted({row[0] for row in rows} - set(files))
        found = []
        for file, no, house, at, gold, kind, level, bank_at, left, items, items_at in rows:
            try:
                lines = json.loads(items)
            except ValueError:
                lines = []
            found.append({"character": str(no) if len(files) == 1 else f"{files.index(file) + 1}.{no}", "house": house, "at": at,
                          "gold": gold, "class": kind, "level": level, "bank_at": bank_at, "left": left, "items_at": items_at or at,
                          "items": [line for line in lines if isinstance(line, dict)] if isinstance(lines, list) else []})
        return found

    def stock_mark(self):
        """what changes whenever the stock kept does (the newest writing and how many there are); None
        without a table of it"""
        try:
            return tuple(self.db.execute("SELECT MAX(at), COUNT(*), TOTAL(gold) FROM stock").fetchone())
        except sqlite3.OperationalError:
            return None

    def add_journal(self, lines):
        with self.db:
            self._keep("journal", lines, _journal_stands_for)

    def add_ledger(self, lines):
        with self.db:
            self._keep("ledger", lines, _ledger_stands_for)

    def set_names(self, names):
        """the addon's names of items ({name: item key}), each the latest given"""
        with self.db:
            self.db.executemany("INSERT OR REPLACE INTO item_name VALUES (?, ?)", names.items())

    def _keep(self, table, lines, stands_for):
        """Lines of one reading kept: each line as often as the most one reading had it (two like
        lines are two: the same stack bought twice in a second). A line that stands in for others (see
        _journal_stands_for) takes their place: as many of them go as it came anew. Those lines come
        last, so what the reading itself still has of the others is kept."""
        counts = collections.Counter(lines)
        for line in sorted(counts, key=lambda line: bool(stands_for(line))):
            had = self._count(table, line)
            now = max(had, counts[line])
            if now != had:
                self.db.execute(
                    f"INSERT INTO {table} (line, at, n) VALUES (?, ?, ?) ON CONFLICT(line) DO UPDATE SET n = excluded.n",
                    (line, int(line.split(";", 2)[1]), now),
                )
            grown = now - had
            for other in stands_for(line):
                if not grown:
                    break
                there = self._count(table, other)
                gone = min(there, grown)
                if gone:
                    if there - gone:
                        self.db.execute(f"UPDATE {table} SET n = ? WHERE line = ?", (there - gone, other))
                    else:
                        self.db.execute(f"DELETE FROM {table} WHERE line = ?", (other,))
                grown -= gone

    def _count(self, table, line):
        row = self.db.execute(f"SELECT n FROM {table} WHERE line = ?", (line,)).fetchone()
        return row[0] if row else 0

    def markets(self, house, item, from_day, to_day):
        """{day: market} of an item on a house for the days from_day to to_day (the daily lines)"""
        return dict(self.db.execute(
            "SELECT day, market FROM daily WHERE house = ? AND item = ? AND day >= ? AND day <= ?", (house, item, from_day, to_day)
        ))

    def came_back(self):
        """{"house;item;day": True/False} of what was judged for good (learn.judge_backs)"""
        return {event: bool(back) for event, back in self.db.execute("SELECT event, back FROM came_back")}

    def set_came_back(self, verdicts):
        with self.db:
            self.db.executemany("INSERT OR IGNORE INTO came_back VALUES (?, ?)", ((event, int(back)) for event, back in verdicts.items()))

    def journal(self):
        """the journal lines kept, each as often as it was there, by time (as first seen within a second)"""
        return [line for line, n in self.db.execute("SELECT line, n FROM journal ORDER BY at, rowid") for _ in range(n)]

    def ledger(self):
        return [line for line, n in self.db.execute("SELECT line, n FROM ledger ORDER BY at, rowid") for _ in range(n)]

    def names(self):
        return dict(self.db.execute("SELECT name, item FROM item_name"))

    def supply(self, house, from_day, to_day):
        """{day: the units listed over all items} for the days from_day to to_day. A day with fewer
        than half the items of the fullest is left out: it was filled in for a few items only, and its
        sum is not of the house."""
        rows = self.db.execute(
            "SELECT day, SUM(units), COUNT(*) FROM daily WHERE house = ? AND day >= ? AND day <= ? GROUP BY day", (house, from_day, to_day)
        ).fetchall()
        most = max((row[2] for row in rows), default=0)
        return {day: units for day, units, items in rows if items * 2 >= most}

    def first_day(self, house, since=None):
        """the house's first day with a daily line; since: none before that day (None: the store's reach,
        for the page only; any other reader gives today - DAILY_READ_DAYS)"""
        if since is None:
            return self.db.execute("SELECT MIN(day) FROM daily WHERE house = ?", (house,)).fetchone()[0]
        return self.db.execute("SELECT MIN(day) FROM daily WHERE house = ? AND day >= ?", (house, since)).fetchone()[0]

    def history(self, house, from_day, to_day):
        """{item: {day: market}} for the days from_day to to_day"""
        days = {}
        for item, day, market in self.db.execute(
            "SELECT item, day, market FROM daily WHERE house = ? AND day >= ? AND day <= ?", (house, from_day, to_day)
        ):
            days.setdefault(item, {})[day] = market
        return days


def names_of(db, keys):
    """{item key: name} for these keys: the addon's names (the player's language) first, of the key, of the
    piece as kept with its facts, or of its item ID (gear with a random ending), else TradeSkillMaster's of the
    item ID (mcp_server.py, stats.py)"""
    keys = sorted(set(keys))
    found = {}
    for start in range(0, len(keys), 400):
        part = keys[start:start + 400]
        marks = ",".join("?" * len(part))
        ids = sorted({key.split(":")[0] for key in part})
        id_marks = ",".join("?" * len(ids))
        tsm = {}
        for item, name in db.execute(f"SELECT item, name FROM tsm_region WHERE item IN ({id_marks}) AND name IS NOT NULL", ids):
            tsm.setdefault(item, name)
        for item, name in db.execute(f"SELECT item, name FROM tsm_realm WHERE item IN ({id_marks}) AND name IS NOT NULL", ids):
            tsm.setdefault(item, name)
        own = {}
        # (of the keys and of their item IDs: a key with an ending falls back to its item's name)
        wanted = sorted(set(part) | set(ids))
        for name, item in db.execute(f"SELECT name, item FROM item_name WHERE item IN ({','.join('?' * len(wanted))}) ORDER BY name", wanted):
            own.setdefault(item, name)
        # (the piece's name the addon kept with its facts (Facts.lua): for a key with no name of its own, before
        # its item ID's; bounded and pruned with the facts)
        pieces = {}
        try:
            pieces = dict(db.execute(f"SELECT key, name FROM item_facts WHERE key IN ({marks}) AND name IS NOT NULL", part))
        except sqlite3.OperationalError as error:
            if "no such" not in str(error):
                raise
        for key in part:
            name = own.get(key) or pieces.get(key) or own.get(key.split(":")[0]) or tsm.get(key.split(":")[0])
            if name:
                found[key] = name
    return found


def _profile_numbers(text, count):
    """so many whole numbers of a part of a day_profile line ("1,2,3"); all 0 when it is empty or does
    not read as that many (lenient: a broken part counts as empty)"""
    fields = text.split(",") if text else ()
    if len(fields) != count or not all(field.isascii() and field.isdigit() for field in fields):
        return [0] * count
    return [int(field) for field in fields]


def _hour_numbers(text):
    """the PROFILE_RATED_FIELDS numbers of an hour of a day_profile line, written with seven (not
    rated: the last two 0) or nine; all 0 when it does not read"""
    fields = text.split(",") if text else ()
    if len(fields) == PROFILE_FIELDS:
        fields = list(fields) + ["0", "0"]
    return _profile_numbers(",".join(fields), PROFILE_RATED_FIELDS)


def _profile_parts(text):
    """a day_profile line, whatever it holds, as its PROFILE_PARTS parts written as count_look writes
    them: what is missing or does not read is empty (the item's days 0)"""
    parts = text.split(";") if isinstance(text, str) else []
    parts = (parts + [""] * PROFILE_PARTS)[:PROFILE_PARTS]
    hours = [_profile_slot(_hour_numbers(part)) for part in parts[:PROFILE_HOURS]]
    return hours + [",".join(str(v) for v in _profile_numbers(parts[PROFILE_HOURS], PROFILE_DAY_FIELDS))]


def _profile_slot(numbers):
    """an hour's numbers as its part of a line: empty when it counted nothing; the seven alone while
    none is rated"""
    numbers = list(numbers)
    if len(numbers) == PROFILE_RATED_FIELDS and not numbers[7] and not numbers[8]:
        numbers = numbers[:PROFILE_FIELDS]
    return ",".join(str(v) for v in numbers) if any(numbers) else ""


def _profile_age(parts):
    """a line's sums and counts halved, its days too (AGE_DAYS), rounded down and kept consistent: no
    units or prices without lists (n), no price without priced lists, no ratio without rated ones (nor
    more rated than priced), nothing gone or posted without lists that measured it (m); an hour left
    with neither n nor m is empty"""
    for hour in range(PROFILE_HOURS):
        n, units, priced, low, measured, gone, posted, rated, ratio = (v // 2 for v in _hour_numbers(parts[hour]))
        if not n:
            units = priced = low = 0
        if not priced:
            low = 0
        rated = min(rated, priced)
        if not rated:
            ratio = 0
        if not measured:
            gone = posted = 0
        parts[hour] = _profile_slot((n, units, priced, low, measured, gone, posted, rated, ratio)) if n or measured else ""
    days, last, gone_days, last_gone = _profile_numbers(parts[PROFILE_HOURS], PROFILE_DAY_FIELDS)
    parts[PROFILE_HOURS] = f"{days // 2},{last},{gone_days // 2},{last_gone}"


def _profile_row(row):
    """(seen, slots) of a line kept as [seen, parts], to be written"""
    return row[0], ";".join(row[1])


LIFE_TABLES = ("life", "life_at", "life_day", "flip", "life_found")


def _life_columns(db, run=False):
    """{table: [column names]} of those of LIFE_TABLES there are (run: SCHEMA made first, and the
    connection closed after)"""
    try:
        if run:
            db.executescript(SCHEMA)
        found = {}
        for table in LIFE_TABLES:
            columns = [row[1] for row in db.execute(f"PRAGMA table_info({table})")]
            if columns:
                found[table] = columns
        return found
    finally:
        if run:
            db.close()


def _ceiling_days(days):
    """the days the single lists are never kept past (config.json's hourly_days), one at least: a cut inside
    today's day or the running block would take today's lists for late ones (Store._cut) and freeze its line"""
    return max(1, days)


def _no_table(error):
    """whether sqlite's error says a table is not there (a store made before it)"""
    return "no such table" in str(error)


def _profile_hour(slot):
    """one hour of a day_profile line ("n,units,priced,low,m,gone,posted[,rated,ratio]" or empty) as
    means; one that does not read is empty"""
    n, units, priced, low, measured, gone, posted, rated, ratio = _hour_numbers(slot)
    return {
        "looks": n,
        "listed": units / n if n else None,
        "priced": priced,
        "price": low / priced if priced else None,
        "rated": rated,
        "ratio": ratio / rated / 1000 if rated else None,
        "measured": measured,
        "gone": gone / measured if measured else None,
        "posted": posted / measured if measured else None,
    }


def _journal_stands_for(line):
    """the lines a journal line takes the place of: a taking down (c) the gone one (g, x) it was
    written as before (Journal.lua rewrites it so)"""
    kind, _, rest = line.partition(";")
    return ("g;" + rest, "x;" + rest) if kind == "c" else ()


def _ledger_stands_for(line):
    """a purchase named since takes the place of the one kept by its ID ("#" and the ID), in the same
    form (the kind alone, or with "@" and its house: learn.parse_entry)"""
    head, at, item, rest = line.split(";", 3)
    units, money, name = rest.split(";", 2)
    kind = head.split("@", 1)[0]
    return (f"{head};{at};{item};{units};{money};#{item}",) if kind == "b" and not name.startswith("#") else ()
