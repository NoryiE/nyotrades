"""NyoTrades' companion: the program that works for the addon outside the game, in a window of its
own. While the window is open it looks for new auctions every so often (what fetch.py does once, see
there); closing the window ends it, and nothing of it runs on.

    python companion.py          look now, then every "every_minutes" of config.json (20 when not given)

What it does is said in the window, a line a look; what fetch.py prints goes to data/fetch.log.
After every look it writes Companion.lua beside Data.lua, for the addon to tell at its next loading
when the program last worked and when it means to again:
    NyoTradesCompanion = {at = <time of the last look>, next = <time of the next>, every = <seconds>,
        rules = {<name> = <value>}, learned = {...}, advice = {...}, event = {...}, read = {...}}
at, next, every: the looks for auctions only (a glance, below, leaves them as the last look wrote them:
the auction data is no fresher for it).
rules: other values for the addon's rules (its Rules.lua has their names and bounds), as rules.json
beside this file names them, {"sell_over": 7}; without that file none.
learned: what came of the addon's advice (its journal, as the store keeps it) and the values its outcomes
suggest, shown only and never used (learn.py): {at, lines, decided, settled, uncertain, open, sold, out,
cancelled, rules = {<name> = {value, n, hit, why}}, tips = {<sort> = {n, over, followed, settled, hit}},
tip_items = {["<sort>:<item>"] = {n, over, followed, settled, hit}}}. Worked out at start and after a look when the
addon's saved settings changed (the game writes them at logout and /reload).
Paused (on its page), no look is promised: next = at, as the addon reads a beat that names no next.
advice: the one advice an AI left through mcp_server.py (data/advice.json), plain text, {at, title, text},
or the market forecast of the companion's own AI (ai.py), {at, title, text, kind = "forecast"}: the latest
of them; not there without one. Its page shows it too, with a button that clears it.
event: the one event advice an AI left through mcp_server.py (data/event.json), apart from the advice,
{at, day, title, text}; day: the event's day, the time of its 00:00 UTC (left out when the file names
none that could be). Not there without one; on its page too, with a button that clears it.
items: an AI's recommendations on single items (data/item_ai.json: read_item_advice), those up to
ITEM_BEAT_DAYS old, the newest ITEM_BEAT_MOST: {["<item ID>@<house>"] = {at, stance, addon, short}};
not there without one. The game shows the short form in the item's side panel.
read: when the program last read the addon's saved settings and kept them, {at = <time of that reading>,
saved = <the time the game wrote the file then read, whole seconds rounded down; of several accounts'
files the newest>, lines = <journal lines that reading added>, stamps = {<stamp>, ...}}; not there before
one. stamps: of every saved settings file taken in whole since the program began, the NyoTradesDB.stamp
of its last reading kept whole (by the file's path; a file whose last such reading had none gives none),
written as whole numbers: the addon finds its own last stamp there once its last writing was taken in.
hours: the hours of the day the day profile (hours.py) names, for the houses of config.json and the
player's items; not there before the first look worked it out, nor without a house:
    {at = <when worked out>, clock = "local", utc_offset = <seconds east of UTC of this computer's clock then>,
     need = {days, weekday, weekend, gone_weekday, gone_weekend} (hours.LEAST_DAYS, ITEM_DAYS, GONE_DAYS),
     houses = {["Normal-Alliance"] = {id, days, measured_days (Store.profile_seen), chosen (the player's
         items looked at there), found (of the items carried, those that name hours),
         all = {rough = true, weekday = {days, gone_days[, sell, posted, unknown]}, weekend = {...}}
             (the house as a whole, a rough shape: hours.house_hours; not there while it names nothing,
             nor before a look worked it out),
         curve = {weekday = "s0,…,s23", weekend = "…", days = {weekday = n, weekend = n}} (hours.day_curve:
             the house's share of a day's units gone per hour 0-23 of this clock, in thousandths summing
             to 1000, for weighing a listing's window; a kind of day too thin left out, the whole curve
             while both are, and before a look worked it out). Known limits: gone counts sales, cancels
             and run-outs alike; hours without enough lists (the night, often) are filled from neighbours.
         items = {[<item ID>] = {weekday = <kind>, weekend = <kind>}}}}}
    <kind>: days, gone_days, looks, gone (what it stands on, hours.basis), and where named sell, buy,
    unknown: {{first hour, last hour}, ...} (at most hours.MOST_SPANS of sell, buy, posted), over
    midnight as {23, 1}; {} where no hour stands out, or the hours that do are too scattered; left out
    where too thin to say. An item with neither sell nor buy is there for its progress only
    (hours.item_finding: close to need). Items: player_items, HOURS_ITEMS at most; over HOURS_BYTES the
    ones traded longest ago are left out.
    The hours are those of this computer's clock (local time, as the day profile counted them), not
    converted: the addon, on the same computer, reads the same clock with date(). Lists counted before a
    change of summer time sit an hour off after it while they weigh in the profile.
    Worked out at a look; a glance whose reading changed the player's items works out the new ones only.
fine: the fine history of the player's and the jump log's items, for the side's curve (_fine_table has the shape:
    per house its hours, its blocks' bounds and per item "H|B", fine_text); worked out after a look, right after
    the jump log's figures (fine_found); not there before the first look worked it out.

Between looks it watches (every WATCH_SECONDS, the files' size and time only; which files there are,
every FIND_EVERY watches) the addon's saved settings, data/advice.json and data/event.json. Saved
settings the game wrote (logout, /reload) are read once they stayed as they are SETTLE_SECONDS, as a
look reads them and nothing fetched (one held or not kept just then: again, AGAIN_MOST times at most,
then at the next look); the advice or event advice set or cleared is passed on. Either is a "glance": Companion.lua written anew at
once, with the look's at, next and every, and a line in the window. config.json "watch": false: no
watching (all waits for the next look).

Its page (page.py) shows in the browser what it is doing, and has buttons to look now, to pause and to
end it: http://127.0.0.1:<"port" of config.json, 8765 when not given>/, opened at start unless
config.json has "open_page": false. Its statistics of the market (stats.py) are worked out at start and
after every look (market_stats), never by the page's thread.

It looks for new versions of itself and the addons (update.py) at start and once a day, and installs one
when the player says so on the page: between two looks, by this loop. It then ends with update.RESTART and
its launcher ("NyoTrades Companion.cmd") starts it anew; started by hand, it asks to be started again.
"""

import _thread
import calendar
import contextlib
import datetime
import hashlib
import io
import ipaddress
import json
import math
import os
import re
import shutil
import signal
import sys
import tempfile
import time
import traceback
import unicodedata
import urllib.parse
import webbrowser
from pathlib import Path

import access
import ai
import fetch
import game
import hours
import jumps
import learn
import forever
import markets
import page
import stats
import threading
import store as store_module
import update
from store import Store

# the game this process serves (game.py)
THE_GAME = game.CURRENT
INSTANCE = fetch.HERE / "data" / "companion.lock"
# (Forever's: beside its Data.lua, fetch.FOREVER_ADDON, the program's own folder when it runs in Forever's)
BEAT_LUA = fetch.FOREVER_ADDON / "Companion.lua"
RULES = fetch.HERE / "rules.json"
# the advice an AI left (mcp_server.py's set_advice): {"at", "title", "text"}; characters at most of each
ADVICE = fetch.HERE / "data" / "advice.json"
ADVICE_MOST, ADVICE_TITLE_MOST = 2000, 80
# and bytes in UTF-8 at most (the addon shows that many in full: Advisor.lua's AI_MOST, AI_TITLE_MOST)
ADVICE_BYTES, ADVICE_TITLE_BYTES = 4000, 320
# the latest time an advice may name (later: undated); combining marks kept in a row at most
ADVICE_LATEST, COMBINING_MOST = 4_000_000_000, 2
# who wrote an advice, where it was not an AI through mcp_server.py (Companion.lua's advice.kind; the
# addon heads it by it): the market forecast of the companion's own AI (ai.py)
ADVICE_KINDS = ("forecast",)
# the event advice an AI left (mcp_server.py's set_event_advice), apart from the advice: {"at", "day",
# "title", "text"}, day the event's day as the time of its 00:00 UTC; the advice's bounds
EVENT = fetch.HERE / "data" / "event.json"
DAY_SECONDS = 86400
# An AI's recommendation on one item at one house (ai.py's item job, mcp_server.py's set_item_advice):
# {"items": {"<item ID>@<house>": {"id", "house", "at", "text" (the app's), "short" (the game's), "stance",
# "differs", "addon": {"verdict", "craft"} (the addon's verdict as the AI was given it; null: none),
# "model", "data_at"}}}. At most ITEM_AI_MOST, none older than ITEM_AI_DAYS; written whole, then put in
# place. A file that does not read counts as none, and is written over only by the next one saved.
ITEM_AI = fetch.HERE / "data" / "item_ai.json"
ITEM_AI_MOST, ITEM_AI_DAYS = 100, 30
# the short form for the game: characters and UTF-8 bytes at most, one line (Advisor.lua's ITEM_SHORT_MOST)
ITEM_SHORT_MOST, ITEM_SHORT_BYTES = 300, 600
# the reason a stance differs: characters and bytes at most
ITEM_DIFFERS_MOST, ITEM_DIFFERS_BYTES = 300, 600
# A price or percent figure, which the short form may not hold (the panel shows the prices), after a
# number: %, percent or Prozent; the game's short coins g, s, c as a word of their own ("1g 38s", "5 c");
# a coin's name (gold, silver, copper, Silber, Kupfer, any case) only where it ends the thought: the end of
# the text, a punctuation mark, a digit, or "each", "apiece", "per", "a piece", "je", "pro", "das Stück"
# after it. Followed by another word it is an item's name ("3 copper bars", "240 Kupfererz") and passes.
PRICE_FIGURE = re.compile(
    r"\d[\d.,]*\s*(?:%|(?:percent|prozent)\b|[gsc](?![^\W_])|(?:gold|silver|copper|silber|kupfer)"
    r"(?=\s*(?:$|[^\w\s]|\d|(?:each|apiece|per|a\s+piece|je|pro|das\s+stück)\b)))",
    re.IGNORECASE)
# what Companion.lua carries of them: none older than so many days, so many at most (the newest)
ITEM_BEAT_DAYS, ITEM_BEAT_MOST = 14, 40
# The one rule by which a stance of an AI's recommendation is held against the addon's verdict (the item
# brief says it too; the game's block, Advisor.lua's STANCE_OF, mirrors VERDICT_STANCE): the stances; the
# stance each verdict word advises (fair and lone advise nothing); the stance a craft verdict advises
# (pays: craft; the rest advise nothing, but speak against crafting: CRAFT_AGAINST); a stance taken as
# another (wait is holding: not acting now)
STANCES = ("sell", "hold", "buy", "craft", "wait")
VERDICT_STANCE = {"sell": "sell", "jump": "sell", "buy": "buy", "hold": "hold"}
CRAFT_STANCE = {"pays": "craft"}
CRAFT_AGAINST = ("unsold", "sell_mats", "loses")
STANCE_LIKE = {"wait": "hold"}


def stance_differs(stance, verdict, craft=None):
    """whether `stance` differs from the addon's verdict (its word, and the craft verdict of a product of
    the character's recipes): only where the addon advises something. True: a reason must be given."""
    if stance == "craft" and craft in CRAFT_AGAINST:
        return True
    advised = {VERDICT_STANCE.get(verdict), CRAFT_STANCE.get(craft)} - {None}
    if not advised:
        return False
    return STANCE_LIKE.get(stance, stance) not in advised
# a file held by a reader: tried so often, so many seconds apart
HELD_TRIES, HELD_PAUSE = 20, 0.05
EVERY_MINUTES = 20
PORT = 8765
# seconds a look may take: the beat written before one leaves the addon that much room
LOOKING = 10 * 60
# names Lua keeps for itself, no rule's name (learn.py's, which names the fields of "learned" by them too)
LUA_WORDS = learn.LUA_WORDS
# seconds: a look that took longer than the time between two is followed by the next after this
BREATH = 10
# seconds between two glances at the files watched between looks (their size and time only)
WATCH_SECONDS = 3
# seconds saved settings that changed must stay as they are before they are read (the game may still write)
SETTLE_SECONDS = 2
# watches after which the saved settings files are found anew (an account or realm new meanwhile)
FIND_EVERY = 10
# glances in a row that try again saved settings held or not kept; then they wait for the next look
AGAIN_MOST = 5
# the name of a Companion.lua being written (tempfile's: eight letters, digits or _ between)
LEFTOVER = re.compile(r"Companion\.[a-z0-9_]{8}\.tmp")
# what fetch.py prints when all is well; any other line of a look that failed says why (the day
# profile's, the lives' and the blocks' lines are never why: their failure fails no look, fetch.count_profile,
# fetch.follow_lives, fetch.fill_blocks, Store.roll_block; the lists cut: fetch.said_cut)
USUAL = re.compile(r"nothing new|auctions, |^Data\.lua|earlier days|Forever AH knows|offers judged|^TSM |^Day profile |^Lives |^Prune failed"
                   r"|^Blocks? |^Lists "
                   # (Retail's: the count of auctions left out, its Data.lua's lines, a house's realms not known yet;
                   # a flow not counted is a partial failure, as fetch.fetch_retail says)
                   r"|auctions left out \(not plain\)$|^Retail Data\.lua: (?:Realm-\d+, \d+ items|no house has data yet|no NyoTrades folder)"
                   r"|^Realm-\d+: its realms not known yet|^No auction house is switched on\.|^Forever's NyoTrades folder is not there"
                   r"|^Retail item names not (?:read|kept)")

# the window's words
TEXTS = {
    "title": "NyoTrades Companion",
    "about": "Collects auction data for the NyoTrades addon while this window is open.\nClosing the window ends the program. Details: fetcher\\data\\fetch.log",
    "twice": "The companion is running already, in another window.",
    "enter": "Press Enter to close.",
    "looking": "Looking for new auctions...",
    "new": "New auction data read (%d lists). Data.lua written.",
    "nothing": "Nothing new.",
    "failed": "Failed: %s",
    "partly": "New auction data read (%d lists), but not all: %s",
    "busy": "Another run is under way (the scheduled task?). Skipped.",
    "setup": "The first setup is not finished. The page shows what is missing.",
    "no write": "Der Spielordner lässt sich nicht beschreiben, darum kann der Begleiter hier nicht starten.\n"
                "Bitte prüfen, ob der Ordner NyoTrades\\fetcher schreibgeschützt ist, dann neu starten.\n"
                "The game folder cannot be written, so the companion cannot start here.\n"
                "Please check whether the folder NyoTrades\\fetcher is write-protected, then start again.",
    "next": "Next look at %s",
    "paused": "Paused (on the page).",
    "page": "Page: %s",
    "no page": "No page: ports %d to %d are all taken. The program goes on without it.",
    "bye": "Ended.",
    "tsm read": "read %s",
    "tsm failed": "failed: %s",
    "tsm": "TradeSkillMaster data: %s",
    "learned": "Journal: %d lines, %d decisions, %d settled, %d uncertain, %d open.",
    "learn failed": "What came of the advice could not be worked out: %s",
    "read": "Game data read: %d new lines.",
    "advice set": "Advice from your AI passed on to the game (shown after a /reload).",
    "advice gone": "Advice from your AI cleared (gone from the game after a /reload).",
    "event set": "Event advice from your AI passed on to the game (shown after a /reload).",
    "event gone": "Event advice from your AI cleared (gone from the game after a /reload).",
    "items set": "AI item recommendations passed on to the game (shown after a /reload).",
    "watch failed": "Watching the game's files failed: %s",
    "hours failed": "The hours of the day could not be worked out: %s",
    "curve failed": "The house's day curve could not be worked out: %s",
    "stats failed": "The statistics for the page could not be worked out: %s",
    "flips failed": "The jump log's figures for the game could not be worked out: %s",
    "fine failed": "The hourly figures for the game could not be worked out: %s",
    "update restart": "Update installed. The companion starts anew...",
    "update installed": "Update installed. It is used from the next start on.",
    "update again": "The program's files were changed. Please start the companion again.",
    "update undone": "An update was broken off. The version before is in place again.",
    "update moved": "Der Spielordner wurde verschoben, während ein Update erst halb fertig war.\n"
                    "Bitte das Paket von Hand neu entpacken, dann in NyoTrades\\fetcher die Datei data\\update\\journal.json löschen.\n"
                    "The game folder was moved while an update was only half done.\n"
                    "Please unpack the package by hand again, then delete the file data\\update\\journal.json in NyoTrades\\fetcher.",
    "update stuck": "An update was broken off, and some files are held by another program.\nClose the game, then start the companion again: it puts them back.",
}
# seconds an update leaves the open page to see that the program starts anew, and seconds the program started
# anew waits for the port it had
SEEN_SECONDS, BACK_SECONDS = 5, 15
# what a second start ends with, and one in a folder that cannot be written (what is wrong is said: the launcher
# then asks nothing about an update)
TWICE = 3
# what reads the addon's saved settings and works out what came of the advice (made at the first use)
LEARNER = None
# the player's items whose hours of the day Companion.lua carries at most (day_hours): the last traded
# first. 120: an item with spans to sell and to buy on both kinds of day and hours not seen takes some
# 300 bytes (sides at most hours.MOST_SPANS runs each), some 36 KB so; and bytes the field may take at
# most: over them, the items traded longest ago are left out (hours not seen, unbounded, could make more)
HOURS_ITEMS = 120
HOURS_BYTES = 48_000
# the day profile's findings as day_hours worked them out last ({"houses", "chosen", "found", "items",
# "lua", "page"}), kept for the glances; None before (or without a house)
HOURS = None
# the jump log's figures for the game (flips_found): items of a house at most, and bytes a house's items may
# take at most (an item takes some 60; each house its own bounds): over them the candidates are kept first (by their flip potential), then the
# player's own items, then those that jumped most in 90 days, then the newest last jump
FLIPS_ITEMS = 300
FLIPS_BYTES = 40_000
# what flips_found worked out last ({"lua", "picks": _flip_picks'}), None before (or without a house)
FLIPS = None
# the fine history for the game (fine_found): items of a house at most (those with a text), and bytes a house's
# items may take at most (an item of 24 hours and 28 blocks some 600 to 1000: its entries four figures each),
# each house its own bounds; flip candidates taken at most; the keys taken (an item ID, or one with its ending)
FINE_ITEMS = 150
FINE_BYTES = 150_000
FINE_CANDIDATES = 30
FINE_RUNNING = 30
FINE_KEY = re.compile(r"\d{1,10}(?::\d{1,10}){0,12}", re.ASCII)
# what fine_found worked out last ({"lua"}), None before (or without a house)
FINE = None
# the folder of the AI's settings, key and runs (ai.py; the tests give their own)
AI_FOLDER = fetch.HERE / "data"
# the window's last line that does not stay (show), None once one stays
PASSING = None


def every_seconds(path=fetch.CONFIG):
    """the time between two looks, by config.json ("every_minutes"; five at least, a day at most)"""
    try:
        minutes = markets.read_config(path).get("every_minutes", EVERY_MINUTES)
    except (OSError, ValueError, AttributeError):
        minutes = EVERY_MINUTES
    if not isinstance(minutes, (int, float)) or isinstance(minutes, bool) or not math.isfinite(minutes):
        minutes = EVERY_MINUTES
    return int(min(max(5, minutes), 1440) * 60)


def page_port(path=fetch.CONFIG):
    """the port of the page, by config.json ("port": a whole number from 1024 to 65535, else 8765)"""
    try:
        port = markets.read_config(path).get("port", PORT)
    except (OSError, ValueError, AttributeError):
        port = PORT
    if not isinstance(port, int) or isinstance(port, bool) or not 1024 <= port <= 65535:
        port = PORT
    return port


def opens_page(path=fetch.CONFIG):
    """whether the page is opened in the browser at start (config.json: "open_page": false, not)"""
    try:
        return markets.read_config(path).get("open_page", True) is not False
    except (OSError, ValueError, AttributeError):
        return True


def watches(path=fetch.CONFIG):
    """whether the program watches the game's files between looks (config.json: "watch": false, not)"""
    try:
        return markets.read_config(path).get("watch", True) is not False
    except (OSError, ValueError, AttributeError):
        return True


def look(run=fetch.fetch):
    """One look for new auctions. Returns (kind, lists, why, printed): kind "new", "nothing", "busy",
    "partly", "failed" or "setup" (the first setup is not finished: nothing was looked for); lists: how many lists
    were new; why: the line that says what went wrong; printed: all that was printed, for the log."""
    out = io.StringIO()
    try:
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(out):
            code = run()
    except fetch.NotSetUp as stop:  # (the first setup is not finished: no failure, the page asks for it)
        return "setup", 0, "", out.getvalue() + f"{stop.code}\n"
    except SystemExit as stop:  # (config.json or credentials.json is not as it should be)
        code = 1
        out.write(f"{stop.code}\n")
    except Exception:
        code = 1
        out.write(traceback.format_exc())
    printed = out.getvalue()
    lines = [line for line in printed.splitlines() if line.strip()]
    lists = sum(1 for line in lines if "auctions, " in line and "already read" not in line)
    if not code:
        return ("new" if lists else "nothing"), lists, "", printed
    if any("Another run is under way" in line for line in lines):
        return "busy", lists, "", printed
    odd = [line.strip() for line in lines if not USUAL.search(line)]
    # (of an error with its trace the last line names it)
    why = (odd[-1] if "Traceback" in printed else odd[0]) if odd else "?"
    return ("partly" if lists else "failed"), lists, why, printed


def said(result, words):
    kind, lists, why, _ = result
    if kind == "new":
        return words["new"] % lists
    if kind == "partly":
        return words["partly"] % (lists, why)
    if kind == "failed":
        return words["failed"] % why
    return words[kind]


def said_args(result, hide=lambda text: text):
    """what the sentence of a look (said) is made of, for the page to say it in its language: [lists]
    of "new", [lists, why] of "partly", [why] of "failed", none else (hide: what leaves the folders out
    of why)"""
    kind, lists, why, _ = result
    return {"new": [lists], "partly": [lists, hide(why)], "failed": [hide(why)]}.get(kind, [])


def tsm_said(printed, words):
    """the window's one line of what a look did with TradeSkillMaster's files: only when one was read
    anew or failed (fetch.read_tsm's lines), else None"""
    read = re.findall(r"^TSM (.+?): \d+ items read", printed, re.M)
    failed = [f"{name}: {why}" for name, why in re.findall(r"^TSM (.+?) failed: (.*)$", printed, re.M)]
    parts = ([words["tsm read"] % ", ".join(read)] if read else []) + ([words["tsm failed"] % "; ".join(failed)] if failed else [])
    return words["tsm"] % "; ".join(parts) if parts else None


def next_look(started, every, now):
    """when to look again: `every` after the last look began; that time gone by, shortly"""
    return max(started + every, now + BREATH)


def read_rules(path=RULES):
    """the values rules.json gives the addon's rules, {name: number}; none when there is no such file
    or it does not read. Names are letters and underscores (no word Lua keeps for itself); the addon
    keeps the values in bounds."""
    try:
        given = json.loads(path.read_text(encoding="utf-8-sig"))  # (Notepad may begin it with a BOM)
    except (OSError, ValueError):
        return {}
    if not isinstance(given, dict):
        return {}
    return {
        name: value for name, value in given.items()
        if re.fullmatch(r"[a-z_]+", name) and name not in LUA_WORDS
        and isinstance(value, (int, float)) and not isinstance(value, bool)
        and abs(value) < 1e9 and math.isfinite(value)
    }


def plain_text(text, most, lines=True, most_bytes=None):
    """An AI's words as plain text: no control character (but line breaks, where `lines`; a tab is a
    space), at most COMBINING_MOST combining marks in a row, no more than two line breaks in a row, no
    space at either end. ValueError when nothing is left, it is longer than `most` characters or
    `most_bytes` bytes in UTF-8, or it is no text that can be written (a lone surrogate)."""
    if not isinstance(text, str):
        raise ValueError("not a text")
    text = text.replace("\r\n", "\n").replace("\r", "\n").replace("\u2028", "\n").replace("\u2029", "\n").replace("\t", " ")
    if not lines:
        text = text.replace("\n", " ")
    # (Unicode's control, format, surrogate, private and unassigned characters: none shows as a letter;
    # a pile of combining marks overflows a line of the game's)
    kept, marks = [], 0
    for c in text:
        kind = unicodedata.category(c)
        if c != "\n" and kind.startswith("C"):
            continue
        marks = marks + 1 if kind.startswith("M") else 0
        if marks <= COMBINING_MOST:
            kept.append(c)
    text = re.sub(r"\n{3,}", "\n\n", re.sub(r"[ ]+\n", "\n", "".join(kept))).strip()
    if not text:
        raise ValueError("empty")
    if len(text) > most:
        raise ValueError(f"{len(text)} characters, at most {most}")
    size = len(text.encode("utf-8"))
    if most_bytes is not None and size > most_bytes:
        raise ValueError(f"{size} bytes in UTF-8, at most {most_bytes} (letters such as ä or € take two or three)")
    return text


def _patiently(do):
    """do() again a few times while Windows says the file is held (another reader has it open just now)"""
    for attempt in range(HELD_TRIES):
        try:
            return do()
        except PermissionError:
            if attempt == HELD_TRIES - 1:
                raise
            time.sleep(HELD_PAUSE)


def read_advice(path=ADVICE):
    """the advice an AI left, {"at": time or None (undated), "title": text or "", "text": text}; None
    when there is none or the file is not as it should be (it is checked again as it is read: anyone
    could have written it). The file is open only while its bytes are read."""
    try:
        return _advice_of(json.loads(path.read_bytes().decode("utf-8-sig")))
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        return None


def _advice_of(given):
    """an advice's file as read_advice gives it; KeyError, TypeError, ValueError or AttributeError when
    it is not as it should be"""
    at = given.get("at")
    # (a time no clock can show is no time: undated)
    if not isinstance(at, int) or isinstance(at, bool) or not 0 < at <= ADVICE_LATEST:
        at = None
    title = plain_text(given["title"], ADVICE_TITLE_MOST, False, ADVICE_TITLE_BYTES) if given.get("title") else ""
    advice = {"at": at, "title": title, "text": plain_text(given["text"], ADVICE_MOST, True, ADVICE_BYTES)}
    # (who wrote it, where it is not an AI through mcp_server.py: one of ADVICE_KINDS, any other word none)
    if given.get("kind") in ADVICE_KINDS:
        advice["kind"] = given["kind"]
    return advice


def is_day(day):
    """whether `day` can be an event's day: a time no later than ADVICE_LATEST at 00:00 UTC"""
    return isinstance(day, int) and not isinstance(day, bool) and 0 < day <= ADVICE_LATEST and day % DAY_SECONDS == 0


def read_event(path=EVENT):
    """the event advice an AI left, as read_advice's with "day": its day (the time of its 00:00 UTC) or
    None when the file names none that could be; None when there is none or it is not as it should be"""
    try:
        given = json.loads(path.read_bytes().decode("utf-8-sig"))
        event = _advice_of(given)
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        return None
    # (an event advice has no kind: only the advice can be the companion's forecast)
    event.pop("kind", None)
    day = given.get("day")
    event["day"] = day if is_day(day) else None
    # (the calendar's event it was written for, by the calendar's plan step: its id, where it is one)
    if _is_event_id(given.get("event_id")):
        event["event_id"] = given["event_id"]
    return event


def _is_event_id(value):
    """whether a value is a calendar event's id (12 hex digits)"""
    return isinstance(value, str) and re.fullmatch(r"[0-9a-f]{12}", value) is not None


def _keep(record, path, prefix):
    """a record written as JSON to a file of its own beside `path`, then put in its place (patiently
    while a reader holds it)"""
    path.parent.mkdir(parents=True, exist_ok=True)
    # (a name of its own: two servers writing at once do not write into one file)
    handle, temporary = tempfile.mkstemp(dir=path.parent, prefix=prefix, suffix=".tmp")
    try:
        with os.fdopen(handle, "w", encoding="utf-8") as file:
            file.write(json.dumps(record, ensure_ascii=False))
        _patiently(lambda: os.replace(temporary, path))
    finally:
        with contextlib.suppress(OSError):
            os.unlink(temporary)


def save_advice(text, title="", at=None, path=ADVICE, kind=None):
    """The advice kept (in place of any before; written to a file of its own beside it, then put in its
    place, patiently while a reader holds it). kind: who wrote it, one of ADVICE_KINDS ("forecast": the
    companion's own AI, ai.py); None: an AI through mcp_server.py. Returns what was kept; ValueError when
    the text or title is empty or too long, or the kind none of those."""
    if kind is not None and kind not in ADVICE_KINDS:
        raise ValueError("no such kind")
    advice = {
        "at": int(time.time() if at is None else at),
        "title": plain_text(title, ADVICE_TITLE_MOST, False, ADVICE_TITLE_BYTES) if title and title.strip() else "",
        "text": plain_text(text, ADVICE_MOST, True, ADVICE_BYTES),
    }
    if kind is not None:
        advice["kind"] = kind
    _keep(advice, path, "advice.")
    return advice


def save_event(text, day, title="", at=None, path=EVENT, event_id=None):
    """The event advice kept, as save_advice keeps the advice, with its day (the time of its 00:00 UTC);
    event_id: the calendar's event it was written for (the calendar's plan step), else none. Returns what
    was kept; ValueError when the text or title is empty or too long, the day no day or the id none."""
    if not is_day(day):
        raise ValueError("no day")
    if event_id is not None and not _is_event_id(event_id):
        raise ValueError("no event id")
    event = {
        "at": int(time.time() if at is None else at),
        "day": day,
        "title": plain_text(title, ADVICE_TITLE_MOST, False, ADVICE_TITLE_BYTES) if title and title.strip() else "",
        "text": plain_text(text, ADVICE_MOST, True, ADVICE_BYTES),
    }
    if event_id is not None:
        event["event_id"] = event_id
    _keep(event, path, "event.")
    return event


def item_key(key, house):
    return f"{key}@{house}"


def _item_record(given):
    """one kept recommendation checked again as it is read (anyone could have written the file); None
    when it is not as it should be"""
    try:
        key, house, at = given["id"], given["house"], given["at"]
        if not (isinstance(key, str) and re.fullmatch(r"\d{1,10}", key, re.ASCII) and isinstance(house, str)
                and re.fullmatch(r"[A-Za-z][A-Za-z -]{0,39}", house) and isinstance(at, int) and not isinstance(at, bool) and 0 < at <= ADVICE_LATEST):
            return None
        if given.get("stance") not in STANCES:
            return None
        addon = given.get("addon") if isinstance(given.get("addon"), dict) else {}
        data_at = given.get("data_at")
        return {"id": key, "house": house, "at": at, "text": plain_text(given["text"], ADVICE_MOST, True, ADVICE_BYTES),
                "short": plain_text(given["short"], ITEM_SHORT_MOST, False, ITEM_SHORT_BYTES), "stance": given["stance"],
                "differs": plain_text(given["differs"], ITEM_DIFFERS_MOST, False, ITEM_DIFFERS_BYTES) if given.get("differs") else "",
                "addon": {"verdict": addon.get("verdict") if isinstance(addon.get("verdict"), str) and addon.get("verdict") in VERDICT_WORDS else None,
                          "craft": addon.get("craft") if addon.get("craft") in CRAFT_WORDS else None},
                "model": given["model"][:100] if isinstance(given.get("model"), str) else None,
                "data_at": data_at if isinstance(data_at, int) and not isinstance(data_at, bool) and data_at > 0 else None}
    except (KeyError, TypeError, ValueError, AttributeError):
        return None


# the addon's verdict words and craft verdicts a record may carry (learn.py's VERDICTS, CRAFTS)
VERDICT_WORDS, CRAFT_WORDS = learn.VERDICTS, learn.CRAFTS


class ItemsHeld(OSError):
    """the recommendations' file is there but cannot be read just now (held), or its lock is not to be
    had: nothing is written"""


# seconds after which another's lock of the recommendations' file is taken over; tries to take it, so
# many seconds apart (some 5 seconds in all)
ITEM_LOCK_STALE, ITEM_LOCK_TRIES, ITEM_LOCK_PAUSE = 10, 100, 0.05


@contextlib.contextmanager
def _locked(path):
    """A kept file (the item recommendations, the calendar) held for one read-change-write, against other
    threads and processes (the MCP server can be one of its own): a lock file beside it made with exclusive
    create (fetch.take_lock: it names the process; one of a process gone, or older than ITEM_LOCK_STALE
    seconds, is taken over), tried ITEM_LOCK_TRIES times, removed in any case at the end. ItemsHeld when
    it is not to be had."""
    lock = path.with_name(path.name + ".lock")
    for _ in range(ITEM_LOCK_TRIES):
        if fetch.take_lock(lock, ITEM_LOCK_STALE):
            break
        time.sleep(ITEM_LOCK_PAUSE)
    else:
        raise ItemsHeld(f"{path.name} is held by another writer")
    try:
        yield
    finally:
        with contextlib.suppress(OSError):
            lock.unlink()


# (the item recommendations' name for it, as before)
_items_locked = _locked


def _load_json(path):
    """a kept file's JSON as it stands (None when there is none, or it is no JSON: broken); ItemsHeld
    when it is there and cannot be read after HELD_TRIES tries"""
    for attempt in range(HELD_TRIES):
        try:
            raw = path.read_bytes()
            break
        except FileNotFoundError:
            return None
        except OSError:
            if attempt == HELD_TRIES - 1:
                raise ItemsHeld(f"{path.name} cannot be read just now") from None
            time.sleep(HELD_PAUSE)
    try:
        return json.loads(raw.decode("utf-8-sig"))
    except (ValueError, UnicodeDecodeError, RecursionError):
        return None


def _load_items(path):
    """the file's records as they stand ({} when there is none, or it is no such file: broken); ItemsHeld
    when it is there and cannot be read after HELD_TRIES tries"""
    found = _load_json(path)
    items = found.get("items") if isinstance(found, dict) else None
    return items if isinstance(items, dict) else {}


def _young(record, now, days, clock=None):
    """written within `days` days of `now`, and not more than a day ahead of `clock` (None: of `now`): a
    time ahead counts as none"""
    return now - days * DAY_SECONDS <= record["at"] <= (now if clock is None else clock) + DAY_SECONDS


def _records(items, now, clock=None):
    """the file's records that read, within ITEM_AI_DAYS of `now` and not more than a day ahead of `clock`
    (None: of `now`; a save gives the clock, its `now` being its own record's time: one dated ahead of the
    clock, as by a clock once set ahead, is never written back)"""
    kept = {}
    for value in items.values():
        record = _item_record(value) if isinstance(value, dict) else None
        if record and _young(record, now, ITEM_AI_DAYS, clock):
            kept[item_key(record["id"], record["house"])] = record
    return kept


def read_item_advice(path=None, now=None):
    """the kept recommendations, {"<id>@<house>": record} (as _item_record has them), none older than
    ITEM_AI_DAYS nor more than a day ahead; {} when there is no file, it does not read or it is held just
    now (shown only: nothing is written from this). path None: ITEM_AI (as it is then)"""
    path = path or ITEM_AI
    now = time.time() if now is None else now
    try:
        return _records(_load_items(path), now)
    except ItemsHeld:
        return {}


def _bounded(items):
    """the newest ITEM_AI_MOST of them"""
    newest = sorted(items.items(), key=lambda pair: (-pair[1]["at"], pair[0]))[:ITEM_AI_MOST]
    return dict(newest)


def save_item_advice(key, house, text, short, stance, differs="", addon=None, model=None, data_at=None, at=None, path=None):
    """One recommendation kept by item and house (in place of the one before of that item and house),
    with the others still young enough, ITEM_AI_MOST at most; written to a file of its own beside it, then
    put in its place, the whole under _items_locked. A file there that does not read is written over (it
    counted as none); one that is held is not (ItemsHeld, an OSError: nothing written). Returns what was
    kept; ValueError when a text is empty or too long, the short form has a line break or a price or
    percent figure (PRICE_FIGURE), the stance is none of STANCES, or it differs from the addon's verdict
    (stance_differs) without a reason."""
    if stance not in STANCES:
        raise ValueError("no such stance")
    if isinstance(short, str) and re.search(r"[\r\n  ]", short.strip()):
        raise ValueError("more than one line")
    if isinstance(short, str) and PRICE_FIGURE.search(short):
        raise ValueError(f"holding a price or percent figure ({PRICE_FIGURE.search(short)[0].strip()!r} was found): the game's panel shows "
                         "the prices; say what to do and why without them (days, units held and items' names may stay)")
    addon = addon or {}
    record = _item_record({"id": key, "house": house, "at": int(time.time() if at is None else at), "text": text, "short": short,
                           "stance": stance, "differs": differs or "", "addon": addon, "model": model, "data_at": data_at})
    if record is None:
        # (said by what plain_text finds, or a key, house or time that is none)
        plain_text(text, ADVICE_MOST, True, ADVICE_BYTES)
        plain_text(short, ITEM_SHORT_MOST, False, ITEM_SHORT_BYTES)
        if differs:
            plain_text(differs, ITEM_DIFFERS_MOST, False, ITEM_DIFFERS_BYTES)
        raise ValueError("for an item or house that is none: send the item ID as digits (find_items gives it) and the house "
                         "as overview names it")
    if stance_differs(stance, record["addon"]["verdict"], record["addon"]["craft"]) and not record["differs"]:
        raise ValueError("unlike the addon's verdict, and differs does not say why")
    path = path or ITEM_AI
    with _items_locked(path):
        items = _records(_load_items(path), record["at"], max(time.time(), record["at"]))
        items[item_key(key, house)] = record
        _keep({"items": _bounded(items)}, path, "item_ai.")
    return record


def clear_item_advice(key, house, path=None):
    """one recommendation gone, under _items_locked; False when there was none (a file that does not read
    is left as it is); ItemsHeld when it is held"""
    path = path or ITEM_AI
    with _items_locked(path):
        items = _records(_load_items(path), time.time())
        if item_key(key, house) not in items:
            return False
        del items[item_key(key, house)]
        _keep({"items": items}, path, "item_ai.")
    return True


def _beat_fit(record):
    """whether a record keeps the bounds the game's file goes by (the reader checks them too; this does
    not rest on it): a short form of ITEM_SHORT_MOST letters and ITEM_SHORT_BYTES bytes at most on one
    line, a stance and a verdict word of the lists"""
    short, addon = record.get("short"), record.get("addon") or {}
    return (isinstance(short, str) and 0 < len(short) <= ITEM_SHORT_MOST and len(short.encode("utf-8")) <= ITEM_SHORT_BYTES
            and not re.search(r"[\r\n  ]", short) and record.get("stance") in STANCES
            and (addon.get("verdict") is None or addon.get("verdict") in VERDICT_WORDS)
            and isinstance(record.get("at"), int) and record.get("id") and record.get("house"))


def beat_items(items, now=None):
    """what Companion.lua carries of the recommendations: those up to ITEM_BEAT_DAYS old and not more than
    a day ahead, within the game's bounds (_beat_fit), the newest ITEM_BEAT_MOST, as a list of records"""
    now = time.time() if now is None else now
    young = [record for record in (items or {}).values() if isinstance(record, dict) and _beat_fit(record) and _young(record, now, ITEM_BEAT_DAYS)]
    return sorted(young, key=lambda record: (-record["at"], record["id"], record["house"]))[:ITEM_BEAT_MOST]


# what the loop last read of the recommendations: kept while the file is held (read_items)
ITEMS_READ = {}


def read_items():
    """the loop's reading of the recommendations (ITEM_AI as it is then): never a failure. A file held just
    now (ItemsHeld), or a reading that fails otherwise, gives what was read last, so the game's block does
    not go for a moment; only a reading that succeeds with none clears them."""
    global ITEMS_READ
    try:
        ITEMS_READ = _records(_load_items(ITEM_AI), time.time())
    except Exception:
        pass
    return ITEMS_READ


# --- the calendar of the game's events (ai.py's calendar job, its search step) ----------------------
# data/calendar.json: {"searched_at", "provider", "model", "checked" (whether the provider reported the
# addresses it found: each event's source was checked against them), "events": [{"id", "day" (the time
# of its 00:00 UTC), "title", "kind", "certainty", "source", "host", "checked"}]}. Everything in it came
# from the web: every field is cleaned and bounded before it is kept, shown or handed on; a source is
# checked (http or https, a host that is a name, no user or password) and never fetched by the program.
# At most CALENDAR_MOST events, from CALENDAR_PAST days ago to CALENDAR_AHEAD days ahead (an event
# further past is left out when it is read). Written whole under _locked; a broken file counts as none,
# a held one refuses the save.
CALENDAR = fetch.HERE / "data" / "calendar.json"
CALENDAR_MOST, CALENDAR_PAST, CALENDAR_AHEAD = 20, 3, 56
CALENDAR_TITLE_MOST, CALENDAR_URL_MOST = 80, 300
CALENDAR_KINDS = ("raid", "phase", "patch", "season", "other")
CERTAINTIES = ("confirmed", "announced", "rumour")
# the search's answer: characters read at most, events looked at at most, "[" tried at most
EVENTS_TEXT_MOST, EVENTS_READ_MOST, BRACKETS_TRIED = 60_000, 100, 50
# hosts that name no public site
LOCAL_SUFFIXES = (".local", ".localhost", ".internal", ".lan", ".home", ".arpa", ".invalid", ".test", ".example", ".onion")
HOST_LABEL = re.compile(r"(?!-)[a-z0-9-]{1,63}(?<!-)", re.ASCII)
# An event's plan (the calendar run's plan step, ai.py; mcp_server.calendar_plans): "plan": {"text", "items":
# [{"id", "name"}], "at"}: its text plain and at most PLAN_TEXT_MOST characters (PLAN_TEXT_BYTES bytes), at most
# PLAN_ITEMS_MOST items the store knew, each name at most PLAN_NAME_MOST characters. Checked again as it is read.
PLAN_TEXT_MOST, PLAN_TEXT_BYTES, PLAN_ITEMS_MOST, PLAN_NAME_MOST = 600, 1200, 5, 80
# what an event moves (the search's "moves": goods wanted before and after it, and why, as a page says), with
# its source ("moves_source", "moves_host"): characters at most; dropped where its source is not checked
MOVES_MOST = 300
# what the game is given of the calendar (write_beat: calendar = {at, events = {{day, title, certainty}}}):
# so many events from today on at most, nearest first; a title's characters and UTF-8 bytes at most
BEAT_EVENTS_MOST, BEAT_TITLE_MOST, BEAT_TITLE_BYTES = 3, 80, 240
# why an event the search named was not kept (the run's record counts them)
DROPS = ("bad_date", "out_of_window", "bad_title", "bad_certainty", "no_source", "bad_source", "not_reported", "twice", "over_bound", "bad_entry")


def source_of(text):
    """A source address as the calendar keeps it: (address, host) or None when it is none that may be
    shown. http or https only, at most CALENDAR_URL_MOST characters, no blank or control character, no
    user or password, a port that is one, a host that is a name (no address of digits in any form: its
    last label, the top-level domain, begins with a letter, so 127.1, 0x7f.1 and 0177.0.0.1 are none;
    nothing local or private; no other dot than the plain one), in ASCII (IDNA) and lower case, 253
    characters at most. The address is rebuilt from its parts with that host; query parameters whose name
    begins with utm_ (tracking: OpenAI adds utm_source) are left out."""
    if not isinstance(text, str) or not 0 < len(text) <= CALENDAR_URL_MOST:
        return None
    if any(c.isspace() or unicodedata.category(c).startswith("C") for c in text):
        return None
    try:
        parts = urllib.parse.urlsplit(text)
        port = parts.port
        host = parts.hostname
    except ValueError:
        return None
    if parts.scheme.lower() not in ("http", "https") or parts.username is not None or parts.password is not None or not host:
        return None
    if any(dot in host for dot in ("。", "．", "｡")):
        return None
    try:
        ipaddress.ip_address(host.strip("[]"))
        return None
    except ValueError:
        pass
    try:
        host = host.encode("idna").decode("ascii").lower()
    except UnicodeError:
        return None
    labels = host.split(".")
    if len(labels) < 2 or len(host) > 253 or not all(HOST_LABEL.fullmatch(label) for label in labels) or not labels[-1][0].isalpha() \
            or host == "localhost" or host.endswith(LOCAL_SUFFIXES):
        return None
    query = "&".join(piece for piece in parts.query.split("&") if piece and not piece.lower().startswith("utm_"))
    address = f"{parts.scheme.lower()}://{host}{f':{port}' if port else ''}{parts.path or '/'}"
    address += f"?{query}" if query else ""
    address += f"#{parts.fragment}" if parts.fragment else ""
    return (address, host) if len(address) <= CALENDAR_URL_MOST else None


def bare_host(host):
    """a host as two are compared: without a leading "www." """
    return host[4:] if host.startswith("www.") else host


def parse_events(text):
    """The search's final text as a list of dicts, read tolerantly: a JSON list is tried at each "[" (the
    first BRACKETS_TRIED of them), so a code fence, a sentence, citations like "[1]" and prose with
    brackets around it do not matter; the first list holding at least one event-like object (one with a
    "date" or a "title": a list of citations as objects does not win) is taken, its objects. None of
    them, but an empty list "[]" was there: [] (no events). Else None (unreadable). EVENTS_TEXT_MOST
    characters and EVENTS_READ_MOST entries at most."""
    if not isinstance(text, str):
        return None
    text, decoder, empty, at = text[:EVENTS_TEXT_MOST], json.JSONDecoder(), False, -1
    for _ in range(BRACKETS_TRIED):
        at = text.find("[", at + 1)
        if at < 0:
            break
        try:
            found, _ = decoder.raw_decode(text, at)
        except (ValueError, RecursionError):
            continue
        if not isinstance(found, list):
            continue
        entries = [entry for entry in found if isinstance(entry, dict)]
        if any("date" in entry or "title" in entry for entry in entries):
            return entries[:EVENTS_READ_MOST]
        empty = empty or not found
    return [] if empty else None


def day_of_date(text):
    """An event's date as the time of its UTC day's 00:00: exactly YYYY-MM-DD is the day; a longer ISO
    date-time with an offset its UTC day, without one its date; None for anything else."""
    if not isinstance(text, str):
        return None
    text = text.strip()
    try:
        if re.fullmatch(r"\d{4}-\d{2}-\d{2}", text, re.ASCII):
            return calendar.timegm(time.strptime(text, "%Y-%m-%d"))
        if not re.fullmatch(r"\d{4}-\d{2}-\d{2}[T ][0-9:.]+(?:Z|[+-]\d{2}:?\d{2})?", text, re.ASCII):
            return None
        moment = datetime.datetime.fromisoformat(text.replace("Z", "+00:00"))
        # (a time near the calendar's ends may leave it when turned to UTC: no day)
        if moment.tzinfo is not None:
            moment = moment.astimezone(datetime.timezone.utc)
        return calendar.timegm(moment.date().timetuple())
    except (ValueError, OverflowError, OSError):
        return None


def _event_of(entry, today, hosts, checked):
    """one entry of the search's list cleaned: ("ok", the event) or (why it is dropped, None)"""
    day = day_of_date(entry.get("date"))
    if day is None:
        return "bad_date", None
    if not today - CALENDAR_PAST <= day // DAY_SECONDS <= today + CALENDAR_AHEAD:
        return "out_of_window", None
    try:
        title = plain_text(str(entry.get("title") or "")[:CALENDAR_TITLE_MOST * 4], CALENDAR_TITLE_MOST * 4, False)[:CALENDAR_TITLE_MOST].strip()
    except ValueError:
        title = ""
    if not title or not isinstance(entry.get("title"), str):
        return "bad_title", None
    certainty = str(entry.get("certainty") or "").strip().lower().replace("rumor", "rumour")
    if certainty not in CERTAINTIES:
        return "bad_certainty", None
    if not entry.get("source"):
        return "no_source", None
    source = source_of(entry.get("source"))
    if not source:
        return "bad_source", None
    if checked and bare_host(source[1]) not in hosts:
        return "not_reported", None
    kind = str(entry.get("kind") or "").strip().lower()
    event = {"id": hashlib.sha1(f"{day}|{title.casefold()}".encode("utf-8")).hexdigest()[:12], "day": day, "title": title,
             "kind": kind if kind in CALENDAR_KINDS else "other", "certainty": certainty, "source": source[0], "host": source[1],
             "checked": checked}
    # (what the event moves, where a page the search reported says so: else left out, the event kept)
    moves = moves_of(entry.get("moves"), entry.get("moves_source"), hosts if checked else None)
    if moves:
        event.update(moves)
    return "ok", event


# an address within a text that is to hold none (what an event moves: its one address is its source's)
ADDRESS_WITHIN = re.compile(r"https?://|www\.|\b[\w-]+\.(?:com|net|org|gg|io|de|eu|info)\b|\b[\w-]+\.[a-z]{2,}/", re.IGNORECASE)


def moves_of(text, source, hosts=None):
    """what an event moves as kept ({"moves", "moves_source", "moves_host"}), or None: plain text of one line,
    MOVES_MOST characters at most, no price (NOTE_PRICE), no address within it (ADDRESS_WITHIN), its source
    an address (source_of) whose host is among `hosts` (the search's reported ones; None: none reported, so
    none can be checked: dropped). hosts "any": as read from the kept file (checked when it was kept)"""
    if not isinstance(text, str) or not text.strip():
        return None
    try:
        moves = plain_text(text, MOVES_MOST, False)
    except ValueError:
        return None
    found = source_of(source)
    if (not found or NOTE_PRICE.search(moves) or ADDRESS_WITHIN.search(moves) or hosts is None
            or (hosts != "any" and bare_host(found[1]) not in hosts)):
        return None
    return {"moves": moves, "moves_source": found[0], "moves_host": found[1]}


def clean_events(found, reported, today):
    """The events the search named, cleaned and checked: (events, dropped {why: count}, checked).
    reported: the addresses the provider said it found; where it reported any at all, an event is kept
    only when its source's host (without "www.") is among theirs that read as addresses (checked; none
    of them reads: every event is dropped as not reported); none reported: kept, marked not checked.
    today: the UTC day number. Bounds: CALENDAR_MOST, the window, the title, the kinds and certainties."""
    hosts = {bare_host(each[1]) for each in map(source_of, reported or ()) if each}
    checked = bool(reported)
    events, dropped, seen = [], dict.fromkeys(DROPS, 0), set()
    for entry in found:
        # (whatever goes wrong while one entry is cleaned drops that one, bad_entry; never the run)
        try:
            why, event = _event_of(entry, today, hosts, checked)
        except Exception:
            why, event = "bad_entry", None
        if event is None:
            dropped[why] += 1
            continue
        sign = (event["day"], event["title"].casefold())
        if sign in seen:
            dropped["twice"] += 1
            continue
        seen.add(sign)
        events.append(event)
    events.sort(key=lambda event: (event["day"], event["title"].casefold()))
    if len(events) > CALENDAR_MOST:
        dropped["over_bound"] += len(events) - CALENDAR_MOST
        events = events[:CALENDAR_MOST]
    return events, {why: n for why, n in dropped.items() if n}, checked


def _calendar_of(given, now):
    """a calendar file's content checked again as it is read (anyone could have written it); None when
    it is none. Events past by more than CALENDAR_PAST days are left out."""
    if not isinstance(given, dict) or not isinstance(given.get("events"), list):
        return None
    today = int(now) // DAY_SECONDS
    events = []
    for entry in given["events"][:CALENDAR_MOST * 2]:
        if not isinstance(entry, dict):
            continue
        day, source = entry.get("day"), source_of(entry.get("source"))
        if not (is_day(day) and source and entry.get("kind") in CALENDAR_KINDS and entry.get("certainty") in CERTAINTIES):
            continue
        if not today - CALENDAR_PAST <= day // DAY_SECONDS <= today + CALENDAR_AHEAD:
            continue
        try:
            title = plain_text(entry.get("title"), CALENDAR_TITLE_MOST, False)
        except ValueError:
            continue
        identity = entry.get("id") if _is_event_id(entry.get("id")) else None
        if identity:
            event = {"id": identity, "day": day, "title": title, "kind": entry["kind"], "certainty": entry["certainty"],
                     "source": source[0], "host": source[1], "checked": entry.get("checked") is True}
            # (a plan only on an event that is no rumour)
            plan = _plan_of(entry.get("plan")) if entry["certainty"] != "rumour" else None
            if plan:
                event["plan"] = plan
            # (what it moves, checked again: its source was checked against the search's when it was kept)
            moves = moves_of(entry.get("moves"), entry.get("moves_source"), "any")
            if moves:
                event.update(moves)
            events.append(event)
    at = given.get("searched_at")
    model = given.get("model")
    return {"searched_at": at if isinstance(at, int) and not isinstance(at, bool) and 0 < at <= ADVICE_LATEST else None,
            "provider": given.get("provider") if given.get("provider") in ai.PROVIDERS else None,
            "model": model[:100] if isinstance(model, str) and providers_model(model) else None,
            "checked": given.get("checked") is True, "events": sorted(events, key=lambda e: (e["day"], e["title"].casefold()))[:CALENDAR_MOST]}


def _plan_of(given):
    """an event's plan as it is kept, checked again ({"text", "items", "at"}); None when it is none"""
    if not isinstance(given, dict):
        return None
    try:
        text = plain_text(given.get("text"), PLAN_TEXT_MOST, True, PLAN_TEXT_BYTES)
    except ValueError:
        return None
    items = []
    for item in given.get("items") if isinstance(given.get("items"), list) else ():
        if len(items) >= PLAN_ITEMS_MOST:
            break
        if not isinstance(item, dict) or not isinstance(item.get("id"), str) or not re.fullmatch(r"\d{1,10}", item["id"], re.ASCII):
            continue
        try:
            name = plain_text(item.get("name"), PLAN_NAME_MOST, False)
        except ValueError:
            name = item["id"]
        if all(other["id"] != item["id"] for other in items):
            items.append({"id": item["id"], "name": name})
    at = given.get("at")
    return {"text": text, "items": items, "at": at if isinstance(at, int) and not isinstance(at, bool) and 0 < at <= ADVICE_LATEST else None}


def save_calendar_plans(plans, at=None, path=None):
    """The plans of the calendar's events kept in the calendar as it stands (whole, under _locked):
    plans {event id: {"text", "items": [{"id", "name"}]}}, each checked as it is read (_plan_of); an id
    the file does not hold, or a rumour's, is passed over. Returns the ids planned. ItemsHeld (an OSError)
    when the file is held; ValueError when there is no calendar to keep them in."""
    path = path or CALENDAR
    at = int(time.time() if at is None else at)
    with _locked(path):
        found = _load_json(path)
        if not isinstance(found, dict) or not isinstance(found.get("events"), list):
            raise ValueError("no calendar")
        planned = []
        for entry in found["events"]:
            if not isinstance(entry, dict) or entry.get("id") not in plans or entry.get("certainty") == "rumour":
                continue
            plan = _plan_of(dict(plans[entry["id"]], at=at))
            if plan:
                entry["plan"] = plan
                planned.append(entry["id"])
        _keep(found, path, "calendar.")
    return planned


def beat_calendar(kept, now=None):
    """what the game is given of the kept calendar (read_calendar's): {"at", "events": [{"day", "title",
    "certainty"}]}, the events from today (UTC) on, nearest first, BEAT_EVENTS_MOST at most, each title
    cleaned and bounded for the game; None when there is no calendar or no such event"""
    if not isinstance(kept, dict) or not kept.get("searched_at"):
        return None
    today = int(time.time() if now is None else now) // DAY_SECONDS
    shown = []
    for event in sorted(kept.get("events") or (), key=lambda e: e["day"]):
        if event["day"] // DAY_SECONDS < today:
            continue
        try:
            title = plain_text(str(event["title"])[:BEAT_TITLE_MOST], BEAT_TITLE_MOST, False)
        except ValueError:
            continue
        # (cut at BEAT_TITLE_BYTES bytes, never within a letter)
        title = title.encode("utf-8")[:BEAT_TITLE_BYTES].decode("utf-8", "ignore").strip()
        if not title:
            continue
        shown.append({"day": event["day"], "title": title, "certainty": event["certainty"]})
        if len(shown) >= BEAT_EVENTS_MOST:
            break
    return {"at": kept["searched_at"], "events": shown} if shown else None


def providers_model(text):
    """whether a model's name may be shown (providers.MODEL_ID)"""
    import providers

    return bool(providers.MODEL_ID.fullmatch(text))


def read_calendar(path=None, now=None):
    """the kept calendar (as _calendar_of has it), None when there is none, it does not read or it is
    held just now (shown only: nothing is written from this). path None: CALENDAR (as it is then)"""
    try:
        return _calendar_of(_load_json(path or CALENDAR), time.time() if now is None else now)
    except ItemsHeld:
        return None


def save_calendar(events, provider, model, checked, at=None, path=None):
    """The calendar a search found, in place of the one before (whole, under _locked; the plans of the one
    before go with it: a search's events carry none). ItemsHeld (an OSError) when the file is held:
    nothing written. Returns what was kept."""
    path = path or CALENDAR
    record = {"searched_at": int(time.time() if at is None else at), "provider": provider, "model": model, "checked": bool(checked),
              "events": [{name: value for name, value in event.items() if name != "plan"} for event in events][:CALENDAR_MOST]}
    with _locked(path):
        _keep(record, path, "calendar.")
    return record


# --- the AI's research on an item (ai.py's research job) -------------------------------------------
# data/item_research.json: {"notes": {"<item ID>": {"id", "at", "provider", "model", "language", "web" (with a
# web search), "facts" (with the game's facts), "text" (the app's, in at most three parts each opening with
# its source), "short" (the game's, one line, two sentences), "demand" (who looks for such a piece: sought,
# few, low, unknown), "for" (classes and levels), "endings" ({ending: fit or poor}), "sources" ([{source,
# host}]), "checked" (the sources checked against the search's)}}}. At most RESEARCH_MOST, the oldest going
# first; written whole under _locked; checked again as it is read (anyone could have written it).
RESEARCH = fetch.HERE / "data" / "item_research.json"
RESEARCH_MOST = 300
NOTE_TEXT_MOST, NOTE_TEXT_BYTES, NOTE_SHORT_MOST, NOTE_SHORT_BYTES, NOTE_FOR_MOST = 1200, 2400, 300, 600, 120
NOTE_ENDINGS_MOST, NOTE_SOURCES_MOST = 20, 10
DEMANDS = ("sought", "few", "low", "unknown")
ENDING_FITS = ("fit", "poor")
# the three parts of a note's text, each opening with its source, by language: the game, the web, an assessment
NOTE_PARTS = {"de": ("Werte aus dem Spiel:", "Aus dem Netz:", "Einschätzung:"), "en": ("From the game:", "From the web:", "Assessment:")}
# why an answer was refused (the run's outcome: ai.RESEARCH_OUTCOME_WORDS)
NOTE_REFUSALS = ("research_unreadable", "research_bad", "research_parts", "research_price", "research_name")


def parse_note(text):
    """the research's answer as a dict: the first JSON object holding "text" found at one of the first
    BRACKETS_TRIED "{" (a fence or prose around it does not matter); None when there is none"""
    if not isinstance(text, str):
        return None
    text, decoder, at = text[:EVENTS_TEXT_MOST], json.JSONDecoder(), -1
    for _ in range(BRACKETS_TRIED):
        at = text.find("{", at + 1)
        if at < 0:
            break
        try:
            found, _ = decoder.raw_decode(text, at)
        except (ValueError, RecursionError):
            continue
        if isinstance(found, dict) and "text" in found:
            return found
    return None


def _named(text, names):
    """whether a text holds one of these names as a word of its own (case ignored)"""
    folded = text.casefold()
    return any(re.search(r"(?<!\w)" + re.escape(name.casefold()) + r"(?!\w)", folded) for name in names)


# a price in a research note: a number with a coin's word after it, the word ending there (not "10
# Kupferbarren", "15 Goldschmied") and no material's name after it ("6 copper bars", "2 gold ore": bar, ore,
# rod), or a number with a g at a word's end, with or without a space ("200g", "200 g"); an item's own
# percent values and times ("+1% crit", "2.6 s", "Cooldown 30 s") are no prices (companion.PRICE_FIGURE, the
# other jobs' check, stays as it is)
NOTE_PRICE = re.compile(r"\d[\d.,]*\s*(?:gold|silver|copper|silber|kupfer)(?!\w)(?!\s+(?:bars?|ores?|rods?)(?!\w))|\d[\d.,]*\s*g(?!\w)",
                        re.IGNORECASE)


def plain_openings(text, language):
    """a note's text with each line that begins with an opening apart from marks (a leading -, *, #, > and
    spaces, emphasis marks around it, another case, a space before the colon, a full-width colon) given the
    plain opening, what stood behind it on that line kept behind it; every other line as it is"""
    lines = []
    for line in text.split("\n"):
        for opener in NOTE_PARTS.get(language, NOTE_PARTS["en"]):
            words = r"\s+".join(re.escape(word) for word in opener.rstrip(":").split())
            found = re.match(r"[\s\-*#>_`]*" + words + r"[*_`]*\s*[:：][*_`]*\s*", line, re.IGNORECASE)
            if found:
                rest = line[found.end():].strip()
                line = opener + (" " + rest if rest else "")
                break
        lines.append(line)
    return "\n".join(lines)


def parts_in_order(text, language, facts, web):
    """whether a note's text is in its parts: it opens with one; each opening only at a line's start (none
    within a line), in the fixed order (the game, the web, an assessment), none twice; none of a source
    there was not (the game's facts, a web search)"""
    openers = NOTE_PARTS.get(language, NOTE_PARTS["en"])
    lines = [line.strip() for line in text.split("\n") if line.strip()]
    if not lines or not any(lines[0].startswith(o) for o in openers):
        return False
    seen = []
    for line in lines:
        for i, opener in enumerate(openers):
            at = line.find(opener)
            if at > 0 or line.count(opener) > 1:
                return False
            if at == 0:
                seen.append(i)
    if seen != sorted(set(seen)):
        return False
    return not ((0 in seen and not facts) or (1 in seen and not web))


def check_note(given, language, endings=(), facts=False, web=False, reported=(), names=(), item=None):
    """The research's answer checked and cleaned: (the note's fields, None) or (None, why: one of
    NOTE_REFUSALS). item: the item ID (an ending given as the whole key is taken by its part after it).
    endings: the endings given in the first message (only those are kept); facts, web:
    whether the game's facts were given and a web search ran (a part from a source there was not is
    refused; without a web search every source is dropped); reported: the addresses the search reported (a
    source not among their hosts is dropped; none reported: kept, not checked); names: the characters' names
    the store's journal holds (compared here only, as whole words, case ignored; never kept or sent)."""
    if not isinstance(given, dict):
        return None, "research_unreadable"
    try:
        text = plain_text(given.get("text"), NOTE_TEXT_MOST, True, NOTE_TEXT_BYTES)
        short = plain_text(given.get("short"), NOTE_SHORT_MOST, False, NOTE_SHORT_BYTES)
        made_for = plain_text(given.get("for"), NOTE_FOR_MOST, False) if isinstance(given.get("for"), str) and given["for"].strip() else ""
    except ValueError:
        return None, "research_bad"
    if given.get("demand") not in DEMANDS or len(re.findall(r"[.!?](?:\s|$)", short)) > 2:
        return None, "research_bad"
    # (an opening written with marks made plain first, and kept so; the parts then as strict as ever)
    text = plain_openings(text, language)
    if not parts_in_order(text, language, facts, web):
        return None, "research_parts"
    if any(NOTE_PRICE.search(each) for each in (text, short, made_for)):
        return None, "research_price"
    if _named(" ".join((text, short, made_for)), [n for n in names if isinstance(n, str) and len(n) >= 3]):
        return None, "research_name"
    # (an ending not given in the first message is dropped; one given as the whole key ("4575:12726") taken
    # by its part after the item's ID)
    asked = set(endings or ())
    told = given.get("endings") if isinstance(given.get("endings"), dict) else {}
    kept_endings = {}
    for key, fit in told.items():
        if isinstance(key, str) and item and key.startswith(item + ":"):
            key = key[len(item) + 1:]
        if key in asked and fit in ENDING_FITS:
            kept_endings[key] = fit
    # (without a web search there are no sources: whatever addresses the model names are dropped)
    hosts = {bare_host(each[1]) for each in map(source_of, reported or ()) if each}
    sources = []
    for one in given.get("sources") if web and isinstance(given.get("sources"), list) else ():
        source = source_of(one) if isinstance(one, str) else None
        if source and (not reported or bare_host(source[1]) in hosts) and all(s["source"] != source[0] for s in sources):
            sources.append({"source": source[0], "host": source[1]})
    return {"text": text, "short": short, "demand": given["demand"], "for": made_for,
            "endings": dict(list(kept_endings.items())[:NOTE_ENDINGS_MOST]), "sources": sources[:NOTE_SOURCES_MOST],
            "checked": bool(reported), "web": bool(web), "facts": bool(facts)}, None


def _note_of(key, given):
    """a kept note checked again as it is read; None when it is none"""
    if not (isinstance(key, str) and re.fullmatch(r"\d{1,10}", key, re.ASCII) and isinstance(given, dict)):
        return None
    try:
        note = {"id": key, "text": plain_text(given.get("text"), NOTE_TEXT_MOST, True, NOTE_TEXT_BYTES),
                "short": plain_text(given.get("short"), NOTE_SHORT_MOST, False, NOTE_SHORT_BYTES),
                "for": plain_text(given["for"], NOTE_FOR_MOST, False) if isinstance(given.get("for"), str) and given["for"].strip() else ""}
    except ValueError:
        return None
    at, model = given.get("at"), given.get("model")
    if given.get("demand") not in DEMANDS or not (isinstance(at, int) and not isinstance(at, bool) and 0 < at <= ADVICE_LATEST):
        return None
    endings = given.get("endings") if isinstance(given.get("endings"), dict) else {}
    sources = []
    for one in given.get("sources") if isinstance(given.get("sources"), list) else ():
        source = source_of(one.get("source")) if isinstance(one, dict) else None
        if source:
            sources.append({"source": source[0], "host": source[1]})
    note.update({"at": at, "demand": given["demand"], "provider": given.get("provider") if given.get("provider") in ai.PROVIDERS else None,
                 "model": model[:100] if isinstance(model, str) and providers_model(model) else None,
                 "language": given.get("language") if given.get("language") in ai.LANGUAGES else "en",
                 "web": given.get("web") is True, "facts": given.get("facts") is True, "checked": given.get("checked") is True,
                 "endings": {k: v for k, v in list(endings.items())[:NOTE_ENDINGS_MOST]
                             if isinstance(k, str) and re.fullmatch(r"[\d:]{1,60}", k, re.ASCII) and v in ENDING_FITS},
                 "sources": sources[:NOTE_SOURCES_MOST]})
    return note


def read_research(path=None):
    """the kept notes {item ID: note}, checked again; {} when there are none, they do not read or are held"""
    try:
        found = _load_json(path or RESEARCH)
    except ItemsHeld:
        return {}
    notes = found.get("notes") if isinstance(found, dict) and isinstance(found.get("notes"), dict) else {}
    kept = {}
    for key, given in list(notes.items())[:RESEARCH_MOST * 2]:
        note = _note_of(key, given)
        if note:
            kept[key] = note
    return kept


def research_unreadable(path=None):
    """whether the notes file is there but cannot be read just now (held, or no such file: damaged)"""
    path = path or RESEARCH
    try:
        if not path.exists():
            return False
        found = _load_json(path)
    except (ItemsHeld, OSError):
        return True
    return not (isinstance(found, dict) and isinstance(found.get("notes"), dict))


def save_research(key, note, provider, model, language, at=None, path=None):
    """A note kept for an item ID (check_note's fields), in place of the one before; past RESEARCH_MOST the
    oldest go. Under _locked: ItemsHeld (an OSError) when the file is held. Returns what was kept."""
    path = path or RESEARCH
    record = dict(note, id=key, at=int(time.time() if at is None else at), provider=provider, model=model, language=language)
    with _locked(path):
        found = _load_json(path)
        notes = found.get("notes") if isinstance(found, dict) and isinstance(found.get("notes"), dict) else {}
        notes = {k: v for k, v in notes.items() if _note_of(k, v)}
        notes[key] = record
        if len(notes) > RESEARCH_MOST:
            for old in sorted(notes, key=lambda k: notes[k].get("at", 0))[:len(notes) - RESEARCH_MOST]:
                del notes[old]
        _keep({"notes": notes}, path, "item_research.")
    return record


def clear_research(key, path=None):
    """an item's note removed; False when there was none (ItemsHeld when the file is held)"""
    path = path or RESEARCH
    with _locked(path):
        found = _load_json(path)
        notes = found.get("notes") if isinstance(found, dict) and isinstance(found.get("notes"), dict) else {}
        if key not in notes:
            return False
        del notes[key]
        _keep({"notes": notes}, path, "item_research.")
    return True


def research_wanted(path=None, database=None):
    """the item IDs researched without the game's facts whose facts the store does not have by now, the
    most recent first, RESEARCH_WANTED_MOST at most: the keys the game is asked to read the facts of
    (write_beat's wanted). database: the store (None: fetch.DATABASE), read only where there are such IDs"""
    try:
        notes = read_research(path)
    except Exception:
        return []
    found = [key for key, _ in sorted(((k, n) for k, n in notes.items() if not n["facts"]), key=lambda each: -each[1]["at"])]
    if found:
        from store import Store

        try:
            store = Store.read_only(database or fetch.DATABASE)
            try:
                found = [key for key in found if not store.item_facts(key)]
            finally:
                store.close()
        except Exception:
            pass
    return found[:RESEARCH_WANTED_MOST]


def clear_advice(path=ADVICE):
    """the advice gone (patiently while a reader holds it); False when there was none"""
    try:
        _patiently(path.unlink)
        return True
    except FileNotFoundError:
        return False


def clear_event(path=EVENT):
    """the event advice gone, as clear_advice; False when there was none"""
    return clear_advice(path)


# the item keys the companion asks the game for facts of (research_wanted in Companion.lua): at most so many
RESEARCH_WANTED_MOST = 20
# the research notes the game is given (research in Companion.lua): at most so many, and bytes of Lua text
BEAT_NOTES_MOST, BEAT_NOTES_BYTES = 40, 24_000


def beat_research(notes, state=None, held=(), seen=()):
    """the research tables of the beat as Lua text (", research = {...}, research_state = {...}"; "" without
    either): notes read_research's; state {id: {"at", "w"}} (ai.Runner.research_state); the notes chosen in
    this order: asked IDs just answered (done), IDs held or listed (held), IDs with game facts by seen newest
    first (seen, ordered), then the newest notes; BEAT_NOTES_MOST at most, BEAT_NOTES_BYTES of Lua text"""
    words = ("waiting", "done", "setup", "cap", "failed", "refused")
    order = [k for k, s in (state or {}).items() if s.get("w") == "done"] + list(held) + list(seen) \
        + [k for k, _ in sorted(notes.items(), key=lambda each: -each[1]["at"])]
    entries, size = [], 0
    for key in dict.fromkeys(order):
        note = notes.get(key)
        if note is None or not re.fullmatch(r"\d{1,10}", key, re.ASCII):
            continue
        endings = ", ".join(f"[{learn.lua_string(k)}] = {learn.lua_string(v)}" for k, v in note["endings"].items())
        entry = (f"[{learn.lua_string(key)}] = {{s = {learn.lua_string(note['short'])}, d = {learn.lua_string(note['demand'])}, "
                 f"f = {learn.lua_string(note['for'])}, w = {'true' if note['web'] else 'false'}, a = {int(note['at'])}, e = {{{endings}}}}}")
        if len(entries) >= BEAT_NOTES_MOST or size + len(entry.encode("utf-8")) > BEAT_NOTES_BYTES:
            break
        entries.append(entry)
        size += len(entry.encode("utf-8")) + 2
    text = ", research = {" + ", ".join(entries) + "}" if entries else ""
    told = [f"[{learn.lua_string(k)}] = {{at = {int(s['at'])}, w = {learn.lua_string(s['w'])}}}" for k, s in (state or {}).items()
            if re.fullmatch(r"\d{1,10}", k, re.ASCII) and s.get("w") in words and isinstance(s.get("at"), int)]
    if told:
        text += ", research_state = {" + ", ".join(told) + "}"
    return text


def research_beat(runner=None, path=None, database=None):
    """what write_beat passes on of the research: beat_research's text from the kept notes, the runner's
    (ai.Runner) word on each ask, the IDs held or listed and those with facts (the store, read only); ""
    when there is nothing or it cannot be read. Without a runner: "", no file touched"""
    if runner is None:
        return ""
    try:
        notes = read_research(path)
        asks = runner.research_asks()
        state = runner.research_state(asks)
        if not notes and not state:
            return ""
        held, seen = [], []
        from store import Store

        try:
            store = Store.read_only(database or fetch.DATABASE)
            try:
                held = list(dict.fromkeys(line["key"].split(":")[0] for c in store.stock() for line in c["items"]
                                          if line["bags"] + line["bank"] + line["auctions"] > 0))
                seen = list(dict.fromkeys(key.split(":")[0] for key, _ in store.db.execute("SELECT key, seen FROM item_facts ORDER BY seen DESC")))
            finally:
                store.close()
        except Exception:
            pass
        return beat_research(notes, state, held, seen)
    except Exception:
        return ""
WANTED_KEY = re.compile(r"\d{1,10}(?::\d{1,10}){0,12}", re.ASCII)


def write_beat(at, next_at, every, path=BEAT_LUA, rules=None, learned=None, advice=None, read=None, hours=None, event=None, items=None,
               calendar=None, wanted=None, research="", flips=None, fine=None):
    """Companion.lua, replaced whole: written to a file of its own beside it, then put in its place,
    patiently while the game holds it (learned: learn.evaluate's table, shown in the addon only; advice:
    read_advice's, its words as quoted text only, its time left out when it has none; event: read_event's,
    after the advice, as it is with its day too, left out when it has none; read: learn.Learner.read;
    hours: day_hours' table as Lua's text, hours_lua; items: read_item_advice's, of which beat_items
    passes on the young ones as items = {["<id>@<house>"] = {at, stance, addon, short}}, addon the verdict
    word the AI was given, left out without one; calendar: read_calendar's, of which beat_calendar passes
    on the next events as calendar = {at, events = {{day, title, certainty}, ...}}, left out without one;
    wanted: item keys the companion wants the game's facts of, research_wanted = {"key", ...}, the first
    RESEARCH_WANTED_MOST that are keys, left out without one; flips: the jump log's figures as Lua's text,
    flips_lua, left out without one; fine: the fine history as Lua's text, fine_lua, left out without one).
    False when the game held it all the while (then the one before stays whole, and nothing is left
    beside it)."""
    rules = ", ".join(
        # (whole numbers as such, others with all their digits; none Lua could not read)
        f"{name} = {value if isinstance(value, int) else repr(float(value))}"
        for name, value in sorted((rules or {}).items()) if math.isfinite(value)
    )
    shown = f", learned = {learn.lua_table(learned)}" if learned else ""
    if advice:
        # (every byte that could end the string or be read as anything but a letter escaped: lua_string)
        dated = f"at = {int(advice['at'])}, " if isinstance(advice.get("at"), int) else ""
        # (its kind after its words: mcp_server.beat_of finds the advice by what comes first)
        kind = f", kind = {learn.lua_string(advice['kind'])}" if advice.get("kind") in ADVICE_KINDS else ""
        shown += (f", advice = {{{dated}title = {learn.lua_string(advice.get('title') or '')},"
                  f" text = {learn.lua_string(advice['text'])}{kind}}}")
    if event:
        # (as the advice; "day", not "until": that is a word of Lua's own)
        dated = f"at = {int(event['at'])}, " if isinstance(event.get("at"), int) else ""
        dated += f"day = {int(event['day'])}, " if is_day(event.get("day")) else ""
        shown += (f", event = {{{dated}title = {learn.lua_string(event.get('title') or '')},"
                  f" text = {learn.lua_string(event['text'])}}}")
    if read:
        # (the stamps as whole numbers, every digit: no float, no exponent)
        stamps = ", ".join(str(int(stamp)) for stamp in read.get("stamps") or ())
        shown += (f", read = {{at = {int(read['at'])}, saved = {int(read['saved'])}, lines = {int(read['lines'])},"
                  f" stamps = {{{stamps}}}}}")
    if hours:
        shown += f", hours = {hours}"
    if isinstance(flips, str) and flips.startswith("{"):
        shown += f", flips = {flips}"
    if isinstance(fine, str) and fine.startswith("{"):
        shown += f", fine = {fine}"
    young = beat_items(items)
    if young:
        # (every text through lua_string; the key of item ID and house too: nothing in it can end the string)
        shown += ", items = {" + ", ".join(
            f"[{learn.lua_string(item_key(r['id'], r['house']))}] = {{at = {int(r['at'])}, stance = {learn.lua_string(r['stance'])}, "
            + (f"addon = {learn.lua_string(r['addon']['verdict'])}, " if r["addon"].get("verdict") else "")
            + f"short = {learn.lua_string(r['short'])}}}" for r in young) + "}"
    keys = list(dict.fromkeys(k for k in (wanted or ()) if isinstance(k, str) and WANTED_KEY.fullmatch(k)))[:RESEARCH_WANTED_MOST]
    if keys:
        shown += ", research_wanted = {" + ", ".join(learn.lua_string(k) for k in keys) + "}"
    # (the research notes and the words on the game's asks: beat_research's text, every string through lua_string)
    if isinstance(research, str) and research.startswith(", research"):
        shown += research
    coming = beat_calendar(calendar, at)
    if coming:
        # (every text through lua_string; the day and the time as whole numbers)
        shown += f", calendar = {{at = {int(coming['at'])}, events = {{" + ", ".join(
            f"{{day = {int(e['day'])}, title = {learn.lua_string(e['title'])}, certainty = {learn.lua_string(e['certainty'])}}}"
            for e in coming["events"]) + "}}"
    text = (
        "-- written by NyoTrades' companion (fetcher/companion.py) after every look for new auctions\n"
        f"NyoTradesCompanion = {{at = {int(at)}, next = {int(next_at)}, every = {int(every)}, rules = {{{rules}}}{shown}}}\n"
    )
    try:
        handle, temporary = tempfile.mkstemp(dir=path.parent, prefix="Companion.", suffix=".tmp")
    except OSError:
        return False
    try:
        with os.fdopen(handle, "w", encoding="utf-8") as file:
            file.write(text)
        _patiently(lambda: os.replace(temporary, path))
        return True
    except OSError:
        return False
    finally:
        with contextlib.suppress(OSError):
            os.unlink(temporary)


def clear_leftovers(folder=BEAT_LUA.parent):
    """the Companion.lua write_beat was writing when the program was ended hard, left beside it: gone
    (names as write_beat gives them only, LEFTOVER; one that cannot go stays)"""
    try:
        names = os.listdir(folder)
    except OSError:
        return
    for name in names:
        if LEFTOVER.fullmatch(name):
            with contextlib.suppress(OSError):
                os.unlink(os.path.join(folder, name))


def log(printed, at):
    """what a look printed, under a line with its time, as fetch.py --log writes it (a log that cannot
    be written just now, held or the disk full, goes without)"""
    try:
        fetch.trim_log()
        with fetch.LOG.open("a", encoding="utf-8") as file:
            file.write(time.strftime("--- %Y-%m-%d %H:%M\n", time.localtime(at)) + printed)
    except OSError:
        pass


def title(text):
    if os.name == "nt":
        import ctypes

        ctypes.windll.kernel32.SetConsoleTitleW(text)


def show(text, stay=True):
    """a line of the window; one that does not stay is written over by the next (cut to the window's
    width, as a line that wrapped would leave its rest behind). The last that does not stay is kept
    (PASSING) till a line of the loop's stays: a line of the AI's thread draws it again under itself."""
    global PASSING
    PASSING = None if stay else text
    _draw(text, stay)


def _draw(text, stay):
    width = max(1, shutil.get_terminal_size().columns - 1)
    sys.stdout.write("\r" + text[:width].ljust(width) + ("\n" if stay else ""))
    sys.stdout.flush()


class Restart(Exception):
    """an update changed the program's files: it ends, to be started anew"""


@contextlib.contextmanager
def deaf():
    """Ctrl+C not heard meanwhile (while an update changes the files; only the main thread can say so)"""
    if threading.current_thread() is not threading.main_thread():
        yield
        return
    heard = signal.signal(signal.SIGINT, signal.SIG_IGN)
    try:
        yield
    finally:
        signal.signal(signal.SIGINT, heard)


def update_busy(state):
    """why no update may be installed just now: "ai" (a run of the AI, or a request of its settings), "look"
    (a look runs, or the first is about to); None: it may. The AI is said first: an update asked for while
    a look runs is taken and done after it (update.WAITED), and one the AI would then keep off is not"""
    runner = state.ai
    chore = getattr(runner, "chore", None)
    if getattr(runner, "running", None) or chore and chore.is_alive():
        return "ai"
    return "look" if state.doing == "looking" or state.until is None and not state.held else None


def companion_there(fetcher):
    """whether a companion runs out of another fetcher folder (its lock names a process that runs)"""
    try:
        holder = (Path(fetcher) / "data" / INSTANCE.name).read_text(encoding="utf-8", errors="replace").strip()
    except OSError:
        return False
    named = re.fullmatch(r"(\d+)(?: (\d+))?", holder, re.ASCII)
    return bool(named) and fetch.alive(int(named[1]), int(named[2]) if named[2] else None)


def named_here():
    """the fetcher folder as it is named, for the updates: fetch.HERE has followed a link (a NyoTrades folder
    that is a junction to a source tree), and update.py has to see it to leave what is behind it alone"""
    return Path(os.path.abspath(__file__)).parent


def updater(state, launched):
    """the updates (update.py) of the program running here; launched: its launcher starts it anew by itself"""
    here = named_here()
    return update.Updates(
        here, AI_FOLDER / "update", folders=lambda: [folder for folder in markets.game_folders(here).values() if folder],
        busy=lambda: update_busy(state), others=companion_there, take=fetch.take_lock, give=lambda: fetch.LOCK.unlink(missing_ok=True),
        quiet=deaf, restarts=launched, say=ai_said)


def wait_for_enter(words, launched):
    """what was said stays to be read (the launcher waits for a key of its own)"""
    if not launched:
        input(words["enter"])


def mend(words, launched):
    """An update broken off half way put back, where the launcher did not do it before: what main() returns
    then (this process was started from files of two versions), None when all is as it should be."""
    try:
        if not update.recover(AI_FOLDER / "update", named_here()):
            return None
        print(words["update undone"])
        if launched:
            return update.RESTART
        print(words["update again"])
        code = 0
    except update.Trouble as trouble:
        # ("under_way": not broken off, another window is changing the files just now)
        there = trouble.code == "under_way"
        print(words["twice" if there else "update moved" if trouble.detail == update.MOVED else "update stuck"])
        code = TWICE if there else 1
    wait_for_enter(words, launched)
    return code


def start_page(state, port, before=None):
    """The page's server. before: the port it had when an update ended the program: waited for up to
    BACK_SECONDS (Windows may hold it a moment longer), as the open page asks there."""
    until = time.monotonic() + BACK_SECONDS
    while before:
        try:
            return page.serve(state, before)
        except OSError:
            if time.monotonic() >= until:
                break
            time.sleep(0.25)
    return page.start(state, port)


def main(arguments=()):
    """arguments: --launched (the launcher started it, and starts it anew when it ends with update.RESTART),
    --again (it just did)"""
    words, launched = TEXTS, "--launched" in arguments
    title(words["title"])
    try:
        alone = fetch.take_lock(INSTANCE, None)
    except OSError:
        # (the data folder or the lock in it cannot be made: nothing the program does here would be kept)
        alone = None
    if not alone:
        print(words["no write" if alone is None else "twice"])
        wait_for_enter(words, launched)
        return TWICE
    mended = mend(words, launched)
    if mended is not None:
        INSTANCE.unlink(missing_ok=True)
        return mended
    print(words["title"])
    print(words["about"])
    # (this is the only instance: no Companion.lua of another is being written)
    clear_leftovers()
    state = page.State(every_seconds())
    # (the page shows the advice and the event advice an AI left, and their buttons clear them)
    state.advice_source, state.advice_clear = read_advice, clear_advice
    state.event_source, state.event_clear = read_event, clear_event
    # (the companion's own AI: its view on the page, its runs in a thread of their own, ai.py)
    state.ai = ai.Runner(AI_FOLDER, say=ai_said)
    # (the Items view: what the store and the addon's stock say of items, read by the page's own
    # read-only connections; here, as mcp_server imports this module)
    import mcp_server
    state.items = mcp_server.ItemPages()
    # (the page asks anew when the kept recommendations change: their file's time and size only)
    # (the recommendations' file and the research notes': either changed, the Items view asks anew)
    state.item_ai_mark = lambda: (_mark(ITEM_AI), _mark(RESEARCH))
    # (the Calendar view: the kept calendar, and its file's time and size to ask it anew)
    state.calendar_source = lambda: read_calendar()
    state.calendar_mark = lambda: _mark(CALENDAR)
    # (the markets of both games: the settings' part of the page, the Retail realms' views)
    state.markets = Markets()
    # (the updates: their checks in a thread of their own, an install by the loop)
    state.updates = updater(state, launched)
    # (a look gives way once an update is asked for: what can wait is left to the next)
    fetch.hurried = state.updates.under_way
    kept = update.read_state(state.updates.folder)
    # (started anew by an update: the port it had, paused as it was, and no second tab)
    before = kept.get("port") if "--again" in arguments and kept.get("coming") is True else None
    before = before if isinstance(before, int) and 1024 <= before <= 65535 else None
    if kept.get("coming"):
        update.write_state(state.updates.folder, coming=False)
        state.held = before is not None and kept.get("paused") is True
    state.updates.start()
    port = page_port()
    server = start_page(state, port, before)
    if server:
        print(words["page"] % page.address(server))
    else:
        print(words["no page"] % (port, min(port + page.TRIES, 65536) - 1))
    print()
    if server and opens_page() and server.port != before:
        try:
            webbrowser.open(page.address(server))
        except (webbrowser.Error, OSError):
            pass
    # (Quit pressed while a look runs ends it as Ctrl+C would)
    state.interrupt = _thread.interrupt_main
    heard = signal.getsignal(signal.SIGINT)
    try:
        try:
            keep_looking(state, state.every, words)
        finally:
            # (from here on one more Ctrl+C, or a Quit's that came late, does not break the end off;
            # one that comes before this line replaces the first, and is caught as it would be)
            signal.signal(signal.SIGINT, signal.SIG_IGN)
    except KeyboardInterrupt:
        show(words["bye"])
        return 0
    except Restart:
        if launched:
            update.write_state(state.updates.folder, coming=True, port=server.port if server else None, paused=state.paused())
            show(words["update restart"])
            return update.RESTART
        show(words["update again"])
        return 0
    finally:
        state.updates.stop()
        # (a run of the AI under way stopped, its record written as stopped where it can be in a moment)
        try:
            state.ai.quit()
        except Exception:
            pass
        INSTANCE.unlink(missing_ok=True)
        signal.signal(signal.SIGINT, heard)


def evaluate(state, given, words, force=False):
    """What came of the advice, worked out anew when the addon's saved settings changed (or `force`):
    learn.evaluate's table for Companion.lua, None when nothing changed. Never a look's failure: what
    goes wrong is a line in the window, and what was there stays."""
    global LEARNER
    try:
        if LEARNER is None:
            LEARNER = learn.Learner(fetch.DATABASE)
        report, notes = LEARNER.run(given, time.time(), force)
    except Exception as error:
        report, notes = None, [words["learn failed"] % unnamed(f"{type(error).__name__}: {error}")]
    for note in notes:
        show(f"       {note}")
    read = last_read()
    if read:
        state.read_now(read)
    if not report:
        return None
    seen = report["page"]
    show(f"       {words['learned'] % (seen['lines'], seen['decided'], seen['settled'], seen['uncertain'], seen['open'])}")
    state.learned_now(seen)
    return report["lua"]


def keep_looking(state, every, words, run=look):
    """looks, waits, looks again, until the program is ended (KeyboardInterrupt: Ctrl+C, or Quit on
    the page); `run` is the look"""
    learned = evaluate(state, read_rules(), words, force=True)
    # (the page's statistics from what the store holds, at once: the first look may take minutes)
    market_stats(state, words)
    while True:
        started = time.time()
        given = read_rules()
        if not state.looking(started, given):
            raise KeyboardInterrupt
        # (while it looks the addon is not to think it late)
        write_beat(started, started + LOOKING, every, rules=given, learned=learned, advice=read_advice(), read=last_read(), hours=hours_lua(),
                   event=read_event(), items=read_items(), calendar=read_calendar(), wanted=research_wanted(), research=research_beat(getattr(state, "ai", None)),
                   flips=flips_lua(), fine=fine_lua())
        clock =time.strftime("%H:%M", time.localtime(started))
        show(f"{clock}  {words['looking']}", stay=False)
        result = run()
        log(result[3], started)
        sentence = said(result, words)
        next_at = next_look(started, every, time.time())
        # (the page is shown no folder of this computer, the window and the log are)
        state.looked(started, result[0], unnamed(sentence), next_at, fetch.tsm_seen, fetch.profile_seen, said_args(result, unnamed))
        show(f"{clock}  {sentence}")
        priced = tsm_said(result[3], words)
        if priced:
            show(f"       {priced}")
        # (the page's statistics anew: what Data.lua was just written from, or as they were)
        market_stats(state, words)
        # (the AI's market forecast, when its schedule says one is due and new lists came in: it runs on
        # in a thread of its own; not while an update waits for this look's end: the run would keep it off)
        if not (state.updates and state.updates.under_way()):
            ai_tick(state)
        # (what the rest watches is taken before the saved settings are read: what the game writes
        # after that is a glance's, what it wrote before is this reading's)
        watch = watching(state, words)
        # (the game writes its saved settings at logout and /reload: read when they changed)
        learned = evaluate(state, given, words) or learned
        # (the hours of the day anew, with the lists just counted and the items just read)
        day_hours(state, words, True)
        # (the jump log's figures for the game anew, with the lists just read into it)
        flips_found(state, words)
        # (the fine history for the game anew, with the lists just read; after the log: its candidates)
        fine_found(state, words)
        if watch:
            # (what this reading found held or could not keep: a glance's, once it settled)
            watch.again(pending())
        learned = rest(state, next_at, time.time(), every, words, learned, watch)


def ai_said(text):
    """a line of the companion's own AI (ai.py: never a key, never what a provider sent), in the window
    and the log; the loop's passing line ("Next look at ...") drawn again under it"""
    passing = PASSING
    _draw(f"{time.strftime('%H:%M')}  {text}", True)
    if passing:
        _draw(passing, False)
    log(text + "\n", time.time())


def ai_tick(state):
    """the AI's schedule looked at after a look (ai.Runner.tick); never a look's failure"""
    runner = getattr(state, "ai", None)
    if runner is None:
        return
    try:
        runner.tick()
    except Exception as error:
        show(f"       AI: the schedule could not be looked at ({type(error).__name__}).")


def unnamed(text):
    """text with the folders of this program and of the user left out, the file names kept"""
    for folder, put in ((fetch.HERE, ""), (fetch.HERE.parent, ""), (Path.home(), "~\\")):
        # (either slash, and the doubled backslashes of a path Python quotes)
        path = r"[\\/]+".join(re.escape(part) for part in re.split(r"[\\/]+", str(folder)) if part)
        text = re.sub(path + r"[\\/]+", lambda _: put, text, flags=re.I)
        # (the folder named alone: by its own name)
        text = re.sub(path, lambda _: folder.name or put, text, flags=re.I)
    return text


def rest(state, next_at, at, every, words, learned=None, watch=None):
    """The wait after a look that ended `at`: till `next_at`, or till the page asks for a look now.
    Paused, it waits till resumed, and the beat promises no look meanwhile (next = at); resumed after
    `next_at`, it looks at once. learned: what the beat carries of what came of the advice. watch: what
    it watches meanwhile (a Watch; None: nothing), and glances at every WATCH_SECONDS, paused or not.
    Returns what came of the advice as the beat carries it now (a glance may have worked it out anew)."""
    held, owed = None, False
    # (a look is over, and all that follows one: the version that runs has come up)
    if state.updates:
        state.updates.came_up()
    while True:
        now_held = state.paused()
        if now_held != held:
            held = now_held
            if not held:
                next_at = max(next_at, time.time())
            given = read_rules()
            write_beat(at, at if held else next_at, every, rules=given, learned=learned, advice=read_advice(), read=last_read(), hours=hours_lua(),
                       event=read_event(), items=read_items(), calendar=read_calendar(), wanted=research_wanted(), research=research_beat(getattr(state, "ai", None)),
                       flips=flips_lua(), fine=fine_lua())
            state.waiting(None if held else next_at, given)
            coming = words["paused"] if held else words["next"] % time.strftime("%H:%M", time.localtime(next_at))
            show(f"       {coming}", stay=False)
            title(f"{words['title']} - {coming}")
            # (waited by the steady clock, and till the clock's next_at: a computer that slept looks
            # when it wakes, one whose clock was set back does not wait longer)
            until = time.monotonic() + (next_at - time.time())
        why = state.wait(until, held, next_at, watch and state.steady() + watch.due())
        if why == "quit":
            raise KeyboardInterrupt
        if why in ("time", "look"):
            return learned
        if why == "update":
            if state.updates.work(lambda: state.quitting):
                # (the open page asks every two seconds: it is to see that the program starts anew)
                until = time.monotonic() + SEEN_SECONDS
                while not state.quitting and time.monotonic() < until:
                    time.sleep(0.1)
                if state.quitting:
                    # (Quit pressed while the files were changed, or since: it ends, and is not started anew)
                    show(words["update installed"])
                    raise KeyboardInterrupt
                raise Restart
            show(f"       {coming}", stay=False)
        if why == "watch":
            learned, owed, said = glance(state, watch, words, (at, at if held else next_at, every), learned, owed)
            if said:
                # (the line of what comes next shown again under what the glance said)
                show(f"       {coming}", stay=False)


def _mark(path):
    """a file's (modification time, size), None when it is not there or cannot be told (os.stat only)"""
    try:
        found = os.stat(path)
    except OSError:
        return None
    return found.st_mtime_ns, found.st_size


class Watch:
    """What the rest between two looks watches: the addon's saved settings the learner reads (found
    when made and every FIND_EVERY steps; between, os.stat only), the AI's advice (ADVICE) and its event
    advice (EVENT). step() tells what changed since: "saved" once saved settings that changed stayed as
    they are SETTLE_SECONDS (by `steady`, the steady clock), "advice" and "event" at once (each is put in
    its place whole)."""

    def __init__(self, steady=time.monotonic):
        self.steady = steady
        self.files = learn.saved_files()
        self.saved, self.advice, self.event = self._saved(), _mark(ADVICE), _mark(EVENT)
        # (the AI's item recommendations, ITEM_AI: "items" when they changed)
        self.items = _mark(ITEM_AI)
        # (the kept calendar, CALENDAR: "calendar" when it changed; the beat is written anew, no line said)
        self.calendar = _mark(CALENDAR)
        # (the AI's research notes, RESEARCH: "research" when they changed; the beat anew (its keys wanted), no line said)
        self.research = _mark(RESEARCH)
        # (the saved settings' marks that changed, and since when they are so; None: none changed)
        self.settling = None
        self.steps = 0
        # (how often in a row files not taken in were tried again: again())
        self.tries = 0

    def _saved(self):
        return {str(path): _mark(path) for path in self.files}

    def due(self):
        """seconds till the next step: changed saved settings are looked at again when they settled"""
        return SETTLE_SECONDS if self.settling else WATCH_SECONDS

    def again(self, pending):
        """Files a glance found changed and did not take in (held, or not kept: learn.Learner.pending):
        taken as changed once more, to be read when they settled again; AGAIN_MOST times in a row at
        most (then they wait for the next look). None pending: the count begins anew. Returns whether
        they are tried again."""
        if not pending:
            self.tries = 0
            return False
        if self.tries >= AGAIN_MOST:
            return False
        self.tries += 1
        for name in pending:
            if name in self.saved:
                # (a mark no file has: the next step finds it changed)
                self.saved[name] = "again"
        return True

    def step(self):
        """what changed since the last step: a set of "saved", "advice", "event" and "items" (empty: nothing)"""
        changed = set()
        advice = _mark(ADVICE)
        if advice != self.advice:
            self.advice = advice
            changed.add("advice")
        event = _mark(EVENT)
        if event != self.event:
            self.event = event
            changed.add("event")
        items = _mark(ITEM_AI)
        if items != self.items:
            self.items = items
            changed.add("items")
        coming = _mark(CALENDAR)
        if coming != self.calendar:
            self.calendar = coming
            changed.add("calendar")
        research = _mark(RESEARCH)
        if research != self.research:
            self.research = research
            changed.add("research")
        self.steps += 1
        if self.steps % FIND_EVERY == 0:
            # (a file new meanwhile has no mark yet: it is found changed)
            self.files = learn.saved_files()
        saved = self._saved()
        if saved == self.saved:
            self.settling = None
        elif self.settling and self.settling[0] == saved and self.steady() - self.settling[1] >= SETTLE_SECONDS:
            self.saved, self.settling = saved, None
            changed.add("saved")
        elif not self.settling or self.settling[0] != saved:
            # (changed anew, or still being written: it has to stay so from now)
            self.settling = (saved, self.steady())
        return changed


def watching(state, words):
    """what the rest after a look watches (a Watch), as the files are now; None when config.json says
    "watch": false, or they cannot be told (said in a line: the kind of failure only)"""
    if not watches():
        return None
    try:
        return Watch(state.steady)
    except Exception as error:
        show(f"       {words['watch failed'] % type(error).__name__}")
        return None


def last_read():
    """the learner's last reading of the addon's saved settings (learn.Learner.read), None before one"""
    read = getattr(LEARNER, "read", None)
    return read if isinstance(read, dict) else None


def pending():
    """the saved settings files the learner's last run found changed and did not take in (held, or not
    kept: learn.Learner.pending), as text; None when it cannot tell"""
    files = getattr(LEARNER, "pending", None)
    return files if isinstance(files, set) else None


def config_houses(path=fetch.CONFIG):
    """[(key, id)] of config.json's houses as fetch.setup resolves them ("Normal-Alliance", 111), in its
    order, the player's own first; none when it does not read (credentials.json is not read for this)"""
    try:
        given = markets.read_config(path).get("houses")
    except (OSError, ValueError, AttributeError):
        return []
    found = []
    for entry in given if isinstance(given, list) else ():
        known_house = THE_GAME.house(entry)
        if known_house is not None:
            house = (known_house.key, known_house.id)
            if house not in found:
                found.append(house)
    return found


def player_items(journal, ledger, houses, most=HOURS_ITEMS):
    """[(house key, item ID as text)]: the items of the journal's lines at the houses given (the tips
    are lines too), the last traded first, `most` at most. The ledger names no house: its purchases and
    sales count for the one house when there is one only, else only for an item the journal has at a
    house already (its time then that house's too). Gear with an ending (a key "id:bonus") is left out:
    its profile is of that ending, and Companion.lua's items are plain item IDs."""
    keys = {key for key, _ in houses}
    last = {}
    for line in map(learn.parse_line, journal):
        if line and line.house in keys and re.fullmatch(r"\d+", line.key):
            last[line.house, line.key] = max(last.get((line.house, line.key), 0), line.at)
    for entry in map(learn.parse_entry, ledger):
        if not entry or entry.id <= 0:
            continue
        for key, _ in houses:
            pair = (key, str(entry.id))
            if len(houses) == 1 or pair in last:
                last[pair] = max(last.get(pair, 0), entry.at)
    return [pair for pair, _ in sorted(last.items(), key=lambda kept: (-kept[1], kept[0]))][:most]


def lua_value(value):
    """a table of day_hours as Lua's text: dicts as tables (names as such, whole numbers and other
    words as [keys]), lists and tuples as lists, whole numbers, true, words quoted (learn.lua_string).
    ValueError for anything else (None, false, a number not whole and finite)."""
    if isinstance(value, dict):
        fields = []
        for key, each in value.items():
            if isinstance(key, int) and not isinstance(key, bool):
                fields.append(f"[{key}] = {lua_value(each)}")
            elif learn.lua_name(key):
                fields.append(f"{key} = {lua_value(each)}")
            else:
                fields.append(f"[{learn.lua_string(key)}] = {lua_value(each)}")
        return "{" + ", ".join(fields) + "}"
    if isinstance(value, (list, tuple)):
        return "{" + ", ".join(lua_value(each) for each in value) + "}"
    if value is True:
        return "true"
    if isinstance(value, int) and not isinstance(value, bool):
        return str(value)
    if isinstance(value, float) and math.isfinite(value):
        return str(round(value))
    if isinstance(value, str):
        return learn.lua_string(value)
    raise ValueError("no such value in hours")


def day_hours(state, words, look, now=None):
    """The hours of the day for Companion.lua (hours.py), kept in HOURS: at a look (look True) worked out
    anew, the houses of config.json as a whole and the player's items (player_items); at a glance only
    the items of the player new since (nothing read again when the items are the same). A glance never
    reads a house as a whole (seconds): with nothing kept from a look (none yet, it failed, or the houses
    of config.json changed) it works out the items alone, and the house's "all" waits for the next look.
    On the learner's store, read only. Never a look's or a glance's failure: what goes wrong is a line
    with its kind, and what was there stays, whole."""
    global HOURS
    database = getattr(LEARNER, "database", None)
    if database is None:
        return
    now = time.time() if now is None else now
    try:
        store = Store.read_only(database)
    except FileNotFoundError:
        return
    except Exception as error:
        show(f"       {words['hours failed'] % type(error).__name__}")
        return
    try:
        houses = switched_houses(getattr(LEARNER, "config", fetch.CONFIG))
        if not houses:
            HOURS = None
            return
        chosen = player_items(store.journal(), store.ledger(), houses)
        kept = HOURS if HOURS and not look and HOURS["houses"].keys() == dict(houses).keys() else None
        if kept and kept["chosen"] == chosen:
            return
        if kept:
            parts, items, at = kept["houses"], kept["items"], kept["at"]
        else:
            parts, items, at = {}, {}, int(now)
            for key, house in houses:
                seen = store.profile_seen(house)
                # (the house as a whole reads every line: at a look only, and once it could name something)
                whole = curve = None
                if look and seen["measured_days"] >= hours.LEAST_DAYS:
                    profile = store.house_profile(house)
                    whole = hours.house_hours(profile)
                    # (the day curve on its own: an odd profile leaves it out, never the rest)
                    try:
                        curve = hours.day_curve(profile)
                    except Exception as error:
                        show(f"       {words.get('curve failed', TEXTS['curve failed']) % type(error).__name__}")
                parts[key] = {"id": house, "days": int(seen["days"]), "measured_days": int(seen["measured_days"]), "all": whole,
                              "curve": curve}
        ids = dict(houses)
        items = {pair: items[pair] if pair in items else hours.item_finding(store.day_profile(ids[pair[0]], pair[1])) for pair in chosen}
        found = {"at": at, "houses": parts, "chosen": chosen, "items": items}
        # (all of it worked out before any of it is kept: what fails leaves what was there whole)
        lua, shown = _hours_table(found, now)
        HOURS = dict(found, lua=lua, page=shown)
        state.hours_now(shown)
    except Exception as error:
        show(f"       {words['hours failed'] % type(error).__name__}")
    finally:
        store.close()


def history_days(path=fetch.CONFIG):
    """the days of history Data.lua carries, by config.json ("history_days", as fetch.write_data takes it)"""
    try:
        days = markets.read_config(path).get("history_days", 30)
    except (OSError, ValueError, AttributeError):
        days = 30
    return days if isinstance(days, int) and not isinstance(days, bool) and days > 0 else 30


def market_stats(state, words, now=None):
    """The market's statistics for the page (stats.snapshot), worked out at start and after a look:
    of the houses of config.json, on the learner's store, read only (the outlook's figures those
    Data.lua was just written from, fetch.market_seen, where there are such). Never a look's failure:
    what goes wrong is a line with its kind, the page says the statistics are not to be had and shows
    the last it had."""
    database = getattr(LEARNER, "database", None)
    if database is None:
        return
    now = int(time.time() if now is None else now)
    config = getattr(LEARNER, "config", fetch.CONFIG)
    # (the Retail realms' statistics, each of its own store: never Forever's failure)
    owned = getattr(state, "markets", None)
    if owned is not None:
        try:
            owned.stats_all(now, history_days(config))
        except Exception as error:
            show(f"       {words['stats failed'] % type(error).__name__}")
    # (the houses switched on in the page where it has a choice of them; config.json's else, as ever)
    houses = forever_houses(config, owned.folder) if owned is not None else config_houses(config)
    try:
        state.stats_now(stats.snapshot(database, houses, now, history_days(config), fetch.market_seen))
    except FileNotFoundError:
        # (no store yet: nothing to show, and nothing went wrong)
        return
    except Exception as error:
        state.stats_failed(type(error).__name__, now)
        show(f"       {words['stats failed'] % type(error).__name__}")


def switched_houses(path=fetch.CONFIG):
    """[(key, id)] of Forever's houses switched on, by config.json's path: the page's choice in the data
    folder beside it (forever_houses) once there is one, else config.json's, as ever. What Companion.lua
    carries (the hours, the flips, the fine figures) goes by these, as the page, the fetch and the MCP server do."""
    return forever_houses(path, Path(path).parent / "data")


def forever_houses(path, folder):
    """[(key, id)] of Forever's houses switched on: the page's choice (folder's forever.json) once there
    is one, else config.json's (config_houses), as fetch.setup takes them"""
    try:
        chosen = markets.forever_on(folder)
    except markets.FileTrouble:
        chosen = None
    if chosen is None:
        return config_houses(path)
    try:
        config = markets.read_config(Path(path))
    except (OSError, ValueError):
        config = {}
    found = markets.forever_market(config if isinstance(config, dict) else {}, fetch.HERE, folder)
    return [(house.key, house.id) for house in found.houses] if found else []


class NoAccess(fetch.ApiError):
    """a request to Blizzard before there is an access that can be read (the page asks for it)"""


class Markets:
    """The page's side of the markets (page.State.markets): which houses and realms are switched on
    (GET /markets), the settings of both games (GET /settings, POST /settings/...), the search of a
    region's realms (GET /realms: the only request to Blizzard the page starts, on the player's search,
    and the realm's auction house when one is added), and of each Retail realm its statistics and its
    Items view, of its own store. Realm names come only from the region's realm list kept in the data
    folder and go nowhere but the page. config.json is never written."""

    def __init__(self, here=None, folder=None, config=None, credentials=None, api=None):
        self.here, self.folder = Path(here or fetch.HERE), Path(folder or fetch.DATA)
        self.config_path, self.credentials = Path(config or fetch.CONFIG), Path(credentials or fetch.CREDENTIALS)
        # (an Api of the tests' stub; else one made of the access (credentials.json, else access.py's) for the
        # region asked. make: what makes the Api a typed access is checked with, None: api.Api; the tests' stub)
        self.api, self.make, self.lock = api, None, threading.Lock()
        self.stats, self.pages = {}, {}

    def config(self):
        try:
            found = markets.read_config(self.config_path)
        except (OSError, ValueError):
            return {}
        return found if isinstance(found, dict) else {}

    def _api(self, region):
        if self.api is not None:
            return self.api
        if not self.credentials.exists():
            # (the access the page keeps)
            kept = access.kept(self.folder)
            if kept is None:
                raise NoAccess("The Blizzard access is missing")
            api = fetch.Api(*kept, region)
            api.heard = access.hearer(self.folder, *kept)
            return api
        try:
            given = json.loads(self.credentials.read_text(encoding="utf-8"))
            return fetch.Api(given["client_id"], given["client_secret"], region)
        except (OSError, ValueError, KeyError, TypeError):
            raise fetch.ApiError("credentials.json is missing or not as it should be") from None

    def first_setup(self):
        """GET /setup: how far the first setup is: {"config": whether config.json is there (region and houses are
        then its affair), "access": a word of access.STATES (never the access itself), "region": the one that
        counts or None, "houses": whether a house or realm is chosen, "games": the games whose folder is there,
        "done"}. fetch.setup goes by the same: what is not done here is fetch.NotSetUp there; but for an access
        Blizzard refused, which every look tries again (given a token it is checked)."""
        config, region = self.config_path.exists(), self.config().get("region")
        try:
            houses = config or bool(forever_houses(self.config_path, self.folder)) or any(
                each.enabled for each in markets.retail_markets(self.here, self.folder))
        except markets.FileTrouble:
            houses = False
        state = access.state(self.credentials, self.folder)
        there = markets.game_folders(self.here)
        games = [name for name in (forever.GAME, markets.retail.GAME) if there.get(name) is not None and there[name].is_dir()]
        return {"config": config, "access": state, "region": region if isinstance(region, str) else None, "houses": houses,
                "games": games, "done": state in ("file", "set", "unchecked") and houses and bool(config or region)}

    def _kept(self, region, language="en"):
        """the region's realm list as kept in a language ([{"id", "name", "slug"}]; no request): the page's
        language's, else the other's; [] without one"""
        for each in (language, "en" if language == "de" else "de"):
            try:
                kept = markets._read(markets._index_path(self.folder, region, each), cache=True) or {}
            except ValueError:
                return []
            realms = kept.get("realms") if isinstance(kept.get("realms"), list) else []
            found = [one for one in map(markets._realm, realms) if one]
            if found:
                return found
        return []

    def _names(self, region, language="en"):
        """{realm number: name} of the region's realm list as kept, in the page's language where it is"""
        return {each["id"]: each["name"] for each in self._kept(region, language)}

    def _slugs(self, region):
        """{realm number: slug} of the region's realm list as kept (the slug is the same in every language)"""
        return {each["id"]: each["slug"] for each in self._kept(region)}

    def _region(self):
        """the region of the Retail list, else config.json's (when it is one), else eu"""
        try:
            region = markets.chosen(self.folder)[0]
        except markets.FileTrouble:
            region = None
        given = self.config().get("region")
        return region or (given.lower() if isinstance(given, str) and given.lower() in markets.retail.REGIONS else "eu")

    def _realms(self, shared=False, language="en"):
        """the Retail realms listed: [{"market", "key", "number", "name", "on"[, "shared"]}]; the name that
        of the realm the player picked it by, None when none is known (the page says "Realm <number>")"""
        listed = markets.retail_markets(self.here, self.folder)
        if not listed:
            return []
        region = listed[0].region
        names, picks = self._names(region, language), markets.picked(self.folder)
        found = []
        for each in listed:
            house = each.houses[0]
            picked = picks.get(house.id)
            entry = {"market": each.name, "key": house.key, "number": house.id, "name": names.get(picked) if picked else None, "on": each.enabled}
            if shared:
                entry["shared"] = sorted(names[number] for number in markets.members(self.folder, region, house.id)
                                         if number != picked and number in names)
            found.append(entry)
        return found

    def overview(self, language="en"):
        """GET /markets: {"forever": {"houses": [keys switched on]}, "retail": {"realms": [...]}}"""
        retail_part = {"realms": []}
        try:
            retail_part["realms"] = self._realms(language=language)
        except markets.FileTrouble:
            retail_part["problem"] = "unreadable"
        return {"forever": {"houses": [key for key, _ in forever_houses(self.config_path, self.folder)]}, "retail": retail_part}

    def settings(self, language="en"):
        """GET /settings: Forever's houses as a table (rows the modes, the sides in turn, each with its
        tick: the page's file, else config.json's houses), the Retail realms listed, the region, a file that
        cannot be read ({"unreadable": its name})"""
        problems, keys = [], None
        try:
            keys = markets.forever_on(self.folder)
        except markets.FileTrouble:
            problems.append("forever.json")
        from_config = keys is None
        on = set(markets.config_keys(self.config()) if keys is None else keys)
        rows = []
        for mode in forever.MODES:
            cells = []
            for side in forever.SIDES:
                key = f"{mode}-{side}"
                cells.append({"key": key, "on": key in on} if forever.house_id(key) is not None else None)
            rows.append({"mode": mode, "cells": cells})
        try:
            realms = self._realms(shared=True, language=language)
        except markets.FileTrouble:
            problems.append("retail.json")
            realms = []
        return {"forever": {"sides": list(forever.SIDES), "rows": rows, "from_config": from_config},
                "retail": {"region": self._region(), "regions": list(markets.retail.REGIONS), "realms": realms,
                           "most": markets.MOST_REALMS, "listed_most": markets.MOST_LISTED},
                "unreadable": problems}

    def search(self, region, text, language="en"):
        """GET /realms: the region's realms whose name holds the text ({"hits": [{"id", "name", "slug"}]});
        the region's list asked of Blizzard when it is not kept or older than a week (locale of the page's
        language). {"problem": "lookup", "message"} when it cannot be had."""
        locale = "de_DE" if language == "de" else "en_GB"
        try:
            hits = markets.search(markets.index(self._api(region), region, self.folder, locale), text)
        except NoAccess:
            return {"problem": "noaccess", "hits": []}
        except fetch.ApiError as error:
            return {"problem": "lookup", "message": str(error), "hits": []}
        except markets.FileTrouble as error:
            return {"problem": "unwritable", "message": str(error), "hits": []}
        return {"problem": None, "hits": hits}

    def change(self, action, given):
        """POST /settings/<action>: house {key, on}; add {region, id} (a realm of the list the search kept:
        its auction house asked of Blizzard); remove {number}; switch {number, on}; aside {name}; access {id, secret}
        (access.save: one token request; problem refused, unreachable, unsaved, or file: credentials.json is there); forget {};
        region {region} (the first setup's; problem file: config.json is there). {"done", "problem"[,
        "message", "name", "on"]}: problem limit (MOST_REALMS on: the realm added switched off, or not
        switched on), listed (MOST_LISTED listed), region (a realm of another region while the list is not
        empty), unreadable (its name), unwritable, lookup (with its message), bad. Each change reads and writes
        its file under markets.py's own lock; the requests to Blizzard of an addition are made before it,
        holding nothing (they may take minutes)."""
        try:
            if action == "house":
                markets.switch_house(self.folder, given["key"], given["on"] is True, self.config())
            elif action == "add":
                # (by the realm's number alone: its slug from the region's realm list kept, which the search made)
                region = given["region"]
                held = markets.chosen(self.folder)
                if held[0] and held[0] != region and held[1]:
                    raise markets.RegionLocked("the list is of another region")
                slug = self._slugs(region).get(given["id"])
                if slug is None:
                    return {"done": False, "problem": "bad"}
                number, _ = markets.connected(self._api(region), region, slug, self.folder)
                on = markets.add_realm(self.folder, region, number, given["id"])
                return {"done": True, "problem": None if on else "limit", "on": on}
            elif action == "remove":
                markets.remove_realm(self.folder, given["number"])
            elif action == "switch":
                markets.switch_realm(self.folder, given["number"], given["on"] is True)
            elif action == "aside":
                markets.set_aside(self.folder, given["name"])
            elif action in ("access", "forget"):
                # (credentials.json is the player's own: while it is there it counts, and nothing is kept beside it)
                if self.credentials.exists():
                    return {"done": False, "problem": "file", "name": "credentials.json"}
                if action == "forget":
                    access.forget(self.folder)
                else:
                    found = access.save(self.folder, given["id"].strip(), given["secret"].strip(), self._region(), self.make)
                    if found in ("refused", "unreachable"):
                        return {"done": False, "problem": found}
            elif action == "region":
                if self.config_path.exists():
                    return {"done": False, "problem": "file", "name": "config.json"}
                markets.write_setup(self.folder, region=given["region"])
            else:
                return {"done": False, "problem": "bad"}
        except markets.TooManyListed:
            return {"done": False, "problem": "listed"}
        except markets.TooMany:
            return {"done": False, "problem": "limit"}
        except markets.RegionLocked:
            return {"done": False, "problem": "region"}
        except markets.Unreadable as error:
            return {"done": False, "problem": "unreadable", "name": str(error).split(" ")[0]}
        except markets.Unwritable as error:
            return {"done": False, "problem": "unwritable", "message": str(error)}
        except access.Unsaved:
            return {"done": False, "problem": "unsaved"}
        except NoAccess:
            return {"done": False, "problem": "noaccess"}
        except fetch.ApiError as error:
            return {"done": False, "problem": "lookup", "message": str(error)}
        except (ValueError, KeyError, TypeError):
            return {"done": False, "problem": "bad"}
        return {"done": True, "problem": None}

    def stats_all(self, now, days):
        """the statistics of each Retail realm switched on (stats.snapshot of its store; fetch.retail_seen's
        figures where the look wrote them), kept for GET /stats?market="""
        try:
            listed = [each for each in markets.retail_markets(self.here, self.folder) if each.enabled]
        except markets.FileTrouble:
            return
        found = {}
        for each in listed:
            house = each.houses[0]
            seen = fetch.retail_seen.get(each.name, {}).get("market")
            try:
                found[each.name] = json.dumps({"failed": None, "stats": stats.snapshot(each.database, [(house.key, house.id)], now, days, seen)},
                                              allow_nan=False).encode()
            except FileNotFoundError:
                found[each.name] = b'{"failed": null, "stats": null}'
            except Exception as error:
                found[each.name] = json.dumps({"failed": {"at": now, "kind": type(error).__name__}, "stats": None}).encode()
        with self.lock:
            self.stats = found

    def stats_body(self, name):
        """GET /stats?market=: a Retail realm's statistics as kept; None for no such market"""
        with self.lock:
            return self.stats.get(name)

    def items(self, name):
        """the Items view of a Retail realm (mcp_server.ItemPages on its own store, without the AI's
        parts); None for no such market"""
        try:
            listed = {each.name: each for each in markets.retail_markets(self.here, self.folder)}
        except markets.FileTrouble:
            return None
        found = listed.get(name)
        if found is None:
            return None
        import mcp_server

        with self.lock:
            if name not in self.pages:
                self.pages[name] = mcp_server.ItemPages(mcp_server.Places(
                    None, found.database, None, None, None, None, found.data_lua, None, None, None, None, None, None,
                    found.houses, found.region))
            return self.pages[name]


def _hours_table(found, now, most=HOURS_BYTES):
    """(day_hours' findings as Lua's text for Companion.lua, what the page shows of them). Over `most`
    bytes, the items traded longest ago are left out till it is not (found counts those carried)."""
    table = {
        "at": found["at"], "clock": "local", "utc_offset": int(time.localtime(now).tm_gmtoff or 0),
        "need": {"days": hours.LEAST_DAYS, "weekday": hours.ITEM_DAYS["weekday"], "weekend": hours.ITEM_DAYS["weekend"],
                 "gone_weekday": hours.GONE_DAYS["weekday"], "gone_weekend": hours.GONE_DAYS["weekend"]},
        "houses": {},
    }
    for key, part in found["houses"].items():
        house = {"id": part["id"], "days": part["days"], "measured_days": part["measured_days"],
                 "chosen": sum(each == key for each, _ in found["chosen"]), "found": 0}
        if part["all"]:
            house["all"] = dict(rough=True, **part["all"])
        if part.get("curve"):
            house["curve"] = part["curve"]
        house["items"] = {}
        table["houses"][key] = house
    for key, item in sorted(found["items"], key=lambda pair: (pair[0], int(pair[1]))):
        if found["items"][key, item] and key in table["houses"]:
            table["houses"][key]["items"][int(item)] = found["items"][key, item]
    text = lua_value(table)
    if len(text.encode("utf-8")) > most:
        # (each item's part as written: "[id] = {...}" and the ", " between)
        over = len(text.encode("utf-8")) - most
        for key, item in reversed(found["chosen"]):
            if over <= 0:
                break
            carried = table["houses"].get(key, {}).get("items", {})
            if int(item) in carried:
                over -= len(f"[{item}] = {lua_value(carried.pop(int(item)))}, ".encode("utf-8"))
        text = lua_value(table)
    shown = {"chosen": 0, "found": 0, "days": 0, "need": hours.LEAST_DAYS}
    for house in table["houses"].values():
        house["found"] = sum(hours.named(finding) for finding in house["items"].values())
        shown["chosen"] += house["chosen"]
        shown["found"] += house["found"]
        shown["days"] = max(shown["days"], house["measured_days"])
    return lua_value(table), shown


def hours_lua():
    """what Companion.lua carries of the hours of the day now (day_hours), None before or when there is
    none to be had (never a failure: the rest of Companion.lua does not wait on it)"""
    lua = HOURS.get("lua") if isinstance(HOURS, dict) else None
    return lua if isinstance(lua, str) and lua else None


def config_region(path=fetch.CONFIG):
    """config.json's region ("eu"), None when it does not read"""
    try:
        region = markets.read_config(path).get("region")
    except (OSError, ValueError, AttributeError):
        return None
    return region if isinstance(region, str) else None


def flips_found(state, words, now=None):
    """The jump log's figures for the game (jumps.house_findings, the rule the app's Flips view shows), worked
    out after a look and kept in FLIPS: per house of config.json whether the log is built (done), and of its
    items with counted jumps in 90 days their figures as jumps.beat_text writes them, plain item IDs only,
    nothing of any character or realm. On the learner's store, read only. Never a look's failure: what goes
    wrong is a line with its kind, and what was there stays, whole."""
    global FLIPS
    database = getattr(LEARNER, "database", None)
    if database is None:
        return
    now = int(time.time() if now is None else now)
    try:
        store = Store.read_only(database)
    except FileNotFoundError:
        return
    except Exception as error:
        show(f"       {words.get('flips failed', TEXTS['flips failed']) % type(error).__name__}")
        return
    try:
        config = getattr(LEARNER, "config", fetch.CONFIG)
        houses = switched_houses(config)
        if not houses:
            FLIPS = None
            return
        region, days = config_region(config), history_days(config)
        sells_fast = jumps.rules_now(learn.RULES_LUA, RULES).get("sells_fast", jumps.SELLS_FAST)
        own = player_items(store.journal(), store.ledger(), houses, most=None)
        found = {key: jumps.house_findings(store, house, now, region, days, sells_fast) for key, house in houses}
        FLIPS = {"lua": _flips_table(found, own, now), "picks": _flip_picks(found, own)}
    except Exception as error:
        show(f"       {words.get('flips failed', TEXTS['flips failed']) % type(error).__name__}")
    finally:
        store.close()


def _flips_table(found, own, now, most=FLIPS_ITEMS, most_bytes=FLIPS_BYTES):
    """house_findings' of each house ({key: findings}) as Lua's text for Companion.lua: {at, clock, houses =
    {[key] = {done, items = {[item ID] = "beat_text"}}}}; a house whose log is still being built (or has none)
    carries no items. Each house's items `most` at most and `most_bytes` at most (its items' part as written),
    a house's bounds its own: kept by their order (the candidates by their flip potential, the player's own
    items (own: [(house key, item)], the last traded first), the most jumps in 90 days, the newest last
    jump), the rest left out from the end"""
    mine = {pair: place for place, pair in enumerate(own)}
    table = {"at": now, "clock": "local", "utc_offset": int(time.localtime(now).tm_gmtoff or 0), "houses": {}}
    for key, f in found.items():
        done = f["mark"] is not None and not f["building"]
        table["houses"][key] = {"done": True} if done else {}
        items = table["houses"][key]["items"] = {}
        if not done:
            continue
        ranked = _flips_ranked(f, mine, key)
        chosen = [item for item, fig in ranked[:most]]
        for item, fig in ranked[:most]:
            items[int(item)] = jumps.beat_text(fig)
        over = len(lua_value(items).encode("utf-8")) - most_bytes
        for item in reversed(chosen):
            if over <= 0:
                break
            over -= len(f"[{item}] = {lua_value(items.pop(int(item)))}, ".encode("utf-8"))
    return lua_value(table)


def _flips_ranked(f, mine, key):
    """[(item, figures)] of a house's findings, plain item IDs only, in _flips_table's order (the candidates
    by their flip potential, the player's own items (mine: {(house key, item): place}), the most jumps in
    90 days, the newest last jump)"""
    return sorted(((item, fig) for item, fig in f["figures"].items() if re.fullmatch(r"\d{1,10}", item)), key=lambda pair: (
        not pair[1]["cand"], -(pair[1]["potential"] if pair[1]["potential"] is not None else -1), mine.get((key, pair[0]), len(mine)), -pair[1]["j90"],
        -pair[1]["last"]["start"], int(pair[0])))


def _flip_picks(found, own):
    """{house key: {"running": [item], "cand": [item]}} of house_findings' (a house whose log is built): the
    items with a jump running (the newest jump first) and the candidates (in _flips_table's order), for fine_items"""
    mine = {pair: place for place, pair in enumerate(own)}
    picks = {}
    for key, f in found.items():
        if f["mark"] is None or f["building"]:
            continue
        ranked = _flips_ranked(f, mine, key)
        running = sorted(((item, fig) for item, fig in ranked if fig.get("running")), key=lambda pair: -pair[1]["last"]["start"])
        picks[key] = {"running": [item for item, _ in running], "cand": [item for item, fig in ranked if fig["cand"]]}
    return picks


def flips_lua():
    """what Companion.lua carries of the jump log now (flips_found), None before or when there is none"""
    lua = FLIPS.get("lua") if isinstance(FLIPS, dict) else None
    return lua if isinstance(lua, str) and lua else None


def fine_items(characters, traded, picks, house):
    """[item key] of a house whose fine history Companion.lua carries, in the order kept when over the bounds:
    on the player's auctions, with a jump running (FINE_RUNNING at most, the newest first), the flip candidates (FINE_CANDIDATES at most, in
    _flips_table's order), held in bags or bank (the characters written newest first, each in its order),
    then what was traded (traded: player_items', the last traded first); each once, keys of the shape
    Companion.lua's items take only. characters: Store.stock's; picks: _flip_picks' of the house (None
    without a built log)"""
    here = sorted((c for c in characters if c.get("house") == house), key=lambda c: -(c.get("items_at") or c.get("at") or 0))
    order = [line["key"] for c in here for line in c["items"] if (line.get("auctions") or 0) > 0]
    order += (picks or {}).get("running", [])[:FINE_RUNNING] + (picks or {}).get("cand", [])[:FINE_CANDIDATES]
    order += [line["key"] for c in here for line in c["items"] if (line.get("bags") or 0) + (line.get("bank") or 0) > 0]
    order += [item for each, item in traded if each == house]
    return [key for key in dict.fromkeys(order) if isinstance(key, str) and FINE_KEY.fullmatch(key)]


def fine_text(grid, hours, blocks):
    """an item's fine history as Companion.lua carries it (Fine.lua reads it), "H|B": H its FINE_HOURS clock
    hours from grid's hours_from, B its FINE_BLOCKS blocks by grid's bounds, each entry "m,l,h,u" (the usual
    market; copper below it to the lowest market and above it to the highest, empty where 0; the mean units),
    an hour or block without a list (or with a usual market of 0 or less) empty, the empty ones at the end of
    each part left off; blocks None: none written (the house's blocks still filling); None without any"""
    def part(starts, rows):
        found = {row[0]: row for row in rows}
        entries = []
        for start in starts:
            row = found.get(start)
            # (a usual market of 0 or less is no price: as an hour or block without a list, so Fine.lua,
            # strict, reads the rest of the item)
            if row is None or row[1] <= 0:
                entries.append("")
                continue
            _, market, low, high, units = row
            below, above = market - low, high - market
            entries.append(f"{market},{below or ''},{above or ''},{units}")
        while entries and not entries[-1]:
            entries.pop()
        return ";".join(entries)
    hour_starts = [grid["hours_from"] + i * 3600 for i in range(store_module.FINE_HOURS)]
    block_starts = grid["bounds"][:-1]
    h = part(hour_starts, [(at, market, low, high, units) for at, market, low, high, units, _ in hours])
    b = part(block_starts, [(start, market, low, high, units) for start, market, low, high, _, _, units, _, _ in blocks or ()])
    return f"{h}|{b}" if h or b else None


def fine_found(state, words, now=None):
    """The fine history for the game (Store.fine: the last 24 hours by clock hour, the last 7 days by block),
    worked out after a look right after flips_found and kept in FINE: per house of config.json its grid and
    its items' texts (fine_items, fine_text), nothing of any character or realm. On the learner's store, read
    only, one Store.fine a house. Never a look's failure: what goes wrong is a line with its kind, and what was
    there stays, whole."""
    global FINE
    database = getattr(LEARNER, "database", None)
    if database is None:
        return
    now = int(time.time() if now is None else now)
    try:
        store = Store.read_only(database)
    except FileNotFoundError:
        return
    except Exception as error:
        show(f"       {words.get('fine failed', TEXTS['fine failed']) % type(error).__name__}")
        return
    try:
        houses = switched_houses(getattr(LEARNER, "config", fetch.CONFIG))
        if not houses:
            FINE = None
            return
        characters, traded = store.stock(), player_items(store.journal(), store.ledger(), houses, most=None)
        picks = FLIPS.get("picks", {}) if isinstance(FLIPS, dict) else {}
        found = {}
        for key, house in houses:
            chosen = fine_items(characters, traded, picks.get(key), key)
            grid, figures = store.fine(house, chosen)
            # (blocks still being filled: none written, the game keeps the days for the 7 days till they are whole)
            filling = store.blocks_waiting(house, now) > 0
            found[key] = (grid, [(item, dict(figures[item], blocks=[]) if filling else figures[item]) for item in chosen if item in figures])
        FINE = {"lua": _fine_table(found, now)}
    except Exception as error:
        show(f"       {words.get('fine failed', TEXTS['fine failed']) % type(error).__name__}")
    finally:
        store.close()


def _fine_table(found, now, most=FINE_ITEMS, most_bytes=FINE_BYTES):
    """fine_found's of each house ({key: (grid, [(item, Store.fine's figures)] in their order)}) as Lua's text
    for Companion.lua: {at, clock, utc_offset, houses = {[key] = {at (its newest list), hours (the first
    hour's start: each one 3600 seconds after it), blocks ("s0,…,s28": the blocks' starts and the end of the
    last), items = {["key"] = "H|B" (fine_text)}}}}; a house without a list left out. Each house's items
    `most` at most (those with a text) and `most_bytes` at most (its items' part as written), each house's
    bounds its own, the rest left out from the end"""
    table = {"at": now, "clock": "local", "utc_offset": int(time.localtime(now).tm_gmtoff or 0), "houses": {}}
    for key, (grid, figures) in found.items():
        if grid is None:
            continue
        items, chosen = {}, []
        for item, fig in figures:
            if len(chosen) == most:
                break
            text = fine_text(grid, fig["hours"], fig["blocks"])
            if text:
                items[item] = text
                chosen.append(item)
        over = len(lua_value(items).encode("utf-8")) - most_bytes
        for item in reversed(chosen):
            if over <= 0:
                break
            over -= len(f"{lua_value({item: items.pop(item)})[1:-1]}, ".encode("utf-8"))
        table["houses"][key] = {"at": grid["at"], "hours": grid["hours_from"], "blocks": ",".join(str(b) for b in grid["bounds"]), "items": items}
    return lua_value(table)


def fine_lua():
    """what Companion.lua carries of the fine history now (fine_found), None before or when there is none"""
    lua = FINE.get("lua") if isinstance(FINE, dict) else None
    return lua if isinstance(lua, str) and lua else None


def glance(state, watch, words, times, learned, owed=False):
    """One glance between looks (watch.step: the files' size and time only). The saved settings
    changed and settled: read and worked out as after a look (evaluate: never a failure), nothing
    fetched and Data.lua as it is; the advice or event advice set or cleared: passed on. Then
    Companion.lua anew with the look's at, next and every (`times`), the rules, what came of the advice,
    the advice, the event advice and what was read. owed: a beat a glance before could not write (the game held the file): tried again now.
    Returns (learned, whether a beat is still owed, whether a line was shown). A failure is a line
    with its kind only (no folder in it), and nothing else changes."""
    said = False
    try:
        changed = watch.step()
        if not (changed or owed):
            return learned, owed, said
        clock = time.strftime("%H:%M:%S")
        given = read_rules()
        if "saved" in changed:
            before = last_read()
            learned = evaluate(state, given, words) or learned
            # (the player's items new since the look: their hours, the rest as the look left them)
            day_hours(state, words, False)
            # (what was held or not kept just now is read again when it settled anew)
            watch.again(pending())
            read = last_read()
            if read and read != before:
                show(f"{clock}  {words['read'] % read['lines']}")
                said = True
        advice, event, items = read_advice(), read_event(), read_items()
        if "advice" in changed:
            show(f"{clock}  {words['advice set' if advice else 'advice gone']}")
            said = True
        if "event" in changed:
            show(f"{clock}  {words['event set' if event else 'event gone']}")
            said = True
        if "items" in changed:
            show(f"{clock}  {words['items set']}")
            said = True
        written = write_beat(*times, rules=given, learned=learned, advice=advice, read=last_read(), hours=hours_lua(), event=event, items=items,
                             calendar=read_calendar(), wanted=research_wanted(), research=research_beat(getattr(state, "ai", None)),
                             flips=flips_lua(), fine=fine_lua())
        return learned, not written, said
    except Exception as error:
        show(f"       {words['watch failed'] % type(error).__name__}")
        return learned, owed, True


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
