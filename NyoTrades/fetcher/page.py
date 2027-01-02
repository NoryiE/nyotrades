"""The companion's page: a small web server on this computer alone (127.0.0.1), in a thread of its own,
that shows in the browser what the companion is doing and lets it be told to look now, to pause, to
go on and to end. companion.py starts it; what it shows is a State the look loop keeps up to date.

    python page.py --preview     the page with a made-up state, nothing looked for, no file written; a word after it
                                 chooses what it shows of the updates: offer (as without), installing, failed, none, current;
                                 or the first setup: setup (nothing done yet), setup-refused (Blizzard refuses any access
                                 typed in), setup-later-refused (all done, the access refused since), setup-done (finished: at #setup)

POST /update/<action> (UPDATE_ACTIONS) are the updates' buttons (update.py: State.updates), without a body.

GET / is the page, GET /state what it shows (JSON, asked for every two seconds); GET /stats the market's
statistics (stats.py's snapshot, JSON, asked for when the page opens and when /state says they were
worked out anew; worked out by the loop, never by the page's threads); POST /look, /pause,
/resume, /quit, /clear (the advice an AI left through mcp_server.py) and /clearevent (its event advice) are its buttons.
GET /items (?q= a search), GET /item (?id=, &house=) and GET /browse (its search tab's filters) are the Items view's (State.items: mcp_server.ItemPages);
GET /calendar the Calendar view's (State.calendar_source: the kept calendar's file, read in the request's
thread, the state's lock not taken). GET /flips (its order and pages) the Flips view's, the jump log of
jumps.py (State.items: mcp_server.ItemPages.flips, as the Items view's). The page's one link out besides the credit is a calendar event's
source (sourceLink): an address the program checked, shown by its host, opened outside.
The rule for the store: these two are the only requests whose thread reads it, and only through
read-only connections of their own (sqlite's mode=ro, as the MCP server opens it), never the look loop's
connection, and never while holding the state's lock; what they found is kept by item, house, the
newest list's time and the stock's mark, so that asking again costs a glance at those marks. Every other
request answers from the state alone. Any website open in the browser may send requests to 127.0.0.1:
so a request must name this server as its host (127.0.0.1:<port> or localhost:<port>), and a POST must
carry the token only the page served by this run knows, and come from the page's own origin.
POST /ai/<action> (AI_ACTIONS) is the AI view's (the companion's own AI, ai.py: State.ai, a runner that
answers ask(action, given) and snapshot()): the same guards, and a JSON object as its body
(Content-Type application/json, AI_BODY bytes at most). The key the player types goes this way to the
runner, once, and never comes back: the state says only whether one is set.
GET /setup is the first setup's (State.markets.first_setup: how far it is); the Blizzard access typed in goes the
key's way, by POST /settings/access, once, and never comes back (access.py).

The page is one view of eleven (Overview, Market, Weekly plan, Auctions, Items, Flips, Calendar, Learned, AI, Settings,
Log), and of one more, the First setup, while that is not finished (the address's hash says which; #items/<item ID> an item's page), in German or English (the browser's language first, a switch in the page after, kept in
the browser's localStorage); its words are WORDS. Everything from the state or the statistics is put in
as text, never as markup; it loads nothing from elsewhere (its links out are the credit
TradeSkillMaster's terms ask for, Blizzard's developer portal, where the player makes the access, and in the
footer the program's repository on GitHub, source()), and draws its charts itself (inline SVG).
"""

import collections
import http.server
import json
import math
import random
import re
import secrets
import socket
import sys
import threading
import time
import urllib.parse

import ai
import deals
import export
import jumps
import lives
import markets
import outlook
import learn
import stats
import store
import update

# how many looks the page lists
HISTORY = 50
# bytes a request may carry (the buttons send none)
BODY = 1024
# how many ports are tried, the one given and those after it
TRIES = 10
ACTIONS = ("look", "pause", "resume", "quit", "clear", "clearevent")
# the AI view's requests (ai.Runner.ask), and the bytes one may carry (a key, a model's name, an address)
AI_ACTIONS = ("settings", "key", "forget", "models", "test", "run", "stop", "item", "itemclear", "calendar", "research", "researchclear")
AI_BODY = 4096
# the Items view's search: characters of a query at most; what an item's house may be named
QUERY_MOST = 60
# (the Items view's search, GET /browse: the fields it may carry, each this long at most)
BROWSE_NAMES = frozenset(("house", "k", "q", "lmin", "lmax", "r", "now", "deal", "pmin", "pmax", "gone", "sort", "dir", "page", "market"))
BROWSE_FIELDS, BROWSE_FIELD = 15, 200
# (a house's key: Forever's "Normal-Alliance", a Retail realm's "Realm-1403")
HOUSE_NAME = re.compile(r"[A-Za-z][A-Za-z0-9 -]{0,39}")
# (the Flips view, GET /flips: the fields it may carry, each this long at most)
FLIP_NAMES = frozenset(("house", "csort", "cdir", "cpage", "lsort", "ldir", "lpage", "market"))
FLIP_FIELDS, FLIP_FIELD = 8, 40
# the market a view asks for (?market=): Forever's, or a Retail realm's ("retail-eu-1403")
MARKET_NAME = markets.MARKET_NAME
# the regions of Retail's realms; the characters a realm search may have at most
REGIONS = markets.retail.REGIONS
SEARCH_MOST = 40
# the settings' changes (POST /settings/<action>: companion.Markets.change)
SETTINGS_ACTIONS = ("house", "add", "remove", "switch", "aside", "access", "forget", "region")
# characters the Blizzard access's ID and its secret may have at most, each
ACCESS_MOST = 200
# the updates' buttons (POST /update/<action>, without a body: update.Updates.ask)
UPDATE_ACTIONS = ("check", "install", "back")


def _number(value):
    """a whole number from 1 to 2^31 - 1 (a realm's), not true or false"""
    return markets.retail._number(value) is not None


def settings_given(action, given):
    """whether a settings change carries what its action needs, and nothing that is no such value"""
    if not isinstance(given, dict):
        return False
    shapes = {
        # (a house of Forever's by its key, "Normal-Alliance": forever.HOUSES, Hardcore's too)
        "house": {"key": lambda v: markets.forever.house_id(v) is not None, "on": lambda v: isinstance(v, bool)},
        "add": {"region": lambda v: v in REGIONS, "id": _number},
        "remove": {"number": _number},
        "switch": {"number": _number, "on": lambda v: isinstance(v, bool)},
        "aside": {"name": lambda v: v in ("retail.json", "forever.json")},
        # (the first setup's: the Blizzard access typed in, taken away again, the region)
        "access": {name: lambda v: isinstance(v, str) and len(v) <= ACCESS_MOST for name in ("id", "secret")},
        "forget": {},
        "region": {"region": lambda v: v in REGIONS},
    }
    shape = shapes.get(action)
    return shape is not None and set(given) == set(shape) and all(check(given[name]) for name, check in shape.items())


def retail_asked(given):
    """whether a request of the AI view is for a Retail realm: its market named, or its house a realm's"""
    market = given.get("market") if isinstance(given, dict) else None
    house = given.get("house") if isinstance(given, dict) else None
    return (market is not None and market != "forever") or (isinstance(house, str) and house.strip().lower().startswith("realm-"))
# an answer of the Items view that says "a moment": asked again after so many seconds, so many times at
# most (one waiting at a time), then only when something changed
ITEMS_RETRY_SECONDS, ITEMS_RETRY_MOST = 3, 4
# hours after which a TradeSkillMaster file is old on the page (TSM makes its files anew daily or more
# often; an estimate)
TSM_OLD_HOURS = 48


class State:
    """what the look loop is doing, for the page; the page's buttons ask it for things. All under a
    lock: the loop and the server's threads use it at once."""

    def __init__(self, every):
        self.lock = threading.Lock()
        self.woken = threading.Event()
        self.run = secrets.token_hex(8)  # (a page of an earlier run can tell it is one)
        self.every = every
        self.doing = "waiting"
        self.since = None
        self.until = None
        self.last = None
        self.last_new = None
        self.history = collections.deque(maxlen=HISTORY)
        self.rules = {}
        # what the last look found of TradeSkillMaster's files (fetch.tsm_seen); None: nothing yet
        self.tsm = None
        # how much the day profile has counted (fetch.profile_seen: days, looks, measured_days, least);
        # None: not known yet
        self.profile = None
        # what Companion.lua carries of the hours of the day (companion.day_hours: chosen, found, days,
        # need); None: not worked out yet
        self.hours = None
        # what came of the addon's advice (learn.evaluate's "page"); None: not worked out yet
        self.learned = None
        # when the addon's saved settings were last read (learn.Learner.read: at, saved, lines); None: not yet
        self.read = None
        self.held = False
        self.look_now = False
        self.quitting = False
        # called when Quit is pressed while a look runs (companion.py: as Ctrl+C would end it)
        self.interrupt = None
        # the advice an AI left (companion.read_advice: a dict or None), and what clears it (Clear);
        # None: no advice is shown
        self.advice_source = None
        self.advice_clear = None
        # the event advice an AI left (companion.read_event: a dict with its day, or None), and what
        # clears it (its own Clear); None: none is shown
        self.event_source = None
        self.event_clear = None
        # the market's statistics (stats.snapshot) as GET /stats serves them, JSON made once when they
        # come; None: none yet. stats_at: when they were worked out; stats_fault: the last that could
        # not be, {"at", "kind"} (the kind of error only), None when the last could
        self.stats = None
        self.stats_at = None
        self.stats_fault = None
        # the companion's own AI (ai.Runner: ask, snapshot); None: no AI view's requests are answered
        self.ai = None
        # the Items view's (mcp_server.ItemPages: items(query), item(id, house)); None: it says it has none.
        # Asked outside the lock, from the request's own thread
        self.items = None
        # what tells that the kept item recommendations changed (companion: the file's time and size);
        # None: nothing tells it. In /state as "item_ai": the Items view asks anew when it changes
        self.item_ai_mark = None
        # the calendar the companion's search found (companion.read_calendar: a dict or None), and what tells
        # that it changed (/state's "calendar": the Calendar view asks GET /calendar anew); None: none
        self.calendar_source = None
        self.calendar_mark = None
        # the markets of both games (companion.Markets: overview, settings, search, change, stats_body,
        # items); None: the page knows Forever's houses of its statistics alone, and no settings
        self.markets = None
        # the updates (update.Updates: snapshot, ask, under_way, phase); None: the page shows nothing of them
        self.updates = None
        # the clocks of the wait (tests give their own)
        self.clock, self.steady = time.time, time.monotonic

    def looking(self, at, rules):
        """a look begins; False when the program is to end instead"""
        with self.lock:
            if self.quitting:
                return False
            self.doing, self.since, self.until, self.rules = "looking", at, None, dict(rules)
            self.look_now = False
            return True

    def looked(self, at, kind, sentence, until=None, tsm=None, profile=None, args=None):
        """a look that began `at` is over: what came of it, in the window's words; the next comes
        at `until`; tsm: what it found of TradeSkillMaster's files (fetch.tsm_seen; None: as before);
        profile: how much the day profile has counted (fetch.profile_seen; None: as before); args: what
        the sentence was made of (companion.said_args), for the page to say it in its language (WORDS
        "log.<kind>"); None: the page shows the sentence as it is"""
        with self.lock:
            if tsm is not None:
                self.tsm = {"off": bool(tsm.get("off")), "files": [dict(each) for each in tsm.get("files", [])]}
            if profile is not None:
                self.profile = {name: int(profile.get(name) or 0) for name in ("days", "looks", "measured_days", "least")}
            self.last = {"at": at, "kind": kind, "said": sentence}
            if args is not None:
                self.last["args"] = [each if isinstance(each, int) else str(each) for each in args]
            self.history.append(self.last)
            if kind in ("new", "partly"):
                self.last_new = at
            self.doing, self.since, self.until = "waiting", None, until

    def waiting(self, until, rules):
        """the next look comes at `until` (None: paused); `rules` as the beat gives them now"""
        with self.lock:
            self.doing, self.until, self.rules = "waiting", until, dict(rules)

    def learned_now(self, learned):
        """what came of the advice, worked out anew (counts and rules only: no name of a character)"""
        with self.lock:
            self.learned = json.loads(json.dumps(learned))

    def hours_now(self, found):
        """the hours of the day worked out for Companion.lua: of how many of the player's items
        (chosen), how many name hours (found), the days counted and needed"""
        with self.lock:
            self.hours = {name: int(found.get(name) or 0) for name in ("chosen", "found", "days", "need")}

    def read_now(self, read):
        """the addon's saved settings read: when, the time the game wrote them, journal lines new"""
        with self.lock:
            self.read = {name: int(read.get(name) or 0) for name in ("at", "saved", "lines")}

    def stats_now(self, found):
        """the market's statistics worked out anew (stats.snapshot: its "at" says when). ValueError
        when they are not plain JSON (a number no JSON has): then what was there stays"""
        body = json.dumps(found, allow_nan=False)
        with self.lock:
            self.stats, self.stats_at, self.stats_fault = body, found.get("at"), None

    def stats_failed(self, kind, at):
        """the statistics could not be worked out at `at` (kind: the error's name); the last stay"""
        with self.lock:
            self.stats_fault = {"at": at, "kind": str(kind)}

    def stats_body(self):
        """what GET /stats answers: {"failed": stats_fault, "stats": the statistics or null}"""
        with self.lock:
            return ('{"failed": %s, "stats": %s}' % (json.dumps(self.stats_fault), self.stats or "null")).encode()

    def paused(self):
        with self.lock:
            return self.held

    def ask(self, action):
        """a button of the page: "look", "pause", "resume", "quit", "clear" (the AI's advice) or
        "clearevent" (its event advice). False when it does nothing (look while a look runs, quit a
        second time, no advice to clear)."""
        if action in ("clear", "clearevent"):
            # (a file gone, nothing of the loop's: not under the lock)
            clear = self.advice_clear if action == "clear" else self.event_clear
            try:
                return bool(clear and clear())
            except OSError:
                return False
        with self.lock:
            if action == "look":
                if self.doing == "looking":
                    return False
                self.look_now = True
            elif action in ("pause", "resume"):
                self.held = action == "pause"
            elif action == "quit":
                if self.quitting:
                    return False
                self.quitting = True
                # (decided and sent under the lock: a look cannot end in between, and once it has
                # ended the loop ends of itself, so the program is told to end once only)
                if self.doing == "looking" and self.interrupt:
                    self.interrupt()
            else:
                return False
        self.woken.set()
        return True

    def wait(self, until, held, due=None, watch=None):
        """Waits till the steady clock (self.steady) reaches `until`, or the clock (self.clock)
        `due` (a computer that slept: the steady clock did not count that time), or the page asks
        for something. Returns why it stopped: "time", "look", "quit", "turn" (paused or resumed:
        `held` is whether it was paused when the wait began; paused, no time counts), "update" (the
        page asked for an update or the version before: State.updates.work does it), or "watch":
        the steady clock reached `watch` (paused or not: the companion glances at its files then)."""
        while True:
            self.woken.clear()
            with self.lock:
                if self.quitting:
                    return "quit"
                if self.updates and self.updates.phase == "asked":
                    return "update"
                if self.look_now:
                    self.look_now = False
                    return "look"
                if self.held != held:
                    return "turn"
            steady = self.steady()
            left = until - steady
            if not held and (left <= 0 or due is not None and self.clock() >= due):
                return "time"
            if watch is not None and steady >= watch:
                return "watch"
            # (in short steps, as before: Ctrl+C is heard between them, and a wake from sleep)
            step = 1 if held else min(1, left)
            self.woken.wait(step if watch is None else min(step, watch - steady))

    def snapshot(self):
        """what GET /state answers: times in seconds since 1970, history newest first"""
        try:
            advice = self.advice_source() if self.advice_source else None
        except Exception:  # (a file that cannot be read just now: no advice shown this time)
            advice = None
        try:
            event = self.event_source() if self.event_source else None
        except Exception:  # (as the advice)
            event = None
        try:
            told = self.ai.snapshot() if self.ai else None
        except Exception:  # (a file that cannot be read just now: the AI's part left out this time)
            told = None
        try:
            item_ai = self.item_ai_mark() if self.item_ai_mark else None
        except Exception:  # (as the advice)
            item_ai = None
        try:
            calendar_mark = self.calendar_mark() if self.calendar_mark else None
        except Exception:  # (as the advice)
            calendar_mark = None
        try:
            updates = self.updates.snapshot() if self.updates else None
        except Exception:  # (as the advice)
            updates = None
        with self.lock:
            return {
                "run": self.run,
                "now": time.time(),
                "doing": "quitting" if self.quitting else "looking" if self.doing == "looking"
                else "paused" if self.held else "waiting",
                "paused": self.held,
                "since": self.since,
                "until": self.until,
                "every": self.every,
                "last": self.last,
                "last_new": self.last_new,
                "history": list(reversed(self.history)),
                "rules": dict(self.rules),
                "tsm": self.tsm,
                "profile": self.profile,
                "hours": self.hours,
                "learned": self.learned,
                "read": self.read,
                "advice": advice,
                "event": event,
                "stats_at": self.stats_at,
                "stats_failed": self.stats_fault,
                "ai": told,
                "item_ai": list(item_ai) if item_ai else None,
                "calendar": list(calendar_mark) if calendar_mark else None,
                "update": updates,
            }


class Server(http.server.ThreadingHTTPServer):
    daemon_threads = True
    # (on Windows that would let another program take the same port)
    allow_reuse_address = False

    def server_bind(self):
        if hasattr(socket, "SO_EXCLUSIVEADDRUSE"):
            self.socket.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)
        super().server_bind()

    def handle_error(self, request, client_address):
        """a connection the browser broke off is not worth a trace in the window"""


class Handler(http.server.BaseHTTPRequestHandler):
    server_version = "NyoTradesCompanion"
    sys_version = ""
    timeout = 10

    def log_message(self, format, *args):
        """requests are not told in the window"""

    def do_GET(self):
        self.answer("GET")

    def do_POST(self):
        self.answer("POST")

    def do_HEAD(self):
        self.answer("HEAD")

    def do_PUT(self):
        self.answer("PUT")

    def do_DELETE(self):
        self.answer("DELETE")

    def do_PATCH(self):
        self.answer("PATCH")

    def do_OPTIONS(self):
        self.answer("OPTIONS")

    def answer(self, method):
        """a request answered; what it carried (it may be a key) is dropped however that ended"""
        try:
            self.told(method)
        finally:
            self.body = None

    def told(self, method):
        path = urllib.parse.urlsplit(self.path).path
        if not self.own_host():
            return self.send(403, b"Forbidden\n")
        if not self.read_body(AI_BODY if path.startswith("/ai/") else BODY):
            return
        wanted = {"/": "GET", "/state": "GET", "/stats": "GET", "/items": "GET", "/item": "GET", "/browse": "GET", "/calendar": "GET", "/flips": "GET",
                  "/markets": "GET", "/settings": "GET", "/realms": "GET", "/setup": "GET",
                  **{f"/{action}": "POST" for action in ACTIONS},
                  **{f"/ai/{action}": "POST" for action in AI_ACTIONS},
                  **{f"/settings/{action}": "POST" for action in SETTINGS_ACTIONS},
                  **{f"/update/{action}": "POST" for action in UPDATE_ACTIONS}}
        if path not in wanted:
            return self.send(404, b"Not found\n")
        if method != wanted[path]:
            return self.send(405, b"Method not allowed\n", allow=wanted[path])
        if path == "/":
            return self.page()
        if path == "/state":
            body = json.dumps(self.server.state.snapshot(), allow_nan=False).encode()
            return self.send(200, body, "application/json")
        if path in ("/stats", "/items", "/item", "/browse", "/flips"):
            # (?market= a Retail realm: its own store; none, or "forever": Forever's, as ever)
            name = self.market()
            if name is False:
                return self.send(400, b"Bad request\n")
            if name is not None:
                return self.retail(path, name)
        if path == "/stats":
            return self.send(200, self.server.state.stats_body(), "application/json")
        if path in ("/items", "/item"):
            return self.items(path)
        if path == "/browse":
            return self.browse()
        if path == "/calendar":
            return self.calendar()
        if path == "/flips":
            return self.flips()
        if path in ("/markets", "/settings", "/realms", "/setup"):
            return self.settings_read(path)
        if not self.own_post():
            return self.send(403, b"Forbidden\n")
        if path.startswith("/update/"):
            return self.update(path[len("/update/"):])
        updates = self.server.state.updates
        if path.startswith(("/ai/", "/settings/")) and updates and updates.under_way():
            # (nothing is begun or written while the program's files are changed)
            return self.send(200, json.dumps({"done": False, "problem": "updating"}).encode(), "application/json")
        if path.startswith("/ai/"):
            return self.ai(path[len("/ai/"):])
        if path.startswith("/settings/"):
            return self.settings_change(path[len("/settings/"):])
        if path == "/quit":
            # (answered before it is done: the program may be gone a moment later)
            self.send(200, json.dumps({"done": True}).encode(), "application/json")
            self.wfile.flush()
            self.server.state.ask("quit")
            return
        done = self.server.state.ask(path[1:])
        self.send(200, json.dumps({"done": done}).encode(), "application/json")

    def own_host(self):
        """the request names this server (a name of another that leads here is no way in)"""
        port = self.server.port
        return self.headers.get("Host", "") in (f"127.0.0.1:{port}", f"localhost:{port}")

    def same_site(self):
        """the request comes from the page's own origin (or names none), not from another site: an Origin
        that is not this server's, or a browser saying cross-site (Sec-Fetch-Site), is refused"""
        origin = self.headers.get("Origin")
        if origin is not None and origin != "http://" + self.headers.get("Host", ""):
            return False
        return self.headers.get("Sec-Fetch-Site", "").strip().lower() != "cross-site"

    def own_post(self):
        """the token of the page served by this run, from the page's own origin (or none named)"""
        if not self.same_site():
            return False
        given = self.headers.get("X-Companion-Token", "")
        return secrets.compare_digest(given.encode(), self.server.token.encode())

    def read_body(self, most=BODY):
        """what a request carries, read (kept as self.body: only the AI view's requests use it); False
        (answered) when more than `most` bytes or of an unknown length"""
        self.body = b""
        if "Transfer-Encoding" in self.headers:
            self.send(411, b"Length required\n")
            return False
        try:
            length = int(self.headers.get("Content-Length") or 0)
        except ValueError:
            length = -1
        if not 0 <= length <= most:
            self.send(413, b"Too large\n")
            return False
        if length:
            self.body = self.rfile.read(length)
        return True

    def ai(self, action):
        """a request of the AI view: a JSON object, answered with the runner's {"done", "problem"}"""
        if self.headers.get("Content-Type", "").split(";")[0].strip().lower() != "application/json":
            return self.send(415, b"Unsupported media type\n")
        try:
            given = json.loads(self.body.decode("utf-8")) if self.body else {}
        except (UnicodeDecodeError, ValueError, RecursionError):
            given = None
        if not isinstance(given, dict):
            return self.send(400, b"Bad request\n")
        # (the AI is Forever's alone so far: a request for a Retail realm, by its market or its house, is
        # refused here, whatever the page shows)
        if retail_asked(given):
            return self.send(200, json.dumps({"done": False, "problem": "retail"}).encode(), "application/json")
        runner = self.server.state.ai
        try:
            told = runner.ask(action, given) if runner else {"done": False, "problem": "no_runner"}
        except Exception:  # (never a trace in the window, nor anything of the request)
            told = {"done": False, "problem": "bad"}
        self.send(200, json.dumps(told).encode(), "application/json")

    def items(self, path, provider=None):
        """A request of the Items view, answered by State.items from this thread (the store read through
        its own read-only connections; the state's lock is not taken): /items?q= the list and a search
        (a query of under 2 characters is none), /item?id=&house= an item's page. An id that is no item
        ID: 400."""
        try:
            asked = urllib.parse.parse_qs(urllib.parse.urlsplit(self.path).query, max_num_fields=4)
        except ValueError:
            return self.send(400, b"Bad request\n")

        def one(name):
            values = asked.get(name) or [""]
            return values[0].strip()

        provider = provider or self.server.state.items
        try:
            if path == "/items":
                query = one("q")[:QUERY_MOST]
                told = provider.items(query if len(query) >= 2 else None) if provider else {"problem": "none"}
            else:
                key, house = one("id"), one("house")
                if not re.fullmatch(r"\d{1,10}", key, re.ASCII):
                    return self.send(400, b"Bad request\n")
                house = house if HOUSE_NAME.fullmatch(house) else None
                told = provider.item(key, house) if provider else {"problem": "none"}
            body = json.dumps(told, allow_nan=False, default=str).encode()
        except Exception:  # (never a trace in the window, nor anything of the request)
            body = json.dumps({"problem": "failed"}).encode()
        self.send(200, body, "application/json")

    def browse(self, provider=None):
        """The search of the Items view: /browse?house=&k=&q=&lmin=&lmax=&r=&now=&deal=&pmin=&pmax=&gone=&sort=&dir=&page=,
        answered by State.items' browse from this thread. Each field a string of BROWSE_FIELD characters at
        most, BROWSE_FIELDS fields at most, one value each (else 400); what they mean is checked by
        mcp_server.browse_filters (a value not as it should be: no filter), the filters applied in Python."""
        try:
            asked = urllib.parse.parse_qs(urllib.parse.urlsplit(self.path).query, max_num_fields=BROWSE_FIELDS)
        except ValueError:
            return self.send(400, b"Bad request\n")
        if any(name not in BROWSE_NAMES or len(values) != 1 or len(values[0]) > BROWSE_FIELD for name, values in asked.items()):
            return self.send(400, b"Bad request\n")
        given = {name: values[0] for name, values in asked.items()}
        given.pop("market", None)
        house = given.pop("house", "").strip()
        house = house if HOUSE_NAME.fullmatch(house) else None
        provider = provider or self.server.state.items
        try:
            told = provider.browse(house, given) if provider else {"problem": "none"}
            body = json.dumps(told, allow_nan=False, default=str).encode()
        except Exception:  # (never a trace in the window, nor anything of the request)
            body = json.dumps({"problem": "failed"}).encode()
        self.send(200, body, "application/json")

    def flips(self):
        """The Flips view: /flips?house=&csort=&cdir=&cpage=&lsort=&ldir=&lpage=, answered by State.items' flips
        from this thread. Each field a string of FLIP_FIELD characters at most, FLIP_FIELDS fields at most, one
        value each (else 400); what they mean is checked by mcp_server.flip_filters (a value not as it should
        be: the default order or page)."""
        try:
            asked = urllib.parse.parse_qs(urllib.parse.urlsplit(self.path).query, max_num_fields=FLIP_FIELDS)
        except ValueError:
            return self.send(400, b"Bad request\n")
        if any(name not in FLIP_NAMES or len(values) != 1 or len(values[0]) > FLIP_FIELD for name, values in asked.items()):
            return self.send(400, b"Bad request\n")
        given = {name: values[0] for name, values in asked.items()}
        given.pop("market", None)
        house = given.pop("house", "").strip()
        house = house if HOUSE_NAME.fullmatch(house) else None
        provider = self.server.state.items
        try:
            told = provider.flips(house, given) if provider else {"problem": "none"}
            body = json.dumps(told, allow_nan=False, default=str).encode()
        except Exception:  # (never a trace in the window, nor anything of the request)
            body = json.dumps({"problem": "failed"}).encode()
        self.send(200, body, "application/json")

    def market(self):
        """the market a request names (?market=): None for none or "forever" (Forever's, as ever), the name
        of a Retail realm's, False for one that is no market's name"""
        try:
            # (an empty market= is one that is none: refused, as any other)
            asked = urllib.parse.parse_qs(urllib.parse.urlsplit(self.path).query, keep_blank_values=True, max_num_fields=BROWSE_FIELDS + 1).get("market")
        except ValueError:
            return False
        if not asked:
            return None
        if len(asked) != 1 or not MARKET_NAME.fullmatch(asked[0]):
            return False
        return None if asked[0] == "forever" else asked[0]

    def retail(self, path, name):
        """A request of a Retail realm's view (State.markets, its own store): /stats its statistics, /items,
        /item and /browse its Items view (the item's house its own), /flips none yet ({"problem":
        "retail"}). A realm not listed: {"problem": "nomarket"}."""
        provider = self.server.state.markets
        if path == "/stats":
            body = provider.stats_body(name) if provider else None
            return self.send(200, body or b'{"failed": null, "stats": null, "problem": "nomarket"}', "application/json")
        if path == "/flips":
            return self.send(200, json.dumps({"problem": "retail"}).encode(), "application/json")
        try:
            pages = provider.items(name) if provider else None
        except Exception:  # (never a trace in the window)
            pages = None
        if pages is None:
            return self.send(200, json.dumps({"problem": "nomarket"}).encode(), "application/json")
        # (the same answers as Forever's, of the realm's own pages)
        return self.items(path, pages) if path in ("/items", "/item") else self.browse(pages)

    def settings_read(self, path):
        """GET /markets (the houses and realms switched on), /settings (both games' settings), /setup (how far the
        first setup is: words and marks only, nothing of the access) and /realms
        (?region=&q=: the search of a region's realms, the text SEARCH_MOST characters at most); each with the
        page's language ?lang= (the realms' names in it, where the region's list was kept in it). /realms may
        ask Blizzard and keep a file: a request from another site is refused (same_site, as the changes).
        Answered from State.markets in this thread; {"problem": "none"} without it."""
        if path == "/realms" and not self.same_site():
            return self.send(403, b"Forbidden\n")
        try:
            asked = urllib.parse.parse_qs(urllib.parse.urlsplit(self.path).query, max_num_fields=4)
        except ValueError:
            return self.send(400, b"Bad request\n")
        allowed = {"region", "q", "lang"} if path == "/realms" else {"lang"}
        if any(len(values) != 1 for values in asked.values()) or set(asked) - allowed:
            return self.send(400, b"Bad request\n")
        region, text, language = (asked.get(name, [""])[0] for name in ("region", "q", "lang"))
        if language not in ("", "de", "en") or path == "/realms" and (region not in REGIONS or len(text) > SEARCH_MOST):
            return self.send(400, b"Bad request\n")
        language = language or "en"
        provider = self.server.state.markets
        if provider is None:
            return self.send(200, json.dumps({"problem": "none"}).encode(), "application/json")
        try:
            if path == "/markets":
                told = provider.overview(language)
            elif path == "/settings":
                told = provider.settings(language)
            elif path == "/setup":
                told = provider.first_setup()
            else:
                told = provider.search(region, text, language)
            body = json.dumps(told, allow_nan=False, default=str).encode()
        except Exception:  # (never a trace in the window, nor anything of the request)
            body = json.dumps({"problem": "failed"}).encode()
        self.send(200, body, "application/json")

    def settings_change(self, action):
        """POST /settings/<action> (SETTINGS_ACTIONS), a JSON object checked here before State.markets
        changes anything: house {key: a house of Forever's, on}; add {region, id: the realm's number};
        remove {number}; switch {number, on}; aside {name: retail.json or forever.json}; access {id, secret}: the
        Blizzard access, dropped here once it was handed on; forget {}; region {region}. Answered with
        {"done", "problem"[, ...]} (companion.Markets.change); 400 for what is none of these."""
        if self.headers.get("Content-Type", "").split(";")[0].strip().lower() != "application/json":
            return self.send(415, b"Unsupported media type\n")
        try:
            given = json.loads(self.body.decode("utf-8")) if self.body else {}
        except (UnicodeDecodeError, ValueError, RecursionError):
            given = None
        if not settings_given(action, given):
            return self.send(400, b"Bad request\n")
        provider = self.server.state.markets
        try:
            told = provider.change(action, given) if provider else {"done": False, "problem": "none"}
        except Exception:  # (never a trace in the window, nor anything of the request)
            told = {"done": False, "problem": "failed"}
        self.send(200, json.dumps(told, allow_nan=False, default=str).encode(), "application/json")

    def update(self, action):
        """POST /update/<action> (UPDATE_ACTIONS): look for a new version, install the one found, bring back
        the one before. The request carries nothing (400 when it does): what is installed is what the
        program itself found. Answered with {"done", "problem"}; what comes of it is in /state's "update"."""
        if self.body:
            return self.send(400, b"Bad request\n")
        state = self.server.state
        try:
            problem = state.updates.ask(action) if state.updates else "off"
        except Exception:  # (never a trace in the window)
            problem = "unexpected"
        state.woken.set()
        self.send(200, json.dumps({"done": problem is None, "problem": problem}).encode(), "application/json")

    def calendar(self):
        """The Calendar view's request: the kept calendar (State.calendar_source, the file read in this
        thread; the state's lock is not taken), {"problem": None or "none", "calendar": it or null}"""
        source = self.server.state.calendar_source
        try:
            told = {"problem": None, "calendar": source()} if source else {"problem": "none", "calendar": None}
            body = json.dumps(told, allow_nan=False, default=str).encode()
        except Exception:  # (never a trace in the window)
            body = json.dumps({"problem": "failed", "calendar": None}).encode()
        self.send(200, body, "application/json")

    def page(self):
        nonce = secrets.token_urlsafe(16)
        body = html(self.server.token, self.server.state.run, nonce).encode()
        self.send(200, body, "text/html; charset=utf-8", policy=(
            "default-src 'none'; connect-src 'self'; "
            f"script-src 'nonce-{nonce}'; style-src 'nonce-{nonce}'; "
            "base-uri 'none'; form-action 'none'; frame-ancestors 'none'"
        ))

    def send(self, code, body, kind="text/plain; charset=utf-8", allow=None, policy=None):
        self.close_connection = True
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("X-Frame-Options", "DENY")
        self.send_header("Referrer-Policy", "no-referrer")
        if allow:
            self.send_header("Allow", allow)
        if policy:
            self.send_header("Content-Security-Policy", policy)
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)


def serve(state, port=0, token=None):
    """The page's server on 127.0.0.1:`port` (0: any free one), answering in a thread of its own.
    Returns it: .port the port it took, .token what the page's buttons must send. OSError when the
    port is taken."""
    server = Server(("127.0.0.1", port), Handler)
    server.state = state
    server.port = server.server_address[1]
    server.token = token or secrets.token_urlsafe(32)
    threading.Thread(target=server.serve_forever, name="page", daemon=True).start()
    return server


def start(state, port):
    """the server on `port` or, that one taken, on one of the next; None when none of them is free"""
    for each in range(port, min(port + TRIES, 65536)) if port else (0,):
        try:
            return serve(state, each)
        except OSError:
            continue
    return None


def address(server):
    return f"http://127.0.0.1:{server.port}/"


class Preview(State):
    """a made-up state for a look at the page: its buttons change only this; shown: PreviewUpdates', or one of
    SETUP, the first setup's (no update shown then)"""

    SETUP = ("setup", "setup-refused", "setup-later-refused", "setup-done")

    def __init__(self, shown="offer"):
        super().__init__(20 * 60)
        now = time.time()
        setup = shown if shown in self.SETUP else None
        self.updates = PreviewUpdates("none" if setup else shown)
        # (with what the sentences are made of, as the companion gives it: the page says them in its
        # language; the last as an older companion would have, its sentence as it is)
        made_up = [
            (now - 5 * 3600, "new", "New auction data read (2 lists). Data.lua written.", [2]),
            (now - 4 * 3600, "failed", "Failed: Normal-Alliance items: HTTP 503 <b>not bold</b>", ["Normal-Alliance items: HTTP 503 <b>not bold</b>"]),
            (now - 3 * 3600, "busy", "Another run is under way (the scheduled task?). Skipped.", []),
            (now - 2 * 3600, "partly", "New auction data read (1 lists), but not all: HTTP 503", [1, "HTTP 503"]),
            (now - 3600, "nothing", "Nothing new.", []),
            (now - 600, "new", "New auction data read (2 lists). Data.lua written. <b>not bold</b>", None),
        ]
        for at, kind, sentence, args in made_up:
            self.looked(at, kind, sentence, args=args)
        self.waiting(now + 600, {"sell_over": 7, "hold_under": -12.5})
        with self.lock:
            # (the house's file three days old: the page tints it)
            self.tsm = {"off": False, "files": [
                {"name": "Normal-Alliance", "checked": now - 1800, "updated": now - 3 * 86400, "missing": False},
                {"name": "Normal-Blackwater", "checked": None, "updated": None, "missing": True},
                {"name": "region eu", "checked": now - 1800, "updated": now - 30 * 3600, "missing": False},
            ]}
            self.profile = {"days": 3, "looks": 61, "measured_days": 3, "least": 14}
        self.hours_now({"chosen": 57, "found": 0, "days": 3, "need": 14})
        self.learned_now({
            "at": now - 900, "lines": 412, "decided": 180, "settled": 131, "uncertain": 14, "open": 35,
            "sold": 88, "out": 21, "cancelled": 9, "few": 30, "enough": 100, "rules": [
                {"name": "sell_over", "now": 5, "value": 6.2, "n": 109, "hit": 0.81, "why": "ok", "reason": None},
                {"name": "own_dear", "now": 20, "value": 20, "n": 109, "hit": 0.81, "why": "ok", "reason": None},
                {"name": "trust_good", "now": 70, "value": None, "n": 12, "hit": 0.58, "why": "few", "reason": None},
                {"name": "grows", "now": 25, "value": None, "n": 0, "hit": None, "why": "none",
                 "reason": "a market figure: no decision bears on it"},
            ], "follow_hours": 24, "tips": [
                {"sort": "sell", "n": 22, "over": 21, "followed": 12, "settled": 9, "hit": 0.78},
                {"sort": "deal", "n": 15, "over": 15, "followed": 0, "settled": 0, "hit": None},
                {"sort": "unlearned", "n": 3, "over": 3, "followed": 0, "settled": 0, "hit": None},
                {"sort": "buyup", "n": 9, "over": 9, "followed": 6, "settled": 5, "hit": 0.8, "bought_more": 1},
                {"sort": "reset", "n": 4, "over": 4, "followed": 3, "settled": 3, "hit": 0.67, "bought_more": 0, "unsold": 0,
                 "held": 1, "fell": 1, "lost": 1},
            ]})
        self.read_now({"at": now - 300, "saved": now - 304, "lines": 12})
        # (the advice as the AI's market forecast: the page heads it so)
        # (an outlook for the next weeks, as the forecast job now writes it: five short parts, one line break apart)
        shown = [{"at": int(now) - 2 * 3600, "title": "The next weeks: Ahn'Qiraj and the Harvest Festival", "kind": "forecast",
                  "text": "Coming: the Harvest Festival now, Ahn'Qiraj opens in two days (confirmed). Phase 6 is only a rumour; nothing here rests on it.\n"
                          "What it means: a new raid uses up healing potions, flasks and their herbs, and raiders buy them in the days before; "
                          "festivals move little but cooking goods. These reasons are an assessment from knowledge of the game.\n"
                          "Stock up now: Peacebloom and Silverleaf, which turned over steadily for 5 weeks while their price held (under 20s a unit). "
                          "Sell potions in the first raid week; after it, demand usually settles.\n"
                          "Gear: too little data yet for a good week to sell.\n"
                          "Your gold covers a few stacks; you already hold 40 Copper Ore, and the addon calls crafting your Copper Bars a loss: "
                          "sell the ore rather than smelt it. <b>not bold</b>"}]
        self.ai = PreviewAi(now)
        self.items = PreviewItems(now)
        # (a made-up calendar: a rumour and an event not checked against the search among them; one source
        # address that is no web address, shown as text)
        today = int(now) // 86400 * 86400
        made_up_events = [
            {"id": "a1b2c3d4e5f6", "day": today + 2 * 86400, "title": "Ahn'Qiraj opens", "kind": "raid", "certainty": "confirmed",
             "source": "https://forums.example-game.com/t/ahn-qiraj", "host": "forums.example-game.com", "checked": True,
             # (what it moves, with its source; the other events without)
             "moves": "Raiders stock up on nature resistance gear and healing potions before it; after it, the old raid's consumables fall.",
             "moves_source": "https://news.example-wow.net/aq-guide", "moves_host": "news.example-wow.net",
             # (two of them with a plan, this one with its items)
             "plan": {"text": "Buy Copper Ore under 80c before the raid opens; your 2 characters hold 40 already. Sell the bars two days "
                              "after, when the first rush is over. <b>not bold</b>", "items": [{"id": "2770", "name": "Kupfererz"},
                                                                                              {"id": "2840", "name": "Kupferbarren"}],
                      "at": int(now) - 3 * 3600}},
            {"id": "b1b2c3d4e5f6", "day": today, "title": "Harvest Festival", "kind": "season", "certainty": "announced",
             "source": "https://news.example-wow.net/harvest", "host": "news.example-wow.net", "checked": True,
             "plan": {"text": "Too little data yet on what the festival moves here; hold what you have.", "items": [], "at": int(now) - 3 * 3600}},
            {"id": "c1b2c3d4e5f6", "day": today + 20 * 86400, "title": "Phase 6 <b>maybe</b>", "kind": "phase", "certainty": "rumour",
             "source": "https://rumours.example.org/p6", "host": "rumours.example.org", "checked": False},
            {"id": "d1b2c3d4e5f6", "day": today - 86400, "title": "Patch 1.12.2", "kind": "patch", "certainty": "confirmed",
             "source": "javascript:alert(1)", "host": "not a link", "checked": True},
        ]
        self.calendar_source = lambda: {"searched_at": int(now) - 3 * 3600, "provider": "anthropic", "model": "claude-opus-5-5", "checked": True,
                                        "events": sorted(made_up_events, key=lambda e: e["day"])}
        self.calendar_mark = lambda: (1, 1)
        self.advice_source = lambda: shown[0] if shown else None
        self.advice_clear = lambda: bool(shown and shown.pop())
        coming = [{"at": int(now) - 3600, "day": (int(now) // 86400 + 6) * 86400, "title": "Raid next week",
                   "text": "Buy healing potions under 40s, 60 at most.\nList them on the raid's day."}]
        self.event_source = lambda: coming[0] if coming else None
        self.event_clear = lambda: bool(coming and coming.pop())
        self.markets = PreviewMarkets(now, setup)
        if setup in ("setup", "setup-refused"):
            self.looked(now - 60, "setup", "The first setup is not finished. The page shows what is missing.", now + 600, args=[])
        if setup == "setup-later-refused":
            why = "Normal-Alliance items: No token (HTTP 401): check the client ID and secret."
            self.looked(now - 60, "failed", "Failed: " + why, now + 600, args=[why])
        self.stats_now(made_up_stats(int(now)))

    def ask(self, action):
        if action == "look":
            at = time.time()
            self.looked(at, "nothing", "Nothing new. (preview: nothing was looked for)", args=[])
            with self.lock:
                self.until = at + self.every
            # (statistics worked out anew, as after a look: the page asks for them again)
            self.stats_now(made_up_stats(int(at)))
            return True
        return super().ask(action)


class PreviewUpdates:
    """made-up updates for the preview, as update.Updates tells them; shown: "offer" (a new version is there),
    "installing" (stays so), "failed" (one that failed), "none" (no repository named), "current" (nothing newer,
    a version before to bring back). Its buttons change only this: an install goes through its states, STEP
    seconds each, and nothing is asked of anyone or written."""

    SHOWN = ("offer", "installing", "failed", "none", "current")
    STEP = 3
    NOTES = {"de": "Neu: Updates kommen jetzt über den Begleiter.\nBehoben: <b>kein Fettdruck</b> in den Hinweisen.",
             "en": "New: updates now come through the companion.\nFixed: <b>no bold type</b> in the notes."}

    def __init__(self, shown="offer"):
        now = time.time()
        self.stays = shown == "installing"
        self.version, self.previous, self.done, self.skipped = "0.6.0", "0.5.0" if shown == "current" else None, None, None
        self.enabled, self.offered = shown != "none", shown in ("offer", "installing", "failed")
        self.checked = now - 1200 if self.enabled else None
        self.kind = "install" if shown in ("installing", "failed") else None
        self.problem = "damaged" if shown == "failed" else None
        self.begun = now if self.stays else None

    @property
    def phase(self):
        """by the time since the click; over, what it came to is shown"""
        if self.begun is None:
            return None
        if self.stays:
            return "installing"
        steps = ("downloading", "installing", "restarting") if self.kind == "install" else ("installing", "restarting")
        at = int((time.time() - self.begun) / self.STEP)
        if at < len(steps):
            return steps[at]
        before, self.version = self.version, "0.6.1" if self.kind == "install" else self.previous
        self.skipped = before if self.kind == "back" else None
        self.offered = self.kind == "back"
        self.previous = before if self.kind == "install" else None
        self.done = {"kind": self.kind, "from": before, "to": self.version, "at": time.time(), "left_out": ["_retail_"] if self.kind == "install" else []}
        self.begun = None
        return None

    def under_way(self):
        return self.phase is not None

    def snapshot(self):
        phase = self.phase
        return {"installed": self.version, "enabled": self.enabled, "checking": False, "checked": self.checked,
                "result": ("offer" if self.offered else "newest") if self.enabled else None,
                "offer": {"version": self.skipped or "0.6.1", "notes": dict(self.NOTES)} if self.offered else None,
                "skipped": self.skipped is not None, "phase": phase, "kind": self.kind, "problem": self.problem, "busy": None, "waited": False,
                "previous": self.previous, "restarts": True, "done": self.done, "fresh": self.done is not None}

    def ask(self, action):
        if self.phase:
            return "under_way"
        if action == "check":
            self.checked = time.time()
            return None if self.enabled else "off"
        if action == "install" and not self.offered:
            return "gone"
        if action == "back" and not self.previous:
            return "no_backup"
        self.kind, self.problem, self.begun = action, None, time.time()
        return None


class PreviewAi:
    """a made-up AI for the preview, as ai.Runner.snapshot tells one: its buttons change only this"""

    def __init__(self, now):
        used = lambda a, b, c: {"in": a, "cached": b, "out": c}  # noqa: E731
        self.told = {
            "provider": "anthropic", "model": "claude-opus-5-5", "chosen": "claude-opus-5-5", "preferred": ["claude-opus-5-5"],
            "address": "", "plain_address": False, "language": "en", "schedule": "daily", "cap": 60,
            "key": "set", "protected": True,
            "choices": {"list": ["claude-haiku-5-5", "claude-opus-5-5", "claude-sonnet-5-5", "<b>odd</b>"], "at": now - 600,
                        "failed": None, "loading": False},
            "test": {"provider": "anthropic", "model": "claude-opus-5-5", "at": now - 500, "outcome": "ok", "loading": False},
            "running": None, "month": 7, "next": now + 5 * 3600, "skipped": "no_new_data",
            "calendar_schedule": "weekly", "calendar_next": now - 3 * 3600 - 60 + 7 * 86400, "calendar_skipped": None, "calendar_retry": False,
            "research_auto": "3", "research_today": 2, "research_waiting": 1,
            "runs": [
                {"job": "forecast", "trigger": "schedule", "provider": "anthropic", "model": "claude-opus-5-5", "start": now - 7200,
                 "end": now - 7020, "outcome": "ok", "rounds": 7, "calls": 11, "used": used(21_840, 96_300, 5_120)},
                {"job": "calendar", "trigger": "button", "provider": "anthropic", "model": "claude-opus-5-5", "start": now - 3 * 3600 - 60,
                 "end": now - 3 * 3600, "outcome": "ok", "rounds": 1, "calls": 0, "used": used(48_200, 0, 1_900),
                 "searches": 3, "found": 5, "kept": 4, "dropped": 1, "step": "plan", "plans": 2},
                {"job": "forecast", "trigger": "button", "provider": "anthropic", "model": "claude-opus-5-5", "start": now - 90_000,
                 "end": now - 89_990, "outcome": "no_credit", "rounds": 0, "calls": 0, "used": used(0, 0, 0)},
                {"job": "forecast", "trigger": "schedule", "provider": "gemini", "model": "gemini-4-hydrogen", "start": now - 180_000,
                 "end": now - 179_700, "outcome": "cut_off", "rounds": 12, "calls": 25, "used": used(150_000, 0, 16_000)},
            ],
        }

    def snapshot(self):
        return json.loads(json.dumps(self.told))

    def ask(self, action, given):
        if action == "settings":
            for name in ("provider", "language", "schedule", "cap", "address", "calendar_schedule", "research_auto"):
                if name in given:
                    self.told[name] = given[name]
            if given.get("model"):
                self.told["model"] = self.told["chosen"] = given["model"]
        elif action in ("run", "item"):
            if self.told["running"]:
                return {"done": False, "problem": "busy"}
            self.told["running"] = {"job": "forecast" if action == "run" else "item", "trigger": "button", "model": self.told["model"],
                                    "since": time.time(), "round": 2, "calls": 3, "stopping": False,
                                    "subject": {"id": given.get("id"), "house": given.get("house")} if action == "item" else None}
        elif action in ("itemclear", "researchclear"):
            return {"done": False, "problem": "no_advice"}
        elif action == "research":
            if self.told["running"]:
                return {"done": False, "problem": "busy"}
            self.told["running"] = {"job": "research", "trigger": "button", "model": self.told["model"], "since": time.time(), "round": 0,
                                    "calls": 0, "stopping": False, "subject": {"id": given.get("id"), "name": PreviewItems.NAMES.get(given.get("id"))}}
        elif action == "calendar":
            if self.told["running"]:
                return {"done": False, "problem": "busy"}
            self.told["running"] = {"job": "calendar", "trigger": "button", "model": self.told["model"], "since": time.time(),
                                    "round": 0, "calls": 0, "stopping": False, "subject": None, "step": "search"}
        elif action == "stop":
            if not self.told["running"]:
                return {"done": False, "problem": "not_running"}
            # (the stopped run keeps its job: a calendar search with its searches)
            job, subject = self.told["running"]["job"], self.told["running"].get("subject")
            self.told["running"] = None
            self.told["runs"].insert(0, {"job": job, "trigger": "button", "provider": self.told["provider"], "model": self.told["model"],
                                         "start": time.time() - 30, "end": time.time(), "outcome": "stopped", "rounds": 2, "calls": 3,
                                         "used": {"in": 9000, "cached": 0, "out": 400}, "searches": 2 if job == "calendar" else None,
                                         "found": None, "kept": None, "dropped": None, "subject": subject})
        elif action == "forget":
            self.told["key"] = "none"
        elif action == "key":
            self.told["key"] = "set"
        return {"done": True, "problem": None}


class PreviewItems:
    """made-up items for the preview, as mcp_server.ItemPages answers: two characters, what they hold,
    a search over a few names and an item's page (any ID gives Copper Ore's figures)"""

    NAMES = {"2770": "Kupfererz", "2840": "Kupferbarren", "2772": "Eisenerz", "10620": "<b>Thoriumerz</b>", "4575": "Gewand des Mondes",
             "2059": "Wolfskopfhelm", "15268": "Zweihandschwert der Bären", "929": "Heiltrank", "6948": "Ruhestein"}

    def __init__(self, now):
        now = int(now)
        self.now = now
        line = lambda key, bags, bank, auctions, verdict, price, usual: {  # noqa: E731
            "key": key, "bags": bags, "bank": bank, "auctions": auctions, "posted": 150 if auctions else None, "verdict": verdict,
            "price": price, "usual": usual, "off": round((price / usual - 1) * 100) if usual else None, "sold": 120.5, "by": "t",
            "sell_at": round(usual * 1.05) if usual else None, "paid": 95, "trend": "up"}
        self.characters = [
            {"character": "1", "class": "Magier", "level": 42, "house": "Normal-Alliance", "at": now - 1800, "gold": 1_234_567,
             "bank_at": now - 2 * 86400, "left": 0, "items": [line("2770", 40, 200, 20, "sell", 138, 100), line("2840", 5, 0, 0, "fair", 130, 128),
                                                              line("10620", 0, 0, 0, None, 0, None)]},
            {"character": "2", "class": "<i>Krieger</i>", "level": 17, "house": "Normal-Horde", "at": now - 5 * 86400, "gold": 8_900,
             "bank_at": None, "left": 12, "items": [line("2772", 12, 0, 0, "hold", 80, 95)]},
        ]

    def items(self, query=None):
        rows = []
        for c in self.characters:
            for one in c["items"]:
                units = one["bags"] + one["bank"] + one["auctions"]
                rows.append({"key": one["key"], "house": c["house"], "bags": one["bags"], "bank": one["bank"], "auctions": one["auctions"],
                             "posted": one["posted"], "units": units, "market": one["price"] or None, "worth": units * one["price"] if one["price"] else None,
                             "verdict": one["verdict"], "price": one["price"], "at": c["at"], "characters": [c["character"]] if units else [],
                             "name": self.NAMES.get(one["key"]),
                             # (as ItemPages.items gives it: 2770 at Normal-Alliance has a recommendation, item())
                             "advice_at": self.now - 5 * 3600 if (one["key"], c["house"]) == ("2770", "Normal-Alliance") else None})
        rows.sort(key=lambda row: -(row["worth"] or 0))
        found = None
        if query:
            found = [{"id": key, "name": name} for key, name in self.NAMES.items() if query.lower() in name.lower() or query == key]
        return {"problem": None, "characters": [dict({name: c[name] for name in ("character", "class", "level", "house", "at", "gold", "bank_at", "left")},
                                                     lines=len(c["items"])) for c in self.characters],
                "gold": sum(c["gold"] for c in self.characters), "mine": rows, "found": found, "query": query,
                "houses": ["Normal-Alliance", "Normal-Blackwater"], "at": self.now}

    def browse(self, house=None, asked=None):
        """the search over made-up rows, filtered and sorted as mcp_server.browse_select does it"""
        import mcp_server  # (here: the page needs the store's code only for its preview)

        def row(item, name, kind, low, market, usual, units, gone, deal=False, variants=0, names=()):
            k = kind or (None, None, None, None, None)
            # (4575: gear listed by its endings only, the cheapest's figures)
            return {"id": item, "name": name, "names": {name.casefold(), *names}, "variants": variants, "cheapest": item == "4575",
                    "low": low, "market": market,
                    "units": units, "gone": gone, "deal": deal, "listed": units > 0, "usual": usual,
                    "dev": round((market / usual - 1) * 100, 1) if market and usual else None, "class": k[0], "sub": k[1],
                    "equip": k[2], "quality": k[3], "level": k[4], "kind": kind is not None}
        rows = [row("2770", "Kupfererz", (7, 7, "", 1, 0), 130, 138, 100, 4484, 790.1, deal=True),
                row("2840", "Kupferbarren", (7, 7, "", 1, 0), 120, 130, 128, 900, 210.0),
                row("2772", "Eisenerz", (7, 7, "", 1, 0), 700, 760, 820, 1200, 300.5),
                row("10620", "<b>Thoriumerz</b>", (7, 7, "", 1, 0), 2400, 2500, 2450, 0, None),
                row("4575", "Gewand des Mondes", (4, 1, "INVTYPE_ROBE", 2, 28), 15000, 18000, 16000, 6, 0.6, variants=4, names=("gewand des adlers",)),
                row("2059", "Wolfskopfhelm", (4, 2, "INVTYPE_HEAD", 3, 0), 250000, 260000, None, 1, None),
                row("15268", "Zweihandschwert der Bären", (2, 8, "INVTYPE_2HWEAPON", 2, None), 42000, 45000, 50000, 3, 1.4),
                row("929", "Heiltrank", (0, 1, "", 1, 12), 95, 110, 105, 2400, 640.2),
                row("6948", "Ruhestein", None, 9, 12, None, 30, 2.0)]
        answer = mcp_server.browse_select(rows, mcp_server.browse_filters(asked or {}))
        there = house if house in ("Normal-Alliance", "Normal-Blackwater") else "Normal-Alliance"
        answer.update(problem=None, house=there, at=self.now - 1200, names={"7": "Handwerkswaren", "7.7": "Metall & Stein", "13": "<i>Schlüssel</i>"})
        return answer

    def item(self, key, house=None):
        now, today = self.now, self.now // 86400
        rnd = random.Random(int(key))
        days = [{"day": time.strftime("%Y-%m-%d", time.gmtime((today - 29 + i) * 86400)), "market": round(100 * (1 + rnd.uniform(-.2, .3))),
                 "lowest": round(90 * (1 + rnd.uniform(-.2, .2))), "units": rnd.randrange(2000, 6000)} for i in range(30) if i != 11]
        held = [{"character": c["character"], "house": c["house"], "key": one["key"], "bags": one["bags"], "bank": one["bank"],
                 "auctions": one["auctions"], "posted": one["posted"], "at": c["at"], "bank_at": c["bank_at"]}
                for c in self.characters for one in c["items"] if one["key"] == key and one["bags"] + one["bank"] + one["auctions"] > 0]
        verdicts = [dict({name: one[name] for name in one if name not in ("bags", "bank", "auctions", "posted")}, house=c["house"], character=c["character"], at=c["at"])
                    for c in self.characters for one in c["items"] if one["key"] == key and one["verdict"]]
        there = house if house in ("Normal-Alliance", "Normal-Blackwater") else "Normal-Alliance"
        return {"problem": None, "id": key, "name": self.NAMES.get(key), "house": there, "houses": ["Normal-Alliance", "Normal-Blackwater"],
                "market": {"house": there, "listed_now": {"market": 138, "lowest": 130, "units": 4484, "listings": 186},
                           "usual_price": {"value": 100}, "daily_history": days,
                           "listed_now_with_random_endings": None, "units_a_day_last_week": {"listed_anew": 820.5, "gone (sold, cancelled or run out)": 790.1},
                           "forever_ah": {"market_14_days": 104, "historical_60_days": 99, "left_the_lists_a_day": 950.2, "days_seen": 14, "vendor_sell_price": 5},
                           "tradeskillmaster_house": {"market_value": 101, "min_buyout": 90, "recent": 99, "historical": 105},
                           "deal_now": {"lot_units": 40, "lot_cost": 2400, "rest_market": 120, "profit_if_resold_at_rest_market": 2160},
                           "weekly_pattern": {"weeks_of_history": 4, "weeks_needed": 3, "pattern": {"cheap_day": "Tuesday", "cheap_day_against_level": -7.5,
                                                                                                 "dear_day": "Saturday", "dear_day_against_level": 6.1}},
                           "auction_lives": {"keys": {key: {"seen": 412, "bought": 96, "mid": 104, "trust": 74, "ranout": 12, "ranout_low": 160}}}},
                "region": {"market_value": 110, "average_paid": 104, "sold_per_day": 120.5},
                "times": {"lists": now - 900, "known": now - 5 * 3600, "tsm_house": now - 3 * 86400, "tsm_region": now - 30 * 3600},
                "mine": {"held": held, "verdicts": verdicts, "listed": bool(verdicts) or bool(held),
                         "trading": {"days": 90, "sums": {"bought_units": 200, "bought_copper": 16000, "sold_units": 160, "sold_copper_after_cut": 19000,
                                                          "came_back_units": 5}, "recent": [
                             {"at": now - 4000, "kind": "s", "units": 20, "copper": 1900}, {"at": now - 9000, "kind": "b", "units": 20, "copper": 1600}],
                             "decisions": {"p": 4, "s": 3}}},
                "characters": self.items()["characters"], "at": now,
                "advice": {"id": key, "house": there, "at": now - 5 * 3600, "stance": "sell", "differs": "", "model": "claude-opus-5-5",
                           "text": "Copper Ore sells well above its usual price this week.\nSell the 240 you hold in stacks of 20 over two days. <b>not bold</b>",
                           "short": "Sell what you hold over the next two days; the rise may not last.", "addon": {"verdict": "sell", "craft": None},
                           "data_at": now - 6 * 3600} if key == "2770" else None,
                # (research notes: a piece of gear with the game's values, two endings (one fits, one poorly) and a source,
                # so that every line of the block shows (8213); Eisenerz (2772) without a web search and without the game's
                # values, so its hints show; none on the others)
                "research": self.RESEARCH.get(key) and dict(self.RESEARCH[key], id=key, at=now - 26 * 3600),
                "facts": {"endings": [{"key": "8213:12719", "name": "Gewand der Eule"}, {"key": "8213:12720", "name": "Gewand des Bären"}],
                          "endings_total": 2} if key == "8213" else None,
                "jumps": self.item_jumps(key), "chart": self.item_chart(key, there)}

    def item_chart(self, key, there):
        """the item page's price history as mcp_server.item_chart gives it: Kupfererz (2770) every stretch and 60
        days held (so "All" is there); Kupferbarren (2840) with eight hours and three blocks the companion was
        off for (gaps); Thoriumerz (10620) one hour, one block and 5 days, too little for the finer ones; the
        others 30 days. At Normal-Blackwater the blocks are still filling (the 6 newest made)"""
        now, rnd = self.now - 600, random.Random(int(key) + 7)
        last = store.hour_of(now)
        starts = [store.block_of(now)]
        while len(starts) < store.FINE_BLOCKS:
            starts.insert(0, store.block_of(starts[0] - 1))

        def figures(base, lists):
            market = round(base * (1 + rnd.uniform(-.08, .08)))
            units = rnd.randrange(3000, 5000)
            return {"market": market, "low": round(market * (1 - rnd.uniform(.02, .12))), "high": round(market * (1 + rnd.uniform(.02, .15))),
                    "units": units, "lists": lists}
        hours = [dict(figures(120, 3), at=last - (store.FINE_HOURS - 1 - i) * 3600) for i in range(store.FINE_HOURS)
                 if not (key == "10620" and i < store.FINE_HOURS - 1 or key == "2840" and 6 <= i < 14)]
        blocks = []
        for i, start in enumerate(starts):
            if key == "10620" and i < store.FINE_BLOCKS - 1 or key == "2840" and 10 <= i < 13 or there == "Normal-Blackwater" and i < store.FINE_BLOCKS - 6:
                continue
            block = figures(115, 18)
            blocks.append(dict(block, start=start, cheapest=block["low"] - 5, cheapest_high=block["low"] + 3, units_low=block["units"] - 400))
        held, today = 60 if key == "2770" else 5 if key == "10620" else 30, now // 86400
        days = [{"day": today - held + 1 + i, "market": round(100 * (1 + rnd.uniform(-.2, .3))), "low": round(90 * (1 + rnd.uniform(-.2, .2))),
                 "units": rnd.randrange(2000, 6000)} for i in range(held)]
        return {"clock": "local", "at": now, "hours_from": last - (store.FINE_HOURS - 1) * 3600, "bounds": starts + [store.block_after(starts[-1])],
                "hours": hours, "blocks": blocks, "days": days, "filling": there == "Normal-Blackwater"}

    def item_jumps(self, key):
        """the item page's jumps as mcp_server.item_jumps gives them (its pattern jumps.pattern's of the counted
        starts): Kupfererz (2770) four of single lists (one of them a single list, counted nowhere) and a coarse
        one, its three counted starts in the evening, so a pattern; Kupferbarren (2840) one, too few for one;
        Eisenerz (2772) three scattered, a pattern of which nothing stands out; the others none"""
        now, day = self.now, self.now - self.now % 86400

        def one(start, hours, base, peak, looks, coarse=False, running=False):
            return {"start": start, "end": start + round(hours * 3600), "running": running, "hours": hours, "base": base, "peak": peak,
                    "factor": peak // base, "looks": looks, "coarse": coarse, "level": False}
        if key == "2770":
            # (local evenings: 19:00 by this computer's clock)
            evening = lambda days: day - days * 86400 + 19 * 3600 - time.localtime(day).tm_gmtoff  # noqa: E731
            starts = [evening(3), evening(7), evening(10), evening(14)]
            rows = [one(starts[0], 5.3, 100, 420, 16), one(starts[1], 0, 100, 380, 1), one(starts[2], 9.7, 98, 350, 29),
                    one(starts[3], 3.0, 102, 510, 9), one(day - 26 * 86400, 47.99, 95, 330, 2, coarse=True)]
            return {"rows": rows, "pattern": jumps.pattern([starts[0], starts[2], starts[3]]), "least": 3}
        if key == "2840":
            return {"rows": [one(now - 2 * 86400, 2.0, 120, 400, 6)], "pattern": None, "least": 3}
        if key == "2772":
            starts = [now - 86400 - 5 * 3600, now - 4 * 86400 - 13 * 3600, now - 9 * 86400 - 21 * 3600]
            return {"rows": [one(at, 4.0, 800, 2600, 12) for at in starts], "pattern": jumps.pattern(starts), "least": 3}
        return {"rows": [], "pattern": None, "least": 3}

    def flips(self, house=None, asked=None):
        """the Flips view over made-up rows, ordered and paged as mcp_server.flip_select does it: three jumps
        running (one held, one that sells slowly, one whose sales a day are unknown), seven candidates (one
        without a potential, one whose name is markup), 62 lines of the log (two pages: coarse ones, a new
        level, single lists, the running ones); at Normal-Blackwater
        the log still being built (180 of 216 lists read): nothing running, no candidates, the log as far as it is"""
        import mcp_server  # (here: the page needs the store's code only for its preview)
        now = self.now
        rnd = random.Random(11)
        names = dict(self.NAMES, **{"2589": "Leinenstoff", "4306": "Seidenstoff", "13888": "Dunkelwasserbarsch", "6362": "Roher Steinschuppenkabeljau"})
        running = [
            {"id": "2770", "name": names["2770"], "since": now - 5 * 3600, "base": 100, "price": 410, "factor": 4, "peak": 420, "looks": 16, "held": 240, "note": None},
            {"id": "13888", "name": names["13888"], "since": now - 50 * 60, "base": 900, "price": 3300, "factor": 3, "peak": 3300, "looks": 3, "held": 0, "note": "slow"},
            {"id": "6362", "name": names["6362"], "since": now - 26 * 3600, "base": 45, "price": 160, "factor": 3, "peak": 190, "looks": 70, "held": 0, "note": "unknown"}]

        def candidate(item, j30, j90, factor, hours, last, price, base, gone, potential, buy, held):
            return {"id": item, "name": names.get(item), "j30": j30, "j90": j90, "factor": factor, "hours": hours, "last": now - last * 86400,
                    "price": price, "base": base, "dev": round((price / base - 1) * 100, 1), "gone": gone, "potential": potential, "buy": buy, "held": held}
        candidates = [candidate("2840", 3, 5, 4.0, 6.5, 2, 118, 120, 210.0, 78, 640, 5), candidate("2772", 2, 4, 3.0, 30.0, 6, 700, 820, 300.5, 64, 150, 12),
                      candidate("10620", 1, 2, 5.5, 2.3, 40, 2400, 2450, None, None, 30, 0), candidate("2589", 2, 3, 3.0, 11.0, 9, 14, 12, 4100.0, 55, 1200, 0),
                      candidate("4306", 0, 2, 3.5, 48.0, 50, 95, 90, 620.2, 31, 0, 400), candidate("929", 1, 2, 4.0, 1.0, 12, 104, 105, 640.2, 47, None, 0),
                      candidate("6948", 2, 2, 3.0, 0.7, 20, 11, 9, 2.0, 12, 90, 0)]
        log = []
        keys = ["2770", "2840", "2772", "10620", "2589", "4306", "929", "13888", "6362"]
        for i in range(59):
            item, start = keys[i % len(keys)], now - (i + 1) * 61 * 3600 - rnd.randrange(3600)
            coarse, looks = i >= 50, rnd.choice((1, 2, 4, 9, 18, 40)) if i < 50 else rnd.randrange(1, 4)
            hours = round(rnd.uniform(24, 72) if coarse else (looks - 1) * 20 / 60 + rnd.uniform(0, 1), 1)
            base = rnd.randrange(10, 3000)
            if coarse:
                start -= start % 86400
            log.append({"id": item, "name": names.get(item), "start": start, "end": start + round(hours * 3600), "running": False, "hours": hours,
                        "base": base, "peak": base * rnd.randrange(3, 7), "factor": None, "before": rnd.randrange(50, 5000), "low": rnd.randrange(5, 400),
                        "looks": looks, "coarse": coarse, "level": i == 7})
        for r in log:
            r["factor"] = r["peak"] // r["base"]
        for r in running:
            log.append({"id": r["id"], "name": r["name"], "start": r["since"], "end": now - 600, "running": True, "hours": round((now - 600 - r["since"]) / 3600, 1),
                        "base": r["base"], "peak": r["peak"], "factor": r["peak"] // r["base"], "before": 4000, "low": 120, "looks": r["looks"],
                        "coarse": False, "level": False})
        there = house if house in ("Normal-Alliance", "Normal-Blackwater") else "Normal-Alliance"
        # (Blackwater's log is still being built: nothing running, no candidates yet, the log as far as it is)
        building = there == "Normal-Blackwater"
        built = {"running": [] if building else running, "candidates": [] if building else candidates, "log": log, "gold_known": True,
                 "building": building, "mark": {"since": now - 3 * 86400, "begin": now - 25 * 86400, "done": not building,
                                                "read": 180 if building else 216, "total": 216}}
        answer = mcp_server.flip_select(built, mcp_server.flip_filters(asked or {}))
        answer.update(problem=None, house=there, houses=["Normal-Alliance", "Normal-Blackwater"], at=now - 840)
        return answer

    RESEARCH = {
        "8213": {"provider": "anthropic", "model": "claude-opus-5-5", "language": "de", "web": True, "facts": True, "checked": True,
                 "text": "Werte aus dem Spiel:\nEin Brustteil aus Stoff, Stufe 45, ab Stufe 40, +12 Ausdauer.\nAus dem Netz:\n"
                         "Es stammt aus Uldaman. <b>nicht fett</b>\nEinschätzung:\nMagier und Priester tragen es beim Leveln eine Weile.",
                 "short": "Stoffträger zwischen Stufe 40 und 50 suchen es.", "demand": "few", "for": "Magier, Priester, Stufe 40 bis 50",
                 "endings": {"12719": "fit", "12720": "poor"},
                 "sources": [{"source": "https://www.example-wowdb.org/item=8213", "host": "www.example-wowdb.org"},
                             {"source": "javascript:alert(1)", "host": "not a link"}]},
        "2772": {"provider": "anthropic", "model": "claude-opus-5-5", "language": "de", "web": False, "facts": False, "checked": False,
                 "text": "Einschätzung:\nSchmiede und Ingenieure der Stufen 20 bis 35 suchen es; wer levelt, kauft es lieber, als es abzubauen.",
                 "short": "Schmiede und Ingenieure beim Leveln suchen es.", "demand": "sought", "for": "Schmiede, Ingenieure, Stufe 20 bis 35",
                 "endings": {}, "sources": []},
    }


class RetailPreviewItems(PreviewItems):
    """the preview's Items view of a Retail realm, as a real one answers: plain item IDs, no endings, no
    figures of Forever AH or TradeSkillMaster, nothing the characters hold (that follows later)"""

    HOUSE = "Realm-1403"

    def items(self, query=None):
        found = super().items(query)
        return dict(found, characters=[], gold=0, mine=[], houses=[self.HOUSE])

    def browse(self, house=None, asked=None):
        import mcp_server  # (here: the page needs the store's code only for its preview)

        def row(item, name, kind, low, market, usual, units, gone, deal=False):
            return {"id": item, "name": name, "names": {name.casefold()} if name else set(), "variants": 0, "cheapest": False, "low": low,
                    "market": market, "units": units, "gone": gone, "deal": deal, "listed": units > 0, "usual": usual,
                    "dev": round((market / usual - 1) * 100, 1) if market and usual else None, "class": kind[0], "sub": kind[1],
                    "equip": kind[2], "quality": kind[3], "level": kind[4], "kind": True}
        rows = [row("2770", "Kupfererz", (7, 7, "", 1, 0), 130, 138, 100, 4484, 790.1, deal=True),
                row("2840", "Kupferbarren", (7, 7, "", 1, 0), 120, 130, 128, 900, 210.0),
                row("929", "Heiltrank", (0, 1, "", 1, 12), 95, 110, 105, 2400, 640.2),
                row("2772", None, (7, 7, "", 1, 0), 700, 760, 820, 1200, 300.5)]
        answer = mcp_server.browse_select(rows, mcp_server.browse_filters(asked or {}))
        answer.update(problem=None, house=self.HOUSE, at=self.now - 1200, names={"7": "Handwerkswaren", "7.7": "Metall & Stein"})
        return answer

    def item(self, key, house=None):
        found = super().item(key.split(":")[0])
        market = dict(found["market"], house=self.HOUSE, forever_ah=None, tradeskillmaster_house=None, listed_now_with_random_endings=None)
        market["auction_lives"] = {"keys": {k: v for k, v in market["auction_lives"]["keys"].items() if ":" not in k}}
        mine = found["mine"]
        trading = dict(mine["trading"], recent=[], sums={name: 0 for name in mine["trading"]["sums"]})
        return dict(found, house=self.HOUSE, houses=[self.HOUSE], market=market, region=None,
                    mine=dict(mine, held=[], verdicts=[], listed=False, trading=trading),
                    times=dict(found["times"], known=None, tsm_house=None, tsm_region=None))


class PreviewMarkets:
    """made-up markets for the preview (as companion.Markets answers): two of Forever's houses ticked,
    three Retail realms (one switched off, one sharing its auction house, one without a known name), a
    region's realm list to search, retail.json said to be unreadable till it is set aside; its buttons
    change only this. shown: one of Preview.SETUP: the first setup with nothing done, every access refused, done
    but its access refused since, or finished; what is typed as the access is dropped at once. No file, no request."""

    INDEX = [{"id": 1403, "name": "Blackrock", "slug": "blackrock"}, {"id": 1404, "name": "Lothar", "slug": "lothar"},
             {"id": 1302, "name": "Archimonde", "slug": "archimonde"}, {"id": 1105, "name": "Kazzak", "slug": "kazzak"},
             {"id": 1080, "name": "Blackmoore", "slug": "blackmoore"}, {"id": 1081, "name": "Black <b>Scar</b>", "slug": "black-scar"}] + [
        # (enough more for the list's own limit to be reached in the preview: search "ar")
        {"id": 1200 + n, "name": name, "slug": name.lower().replace(" ", "-").replace("'", "")} for n, name in enumerate(
            ("Aegwynn", "Alexstrasza", "Alleria", "Aman'Thul", "Antonidas", "Anub'arak", "Area 52", "Arthas", "Arygos", "Azshara"))]

    def __init__(self, now, shown=None):
        self.now, self.refuses = now, shown == "setup-refused"
        # (without a setup's word: as with the player's own config.json and credentials.json)
        self.config, self.access, self.region = shown not in Preview.SETUP, "file", "eu"
        if not self.config:
            self.access = {"setup-done": "set", "setup-later-refused": "refused"}.get(shown, "none")
        self.forever_on = {"Normal-Alliance", "Normal-Blackwater"}
        self.realms = [
            {"market": "retail-eu-1403", "key": "Realm-1403", "number": 1403, "name": "Blackrock", "on": True, "shared": ["Lothar"]},
            {"market": "retail-eu-1302", "key": "Realm-1302", "number": 1302, "name": "Archimonde", "on": True, "shared": []},
            {"market": "retail-eu-1105", "key": "Realm-1105", "number": 1105, "name": None, "on": False, "shared": []},
        ]
        self.unreadable = ["retail.json"] if self.config else []
        if shown in ("setup", "setup-refused"):
            self.forever_on, self.realms, self.region = set(), [], None
        self.items_ = RetailPreviewItems(now)

    def first_setup(self):
        houses = self.config or bool(self.forever_on) or any(r["on"] for r in self.realms)
        return {"config": self.config, "access": self.access, "region": self.region, "houses": houses, "games": ["forever", "retail"],
                "done": self.access in ("file", "set", "unchecked") and houses and self.region is not None}

    def overview(self, language="en"):
        return {"forever": {"houses": sorted(self.forever_on)},
                "retail": {"realms": [{name: r[name] for name in ("market", "key", "number", "name", "on")} for r in self.realms]}}

    def settings(self, language="en"):
        import forever

        rows = [{"mode": mode, "cells": [{"key": f"{mode}-{side}", "on": f"{mode}-{side}" in self.forever_on}
                                         if (mode, side) in forever.HOUSES else None for side in forever.SIDES]} for mode in forever.MODES]
        return {"forever": {"sides": list(forever.SIDES), "rows": rows, "from_config": False},
                "retail": {"region": "eu", "regions": list(REGIONS), "realms": [dict(r) for r in self.realms],
                           "most": markets.MOST_REALMS, "listed_most": markets.MOST_LISTED},
                "unreadable": list(self.unreadable)}

    def search(self, region, text, language="en"):
        return {"problem": None, "hits": markets.search(self.INDEX, text)}

    def change(self, action, given):
        on = sum(1 for r in self.realms if r["on"])
        if action == "house":
            (self.forever_on.add if given["on"] else self.forever_on.discard)(given["key"])
        elif action in ("access", "forget") and self.access == "file":
            return {"done": False, "problem": "file", "name": "credentials.json"}
        elif action == "access":
            if self.refuses:
                return {"done": False, "problem": "refused"}
            self.access = "set"
        elif action == "forget":
            self.access = "none"
        elif action == "region":
            if self.config:
                return {"done": False, "problem": "file", "name": "config.json"}
            self.region = given["region"]
        elif action == "aside":
            self.unreadable = [name for name in self.unreadable if name != given["name"]]
        elif action == "switch":
            found = next((r for r in self.realms if r["number"] == given["number"]), None)
            if found is None:
                return {"done": False, "problem": "bad"}
            if given["on"] and not found["on"] and on >= markets.MOST_REALMS:
                return {"done": False, "problem": "limit"}
            found["on"] = given["on"]
        elif action == "remove":
            self.realms = [r for r in self.realms if r["number"] != given["number"]]
        elif action == "add":
            name = next((each["name"] for each in self.INDEX if each["id"] == given["id"]), None)
            # (the region's refusal and the list's limit, as companion.Markets answers them)
            if given["region"] != "eu" and self.realms:
                return {"done": False, "problem": "region"}
            if any(r["number"] == given["id"] for r in self.realms):
                return {"done": True, "problem": None, "on": True}
            if len(self.realms) >= markets.MOST_LISTED:
                return {"done": False, "problem": "listed"}
            self.realms.append({"market": f"retail-{given['region']}-{given['id']}", "key": f"Realm-{given['id']}", "number": given["id"],
                                "name": name, "on": on < markets.MOST_REALMS, "shared": []})
            return {"done": True, "problem": None if on < markets.MOST_REALMS else "limit", "on": on < markets.MOST_REALMS}
        return {"done": True, "problem": None}

    def stats_body(self, name):
        """a realm's made-up statistics as a real one's are: Forever's sample without what Retail does
        not have (Forever AH's figures, picks and trade on them; gear's endings)"""
        found = next((r for r in self.realms if r["market"] == name and r["on"]), None)
        if found is None:
            return None
        made = made_up_stats(int(time.time()))
        house = dict(made["houses"][0], key=found["key"], id=found["number"], known=0, known_at=None)
        market = dict(house["market"], picks=[], trade=[])
        for part in ("up", "down"):
            market[part] = [each for each in market[part] if ":" not in each["key"]]
        house["market"] = market
        names = {key: name for key, name in made["names"].items() if ":" not in key}
        return json.dumps({"failed": None, "stats": dict(made, houses=[house], names=names)}, allow_nan=False).encode()

    def items(self, name):
        return self.items_ if any(r["market"] == name for r in self.realms) else None


def made_up_stats(now):
    """Made-up statistics for the preview, as stats.snapshot gives them: the faction's house with a
    month of figures, weekly plans, one-sided findings and the lives of auctions; Blackwater with 12
    days, too few weeks, no lives followed and no figures of Forever AH (so no picks, nothing that turns over). Some items have no name, one name carries markup and
    quotes (the page shows it as text)."""
    rnd = random.Random(7)
    today = now // 86400
    weekday = (today + 3) % 7 + 1  # (today's, a UTC day: outlook.weekday)
    other = weekday % 7 + 1

    def walk(start, step, spread, days, missing=()):
        values, value = [], start
        for day in range(days):
            value *= 1 + rnd.uniform(-step, step)
            values.append(None if day in missing else round(value * (1 + rnd.uniform(-spread, spread))))
        return values

    names = {
        "2770": "Kupfererz", "2840": "Kupferbarren", "2772": "Eisenerz", "3575": "Eisenbarren", "2589": "Leinenstoff",
        "4306": "Seidenstoff", "14047": "Runenstoff", "12359": "Thoriumbarren", "7910": "Sternrubin", "13463": "Traumblatt",
        "8831": "Lila Lotus", "4338": "Magiestoff", "13926": "Goldene Perle", "6037": "Echtsilberbarren", "2447": "Friedensblume",
        "765": "Silberblatt", "3820": "Würgetang", "2449": "Erdwurzel", "10620": "<b>Thoriumerz</b>",
        "7078": 'Essenz des Feuers "heiß" & <i>scharf</i>',
    }
    # (no name known: 12808, 7076, 16203, 11176 and the piece of gear 4575:12726)
    keys = list(names) + ["12808", "7076", "16203", "11176", "4575:12726"]
    rnd.shuffle(keys)

    def moved(sign, count, first):
        return [{"key": keys[first + i], "change": round(sign * rnd.uniform(15, 60), 1), "market": rnd.randrange(80, 90000)}
                for i in range(count)]

    level = [round(100 + 3 * math.sin(day / 4) + rnd.uniform(-1.5, 1.5), 1) for day in range(30)]
    level[11] = None
    gaps = [1, 5, 22]
    alliance = {
        "key": "Normal-Alliance", "id": 111, "lists": {"items": now - 900, "commodities": now - 840}, "lists_day": 46, "lists_held": {},
        "at": now - 900, "today": today, "history": {"first": today - 34, "own": 33, "keep": 35}, "known": 13980, "known_at": now - 5 * 3600,
        "market": {
            "items": 14250, "auctions": 61870, "units": 1543210, "index7": -2.4, "index1": 0.6,
            "rising": 412, "falling": 388, "compared": 2210, "posted": 182400, "gone": 176500, "rose": 23, "judged": 37,
            "first": today - 29, "level": level, "supply": walk(1_500_000, 0.03, 0.01, 30, {11}),
            "posted_days": [None] * 9 + walk(190_000, 0.05, 0.05, 21, {6}),
            "gone_days": [None] * 9 + walk(185_000, 0.05, 0.05, 21, {6}),
            "up": moved(1, 5, 0), "down": moved(-1, 5, 5),
            "picks": [{"key": keys[10 + i], "change": round(-rnd.uniform(21, 45), 1), "market": rnd.randrange(60, 40000),
                       "past": rnd.randrange(100, 60000), "sold": round(rnd.uniform(5, 300), 1), "from": "known" if i == 4 else "days"}
                      for i in range(6)],
            "trade": [{"key": keys[i], "change": None if i == 3 else round(rnd.uniform(-12, 12), 1), "market": rnd.randrange(50, 250000),
                       "sold": round(rnd.uniform(20, 3000), 1)} for i in range(20)],
            "times": [None if slot in gaps else round(rnd.uniform(-4.5, 4.5), 1) for slot in range(28)],
            "busy": [None if slot in gaps else round(rnd.uniform(55, 175)) for slot in range(28)],
        },
        "weekly": {
            "at": now - 3 * 3600, "weeks": 4, "least": 3, "since": today - 35, "days": [-1.2, 0.4, 0.9, 1.1, 0.6, -0.8, -1.4],
            "plans": [
                {"key": "2770", "buy": weekday, "sell": other, "cycles": 4, "made": 4, "gain": 14.2, "cheap": -9.5, "dear": 6.1,
                 "cheap_weeks": 4, "dear_weeks": 3, "cheap_of": 4, "dear_of": 4},
                {"key": "12808", "buy": 6, "sell": 2, "cycles": 4, "made": 3, "gain": 11.0, "cheap": -8.1, "dear": 5.4,
                 "cheap_weeks": 4, "dear_weeks": 4, "cheap_of": 4, "dear_of": 4},
                {"key": "13463", "buy": 7, "sell": weekday, "cycles": 3, "made": 2, "gain": 9.6, "cheap": -7.0, "dear": 5.2,
                 "cheap_weeks": 3, "dear_weeks": 3, "cheap_of": 4, "dear_of": 4},
                {"key": "7078", "buy": 1, "sell": 4, "cycles": 4, "made": 1, "gain": -2.3, "cheap": -6.2, "dear": 5.0,
                 "cheap_weeks": 3, "dear_weeks": 3, "cheap_of": 4, "dear_of": 4},
                {"key": "14047", "buy": 6, "sell": None, "cycles": None, "made": None, "gain": None, "cheap": -11.0, "dear": None,
                 "cheap_weeks": 4, "dear_weeks": None, "cheap_of": 4, "dear_of": None},
                {"key": "16203", "buy": weekday, "sell": None, "cycles": None, "made": None, "gain": None, "cheap": -6.4, "dear": None,
                 "cheap_weeks": 3, "dear_weeks": None, "cheap_of": 4, "dear_of": None},
                {"key": "8831", "buy": None, "sell": 5, "cycles": None, "made": None, "gain": None, "cheap": None, "dear": 7.7,
                 "cheap_weeks": None, "dear_weeks": 4, "cheap_of": None, "dear_of": 4},
            ],
        },
        "lives": {"at": now - 2 * 3600, "since": now - 40 * 86400, "days": 41, "keys": 3120, "priced": 2610, "firm": 410,
                  "medium": 980, "low": 1220, "seen": 48210, "bought": 9120, "ranout": 15400, "flip_keys": 37, "flips_done": 96,
                  "bases": 640},
    }
    blackwater = {
        "key": "Normal-Blackwater", "id": 117, "lists": {"items": now - 960, "commodities": None}, "lists_day": 22,
        # (lists past the 48 hours still kept: blocks not made yet, and some to be cut at the next look)
        "lists_held": {"blocks": 12, "cut": 30},
        "at": now - 960, "today": today, "history": {"first": today - 11, "own": 12, "keep": 35}, "known": 0, "known_at": None,
        "market": {
            "items": 3120, "auctions": 9410, "units": 210400, "index7": None, "index1": 1.2,
            "rising": 31, "falling": 20, "compared": 130, "posted": None, "gone": None, "rose": 1, "judged": 1,
            "first": today - 29, "level": [None] * 18 + [round(100 + rnd.uniform(-2, 2), 1) for _ in range(12)],
            "supply": [None] * 18 + walk(200_000, 0.04, 0.02, 12), "posted_days": [None] * 30, "gone_days": [None] * 30,
            "up": moved(1, 2, 3), "down": moved(-1, 1, 8), "picks": [],
            "trade": [],
            "times": [None] * 28, "busy": [None] * 28,
        },
        "weekly": {"at": now - 3 * 3600, "weeks": 1, "least": 3, "since": today - 12, "days": [None] * 7, "plans": []},
        "lives": None,
    }
    return {"at": now - 600, "took": 0.41, "database": 412_345_678, "free": 251_658_240, "houses": [alliance, blackwater], "names": names}


def preview(shown="offer"):
    """serves the page with a made-up state till Ctrl+C (or its Quit); no lock, no file, no look"""
    state = Preview(shown)
    server = serve(state)
    print(f"Preview: {address(server)}  (Ctrl+C ends it)")
    try:
        while not state.quitting:
            time.sleep(0.5)
    except KeyboardInterrupt:
        pass
    server.shutdown()
    server.server_close()
    print("Ended.")


# The page's words, English and German, by key; {0}, {1}… are filled in by the page. Both languages
# have every key (a test holds them to it). Figures, dates and coins are formatted by the page for the
# language (Intl: thousands separators, short month names, weekdays).
WORDS = {
    "en": {
        "title": "NyoTrades Companion",
        "lang": "Language",
        "house": "House",
        "b.look": "Look now",
        "b.pause": "Pause",
        "b.resume": "Resume",
        "b.quit": "Quit the companion",
        "b.clear": "Clear",
        "v.overview": "Overview",
        "v.market": "Market",
        "v.week": "Weekly plan",
        "v.auctions": "Auctions",
        "v.learned": "Learned",
        "v.ai": "AI",
        "v.log": "Log",
        "pill.running": "Running",
        "pill.looking": "Looking",
        "pill.paused": "Paused",
        "pill.failed": "Last look failed",
        "pill.partly": "Last look partly failed",
        "pill.quitting": "Quitting",
        "pill.ended": "Not running",
        "pill.connecting": "Connecting",
        "next.in": "Next look in {0} (at {1})",
        "next.looking": "Looking since {0}",
        "next.paused": "No look while paused",
        "next.starting": "Starting",
        "down.gone": "The companion is not running. Start it again to see new figures.",
        "down.anew": "The companion was started anew. Reload this page.",
        "down.error": "The companion answered with an error ({0}).",
        "note.notdone": "Not done ({0}).",
        "note.noanswer": "Not done: the companion did not answer.",
        "confirm.quit": "End the companion? It stops looking for auctions until started again.",
        "confirm.clear": "Remove the advice your AI left? The game shows it until a /reload.",
        "confirm.clearevent": "Remove the event advice your AI left? The game shows it until a /reload.",
        "fmt.pct": "{0}%",
        "fmt.of": "{0}% of usual",
        "age.min": "{0} min",
        "age.h": "{0} h",
        "age.d": "{0} days",
        "ago": "{0} ago",
        "ago.d": "{0} days ago",
        "stand": "as of {0}",
        "none": "none",
        "item.id": "Item {0}",
        "item.variant": "Item {0} (variant {1})",
        "names": "Names known for {0} of the {1} items on this page: the names the game saved, else TradeSkillMaster's, for gear also the base item's; the others by their ID.",
        "stats.notyet": "No statistics yet: they are worked out at the start and after every look.",
        "stats.failed": "Statistics not available: working them out failed at {1} ({0}).",
        "stats.older": "Shown are those of {0}.",
        "stats.unavailable": "Statistics not available.",
        "stats.nomarket": "No auction list of this house read yet.",
        "stats.took": "Statistics worked out {0} in {1} s.",
        "few.days": "Too few days yet: {0} of {1}.",
        "o.auctions": "Auction data",
        "o.game": "Game data",
        "o.tsm": "TradeSkillMaster files",
        "o.history": "History",
        "o.lists": "{0} lists in 24 h · newest {1}",
        "o.nolists": "No auction list read yet.",
        "o.lastnew": "New data last read {0}.",
        "o.game.none": "Not read yet (the game writes it at logout and /reload).",
        "o.game.sub": "{0} new lines · saved by the game {1}",
        "o.tsm.off": "Not read (\"tsm\": false in config.json).",
        "o.tsm.none": "Not read yet.",
        "o.tsm.old": "Older than {0} h: {1}; TradeSkillMaster's figures of it may be out of date.",
        "o.tsm.missing": "No file for {0}.",
        "o.history.days": "{0} days",
        "o.history.sub": "of own lists, of the {0} kept",
        "o.history.week": "Weekly patterns: {0} of {1} weeks",
        "o.history.weekready": "Weekly patterns: {0} weeks (enough)",
        "o.history.weeknone": "Weekly patterns: not worked out yet",
        "o.history.profile": "Day profile: {0} of {1} days",
        "o.today": "Today",
        "o.today.head": "{0}, {1}. Picks and movers by the newest lists; weekdays are UTC days.",
        "o.level": "Price level, last {=level_days} days",
        "o.looks": "Last looks",
        "o.tolog": "All looks in the log",
        "tag.pick": "Cheap",
        "tag.up": "Rose",
        "tag.down": "Fell",
        "tag.buy": "Buy day",
        "tag.sell": "Sell day",
        "tag.info": "Note",
        "today.up": "{0} against its middle price of the week before; now {1}.",
        "today.nopicks": "Nothing is cheap against its own past just now while it sells and was steady.",
        "today.buy": "Its cheap day: {0} {1} against its weekly level, {2} or more under in {3} of {4} weeks.",
        "today.sell": "Its dear day: {0} {1} against its weekly level, {2} or more over in {3} of {4} weeks.",
        "today.week.few": "Too few data for weekly patterns yet: {0} of {1} weeks.",
        "today.week.none": "Weekly patterns not worked out yet (once a UTC day, when Data.lua is written).",
        "today.week.nothing": "No weekly pattern names today ({0}, UTC) as a buy or sell day.",
        "today.week.more": "{0} more on the weekly plan.",
        "a.head": "Advice from your AI",
        "a.written": "Written {0} ({1}) by an AI through mcp_server.py, not by the addon's rules. The companion passes it on to the game within seconds; the game shows it after a /reload.",
        "a.none": "None. An AI connected through mcp_server.py can leave one here (see MCP.md).",
        "e.head": "Event advice from your AI",
        "e.day": "For the event on {0} (UTC).",
        "e.over": "The event is over: the game no longer shows this advice.",
        "e.none": "None. An AI connected through mcp_server.py can leave one for a coming event here (see MCP.md).",
        "a.forecast": "AI-generated market forecast",
        "a.written.forecast": "Written {0} ({1}) by the AI you set up on the AI page. The companion passes it on to the game within seconds; the game shows it after a /reload.",
        "ai.about": "Here the companion runs an AI of your choice itself: pick a provider, enter your API key and pick a model. The AI then writes your market forecast, a recommendation for a single Item when you ask for one (on the Items view), and searches for the calendar's events (on the Calendar view).",
        "ai.off": "The AI view is not available in this run of the companion.",
        "ai.conn": "Provider and key",
        "ai.provider": "Provider",
        "ai.p.anthropic": "Anthropic (Claude)",
        "ai.p.openai": "OpenAI",
        "ai.p.gemini": "Google Gemini",
        "ai.p.custom": "Own address (OpenRouter, a local model …)",
        "ai.address": "Address",
        "ai.address.note": "A server that speaks OpenAI's chat completions, for example openrouter.ai/api/v1, or 127.0.0.1:11434/v1 for a model on this computer.",
        "ai.address.plain": "This address is reached without encryption: the key and your data go over the network as they are. Use it only on this computer or in your own network.",
        "ai.key": "API key",
        "ai.key.save": "Save key",
        "ai.key.forget": "Remove key",
        "ai.key.set": "A key is set.",
        "ai.key.none": "No key set.",
        "ai.key.none.custom": "No key set (a model on this computer may need none).",
        "ai.key.unreadable": "The saved key cannot be read on this computer or by this Windows user. Enter it again.",
        "ai.key.where": "The key stays on this computer (fetcher\\data\\ai_key.json), protected by Windows for your user account. It goes only to the provider you chose. Removing it here does not cancel it at the provider.",
        "ai.key.where.plain": "The key stays on this computer (fetcher/data/ai_key.json), as it is, in a file only your user account may read. It goes only to the provider you chose. Removing it here does not cancel it at the provider.",
        "confirm.forget": "Remove the saved key from this computer?",
        "ai.model": "Model",
        "ai.model.none": "(pick one)",
        "ai.model.own": "or type its name:",
        "b.save": "Save",
        "ai.models.load": "Load the list",
        "ai.models.loading": "Loading the provider's models …",
        "ai.models.count": "{0} models in the provider's list (loaded {1}).",
        "ai.models.failed": "The list could not be loaded: {0}",
        "ai.model.pick": "Pick a model before the first run.",
        "ai.cost": "Every run costs money at your provider; larger models cost more.",
        "ai.language": "Language of the AI's texts",
        "ai.lang.en": "English",
        "ai.lang.de": "Deutsch",
        "ai.test": "Test connection",
        "ai.test.loading": "Testing …",
        "ai.test.ok": "Key and model work ({0}).",
        "ai.test.failed": "Test failed ({0}): {1}",
        "ai.forecast": "Market forecast",
        "ai.forecast.about": "The AI reads the kept calendar and the stored data and writes a short outlook for the next 2 to 4 weeks: what is coming, what it means for goods, what to stock up on and when to sell. It is shown on the overview and in the game's Companion tab, headed “AI-generated market forecast”.",
        "ai.sent": "What goes to the provider: the kept calendar, the stored market data, your gold and stock by character number and your trading record (purchases, sales, returns); never a character's name.",
        "ai.schedule.note": "An outlook for weeks seldom needs more than one run a week.",
        "ai.replaces": "A new forecast replaces advice left there by another AI.",
        "ai.run": "Run now",
        "ai.stop": "Stop",
        "ai.idle": "No run under way.",
        "ai.running": "Running since {0} ({1}): round {2}, {3} tool calls.",
        "ai.stopping": "Stopping …",
        "ai.schedule": "Schedule",
        "ai.s.off": "off",
        "ai.s.daily": "daily",
        "ai.s.weekly": "weekly",
        "ai.cap": "Runs a month at most",
        "ai.month": "{0} of {1} runs this month.",
        "ai.next": "Next scheduled run from {0}, once new auction data has come in. The companion has to be running for it.",
        "ai.skipped.no_new_data": "Waiting: no new auction data since the last forecast.",
        "ai.skipped.cap": "Held back: this month's runs are used up.",
        "ai.skipped.no_key": "Held back: no key set.",
        "ai.skipped.no_model": "Held back: no model picked.",
        "ai.skipped.no_address": "Held back: no address set.",
        "ai.skipped.busy": "Held back: a run is under way.",
        "ai.runs": "Last runs",
        "ai.runs.none": "No run yet.",
        "ai.h.when": "When",
        "ai.h.how": "Started",
        "ai.h.model": "Model",
        "ai.h.outcome": "Outcome",
        "ai.h.used": "Used",
        "ai.how.button": "by hand",
        "ai.how.schedule": "scheduled",
        "ai.how.asked": "asked in the game",
        "ai.how.auto": "by itself",
        "ai.research": "Research on items",
        "ai.research.about": "Researches by itself gear the game has shown you (deals, bags, auctions, watch list) and that has no note yet. Each research counts as one run in the month; with a web search the provider's search fee comes on top.",
        "ai.research.auto": "By itself",
        "ai.ra.off": "off",
        "ai.ra.3": "3 a day",
        "ai.ra.5": "5 a day",
        "ai.research.today": "{0} of {1} today.",
        "ai.research.waiting": "Asks from the game waiting: {0}.",
        "ai.used": "{0} in, {1} cached, {2} out",
        "ai.used.note": "Used: what the provider counts as read and written (cached input costs less). Your provider bills by it.",
        "ai.out.ok": "Forecast written. It is on the page now and in the game after a /reload.",
        "ai.out.stopped": "Stopped.",
        "ai.out.interrupted": "Broken off: the companion was closed during the run.",
        "ai.out.wrong_key": "The key was refused. Check it at your provider and enter it again.",
        "ai.out.not_allowed": "The key may not use this model. Check your account at the provider, or pick another model.",
        "ai.out.no_credit": "No credit left at the provider. Top up your account there.",
        "ai.out.rate_limit": "The provider's rate limit was reached. Try again later.",
        "ai.out.limit": "The provider's rate limit or quota was reached. Try again later, or check your plan there.",
        "ai.out.busy": "The provider is busy just now. Try again later.",
        "ai.out.model_unknown": "The provider does not know this model. Load the list and pick another one.",
        "ai.out.bad_request": "The provider refused the request. Pick another model, or try again later.",
        "ai.out.no_connection": "No connection to the provider. Check the internet connection (or the address).",
        "ai.out.unexpected": "The provider's answer was not as expected. Try again, or pick another model.",
        "ai.out.cut_off": "The answer was cut off before the forecast was saved. Try again, or pick a larger model.",
        "ai.out.declined": "The model declined to answer.",
        "ai.out.no_result": "The model ended without saving a forecast. Try again, or pick another model.",
        "ai.out.run_limit": "The run reached its limits (rounds, reading or time) before a forecast was saved.",
        "ai.out.running": "Running …",
        "ai.problem.busy": "A run is under way already.",
        "ai.problem.no_key": "Enter and save a key first.",
        "ai.problem.no_address": "Enter and save the address first.",
        "ai.problem.no_model": "Pick a model first.",
        "ai.problem.cap": "This month's runs are used up. Raise the cap under Schedule to run more.",
        "ai.problem.bad_key": "That is not a key: paste it whole, without spaces.",
        "ai.problem.bad_model": "That is not a model's name.",
        "ai.problem.bad_address": "That is not an address.",
        "ai.problem.plain_public": "Without encryption only this computer or your own network can be reached. Use an encrypted address instead.",
        "ai.problem.bad_cap": "The cap is a whole number from 1 to {=cap_most}.",
        "ai.problem.chore": "Another request to the provider is under way. Try again in a moment.",
        "ai.problem.not_saved": "Not saved: the file could not be written just now.",
        "ai.problem.not_running": "No run is under way.",
        "ai.problem.no_runner": "The AI view is not available in this run of the companion.",
        "ai.problem.bad": "That did not work.",
        "ai.problem.updating": "Not possible while an update is being installed.",
        "ai.problem.file_held": "The AI's settings or key file cannot be read just now, so nothing was changed. Try again in a moment.",
        "ai.reset": "The AI's settings file was damaged: it was kept as ai.json.bad, and the settings were set anew.",
        "m.head": "{0}, {1} (the newest lists).",
        "m.items": "Items listed",
        "m.auctions": "Auctions",
        "m.units": "Units listed",
        "m.breadth": "Against yesterday",
        "m.breadth.value": "▲ {0} rose · ▼ {1} fell",
        "m.breadth.sub": "of {0} traded items with a price yesterday ({=breadth}% or more; said from {=breadth_least} items)",
        "m.index7": "Index against last week",
        "m.index1": "Index against yesterday",
        "m.index.few": "too few items",
        "m.flow": "Units a day, last {=week} days",
        "m.flow.value": "{0} listed anew · {1} gone",
        "m.flow.none": "not measured long enough for every kind of list yet",
        "m.record": "Earlier cheap picks",
        "m.record.value": "{0} of {1} rose",
        "m.record.sub": "by {=rose}% or more within {=pick_after} days of the pick (said from {=picks_judged} judged)",
        "m.supply": "Supply: units listed (the day's mean of its lists)",
        "m.supply.series": "Units listed",
        "m.level.series": "Price level",
        "m.level.base": "usual = 100%",
        "m.flows": "Units listed anew and gone, per day",
        "m.flows.posted": "Listed anew",
        "m.flows.gone": "Gone (sold, cancelled or ran out)",
        "m.flows.note": "Made up to a whole day. A day stays open unless every kind of list the house has (items, commodities) was measured {=flow_hours} hours or more on it: else its sum would be of one kind only.",
        "m.up": "Rose most",
        "m.down": "Fell most",
        "m.moved.none": "Nothing moved that far ({=moved}% or more against the week before, steady before, selling).",
        "m.picks": "Cheap against its own past",
        "m.picks.note": "Candidates, not a forecast: at most {=pick_under}% of its past price, which is the middle of its day prices of the days {=pick_skip} to {=pick_days} before where it has {=pick_least} of them, else Forever AH's historical price; steady then. Units a day are Forever AH's.",
        "m.trade": "What turns over most (top {=trade_shown})",
        "m.times": "The week: prices by weekday and time of day",
        "m.times.note": "Each field: the middle traded item's price there against its own mean over the week, each list taken against the item's level of the week before. This computer's local time.",
        "m.times.legend": "blue − cheaper than its weekly mean · orange + dearer · – too few data",
        "m.times.few": "Too few data yet: {0} of {=slots} fields. A field needs {=index_least} traded items that each have {=slot_least} of the {=slots} fields with {=slot_lists} or more rated lists, this field among them; a week brings about {=per_week} lists per field, and lists are rated from the second week on.",
        "m.times.part": "{0} of {=slots} fields have enough data.",
        "m.busy": "What leaves the lists per field (raw)",
        "m.busy.note": "Raw, not taken against a level: only large gaps (two or three times) say something; it names no weekday or time of day.",
        "m.busy.legend": "units gone against the mean field (100%)",
        "q.0": "Night 0–6",
        "q.1": "Morning 6–12",
        "q.2": "Afternoon 12–18",
        "q.3": "Evening 18–24",
        "col.item": "Item",
        "col.change": "Change",
        "col.price": "Price now",
        "col.past": "Past price",
        "col.sold": "Units a day (Forever AH)",
        "col.week": "Against last week",
        "col.rank": "#",
        "w.none": "Weekly plans not worked out yet: that happens once a UTC day, when Data.lua is written.",
        "w.status": "{0} of {1} weeks",
        "w.enough": "{0} weeks ({1} needed)",
        "w.at": "Worked out {0}; days from {1} to yesterday.",
        "w.few": "Too few data for weekly patterns yet: {0} of {1} weeks. Counted are whole weeks of days whose {=plan_window}-day window holds the house's own lists only.",
        "w.about": "This describes past weeks, it promises nothing: weekdays are UTC days, at most the last {=plan_weeks_most} weeks are taken, and a cycle is reckoned on the day's middle prices after the house's {=cut}% cut.",
        "w.plans": "Plans: buy day and sell day both stand",
        "w.plans.none": "No item has both a cheap and a dear day that stand.",
        "w.one": "Only one day stands",
        "w.one.none": "No item has a single day that stands.",
        "w.cheap": "{0} clearly cheaper ({1}, {2} of {3} weeks)",
        "w.dear": "{0} clearly dearer ({1}, {2} of {3} weeks)",
        "w.col.buy": "Buy",
        "w.col.sell": "Sell",
        "w.col.cycles": "Past cycles with {=margin}% margin",
        "w.col.gain": "Middle gain after cut",
        "w.col.evidence": "Evidence",
        "w.made": "{0} of {1}",
        "w.evidence": "buy {0} of {1} weeks · sell {2} of {3}",
        "w.market": "The market's weekdays",
        "w.market.note": "The middle item's price on each weekday against its weekly level ({=index_least} items needed).",
        "w.market.few": "Too few items for the market's weekdays yet.",
        "l.none": "The lives of single auctions are not followed yet: the house's item lists (gear and single items) are followed from the first one read.",
        "l.head": "{0}: followed since {1}; days taken: {2}; worked out {3}.",
        "l.keys": "Item keys with a finding",
        "l.keys.value": "{0} ({1} with prices)",
        "l.seen": "New auctions seen",
        "l.bought": "Probably bought",
        "l.ranout": "Probably ran out unsold",
        "l.trust": "Trust of the price findings",
        "l.trust.value": "firm {0} · medium {1} · low {2}",
        "l.flips": "Flips by others, probably completed",
        "l.flips.value": "{0} in {1} item keys",
        "l.bases": "Item IDs with variants pooled",
        "l.about": "Guesses from single auctions coming and going: the auction house names no seller. Bought: gone early with no cheaper repost (a cancel looks the same). Ran out: last seen with under {=short_min} minutes left and no bid. A flip: bought and listed again dearer by someone. Trust grows with repeated, agreeing cases ({=firm} and over firm, {=maybe} and over medium).",
        "l.sums": "Sums over the item keys the program gives the addon (those that stand on most: {=lives_items} with prices and {=lives_seen} seen only at most), not over the whole house. Probably bought counts only keys with a price found ({=min_bought} purchases or more on {=min_bought_days} days or more).",
        "r.head": "Rules given to the addon",
        "r.none": "none yet",
        "r.came": "What came of the advice",
        "r.notyet": "Not worked out yet.",
        "r.worked": "Worked out {0}: {1} journal lines known, {2} decisions; {3} settled, {4} uncertain, {5} still open. Suggestions only: none is in use.",
        "r.col.rule": "Rule",
        "r.col.now": "Value now",
        "r.col.suggested": "Suggested",
        "r.col.outcomes": "Outcomes",
        "r.col.share": "Share",
        "r.few": "too few: {0} of {1}",
        "r.unmeasurable": "not measurable yet",
        "r.leftout": "Auctions taken down before half their time was up are left out.",
        "r.chance.head": "Chance of sale: forecast and result",
        "r.chance.high": "Of {0} postings with a high chance (on average {1} %), {2} sold.",
        "r.chance.mid": "Of {0} postings with a medium chance (on average {1} %), {2} sold.",
        "r.chance.low": "Of {0} postings with a low chance (on average {1} %), {2} sold.",
        "r.chance.down": "You took down {0} more.",
        "r.chance.few.high": "High chance: not enough data yet.",
        "r.chance.few.mid": "Medium chance: not enough data yet.",
        "r.chance.few.low": "Low chance: not enough data yet.",
        "r.tips": "Tips",
        "r.tips.none": "No tips noted yet.",
        "r.col.tip": "Tip",
        "r.col.given": "Given",
        "r.col.over": "Window over",
        "r.col.followed": "Followed",
        "r.col.settled": "Settled",
        "r.col.came": "Came about",
        "r.more": "({0} bought more than advised)",
        "r.unseen": "cannot be seen",
        "r.held": "price held",
        "r.fell": "sold under it, no loss",
        "r.lost": "loss",
        "r.unsold": "did not sell",
        "r.how": "How is it counted?",
        "r.explain": "A tip given day after day counts once. Followed: a posting, purchase or taking down within {0} h of its last day; until then nothing seen is not counted as not followed. A recipe's tip counts as followed only when its product was posted (that may not have been made); one not followed is not judged. A buy-up or market reset counts as followed by purchases up to its price (a buy-up from a quarter of its units, a reset from 70 %); a purchase may follow a deal, a buy-up and a reset at once. Once its window is over and the purchases are settled: if under half of the units bought sold, it did not sell (a miss); else it is judged by the units sold, their sales less the cut against their cost: a buy-up came about when that made half the profit it said for so many units, a reset when it brought no loss (deposits not counted), the price held when they sold at 90 % of the price to list again at or more. Sales are matched to the oldest purchases first: stock held before the journal began can be credited to a later purchase.",
        "tip.sell": "sell",
        "tip.down": "down",
        "tip.undercut": "undercut",
        "tip.dear": "dear",
        "tip.deal": "deal",
        "tip.craft": "craft",
        "tip.unlearned": "unlearned",
        "tip.buyup": "buy-up",
        "tip.reset": "market reset",
        "g.looks": "Last looks",
        "g.looks.none": "none yet",
        "g.col.time": "Time",
        "g.col.result": "Result",
        "g.col.said": "Said",
        "g.every": "Looks every {0} minutes.",
        "g.files": "Files and data",
        "g.tsm.read": "TradeSkillMaster's files last read {0}: {1}.",
        "g.tsm.file": "{0} of {1} ({2} old)",
        "g.profile": "Day profile: days counted {0}, looks {1} (local time of this computer). {2}",
        "g.profile.enough": "Enough days for advice on hours.",
        "g.profile.needs": "Advice on hours needs {0} days.",
        "g.hours": "Hours named for {0} of {1} of your items (days so far: {2} of {3}).",
        "g.hours.enough": "Hours named for {0} of {1} of your items.",
        "g.read": "Game data read {0}, {1} new lines (saved by the game {2}).",
        "g.read.none": "Game data not read yet.",
        "g.database": "Database: {0} MB.",
        "g.database.free": "Database: {0} MB, {1} MB of it free (used again as the store grows; the file does not shrink).",
        "g.dbsize.free": "{0} MB of it free, used again as the store grows",
        "g.history": "{0}: day history from {1}; days of its own lists: {2} of the {3} kept.",
        "g.held": "{0}: {1} lists kept past {=keep_hours} hours: {2}.",
        "g.held.blocks": "{0} for blocks not made yet",
        "g.held.jumps": "{0} for the jump log, which has not read them yet",
        "g.held.profile": "{0} for the day profile, which has not counted them yet",
        "g.held.cut": "{0} to be cut at the next look",
        "g.held.1": "{0}: 1 list kept past {=keep_hours} hours: {2}.",
        "g.held.jumps.1": "1 for the jump log, which has not read it yet",
        "g.held.profile.1": "1 for the day profile, which has not counted it yet",
        "g.held.cut.1": "1 to be cut at the next look",
        "g.end": "End",
        "g.end.note": "Ends the companion: it stops looking for auctions until started again.",
        "kind.new": "New data",
        "kind.nothing": "Nothing new",
        "kind.busy": "Skipped",
        "kind.partly": "Partly",
        "kind.failed": "Failed",
        "credit": "Pricing data from TradeSkillMaster",
        "o.lists.1": "1 list in 24 h · newest {1}",
        "o.history.days.1": "1 day",
        "o.tsm.file": "{0} made {1}",
        "few.of": "too few yet ({0} of {1})",
        "today.pick.days": "{0} against its middle day price of the days {=pick_skip} to {=pick_days} before ({1}); by Forever AH {2} units a day leave the lists.",
        "today.pick.known": "{0} against Forever AH's historical price ({1}); by Forever AH {2} units a day leave the lists.",
        "today.noknown": "Cheap picks cannot be measured for this house: they need Forever AH's figures (units leaving the lists a day), and none are read.",
        "m.trade.noknown": "Cannot be measured for this house: it needs Forever AH's figures (units leaving the lists a day), and none are read.",
        "m.index7.sub": "the middle traded item's price now against its middle price of the {=week} days before ({=index_least} items needed)",
        "m.index1.sub": "the middle traded item's price now against its price yesterday ({=index_least} items needed)",
        "col.from": "Past from",
        "src.days": "its day prices",
        "src.known": "Forever AH",
        "log.new": "New auction data read ({0} lists). Data.lua written.",
        "log.new.1": "New auction data read (1 list). Data.lua written.",
        "log.partly.1": "New auction data read (1 list), but not all: {1}",
        "log.nothing": "Nothing new.",
        "log.busy": "Another run is under way (the scheduled task?). Skipped.",
        "log.partly": "New auction data read ({0} lists), but not all: {1}",
        "log.failed": "Failed: {0}",
        "reason.market": "a market figure: no decision bears on it",
        "reason.bait": "nothing tells bait after the fact",
        "reason.lone": "no outcome tells a lone seller's price",
        "reason.chance": "the chance shown is not yet held against what came of the posting",
        "rule.sell_over": "Sell from (% against usual)",
        "rule.hold_under": "Hold from (% under usual)",
        "rule.buy_under": "Buy more from (% under usual)",
        "rule.buy_sold": "Units sold a day for buy more",
        "rule.grows": "Supply grows from (% more posted)",
        "rule.shrinks": "Supply shrinks from (% more gone)",
        "rule.bait_share": "Bait under (% of usual)",
        "rule.bait_units": "Bait: units at most",
        "rule.lone_over": "Lone seller's price from (% over usual)",
        "rule.lone_sellers": "Lone seller: sellers at most",
        "rule.lone_units": "Lone seller: units at most",
        "rule.lone_far": "Far price from (% over usual)",
        "rule.sells_fast": "Sells fast from (units a day)",
        "rule.sells_ok": "Sells from (units a day)",
        "rule.seek_cheap": "Search: green from (% under usual)",
        "rule.seek_dear": "Search: orange from (% over usual)",
        "rule.own_dear": "Own auction orange from (% over usual)",
        "rule.own_far": "Own cheapest too dear from (%)",
        "rule.post_low": "Warn when posting under (% against usual)",
        "rule.trust_good": "Good deal from (trust)",
        "rule.trust_maybe": "Maybe a deal from (trust)",
        "rule.chance_sold": "Chance: share sold (%)",
        "rule.chance_under": "Chance: new ahead (%)",
        "rule.chance_spread": "Chance: spread (%)",
        "rule.chance_spread_tsm": "Chance: spread with TSM (%)",
        "rule.chance_high": "Chance “high” from (%)",
        "rule.chance_mid": "Chance “medium” from (%)",
        "rule.chance_most": "Chance at most (%)",
        "v.items": "Items",
        "i.about": "What your characters hold and their gold, and everything the companion knows of an item: search one, or open one of yours.",
        "b.tab.search": "Search",
        "b.tab.mine": "My stock",
        "b.tree": "Categories",
        "b.all": "All",
        "b.none": "No category yet",
        "b.class.n": "Class {0}",
        "b.sub.n": "Subclass {0}",
        "b.f.q": "Name or ID",
        "b.f.level": "Level from",
        "b.f.to": "to",
        "b.f.pmin": "Price (gold) from",
        "b.f.gone": "Gone a day from",
        "b.f.rarity": "Rarity:",
        "b.f.now": "listed now only",
        "b.f.deal": "deals only",
        "b.f.reset": "Clear filters",
        "b.r.0": "Poor",
        "b.r.1": "Common",
        "b.r.2": "Uncommon",
        "b.r.3": "Rare",
        "b.r.4": "Epic",
        "b.r.5": "Legendary",
        "b.h.name": "Name",
        "b.h.level": "Level",
        "b.h.low": "Lowest price",
        "b.h.market": "Market value",
        "b.h.dev": "Deviation",
        "b.h.dev.title": "How far the market value now is from the usual price (the middle of the last {=week} days), as on the item's page.",
        "b.h.units": "Listed",
        "b.h.gone": "Gone a day",
        "b.deal": "Deal",
        "b.variants": "{0} variants",
        "b.variants.1": "one variant",
        "b.variants.cheapest": "{0} variants, cheapest",
        "b.variants.cheapest.1": "one variant",
        "b.variants.cheapest.title": "Only pieces with a random ending are listed: the prices and the deviation are those of the cheapest of them; listed and gone a day are all of them together.",
        "b.total": "{0} items",
        "b.total.1": "1 item",
        "b.kindless.1": "No category yet: 1 item. The categories come from the game: log in, play a while, then /reload.",
        "b.unknown.1": "1 item of unknown rarity or level left out.",
        "b.page": "Page {0} of {1}",
        "b.back": "Back",
        "b.next": "Next",
        "b.none.found": "Nothing found. Loosen the filters?",
        "b.open": "Open the page of item {0}",
        "b.kindless": "No category yet: {0} items. The categories come from the game: log in, play a while, then /reload.",
        "b.unknown": "{0} items of unknown rarity or level left out.",
        "b.stand": "As of the companion's last look ({0}), not the auction house this second. Buying stays in the game.",
        "b.nolists": "No market lists read for this house yet.",
        "g.dbsize": "Database: {0} MB",
        "bt.2": "Weapons", "bt.w.one": "One-Handed", "bt.w.two": "Two-Handed", "bt.w.ranged": "Ranged", "bt.w.misc": "Miscellaneous",
        "bt.2.0": "One-Handed Axes", "bt.2.4": "One-Handed Maces", "bt.2.7": "One-Handed Swords", "bt.2.15": "Daggers", "bt.2.13": "Fist Weapons",
        "bt.2.19": "Wands", "bt.2.1": "Two-Handed Axes", "bt.2.5": "Two-Handed Maces", "bt.2.8": "Two-Handed Swords", "bt.2.6": "Polearms",
        "bt.2.10": "Staves", "bt.2.2": "Bows", "bt.2.18": "Crossbows", "bt.2.3": "Guns", "bt.2.16": "Thrown", "bt.2.20": "Fishing Poles",
        "bt.2.14": "Miscellaneous",
        "bt.4": "Armor", "bt.4.4": "Plate", "bt.4.3": "Mail", "bt.4.2": "Leather", "bt.4.1": "Cloth",
        "bt.p.head": "Head", "bt.p.shoulder": "Shoulder", "bt.p.chest": "Chest", "bt.p.waist": "Waist", "bt.p.legs": "Legs", "bt.p.feet": "Feet",
        "bt.p.wrist": "Wrist", "bt.p.hands": "Hands",
        "bt.a.relic": "Relics", "bt.4.8": "Idols", "bt.4.7": "Librams", "bt.4.9": "Totems",
        "bt.a.misc": "Miscellaneous", "bt.4.0.INVTYPE_NECK": "Neck", "bt.4.1.INVTYPE_CLOAK": "Cloak", "bt.4.0.INVTYPE_FINGER": "Finger",
        "bt.4.0.INVTYPE_TRINKET": "Trinket", "bt.4.0.INVTYPE_HOLDABLE": "Held In Off-hand", "bt.4.6": "Shield", "bt.4.0.INVTYPE_BODY": "Shirt",
        "bt.bags": "Containers", "bt.b.standard": "Standard", "bt.1.0": "Bag", "bt.1.1": "Soul Bag",
        "bt.b.ammo": "Ammo", "bt.11.2": "Quiver", "bt.11.3": "Ammo Pouch",
        "bt.b.reagent": "Reagent bags", "bt.1.2": "Herb", "bt.1.3": "Enchanting", "bt.1.4": "Engineering", "bt.1.6": "Mining",
        "bt.1.7": "Leatherworking", "bt.1.9": "Tackle Box", "bt.1.10": "Cooking", "bt.1.11": "Reagent",
        "bt.0": "Consumable", "bt.0.1": "Potion", "bt.0.2": "Elixir", "bt.0.3": "Flask", "bt.0.4": "Scroll", "bt.0.5": "Food & Drink",
        "bt.0.7": "Bandage", "bt.0.8": "Other", "bt.0.0": "Consumable", "bt.0.enh": "Item Enhancement",
        "bt.7": "Trade Goods",
        "bt.6": "Projectile", "bt.6.2": "Arrow", "bt.6.3": "Bullet",
        "bt.9": "Recipe", "bt.9.1": "Leatherworking", "bt.9.2": "Tailoring", "bt.9.3": "Engineering", "bt.9.4": "Blacksmithing",
        "bt.9.5": "Cooking", "bt.9.6": "Alchemy", "bt.9.7": "First Aid", "bt.9.8": "Enchanting", "bt.9.9": "Fishing", "bt.9.0": "Book",
        "bt.12": "Quest items",
        "bt.15": "Miscellaneous", "bt.15.0": "Junk", "bt.15.1": "Reagent", "bt.15.2": "Pets", "bt.15.3": "Holiday", "bt.15.4": "Other",
        "bt.15.5": "Mount",
        "i.mine": "My items",
        "i.counted": "Counted: the bags, the bank as last read and your own auctions up, as of each character's last logout or /reload. Not counted: mail and the warband bank. A character not logged in for {=stock_keep} days drops out at another's next logout.",
        "i.items.asof": "items as of {0}",
        "i.first": "Nothing from the game yet. Log out once or type /reload with NyoTrades on: the game then writes what your characters hold and their gold, and the companion reads it within seconds.",
        "i.loading": "Loading …",
        "i.f.craft": "Making it",
        "i.c.pays": "pays, and it sells",
        "i.c.unsold": "would pay, but nothing shows it sells",
        "i.c.sell_mats": "the materials bring more sold",
        "i.c.loses": "loses money",
        "i.c.noprice": "not judged: a price is missing",
        "i.h.ai": "AI",
        "i.ai.head": "AI recommendation",
        "i.ai.when": "Written {0} ({1}) by {2}, an AI.",
        "i.ai.short": "As the game shows it",
        "i.ai.differs": "Why it differs from NyoTrades: {0}",
        "i.ai.given": "NyoTrades' verdict it was given: {0}.",
        "i.ai.given.craft": "NyoTrades' verdict it was given: {0}; making it: {1}.",
        "i.ai.given.none": "NyoTrades had no verdict on it when it was written.",
        "i.ai.remove": "Remove",
        "i.ai.confirm": "Remove the AI's recommendation on this item?",
        "i.ai.none": "No AI recommendation on this item at this house yet.",
        "i.ai.off": "The AI view is not available in this run of the companion.",
        "i.ai.sent": "What goes to the provider for this: the stored market data, your trading record, your gold and what your characters hold, characters by number, never a character's name.",
        "i.ai.get": "Get recommendation from AI",
        "i.ai.other": "Another AI run is under way; this one can start once it is over.",
        "i.ai.run": "item {0} at {1}",
        "i.ai.p.bad_item": "The companion's store does not know this item or house.",
        "i.ai.p.store_busy": "The store is busy just now. Try again in a moment.",
        "i.ai.p.no_advice": "There was no recommendation to remove.",
        "i.ai.p.busy": "Another AI run is under way already. Wait till it is over.",
        "i.ai.p.cap": "This month's AI runs are used up. Raise the cap in the AI view to run more.",
        "i.ai.p.no_key": "Enter and save a key in the AI view first.",
        "i.ai.p.no_address": "Enter and save the address in the AI view first.",
        "i.ai.p.no_model": "Pick a model in the AI view first.",
        "i.ai.p.no_setup": "The companion is not set up yet: finish the first setup, or check config.json if there is one.",
        "ai.running.item": "An item recommendation is running (item {0} at {1}).",
        "ai.running.calendar": "A search for the game's events is running (Calendar view).",
        "ai.running.plan": "Plans for the game's events are being written (Calendar view).",
        "ai.searches": "{0} searches",
        "ai.searches.1": "one search",
        "ai.cout.ok": "Events searched and kept, and plans written. They are on the Calendar view; the plan for the next event is the event advice in the game after a /reload.",
        "ai.cout.searched_only": "Events searched and kept. They are all rumours, so no plans were written.",
        "ai.cout.plans_only": "Events searched and kept, and plans written; but no event advice was written for the game.",
        "ai.cout.plan_stopped": "The events are kept, but no plans were written: the run was stopped while it planned.",
        "ai.cout.plan_limit": "The events are kept, but no plans were written: the planning reached its limits (rounds, reading, output or time).",
        "ai.cout.plan_declined": "The events are kept, but no plans were written: the model declined to plan.",
        "ai.cout.plan_no_credit": "The events are kept, but no plans were written: no credit left at the provider. Top up your account there.",
        "ai.cout.plan_failed": "The events are kept, but no plans were written: the provider failed while it planned, or the model saved none. Try again later.",
        "ai.cout.no_events": "The search found no announced event with a source for the next 8 weeks. What stood in the calendar before stays.",
        "ai.cout.no_search": "The AI answered without searching; nothing was kept. Try again, or pick another model.",
        "c.last": "Last search {0}: {1}",
        "c.searches": "Searches: {0}.",
        "c.counts": "Events: {0} found, {1} kept, {2} dropped.",
        "c.plans": "Plans written: {0}.",
        "c.plan": "Plan:",
        "c.plan.items": "Items:",
        "c.moves": "What it moves:",
        "c.noplan": "No plan for a rumour.",
        "c.sent.head": "What goes to the provider:",
        "c.sent.plan": "Step 2, plan (no web search): the events found, market data, your gold, your stock and your trading. Never a character's name.",
        "c.replaces": "The plan for the next event becomes the event advice in the game: it replaces the event advice another AI left there.",
        "c.planning": "Planning since {0} ({1}) …",
        "c.schedule": "Search by itself",
        "c.s.off": "off",
        "c.s.weekly": "weekly",
        "c.schedule.note": "Weekly: a new search once the last search is 7 days old. Only while the companion runs; each run costs a search fee at the provider.",
        "c.next": "Next search from {0}.",
        "c.retry": "The last scheduled search failed; next try from {0}.",
        "c.skipped.busy": "Waiting: another AI run is under way.",
        "c.skipped.cap": "Waiting: this month's runs are used up.",
        "c.skipped.no_key": "Waiting: no key set.",
        "c.skipped.no_model": "Waiting: no model picked.",
        "c.skipped.no_address": "Waiting: no address set.",
        "c.skipped.no_web_gemini": "Waiting: Gemini has no web search for the calendar yet; choose Claude (Anthropic) or OpenAI.",
        "c.skipped.no_web_custom": "Waiting: your own address has no web search; choose Claude (Anthropic) or OpenAI.",
        "ai.cout.search_unreadable": "The search answered in a form that could not be read; nothing was kept. Try again, or pick another model.",
        "ai.cout.search_cut_off": "The search's answer was cut off before its list was whole; nothing was kept. Try again, or pick a larger model.",
        "ai.cout.search_busy": "Every search was refused: too many requests at the provider just now. Try again later.",
        "ai.cout.search_unavailable": "Every search failed: web search is not available at the provider just now. Try again later.",
        "ai.cout.search_failed": "Every search failed at the provider; nothing was kept. Try again later.",
        "ai.cout.search_refused": "The provider refused the search: web search may be switched off for your account there, or this model may not have it.",
        "ai.cout.no_web_gemini": "Web search with Gemini comes later: for now the calendar needs Claude (Anthropic) or OpenAI.",
        "ai.cout.no_web_custom": "This address has no web search: the calendar needs Claude (Anthropic) or OpenAI.",
        "ai.cout.run_limit": "The search reached its limits (time) before it answered.",
        "ai.cout.not_saved": "The calendar could not be saved just now (its file is held). Try again in a moment.",
        "v.calendar": "Calendar",
        "c.about": "The game's announced events for the next 8 weeks (raid starts, phases, patches, seasonal events), as your AI found them with its provider's web search: with their dates, how sure they are and the page each came from.",
        "c.search": "Search for events",
        "c.none": "No search yet. Search for events below: your AI looks on the web for what is announced.",
        "c.empty": "The last search found no announced event with a source for the next 8 weeks.",
        "c.searched": "Searched {0} ({1}) by {2}, an AI. Text from the web: check the source before you act on it.",
        "c.unchecked": "The provider reported no addresses for this search: the sources could not be checked against it.",
        "c.notchecked": "(not checked against the search)",
        "c.today": "today",
        "c.in": "in {0} days",
        "c.in.1": "tomorrow",
        "c.ago": "{0} days ago",
        "c.ago.1": "yesterday",
        "c.h.day": "Day (UTC)",
        "c.h.off": "When",
        "c.h.title": "Event",
        "c.h.kind": "Kind",
        "c.h.certainty": "How sure",
        "c.h.source": "Source",
        "c.k.raid": "raid",
        "c.k.phase": "phase",
        "c.k.patch": "patch",
        "c.k.season": "seasonal event",
        "c.k.other": "other",
        "c.c.confirmed": "confirmed",
        "c.c.announced": "announced",
        "c.c.rumour": "rumour only",
        "c.sent": "Step 1, search: the game, the region, the modes and factions of your auction houses and the language. Nothing about your gold, your items or your trading.",
        "c.cost": "Web search costs extra at the provider: a small fee for each search besides the tokens. The companion asks for at most {=searches_most} searches a run; how many there were is shown with every run.",
        "c.go": "Search for events",
        "c.running": "Searching since {0} ({1}) …",
        "c.other": "Another AI run is under way; the search can start once it is over.",
        "c.p.none": "The Calendar view needs the companion itself: it is not there in this window.",
        "c.p.failed": "The calendar could not be read just now. Try again in a moment.",
        "c.p.noanswer": "The companion does not answer.",
        "c.p.no_web_gemini": "Web search with Gemini comes later: for now the calendar needs Claude (Anthropic) or OpenAI. Choose one in the AI view.",
        "c.p.no_web_custom": "Your own address has no web search: the calendar needs Claude (Anthropic) or OpenAI. Choose one in the AI view.",
        "c.p.busy": "Another AI run is under way already. Wait till it is over.",
        "c.p.cap": "This month's AI runs are used up. Raise the cap in the AI view to run more.",
        "c.p.no_key": "Enter and save a key in the AI view first.",
        "c.p.no_address": "Enter and save the address in the AI view first.",
        "c.p.no_model": "Pick a model in the AI view first.",
        "ai.iout.ok": "Recommendation written. It is on the item's page now and in the game after a /reload.",
        "ai.iout.cut_off": "The answer was cut off before the recommendation was saved. Try again, or pick a larger model.",
        "ai.iout.no_result": "The model ended without saving a recommendation. Try again, or pick another model.",
        "ai.iout.run_limit": "The run reached its limits (rounds, reading or time) before a recommendation was saved.",
        "ai.rout.ok": "Research written. It is on the item's page now.",
        "ai.rout.cut_off": "The answer was cut off before the research was whole. Try again, or pick a larger model.",
        "ai.rout.run_limit": "The research reached its limits (time) before it answered.",
        "ai.rout.research_unreadable": "The answer could not be read as a research note; nothing was kept. Try again, or pick another model.",
        "ai.rout.research_bad": "The answer's fields were not as asked (too long, or a demand word that is none); nothing was kept. Try again.",
        "ai.rout.research_parts": "The answer's parts did not open with their sources, or named a source there was none of; nothing was kept. Try again.",
        "ai.rout.research_price": "The answer named a price or a percentage, which a research note may not; nothing was kept. Try again.",
        "ai.rout.research_name": "The answer named one of your characters; nothing was kept. Try again.",
        "ai.rout.not_saved": "The research could not be saved just now (its file is held). Try again in a moment.",
        "ai.rout.search_busy": "Every search was refused: too many requests at the provider just now. Nothing was kept. Try again later.",
        "ai.rout.search_unavailable": "Every search failed: web search is not available at the provider just now. Nothing was kept. Try again later.",
        "ai.rout.search_failed": "Every search failed at the provider; nothing was kept. Try again later.",
        "ai.rout.search_refused": "The provider refused the search: web search may be switched off for your account there, or this model may not have it.",
        "ai.sent.research": "What goes to the provider in a research on an item: its name and ID, the game, and the values the game shows of it; nothing of yours.",
        "ai.running.research": "A research on an item is running ({0}).",
        "rs.head": "AI research",
        "rs.none": "No research on this item yet. The AI can look up what the piece is and who looks for such a piece.",
        "rs.go": "Research",
        "rs.again": "Research again",
        "rs.running": "Researching since {0} ({1}) …",
        "rs.run": "research: {0}",
        "rs.when": "Researched {0} ({1}) by {2}, an AI.",
        "rs.noweb": "Without a web search.",
        "rs.nofacts": "Without the game's values.",
        "rs.reload": "The game's values of this item have not come yet: after a /reload in the game a new research has them.",
        "rs.demand": "Demand according to the AI: {0}",
        "rs.endings.fit": "Endings that fit: {0}",
        "rs.endings.poor": "Endings that fit poorly: {0}",
        "rs.d.sought": "sought after",
        "rs.d.few": "for few",
        "rs.d.low": "hardly asked for",
        "rs.d.unknown": "unknown",
        "rs.for": "for {0}",
        "rs.turnover": "For comparison the companion's figure: {0} units leave the lists a day.",
        "rs.sources": "Sources:",
        "rs.remove": "Remove",
        "rs.confirm": "Remove the research on this item?",
        "rs.sent": "What goes to the provider: the item's name and ID, the game, and the values the game shows of it; nothing of yours. Each research counts as one run in the month; with a web search the provider's search fee comes on top.",
        "i.back": "← Back to the search",
        "i.back.mine": "← Back to my stock",
        "i.retry": "Try again",
        "i.p.none": "The Items view needs the companion itself: it is not there in this window.",
        "i.p.nostore": "There is no store yet: the companion has not read the auction house so far.",
        "i.p.nosetup": "The companion is not set up yet: finish the first setup, or check config.json if there is one.",
        "i.p.busy": "The store is busy just now. It is asked again shortly.",
        "i.p.nohouse": "This auction house is not switched on.",
        "i.p.nomarket": "This realm is not on the list.",
        "i.p.retail": "This follows later for Retail.",
        "i.p.failed": "This could not be read just now. Try again in a moment.",
        "i.p.noanswer": "The companion does not answer.",
        "i.gold": "Gold, all characters",
        "i.gold.sub": "{0} characters, each as of its last logout",
        "i.gold.sub.1": "One character, as of its last logout",
        "i.asof": "as of {0}",
        "i.char": "Character {0}",
        "i.classlevel": "{0}, level {1}",
        "i.level": "level {0}",
        "i.h.char": "Character",
        "i.h.gold": "Gold",
        "i.h.written": "As of",
        "i.h.bank": "Bank read",
        "i.h.lines": "Items written",
        "i.bank.never": "never",
        "i.left": "{0}: {1} more items were left out (the addon writes only so many a character, the ones worth most first).",
        "i.held.list": "Held",
        "i.mine.none": "Your characters hold nothing the auction house knows.",
        "i.watched": "Watched, held nowhere",
        "i.h.item": "Item",
        "i.h.id": "ID",
        "i.h.house": "House",
        "i.h.bags": "Bags",
        "i.h.bankunits": "Bank",
        "i.h.auctions": "Auctions",
        "i.h.worth": "Worth now",
        "i.h.verdict": "NyoTrades says",
        "i.v.sell": "Sell",
        "i.v.fair": "Fair",
        "i.v.hold": "Hold",
        "i.v.buy": "Buy more",
        "i.v.lone": "One seller",
        "i.v.jump": "Price jump",
        "i.v.long.sell": "Sell: the price is well over its usual one.",
        "i.v.long.fair": "Fair: the price is about its usual one.",
        "i.v.long.hold": "Hold: the price is under its usual one and tends back.",
        "i.v.long.buy": "Buy more: the price is under its usual one, and it sells.",
        "i.v.long.lone": "No advice: the price is only asked, by one seller or at a level nothing shows it sells at.",
        "i.v.long.jump": "Price jump: the price is at several times its level now. Sell into it.",
        "i.where": "Item {0} at {1}",
        "i.now": "Price now",
        "i.notlisted": "Not listed",
        "i.now.sub": "Usual {0} · {1}",
        "i.usual.only": "Usual {0}",
        "i.nousual": "No usual price yet: it takes a week of days.",
        "i.held": "You hold",
        "i.held.sub": "units, on {0} characters",
        "i.held.sub.1": "units, on one character",
        "i.held.none": "none at this house",
        "i.verdict": "NyoTrades says",
        "i.verdict.sub": "as of {0}, from {1}",
        "i.verdict.short": "no verdict",
        "i.verdict.head": "NyoTrades' verdict",
        "i.verdict.none": "The addon had no verdict for it at the last logout, for instance as there is no usual price yet.",
        "i.verdict.watch": "No character holds or watches it, so the addon has no verdict for it. Watch it in the game (right-click a row, or /nyo add) and its verdict comes with the next logout or /reload.",
        "i.f.price": "Price judged",
        "i.f.usual": "Usual price",
        "i.f.off": "Against usual",
        "i.f.sold": "Sells a day",
        "i.f.sold.f": "{0} (Forever AH)",
        "i.f.sold.t": "{0} (TradeSkillMaster)",
        "i.f.sold.n": "{0}",
        "i.f.sellat": "Price to sell at",
        "i.f.paid": "You paid (average)",
        "i.f.trend": "Trend",
        "i.trend.up": "rising",
        "i.trend.flat": "sideways",
        "i.trend.down": "falling",
        "i.held.head": "What you hold",
        "i.held.nothing": "No character holds it at this house.",
        "i.held.elsewhere": "Held at other houses too ({0} more): choose the house above.",
        "i.h.posted": "Own auction from",
        "i.gold.line": "Your gold: {0}, the oldest reading {1}.",
        "i.history": "Price history",
        "i.history.none": "No days of it yet.",
        "i.range.hours": "24 h",
        "i.range.blocks": "7 days",
        "i.range.days": "30 days",
        "i.range.all": "All",
        "i.range.all.tip": "{0} days",
        "i.block": "{0} {1}–{2}",
        "i.band": "Low to high: {0} – {1}",
        "i.lists": "Lists: {0}",
        "i.fine.line.hours": "The line: the middle market of the hour's lists; the band: their lowest to highest market.",
        "i.fine.line.blocks": "The line: the middle market of the lists of the {=block_hours} hours; the band: their lowest to highest market.",
        "i.fine.few.hours": "Not enough data yet: lists from {0} of the last {=fine_hours} hours; the chart needs at least 2.",
        "i.fine.few.blocks": "Not enough data yet: lists from {0} of the last {=fine_blocks} blocks of {=block_hours} hours; the chart needs at least 2.",
        "i.fine.filling": "The blocks of the last days are still being made from the lists kept, a part with each look.",
        "i.market": "Market",
        "i.lowest": "Lowest",
        "i.usual": "usual",
        "i.units": "Units listed",
        "i.listed": "Listed now",
        "i.nodata": "The store has nothing of this item at {0}.",
        "i.f.market": "Market",
        "i.f.lowest": "Lowest",
        "i.f.units": "Units listed",
        "i.f.listings": "Auctions",
        "i.f.read": "Read",
        "i.f.posted": "Listed anew a day (last week)",
        "i.f.gone": "Gone a day: sold, cancelled or run out (last week)",
        "i.variants": "With random endings",
        "i.h.variant": "Kind",
        "i.deal": "A deal now",
        "i.deal.text": "{0} units for {1} lie under what the rest asks ({2} each): {3} if sold again there after the cut.",
        "i.week": "Weekly pattern",
        "i.week.none": "No weekday stands out yet ({0} weeks of history, {1} needed).",
        "i.week.cheap": "Cheapest {0}: {1} against its level.",
        "i.week.dear": "Dearest {0}: {1} against its level.",
        "i.lives": "Single auctions",
        "i.lives.note": "Guesses from single auctions coming and going: no seller is known. Trust grows with repeated, agreeing cases.",
        "i.h.seen": "Seen",
        "i.h.bought": "Probably bought",
        "i.h.mid": "Probable price",
        "i.h.trust": "Trust",
        "i.h.ranout": "Ran out",
        "i.h.flips": "Flips by others",
        "i.flip": "{0}: bought at {1}, listed at {2}",
        "i.fah": "Forever AH",
        "i.f.fah14": "Market (two weeks)",
        "i.f.fah60": "Historical (two months)",
        "i.f.fahleft": "Leave the lists a day",
        "i.f.vendor": "Vendor price",
        "i.fah.note": "Leaving the lists counts cancelled auctions too: it runs high.",
        "i.tsm": "TradeSkillMaster",
        "i.f.tsm.market": "Market value (this house)",
        "i.f.tsm.min": "Lowest buyout (this house)",
        "i.f.tsm.hist": "Historical (this house)",
        "i.f.tsm.rmarket": "Market value (region)",
        "i.f.tsm.paid": "Average paid (region)",
        "i.f.tsm.sold": "Sold a day (region)",
        "i.trading": "Your trading",
        "i.trading.none": "No purchase, sale or return of it in the last {0} days.",
        "i.trading.sums": "Last {0} days: bought {1} for {2}, sold {3} for {4} after the cut, {5} came back unsold.",
        "i.h.when": "When",
        "i.h.kind": "What",
        "i.h.units": "Units",
        "i.h.copper": "Gold",
        "i.k.b": "Bought",
        "i.k.s": "Sold",
        "i.k.x": "Came back",
        "i.k.p": "Deal bought",
        "v.flips": "Flips",
        "f.running.n": "{0} jumps are running now.",
        "f.running.n.1": "One jump is running now.",
        "f.running.none": "No jump is running now.",
        "f.since": "The log reaches back to {0}.",
        "f.since.full": "For {=flip_window} days it is complete from {0}.",
        "f.wait": "Once the log is built.",
        "f.since.title": "Complete for {=flip_days} days from {0}.",
        "f.since.none": "The log begins with the companion's next look.",
        "f.build": "The log is still being built: {0} of {1} lists read.",
        "f.limits": "The log knows only what the companion saw while it ran. A candidate need not jump again.",
        "f.h.running": "Running now",
        "f.h.cands": "Candidates to stock",
        "f.h.log": "Log",
        "f.c.factor": "Factor",
        "f.c.since": "Since",
        "f.c.base": "Base price",
        "f.c.base.title": "The usual price of the last days without jump days.",
        "f.c.price": "Price now",
        "f.c.held": "Stock",
        "f.c.j30": "Jumps {=flip_window} d",
        "f.c.j90": "Jumps {=flip_days} d",
        "f.c.tfactor": "Usual factor",
        "f.c.thours": "Usual length",
        "f.c.last": "Last jump",
        "f.c.dev": "Price to base",
        "f.c.potential": "Potential",
        "f.c.potential.title": "Flip potential 0–100: the figure the game shows under Flip data.",
        "f.c.buy": "Buy",
        "f.c.buy.title": "{=flip_share} % of the gold of your characters at this auction house, at most {=flip_buy_days} days of sales, less stock.",
        "f.c.start": "Start",
        "f.c.end": "End",
        "f.c.hours": "Length",
        "f.c.peak": "Peak",
        "f.c.before": "Supply before",
        "f.c.low": "Supply at its lowest",
        "f.c.looks": "Lists",
        "f.c.looks.title": "Lists in which the price stood over the threshold. A jump of only one list counts nowhere.",
        "f.end.running": "running",
        "f.note.slow": "sells slowly",
        "f.note.unknown": "sales a day unknown",
        "f.tag.coarse": "coarse",
        "f.tag.coarse.title": "From daily values: start and end to the day.",
        "f.tag.level": "new level",
        "f.tag.level.title": "Held longer than {=jump_cap} days: a new price level, counted as no jump.",
        "f.cands.none": "Too few data yet: a candidate needs {=flip_least} jumps in {=flip_days} days.",
        "f.pot.few": "Potential –: too few data yet (no sales a day known, or under {=least_known} days with a price).",
        "f.buy.nogold": "Buy –: no character's gold is known at this auction house yet.",
        "f.log.none": "No jump seen yet.",
        "f.x": "{0}×",
        "f.dur.min": "{0} min",
        "f.dur.h": "{0} h",
        "f.dur.d": "{0} days",
        "f.dur.d.1": "{0} day",
        "j.head": "Jumps",
        "j.none": "No jump of it seen yet.",
        "j.few": "Too few data yet: weekdays and time of day from {=jump_pattern} jumps on.",
        "j.days": "Mostly {0}.",
        "j.days.none": "No weekday stands out.",
        "j.hours": "Mostly between {0} and {1}.",
        "j.hours.none": "No time of day stands out.",
        "j.and": " and ",
        # (the games, apart; Retail's views and settings)
        "game.forever": "Forever",
        "game.retail": "Retail",
        "v.settings": "Settings",
        "retail.later": "This follows later for Retail.",
        "retail.ai": "The AI for Retail follows later.",
        "retail.none": "No realm chosen yet. Add a realm in the settings under \u201cAuction houses\u201d.",
        "retail.tosettings": "To the settings",
        "realm.number": "Realm {0}",
        "s.houses": "Auction houses",
        "s.mode": "Realm type",
        "s.hardcore": "from February 2027",
        "s.region": "Region",
        "s.search": "Search realm",
        "s.find": "Search",
        "s.searching": "Searching\u2026",
        "s.nohits": "No realm found.",
        "s.add": "Add",
        "s.remove": "Remove",
        "s.chosen": "Chosen realms",
        "s.none": "No realm chosen yet.",
        "s.none.here": "The settings are not to be had here.",
        "s.shared": "Shared auction house with: {0}",
        "s.remove.note": "Removing takes a realm off the list. Its database stays on disk.",
        "s.off.note": "Auction houses switched off are no longer fetched. Their data is kept and grows old. Changes apply from the next fetch.",
        "s.limit": "At most three realms can be switched on at once.",
        "s.unreadable": "The file {0} cannot be read. The choice is therefore not changed.",
        "s.aside": "Set the file aside and start over",
        "s.listed": "At most twelve realms can be on the list.",
        "s.regionlocked": "The region can only be changed while the list is empty. Remove the realms first.",
        "s.file": "This comes from the file {0}. The page does not change it: edit the file itself.",
        "v.setup": "First setup",
        "pill.setup": "Setup not finished",
        "kind.setup": "Setup",
        "log.setup": "The first setup is not finished. The view First setup shows what is missing.",
        "fs.about": "Three steps are needed before the companion can fetch prices.",
        "fs.access": "Blizzard access",
        "fs.region": "Region",
        "fs.houses": "Auction houses",
        "fs.region.note": "The region the characters play in.",
        "fs.region.save": "Confirm region",
        "fs.region.set": "Confirmed region: {0}",
        "fs.region.file": "The region comes from the file config.json.",
        "fs.houses.note": "Tick at least one auction house, or search for a Retail realm and add it.",
        "fs.done": "The first setup is finished. Once the first fetch is over, type /reload in the game.",
        "fs.look": "Fetch now",
        "ac.head": "Access",
        "ac.portal": "Sign in at Blizzard's developer portal with the Battle.net account:",
        "ac.create": "Open \u201cAPI Access\u201d there, then \u201cCreate Client\u201d. Any name will do.",
        "ac.redirect": "If the form asks for a redirect URL:",
        "ac.copy": "Then copy the client ID and the client secret into the two fields.",
        "ac.own": "Every player needs an access of their own. It costs nothing and must not be passed on.",
        "ac.id": "Client ID",
        "ac.secret": "Client secret",
        "ac.save": "Check and save",
        "ac.forget": "Remove access",
        "ac.checking": "Asking Blizzard\u2026",
        "ac.where": "The access stays on this computer (fetcher\\data\\blizzard_key.json), kept for this user account only. It goes only to Blizzard.",
        "ac.state.none": "No access saved.",
        "ac.state.set": "An access is saved.",
        "ac.state.unchecked": "An access is saved, but not checked yet: Blizzard could not be reached. The next fetch checks it.",
        "ac.state.unreadable": "The saved access cannot be read on this computer or by this Windows user. Enter it again.",
        "ac.state.file": "The access comes from the file credentials.json.",
        "ac.state.refused": "Blizzard refused the saved access. Enter the ID and the secret again.",
        "ac.refused": "Blizzard refused the access, so it was not saved. Check the ID and enter the secret again.",
        "ac.unreachable": "Blizzard could not be reached, so the new access was not saved. The access saved before stays. Try again later.",
        "ac.bad": "The ID or the secret is missing or has a character that cannot be right. Copy both again.",
        "ac.unsaved": "The access could not be saved or removed: the file is held or write-protected. Try again in a moment.",
        "ac.first": "Blizzard can only be asked with an access. Enter the Blizzard access first.",
        "ac.confirm": "Remove the saved Blizzard access? Without it no prices are fetched.",
        "side.Alliance": "Alliance",
        "side.Horde": "Horde",
        "side.Blackwater": "Blackwater",
        "retail.names": "Item names come from the game: log in on Retail with the addon, wait a moment, then /reload. "
                        "That names the items the characters have in bags, bank or auctions; the others are shown by their ID.",
        "names.retail": "Names known for {0} of the {1} items on this page: the names the game saved; the others by their ID.",
        # (the updates: the banner at the top, the settings' block "Version"; u.p.: update.Trouble's codes)
        "u.head": "Version",
        "u.offer": "Version {0} is available.",
        "u.install": "Install update",
        "u.what": "Replaces the program's files in the game folders, keeps the previous version and restarts the companion.",
        "u.what.hand": "Replaces the program's files in the game folders, keeps the previous version and ends the companion; it then has to be started again.",
        "u.asked": "The update starts in a moment.",
        "u.asked.look": "Starts as soon as the auction data has been fetched.",
        "u.downloading": "The update is being downloaded.",
        "u.installing": "The update is being installed. Please do not close the companion.",
        "u.installing.back": "The previous version is being brought back. Please do not close the companion.",
        "u.restarting": "The companion is restarting. This page then reloads by itself.",
        "u.ended": "Installed. Please start the companion again.",
        "u.missing": "The companion has not come back. Please start the companion again.",
        "u.done": "Version {0} is installed. In the game, /reload loads the new addon.",
        "u.done.back": "Version {0} is back. In the game, /reload loads the addon.",
        "u.left": "NyoTrades Professions was not found in {0} and was left out.",
        "u.failed": "The update was not installed.",
        "u.failed.back": "The previous version was not brought back.",
        "u.before": "Everything is as before.",
        "u.installed": "Installed version: {0}",
        "u.unknown": "unknown",
        "u.checking": "Checking for a new version\u2026",
        "u.never": "Not checked yet.",
        "u.newest": "Last check {0}: no newer version.",
        "u.found": "Last check {0}: version {1} is available.",
        "u.nocheck": "Last check {0}: no result. {1}",
        "u.check": "Check now",
        "u.back": "Bring back version {0}",
        "u.back.confirm": "Bring back version {0}? The program's files in the game folders are replaced. Prices, settings and history stay.",
        "u.p.look": "Not possible while auction data is being fetched.",
        "u.p.ai": "Not possible while the AI is running.",
        "u.p.fetch": "Another fetch of auction data is under way. Please try again later.",
        "u.p.under_way": "An update is under way already.",
        "u.p.off": "The check for updates is switched off.",
        "u.p.gone": "The update is no longer on offer.",
        "u.p.changed": "A newer version has come out meanwhile. Please look at it and install again.",
        "u.p.noanswer": "GitHub did not answer.",
        "u.p.time": "It took too long.",
        "u.p.status": "GitHub answered with an error.",
        "u.p.none_yet": "There is no release yet.",
        "u.p.redirect": "The answer led to another website and was refused.",
        "u.p.too_large": "The download is larger than allowed.",
        "u.p.bad_answer": "The release's version details cannot be read.",
        "u.p.damaged": "The download is incomplete or damaged.",
        "u.p.package": "The package is not as it should be and was refused. The companion's window names the reason.",
        "u.p.place": "The companion is not in the folder of an installed addon.",
        "u.p.other_companion": "A second companion is running in the other game's folder. Please end it first.",
        "u.p.files": "A file could not be written, perhaps because another program holds it.",
        "u.p.stuck": "Some files could not be put back. Please close the game and start the companion again: it puts them back.",
        "u.p.no_backup": "The previous version cannot be read.",
        "u.p.other_version": "Another version has been installed since. The backup does not fit it.",
        "u.p.linked": "A linked folder is not updated.",
        "u.p.unexpected": "An unexpected error occurred. The companion's window names it.",
    },
    "de": {
        "title": "NyoTrades Begleiter",
        "lang": "Sprache",
        "house": "Auktionshaus",
        "b.look": "Jetzt schauen",
        "b.pause": "Pause",
        "b.resume": "Weiter",
        "b.quit": "Begleiter beenden",
        "b.clear": "Entfernen",
        "v.overview": "Übersicht",
        "v.market": "Markt",
        "v.week": "Wochenplan",
        "v.auctions": "Auktionen",
        "v.learned": "Gelerntes",
        "v.ai": "KI",
        "v.log": "Protokoll",
        "pill.running": "Läuft",
        "pill.looking": "Schaut gerade",
        "pill.paused": "Pausiert",
        "pill.failed": "Letzter Blick fehlgeschlagen",
        "pill.partly": "Letzter Blick teils fehlgeschlagen",
        "pill.quitting": "Wird beendet",
        "pill.ended": "Läuft nicht",
        "pill.connecting": "Verbinde",
        "next.in": "Nächster Blick in {0} (um {1})",
        "next.looking": "Schaut seit {0}",
        "next.paused": "Kein Blick, solange pausiert",
        "next.starting": "Startet",
        "down.gone": "Der Begleiter läuft nicht. Starte ihn neu, um neue Zahlen zu sehen.",
        "down.anew": "Der Begleiter wurde neu gestartet. Lade diese Seite neu.",
        "down.error": "Der Begleiter antwortete mit einem Fehler ({0}).",
        "note.notdone": "Nicht ausgeführt ({0}).",
        "note.noanswer": "Nicht ausgeführt: der Begleiter antwortete nicht.",
        "confirm.quit": "Den Begleiter beenden? Er schaut dann nicht mehr nach Auktionen, bis er neu gestartet wird.",
        "confirm.clear": "Den Rat deiner KI entfernen? Das Spiel zeigt ihn bis zu einem /reload.",
        "confirm.clearevent": "Den Ereignis-Rat deiner KI entfernen? Das Spiel zeigt ihn bis zu einem /reload.",
        "fmt.pct": "{0} %",
        "fmt.of": "{0} % des Üblichen",
        "age.min": "{0} min",
        "age.h": "{0} Std.",
        "age.d": "{0} Tage",
        "ago": "vor {0}",
        "ago.d": "vor {0} Tagen",
        "stand": "Stand {0}",
        "none": "keine",
        "item.id": "Item {0}",
        "item.variant": "Item {0} (Variante {1})",
        "names": "Namen bekannt für {0} der {1} Items auf dieser Seite: die Namen, die das Spiel gespeichert hat, sonst die von TradeSkillMaster, bei Ausrüstung auch der des Grund-Items; die übrigen mit ihrer ID.",
        "stats.notyet": "Noch keine Statistik: sie wird beim Start und nach jedem Blick ermittelt.",
        "stats.failed": "Statistik nicht verfügbar: die Berechnung schlug um {1} fehl ({0}).",
        "stats.older": "Gezeigt wird der Stand von {0}.",
        "stats.unavailable": "Statistik nicht verfügbar.",
        "stats.nomarket": "Von diesem Auktionshaus wurde noch keine Liste gelesen.",
        "stats.took": "Statistik ermittelt {0} in {1} s.",
        "few.days": "Noch zu wenige Tage: {0} von {1}.",
        "o.auctions": "Auktionsdaten",
        "o.game": "Spieldaten",
        "o.tsm": "TradeSkillMaster-Dateien",
        "o.history": "Verlauf",
        "o.lists": "{0} Listen in 24 Std. · neueste {1}",
        "o.nolists": "Noch keine Auktionsliste gelesen.",
        "o.lastnew": "Neue Daten zuletzt gelesen {0}.",
        "o.game.none": "Noch nicht gelesen (das Spiel schreibt sie beim Ausloggen und bei /reload).",
        "o.game.sub": "{0} neue Zeilen · vom Spiel gespeichert {1}",
        "o.tsm.off": "Nicht gelesen (\"tsm\": false in config.json).",
        "o.tsm.none": "Noch nicht gelesen.",
        "o.tsm.old": "Älter als {0} Std.: {1}; die Zahlen von TradeSkillMaster daraus sind womöglich veraltet.",
        "o.tsm.missing": "Keine Datei für {0}.",
        "o.history.days": "{0} Tage",
        "o.history.sub": "eigene Listen, von {0} aufbewahrten",
        "o.history.week": "Wochenmuster: {0} von {1} Wochen",
        "o.history.weekready": "Wochenmuster: {0} Wochen (genug)",
        "o.history.weeknone": "Wochenmuster: noch nicht ermittelt",
        "o.history.profile": "Tagesprofil: {0} von {1} Tagen",
        "o.today": "Heute",
        "o.today.head": "{0}, {1}. Günstiges und Bewegtes nach den neuesten Listen; Wochentage sind UTC-Tage.",
        "o.level": "Preisniveau, letzte {=level_days} Tage",
        "o.looks": "Letzte Blicke",
        "o.tolog": "Alle Blicke im Protokoll",
        "tag.pick": "Günstig",
        "tag.up": "Gestiegen",
        "tag.down": "Gefallen",
        "tag.buy": "Kauftag",
        "tag.sell": "Verkaufstag",
        "tag.info": "Hinweis",
        "today.up": "{0} gegen seinen mittleren Preis der Vorwoche; jetzt {1}.",
        "today.nopicks": "Gerade ist nichts günstig gegen die eigene Vergangenheit, das sich verkauft und vorher stetig war.",
        "today.buy": "Sein günstiger Tag: {0} {1} gegen sein Wochenniveau, in {3} von {4} Wochen {2} oder mehr darunter.",
        "today.sell": "Sein teurer Tag: {0} {1} gegen sein Wochenniveau, in {3} von {4} Wochen {2} oder mehr darüber.",
        "today.week.few": "Noch zu wenige Daten für Wochenmuster: {0} von {1} Wochen.",
        "today.week.none": "Wochenmuster noch nicht ermittelt (einmal am UTC-Tag, beim Schreiben von Data.lua).",
        "today.week.nothing": "Kein Wochenmuster nennt heute ({0}, UTC) als Kauf- oder Verkaufstag.",
        "today.week.more": "{0} weitere im Wochenplan.",
        "a.head": "Rat deiner KI",
        "a.written": "Geschrieben {0} ({1}) von einer KI über mcp_server.py, nicht von den Regeln des Addons. Der Begleiter gibt ihn binnen Sekunden ans Spiel weiter; das Spiel zeigt ihn nach einem /reload.",
        "a.none": "Keiner. Eine über mcp_server.py verbundene KI kann hier einen hinterlassen (siehe MCP.md).",
        "e.head": "Ereignis-Rat deiner KI",
        "e.day": "Für das Ereignis am {0} (UTC).",
        "e.over": "Das Ereignis ist vorbei: Das Spiel zeigt diesen Rat nicht mehr.",
        "e.none": "Keiner. Eine über mcp_server.py verbundene KI kann hier einen für ein kommendes Ereignis hinterlassen (siehe MCP.md).",
        "a.forecast": "KI-generierte Marktprognose",
        "a.written.forecast": "Geschrieben {0} ({1}) von der KI, die du auf der KI-Seite eingerichtet hast. Der Begleiter gibt sie binnen Sekunden ans Spiel weiter; das Spiel zeigt sie nach einem /reload.",
        "ai.about": "Hier lässt der Begleiter selbst eine KI deiner Wahl arbeiten: Wähl einen Anbieter, gib deinen API-Schlüssel ein und wähl ein Modell. Die KI schreibt dann deine Marktprognose, auf Wunsch eine Empfehlung zu einem einzelnen Item (in der Ansicht Items) und sucht die Ereignisse für den Kalender (in der Ansicht Kalender).",
        "ai.off": "Die KI-Ansicht ist in diesem Lauf des Begleiters nicht verfügbar.",
        "ai.conn": "Anbieter und Schlüssel",
        "ai.provider": "Anbieter",
        "ai.p.anthropic": "Anthropic (Claude)",
        "ai.p.openai": "OpenAI",
        "ai.p.gemini": "Google Gemini",
        "ai.p.custom": "Eigene Adresse (OpenRouter, ein lokales Modell …)",
        "ai.address": "Adresse",
        "ai.address.note": "Ein Server, der OpenAIs Chat Completions spricht, zum Beispiel openrouter.ai/api/v1, oder 127.0.0.1:11434/v1 für ein Modell auf diesem Rechner.",
        "ai.address.plain": "Diese Adresse wird unverschlüsselt erreicht: Schlüssel und Daten gehen so, wie sie sind, übers Netz. Nimm sie nur für diesen Rechner oder dein eigenes Netzwerk.",
        "ai.key": "API-Schlüssel",
        "ai.key.save": "Schlüssel speichern",
        "ai.key.forget": "Schlüssel entfernen",
        "ai.key.set": "Ein Schlüssel ist gespeichert.",
        "ai.key.none": "Kein Schlüssel gespeichert.",
        "ai.key.none.custom": "Kein Schlüssel gespeichert (ein Modell auf diesem Rechner braucht oft keinen).",
        "ai.key.unreadable": "Der gespeicherte Schlüssel lässt sich auf diesem Rechner oder von diesem Windows-Benutzer nicht lesen. Gib ihn neu ein.",
        "ai.key.where": "Der Schlüssel bleibt auf diesem Rechner (fetcher\\data\\ai_key.json), von Windows für dein Benutzerkonto geschützt. Er geht nur an den Anbieter, den du gewählt hast. Entfernst du ihn hier, bleibt er beim Anbieter gültig.",
        "ai.key.where.plain": "Der Schlüssel bleibt auf diesem Rechner (fetcher/data/ai_key.json), so wie er ist, in einer Datei, die nur dein Benutzerkonto lesen darf. Er geht nur an den Anbieter, den du gewählt hast. Entfernst du ihn hier, bleibt er beim Anbieter gültig.",
        "confirm.forget": "Den gespeicherten Schlüssel von diesem Rechner entfernen?",
        "ai.model": "Modell",
        "ai.model.none": "(bitte wählen)",
        "ai.model.own": "oder seinen Namen eingeben:",
        "b.save": "Speichern",
        "ai.models.load": "Liste laden",
        "ai.models.loading": "Die Modelle des Anbieters werden geladen …",
        "ai.models.count": "{0} Modelle in der Liste des Anbieters (geladen {1}).",
        "ai.models.failed": "Die Liste ließ sich nicht laden: {0}",
        "ai.model.pick": "Wähl vor dem ersten Lauf ein Modell.",
        "ai.cost": "Jeder Lauf kostet beim Anbieter Geld; größere Modelle kosten mehr.",
        "ai.language": "Sprache der KI-Texte",
        "ai.lang.en": "English",
        "ai.lang.de": "Deutsch",
        "ai.test": "Verbindung testen",
        "ai.test.loading": "Wird getestet …",
        "ai.test.ok": "Schlüssel und Modell funktionieren ({0}).",
        "ai.test.failed": "Test fehlgeschlagen ({0}): {1}",
        "ai.forecast": "Marktprognose",
        "ai.forecast.about": "Die KI liest den gespeicherten Kalender und die gespeicherten Daten und schreibt einen kurzen Ausblick auf die nächsten 2 bis 4 Wochen: was kommt, was das für Waren heißt, was du jetzt einlagern und wann du verkaufen kannst. Er steht in der Übersicht und im Begleiter-Reiter des Spiels, überschrieben mit „KI-generierte Marktprognose“.",
        "ai.sent": "Was an den Anbieter geht: der gespeicherte Kalender, die gespeicherten Marktdaten, dein Gold und Bestand nach Charakter-Nummer und deine Handelsbilanz (Käufe, Verkäufe, Rückläufer); nie der Name eines Charakters.",
        "ai.schedule.note": "Für einen Ausblick auf Wochen reicht meist ein Lauf pro Woche.",
        "ai.replaces": "Eine neue Prognose ersetzt den Rat, den eine andere KI dort hinterlassen hat.",
        "ai.run": "Jetzt starten",
        "ai.stop": "Abbrechen",
        "ai.idle": "Kein Lauf im Gange.",
        "ai.running": "Läuft seit {0} ({1}): Runde {2}, {3} Werkzeugaufrufe.",
        "ai.stopping": "Wird abgebrochen …",
        "ai.schedule": "Zeitplan",
        "ai.s.off": "aus",
        "ai.s.daily": "täglich",
        "ai.s.weekly": "wöchentlich",
        "ai.cap": "Läufe pro Monat höchstens",
        "ai.month": "{0} von {1} Läufen in diesem Monat.",
        "ai.next": "Nächster geplanter Lauf ab {0}, sobald neue Auktionsdaten da sind. Dafür muss der Begleiter laufen.",
        "ai.skipped.no_new_data": "Wartet: seit der letzten Prognose keine neuen Auktionsdaten.",
        "ai.skipped.cap": "Zurückgehalten: Die Läufe dieses Monats sind aufgebraucht.",
        "ai.skipped.no_key": "Zurückgehalten: kein Schlüssel gespeichert.",
        "ai.skipped.no_model": "Zurückgehalten: kein Modell gewählt.",
        "ai.skipped.no_address": "Zurückgehalten: keine Adresse gespeichert.",
        "ai.skipped.busy": "Zurückgehalten: Ein Lauf ist im Gange.",
        "ai.runs": "Letzte Läufe",
        "ai.runs.none": "Noch kein Lauf.",
        "ai.h.when": "Wann",
        "ai.h.how": "Gestartet",
        "ai.h.model": "Modell",
        "ai.h.outcome": "Ergebnis",
        "ai.h.used": "Verbrauch",
        "ai.how.button": "von Hand",
        "ai.how.schedule": "geplant",
        "ai.how.asked": "im Spiel angefordert",
        "ai.how.auto": "von selbst",
        "ai.research": "Recherche zu Items",
        "ai.research.about": "Recherchiert von selbst Ausrüstung, die das Spiel dir gezeigt hat (Deals, Taschen, Auktionen, Beobachtungsliste) und zu der es noch keine Notiz gibt. Jede Recherche zählt als ein Lauf im Monat; mit Websuche kommt eine Suchgebühr des Anbieters dazu.",
        "ai.research.auto": "Von selbst",
        "ai.ra.off": "aus",
        "ai.ra.3": "3 am Tag",
        "ai.ra.5": "5 am Tag",
        "ai.research.today": "{0} von {1} heute.",
        "ai.research.waiting": "Anfragen aus dem Spiel, die warten: {0}.",
        "ai.used": "{0} gelesen, {1} aus dem Cache, {2} geschrieben",
        "ai.used.note": "Verbrauch: was der Anbieter als gelesen und geschrieben zählt (Gelesenes aus dem Cache kostet weniger). Danach rechnet dein Anbieter ab.",
        "ai.out.ok": "Prognose geschrieben. Sie steht jetzt auf der Seite und nach einem /reload im Spiel.",
        "ai.out.stopped": "Abgebrochen.",
        "ai.out.interrupted": "Unterbrochen: Der Begleiter wurde während des Laufs geschlossen.",
        "ai.out.wrong_key": "Der Schlüssel wurde abgelehnt. Prüf ihn bei deinem Anbieter und gib ihn neu ein.",
        "ai.out.not_allowed": "Der Schlüssel darf dieses Modell nicht nutzen. Prüf dein Konto beim Anbieter oder wähl ein anderes Modell.",
        "ai.out.no_credit": "Beim Anbieter ist kein Guthaben mehr übrig. Lade dein Konto dort auf.",
        "ai.out.rate_limit": "Das Anfragelimit des Anbieters ist erreicht. Versuch es später noch einmal.",
        "ai.out.limit": "Anfragelimit oder Kontingent des Anbieters ist erreicht. Versuch es später noch einmal oder prüf deinen Tarif dort.",
        "ai.out.busy": "Der Anbieter ist gerade ausgelastet. Versuch es später noch einmal.",
        "ai.out.model_unknown": "Der Anbieter kennt dieses Modell nicht. Lade die Liste und wähl ein anderes.",
        "ai.out.bad_request": "Der Anbieter hat die Anfrage abgelehnt. Wähl ein anderes Modell oder versuch es später noch einmal.",
        "ai.out.no_connection": "Keine Verbindung zum Anbieter. Prüf die Internetverbindung (oder die Adresse).",
        "ai.out.unexpected": "Die Antwort des Anbieters war nicht wie erwartet. Versuch es noch einmal oder wähl ein anderes Modell.",
        "ai.out.cut_off": "Die Antwort brach ab, bevor die Prognose gespeichert war. Versuch es noch einmal oder wähl ein größeres Modell.",
        "ai.out.declined": "Das Modell hat die Antwort verweigert.",
        "ai.out.no_result": "Das Modell hat aufgehört, ohne eine Prognose zu speichern. Versuch es noch einmal oder wähl ein anderes Modell.",
        "ai.out.run_limit": "Der Lauf hat seine Grenzen (Runden, Lesen oder Zeit) erreicht, bevor eine Prognose gespeichert war.",
        "ai.out.running": "Läuft …",
        "ai.problem.busy": "Es läuft schon ein Lauf.",
        "ai.problem.no_key": "Gib zuerst einen Schlüssel ein und speichere ihn.",
        "ai.problem.no_address": "Gib zuerst die Adresse ein und speichere sie.",
        "ai.problem.no_model": "Wähl zuerst ein Modell.",
        "ai.problem.cap": "Die Läufe dieses Monats sind aufgebraucht. Heb die Grenze unter Zeitplan an, um mehr zu starten.",
        "ai.problem.bad_key": "Das ist kein Schlüssel: Füg ihn vollständig und ohne Leerzeichen ein.",
        "ai.problem.bad_model": "Das ist kein Modellname.",
        "ai.problem.bad_address": "Das ist keine Adresse.",
        "ai.problem.plain_public": "Unverschlüsselt lassen sich nur dieser Rechner und dein eigenes Netzwerk erreichen. Nimm stattdessen eine verschlüsselte Adresse.",
        "ai.problem.bad_cap": "Die Grenze ist eine ganze Zahl von 1 bis {=cap_most}.",
        "ai.problem.chore": "Gerade läuft schon eine andere Anfrage an den Anbieter. Versuch es gleich noch einmal.",
        "ai.problem.not_saved": "Nicht gespeichert: Die Datei ließ sich gerade nicht schreiben.",
        "ai.problem.not_running": "Es läuft kein Lauf.",
        "ai.problem.no_runner": "Die KI-Ansicht ist in diesem Lauf des Begleiters nicht verfügbar.",
        "ai.problem.bad": "Das hat nicht geklappt.",
        "ai.problem.updating": "Nicht möglich, solange ein Update installiert wird.",
        "ai.problem.file_held": "Die Einstellungs- oder Schlüsseldatei der KI lässt sich gerade nicht lesen, darum wurde nichts geändert. Versuch es gleich noch einmal.",
        "ai.reset": "Die Einstellungsdatei der KI war beschädigt: Sie liegt jetzt als ai.json.bad daneben, und die Einstellungen wurden neu gesetzt.",
        "m.head": "{0}, {1} (die neuesten Listen).",
        "m.items": "Items gelistet",
        "m.auctions": "Auktionen",
        "m.units": "Einheiten gelistet",
        "m.breadth": "Gegen gestern",
        "m.breadth.value": "▲ {0} gestiegen · ▼ {1} gefallen",
        "m.breadth.sub": "von {0} gehandelten Items mit Preis von gestern (um {=breadth} % oder mehr; genannt ab {=breadth_least})",
        "m.index7": "Index gegen Vorwoche",
        "m.index1": "Index gegen gestern",
        "m.index.few": "zu wenige Items",
        "m.flow": "Einheiten am Tag, letzte {=week} Tage",
        "m.flow.value": "{0} neu gelistet · {1} verschwunden",
        "m.flow.none": "noch nicht für jede Art Liste lange genug gemessen",
        "m.record": "Frühere Günstig-Tipps",
        "m.record.value": "{0} von {1} gestiegen",
        "m.record.sub": "um {=rose} % oder mehr binnen {=pick_after} Tagen nach dem Tipp (genannt ab {=picks_judged} beurteilten)",
        "m.supply": "Angebot: Einheiten gelistet (Tagesmittel der Listen)",
        "m.supply.series": "Einheiten gelistet",
        "m.level.series": "Preisniveau",
        "m.level.base": "üblich = 100 %",
        "m.flows": "Einheiten neu gelistet und verschwunden, je Tag",
        "m.flows.posted": "Neu gelistet",
        "m.flows.gone": "Verschwunden (verkauft, abgebrochen oder ausgelaufen)",
        "m.flows.note": "Auf einen ganzen Tag hochgerechnet. Ein Tag bleibt offen, wenn nicht jede Art Liste des Hauses (Items, Waren) an ihm {=flow_hours} Stunden oder länger gemessen wurde: sonst wäre seine Summe die einer Art allein.",
        "m.up": "Am stärksten gestiegen",
        "m.down": "Am stärksten gefallen",
        "m.moved.none": "Nichts hat sich so weit bewegt ({=moved} % oder mehr gegen die Vorwoche, vorher stetig, verkauft sich).",
        "m.picks": "Günstig gegen die eigene Vergangenheit",
        "m.picks.note": "Kandidaten, keine Vorhersage: höchstens {=pick_under} % seines früheren Preises; das ist der mittlere seiner Tagespreise der Tage {=pick_skip} bis {=pick_days} davor, wo er {=pick_least} davon hat, sonst der historische Preis von Forever AH; damals stetig. Stück am Tag sind die von Forever AH.",
        "m.trade": "Was am meisten umsetzt (Top {=trade_shown})",
        "m.times": "Die Woche: Preise nach Wochentag und Tageszeit",
        "m.times.note": "Jedes Feld: der Preis des mittleren gehandelten Items dort gegen sein eigenes Wochenmittel, jede Liste gegen das Niveau des Items der Woche davor. Ortszeit dieses Computers.",
        "m.times.legend": "blau − billiger als im Wochenmittel · orange + teurer · – zu wenige Daten",
        "m.times.few": "Noch zu wenige Daten: {0} von {=slots} Feldern. Ein Feld braucht {=index_least} gehandelte Items, die jeweils {=slot_least} der {=slots} Felder mit {=slot_lists} oder mehr bewerteten Listen haben, dieses Feld darunter; eine Woche bringt etwa {=per_week} Listen je Feld, bewertet wird ab der zweiten Woche.",
        "m.times.part": "{0} von {=slots} Feldern haben genug Daten.",
        "m.busy": "Was die Listen je Feld verlässt (Rohwert)",
        "m.busy.note": "Rohwert, nicht gegen ein Niveau gerechnet: nur große Abstände (das Zwei- bis Dreifache) sagen etwas; ein Wochentag oder eine Uhrzeit lässt sich daraus nicht ablesen.",
        "m.busy.legend": "verschwundene Einheiten gegen das mittlere Feld (100 %)",
        "q.0": "Nacht 0–6",
        "q.1": "Morgen 6–12",
        "q.2": "Nachmittag 12–18",
        "q.3": "Abend 18–24",
        "col.item": "Item",
        "col.change": "Änderung",
        "col.price": "Preis jetzt",
        "col.past": "Früherer Preis",
        "col.sold": "Stück am Tag (Forever AH)",
        "col.week": "Gegen Vorwoche",
        "col.rank": "#",
        "w.none": "Wochenpläne noch nicht ermittelt: das geschieht einmal am UTC-Tag, beim Schreiben von Data.lua.",
        "w.status": "{0} von {1} Wochen",
        "w.enough": "{0} Wochen ({1} nötig)",
        "w.at": "Ermittelt {0}; Tage von {1} bis gestern.",
        "w.few": "Noch zu wenige Daten für Wochenmuster: {0} von {1} Wochen. Gezählt werden ganze Wochen von Tagen, deren {=plan_window}-Tage-Fenster nur aus eigenen Listen des Hauses besteht.",
        "w.about": "Das beschreibt vergangene Wochen und verspricht nichts: Wochentage sind UTC-Tage, genommen werden höchstens die letzten {=plan_weeks_most} Wochen, und ein Zyklus ist mit den Tagesmittelpreisen nach {=cut} % Gebühr des Auktionshauses nachgerechnet.",
        "w.plans": "Pläne: Kauftag und Verkaufstag stehen beide",
        "w.plans.none": "Kein Item hat sowohl einen günstigen als auch einen teuren Tag, die stehen.",
        "w.one": "Nur ein Tag steht",
        "w.one.none": "Kein Item hat einen einzelnen Tag, der steht.",
        "w.cheap": "{0} klar billiger ({1}, {2} von {3} Wochen)",
        "w.dear": "{0} klar teurer ({1}, {2} von {3} Wochen)",
        "w.col.buy": "Kaufen",
        "w.col.sell": "Verkaufen",
        "w.col.cycles": "Frühere Zyklen mit {=margin} % Marge",
        "w.col.gain": "Mittlerer Gewinn nach Gebühr",
        "w.col.evidence": "Belege",
        "w.made": "{0} von {1}",
        "w.evidence": "Kauf {0} von {1} Wochen · Verkauf {2} von {3}",
        "w.market": "Die Wochentage des Markts",
        "w.market.note": "Der Preis des mittleren Items an jedem Wochentag gegen sein Wochenniveau (ab {=index_least} Items).",
        "w.market.few": "Noch zu wenige Items für die Wochentage des Markts.",
        "l.none": "Die Leben einzelner Auktionen werden noch nicht verfolgt: die Item-Listen des Hauses (Ausrüstung und Einzelstücke) werden ab der ersten gelesenen verfolgt.",
        "l.head": "{0}: verfolgt seit {1}; ausgewertete Tage: {2}; ermittelt {3}.",
        "l.keys": "Item-Schlüssel mit Befund",
        "l.keys.value": "{0} ({1} mit Preisen)",
        "l.seen": "Neue Auktionen gesehen",
        "l.bought": "Vermutlich gekauft",
        "l.ranout": "Vermutlich unverkauft ausgelaufen",
        "l.trust": "Vertrauen der Preisbefunde",
        "l.trust.value": "fest {0} · mittel {1} · gering {2}",
        "l.flips": "Flips anderer, vermutlich abgeschlossen",
        "l.flips.value": "{0} in {1} Schlüsseln",
        "l.bases": "Item-IDs mit zusammengefassten Varianten",
        "l.about": "Vermutungen aus einzelnen Auktionen, die kommen und gehen: das Auktionshaus nennt keinen Verkäufer. Gekauft: früh verschwunden ohne billigeres Neueinstellen (ein Abbruch sieht genauso aus). Ausgelaufen: zuletzt mit unter {=short_min} Minuten Restzeit und ohne Gebot gesehen. Ein Flip: von jemandem gekauft und teurer wieder eingestellt. Das Vertrauen wächst mit wiederholten, übereinstimmenden Fällen (ab {=firm} fest, ab {=maybe} mittel).",
        "l.sums": "Summen über die Item-Schlüssel, die das Programm dem Addon mitgibt (die mit den meisten Belegen: höchstens {=lives_items} mit Preisen und {=lives_seen} nur gesehene), nicht über das ganze Haus. Vermutlich gekauft zählt nur Schlüssel mit Preisbefund ({=min_bought} oder mehr Käufe an {=min_bought_days} oder mehr Tagen).",
        "r.head": "Regeln für das Addon",
        "r.none": "noch keine",
        "r.came": "Was aus den Ratschlägen wurde",
        "r.notyet": "Noch nicht ermittelt.",
        "r.worked": "Ermittelt {0}: {1} Journalzeilen bekannt, {2} Entscheidungen; {3} abgeschlossen, {4} unsicher, {5} noch offen. Nur Vorschläge: keiner ist in Gebrauch.",
        "r.col.rule": "Regel",
        "r.col.now": "Wert jetzt",
        "r.col.suggested": "Vorschlag",
        "r.col.outcomes": "Ausgänge",
        "r.col.share": "Anteil",
        "r.few": "zu wenige: {0} von {1}",
        "r.unmeasurable": "noch nicht messbar",
        "r.leftout": "Auktionen, die vor der Hälfte ihrer Laufzeit zurückgenommen wurden, bleiben außen vor.",
        "r.chance.head": "Verkaufschance: Vorhersage und Ergebnis",
        "r.chance.high": "Von {0} Angeboten mit hoher Chance (im Schnitt {1} %) gingen {2} weg.",
        "r.chance.mid": "Von {0} Angeboten mit mittlerer Chance (im Schnitt {1} %) gingen {2} weg.",
        "r.chance.low": "Von {0} Angeboten mit niedriger Chance (im Schnitt {1} %) gingen {2} weg.",
        "r.chance.down": "{0} weitere hast du selbst zurückgenommen.",
        "r.chance.few.high": "Hohe Chance: Noch zu wenige Daten.",
        "r.chance.few.mid": "Mittlere Chance: Noch zu wenige Daten.",
        "r.chance.few.low": "Niedrige Chance: Noch zu wenige Daten.",
        "r.tips": "Tipps",
        "r.tips.none": "Noch keine Tipps notiert.",
        "r.col.tip": "Tipp",
        "r.col.given": "Gegeben",
        "r.col.over": "Fenster vorbei",
        "r.col.followed": "Befolgt",
        "r.col.settled": "Abgeschlossen",
        "r.col.came": "Eingetroffen",
        "r.more": "({0} mehr gekauft als geraten)",
        "r.unseen": "nicht erkennbar",
        "r.held": "Preis gehalten",
        "r.fell": "darunter verkauft, kein Verlust",
        "r.lost": "Verlust",
        "r.unsold": "nicht verkauft",
        "r.how": "Wie wird das gezählt?",
        "r.explain": "Ein Tipp, der Tag für Tag gegeben wird, zählt einmal. Befolgt: ein Einstellen, Kauf oder Zurücknehmen binnen {0} Std. nach seinem letzten Tag; bis dahin zählt nichts Gesehenes als nicht befolgt. Der Tipp zu einem Rezept zählt nur als befolgt, wenn sein Erzeugnis eingestellt wurde (das muss nicht hergestellt worden sein); einer, der nicht befolgt wurde, wird nicht beurteilt. Ein Aufkauf oder Markt-Reset zählt als befolgt durch Käufe bis zu seinem Preis (ein Aufkauf ab einem Viertel seiner Einheiten, ein Reset ab 70 %); ein Kauf kann zugleich einem Schnäppchen, einem Aufkauf und einem Reset folgen. Ist sein Fenster vorbei und sind die Käufe abgeschlossen: wurde weniger als die Hälfte der gekauften Einheiten verkauft, verkaufte es sich nicht (ein Fehlschlag); sonst wird es nach den verkauften Einheiten beurteilt, ihren Erlösen abzüglich der Gebühr gegen ihre Kosten: ein Aufkauf traf ein, wenn das die Hälfte des Gewinns brachte, den er für so viele Einheiten nannte, ein Reset, wenn er keinen Verlust brachte (Einstellgebühren nicht gezählt), der Preis hielt, wenn sie zu 90 % des Wiedereinstellpreises oder mehr verkauft wurden. Verkäufe werden den ältesten Käufen zuerst zugeordnet: Bestand von vor dem Beginn des Journals kann einem späteren Kauf gutgeschrieben werden.",
        "tip.sell": "Verkaufen",
        "tip.down": "Preis senken",
        "tip.undercut": "Unterboten",
        "tip.dear": "Zu teuer",
        "tip.deal": "Schnäppchen",
        "tip.craft": "Herstellen",
        "tip.unlearned": "Rezept fehlt",
        "tip.buyup": "Aufkauf",
        "tip.reset": "Markt-Reset",
        "g.looks": "Letzte Blicke",
        "g.looks.none": "noch keine",
        "g.col.time": "Zeit",
        "g.col.result": "Ergebnis",
        "g.col.said": "Meldung",
        "g.every": "Schaut alle {0} Minuten.",
        "g.files": "Dateien und Daten",
        "g.tsm.read": "TradeSkillMaster-Dateien zuletzt gelesen {0}: {1}.",
        "g.tsm.file": "{0} von {1} ({2} alt)",
        "g.profile": "Tagesprofil: gezählte Tage {0}, Blicke {1} (Ortszeit dieses Computers). {2}",
        "g.profile.enough": "Genug Tage für Rat zu Uhrzeiten.",
        "g.profile.needs": "Rat zu Uhrzeiten braucht {0} Tage.",
        "g.hours": "Uhrzeiten genannt für {0} von {1} deiner Items (Tage bisher: {2} von {3}).",
        "g.hours.enough": "Uhrzeiten genannt für {0} von {1} deiner Items.",
        "g.read": "Spieldaten gelesen {0}, {1} neue Zeilen (vom Spiel gespeichert {2}).",
        "g.read.none": "Spieldaten noch nicht gelesen.",
        "g.database": "Datenbank: {0} MB.",
        "g.database.free": "Datenbank: {0} MB, davon {1} MB frei (wird beim Wachsen wieder genutzt; die Datei wird nicht kleiner).",
        "g.dbsize.free": "davon {0} MB frei, wird beim Wachsen wieder genutzt",
        "g.history": "{0}: Tagesverlauf ab {1}; Tage eigener Listen: {2} von {3} aufbewahrten.",
        "g.held": "{0}: {1} Listen über {=keep_hours} Stunden hinaus behalten: {2}.",
        "g.held.blocks": "{0} für noch nicht gebaute Blöcke",
        "g.held.jumps": "{0} für das Sprung-Protokoll, das sie noch nicht gelesen hat",
        "g.held.profile": "{0} für das Tagesprofil, das sie noch nicht gezählt hat",
        "g.held.cut": "{0} werden beim nächsten Blick gelöscht",
        "g.held.1": "{0}: 1 Liste über {=keep_hours} Stunden hinaus behalten: {2}.",
        "g.held.jumps.1": "1 für das Sprung-Protokoll, das sie noch nicht gelesen hat",
        "g.held.profile.1": "1 für das Tagesprofil, das sie noch nicht gezählt hat",
        "g.held.cut.1": "1 wird beim nächsten Blick gelöscht",
        "g.end": "Beenden",
        "g.end.note": "Beendet den Begleiter: er schaut dann nicht mehr nach Auktionen, bis er neu gestartet wird.",
        "kind.new": "Neue Daten",
        "kind.nothing": "Nichts Neues",
        "kind.busy": "Übersprungen",
        "kind.partly": "Teilweise",
        "kind.failed": "Fehlgeschlagen",
        "credit": "Preisdaten von TradeSkillMaster",
        "o.lists.1": "1 Liste in 24 Std. · neueste {1}",
        "o.history.days.1": "1 Tag",
        "o.tsm.file": "{0} erstellt {1}",
        "few.of": "noch zu wenige ({0} von {1})",
        "today.pick.days": "{0} gegen seinen mittleren Tagespreis der Tage {=pick_skip} bis {=pick_days} davor ({1}); laut Forever AH verlassen {2} Stück am Tag die Listen.",
        "today.pick.known": "{0} gegen den historischen Preis von Forever AH ({1}); laut Forever AH verlassen {2} Stück am Tag die Listen.",
        "today.noknown": "Günstiges lässt sich für dieses Haus nicht messen: dafür braucht es die Zahlen von Forever AH (Stück, die am Tag die Listen verlassen), und es sind keine gelesen.",
        "m.trade.noknown": "Für dieses Haus nicht messbar: dafür braucht es die Zahlen von Forever AH (Stück, die am Tag die Listen verlassen), und es sind keine gelesen.",
        "m.index7.sub": "Preis des mittleren gehandelten Items jetzt gegen seinen mittleren Preis der {=week} Tage davor (ab {=index_least} Items)",
        "m.index1.sub": "Preis des mittleren gehandelten Items jetzt gegen seinen Preis von gestern (ab {=index_least} Items)",
        "col.from": "Früherer Preis aus",
        "src.days": "seinen Tagespreisen",
        "src.known": "Forever AH",
        "log.new": "Neue Auktionsdaten gelesen ({0} Listen). Data.lua geschrieben.",
        "log.new.1": "Neue Auktionsdaten gelesen (1 Liste). Data.lua geschrieben.",
        "log.partly.1": "Neue Auktionsdaten gelesen (1 Liste), aber nicht alle: {1}",
        "log.nothing": "Nichts Neues.",
        "log.busy": "Ein anderer Lauf ist im Gange (die geplante Aufgabe?). Übersprungen.",
        "log.partly": "Neue Auktionsdaten gelesen ({0} Listen), aber nicht alle: {1}",
        "log.failed": "Fehlgeschlagen: {0}",
        "reason.market": "eine Kennzahl des Markts: keine Entscheidung hängt an ihr",
        "reason.bait": "nichts zeigt hinterher, was ein Köder war",
        "reason.lone": "kein Ausgang zeigt den Preis eines einzelnen Verkäufers",
        "reason.chance": "die gezeigte Chance wird noch nicht mit dem verglichen, was aus dem Angebot wurde",
        "rule.sell_over": "Verkaufen ab (% gegen üblich)",
        "rule.hold_under": "Halten ab (% unter üblich)",
        "rule.buy_under": "Nachkaufen ab (% unter üblich)",
        "rule.buy_sold": "Stück am Tag für Nachkaufen",
        "rule.grows": "Angebot wächst ab (% mehr eingestellt)",
        "rule.shrinks": "Angebot schrumpft ab (% mehr weg)",
        "rule.bait_share": "Köder unter (% von üblich)",
        "rule.bait_units": "Köder: höchstens Stück",
        "rule.lone_over": "Preis eines Einzelnen ab (% über üblich)",
        "rule.lone_sellers": "Einzelner: höchstens Verkäufer",
        "rule.lone_units": "Einzelner: höchstens Stück",
        "rule.lone_far": "Ferner Preis ab (% über üblich)",
        "rule.sells_fast": "Verkauft sich schnell ab (Stück am Tag)",
        "rule.sells_ok": "Verkauft sich ab (Stück am Tag)",
        "rule.seek_cheap": "Suche: grün ab (% unter üblich)",
        "rule.seek_dear": "Suche: orange ab (% über üblich)",
        "rule.own_dear": "Eigene Auktion orange ab (% über üblich)",
        "rule.own_far": "Eigene billigste zu teuer ab (%)",
        "rule.post_low": "Warnen beim Einstellen unter (% gegen üblich)",
        "rule.trust_good": "Gutes Schnäppchen ab (Vertrauen)",
        "rule.trust_maybe": "Vielleicht ein Schnäppchen ab (Vertrauen)",
        "rule.chance_sold": "Chance: Anteil verkauft (%)",
        "rule.chance_under": "Chance: neu davor (%)",
        "rule.chance_spread": "Chance: Streuung (%)",
        "rule.chance_spread_tsm": "Chance: Streuung mit TSM (%)",
        "rule.chance_high": "Chance „hoch“ ab (%)",
        "rule.chance_mid": "Chance „mittel“ ab (%)",
        "rule.chance_most": "Chance höchstens (%)",
        "v.items": "Items",
        "i.about": "Was deine Charaktere haben und ihr Gold, und alles, was der Begleiter über ein Item weiß: such eins, oder öffne eins von deinen.",
        "b.tab.search": "Suchen",
        "b.tab.mine": "Mein Bestand",
        "b.tree": "Kategorien",
        "b.all": "Alle",
        "b.none": "Noch ohne Kategorie",
        "b.class.n": "Klasse {0}",
        "b.sub.n": "Unterklasse {0}",
        "b.f.q": "Name oder ID",
        "b.f.level": "Stufe von",
        "b.f.to": "bis",
        "b.f.pmin": "Preis (Gold) von",
        "b.f.gone": "Weg am Tag ab",
        "b.f.rarity": "Seltenheit:",
        "b.f.now": "nur gelistet",
        "b.f.deal": "nur Deals",
        "b.f.reset": "Filter leeren",
        "b.r.0": "Schlecht",
        "b.r.1": "Verbreitet",
        "b.r.2": "Selten",
        "b.r.3": "Rar",
        "b.r.4": "Episch",
        "b.r.5": "Legendär",
        "b.h.name": "Name",
        "b.h.level": "Stufe",
        "b.h.low": "Niedrigster Preis",
        "b.h.market": "Marktwert",
        "b.h.dev": "Abweichung",
        "b.h.dev.title": "Wie weit der Marktwert jetzt vom üblichen Preis (der Mitte der letzten {=week} Tage) entfernt ist, wie auf der Seite des Items.",
        "b.h.units": "Gelistet",
        "b.h.gone": "Weg am Tag",
        "b.deal": "Deal",
        "b.variants": "{0} Varianten",
        "b.variants.1": "eine Variante",
        "b.variants.cheapest": "{0} Varianten, günstigste",
        "b.variants.cheapest.1": "eine Variante",
        "b.variants.cheapest.title": "Gelistet sind nur Stücke mit zufälliger Endung: Preise und Abweichung sind die der günstigsten davon; Gelistet und Weg am Tag sind alle zusammen.",
        "b.total": "{0} Items",
        "b.total.1": "1 Item",
        "b.kindless.1": "Noch ohne Kategorie: 1 Item. Die Kategorien kommen aus dem Spiel: einloggen, eine Weile spielen, dann /reload.",
        "b.unknown.1": "1 Item mit unbekannter Seltenheit oder Stufe ausgelassen.",
        "b.page": "Seite {0} von {1}",
        "b.back": "Zurück",
        "b.next": "Weiter",
        "b.none.found": "Nichts gefunden. Filter lockern?",
        "b.open": "Seite von Item {0} öffnen",
        "b.kindless": "Noch ohne Kategorie: {0} Items. Die Kategorien kommen aus dem Spiel: einloggen, eine Weile spielen, dann /reload.",
        "b.unknown": "{0} Items mit unbekannter Seltenheit oder Stufe ausgelassen.",
        "b.stand": "Stand: der letzte Blick des Begleiters ({0}), nicht das Auktionshaus in dieser Sekunde. Gekauft wird im Spiel.",
        "b.nolists": "Für dieses Haus sind noch keine Marktlisten gelesen.",
        "g.dbsize": "Datenbank: {0} MB",
        "bt.2": "Waffen", "bt.w.one": "Einhand", "bt.w.two": "Zweihand", "bt.w.ranged": "Distanz", "bt.w.misc": "Verschiedenes",
        "bt.2.0": "Einhandäxte", "bt.2.4": "Einhandstreitkolben", "bt.2.7": "Einhandschwerter", "bt.2.15": "Dolche", "bt.2.13": "Faustwaffen",
        "bt.2.19": "Zauberstäbe", "bt.2.1": "Zweihandäxte", "bt.2.5": "Zweihandstreitkolben", "bt.2.8": "Zweihandschwerter", "bt.2.6": "Stangenwaffen",
        "bt.2.10": "Stäbe", "bt.2.2": "Bögen", "bt.2.18": "Armbrüste", "bt.2.3": "Schusswaffen", "bt.2.16": "Wurfwaffen", "bt.2.20": "Angelruten",
        "bt.2.14": "Andere",
        "bt.4": "Rüstung", "bt.4.4": "Platte", "bt.4.3": "Schwere Rüstung", "bt.4.2": "Leder", "bt.4.1": "Stoff",
        "bt.p.head": "Kopf", "bt.p.shoulder": "Schulter", "bt.p.chest": "Brust", "bt.p.waist": "Taille", "bt.p.legs": "Beine", "bt.p.feet": "Füße",
        "bt.p.wrist": "Handgelenke", "bt.p.hands": "Hände",
        "bt.a.relic": "Relikte", "bt.4.8": "Götzen", "bt.4.7": "Buchbände", "bt.4.9": "Totems",
        "bt.a.misc": "Verschiedenes", "bt.4.0.INVTYPE_NECK": "Hals", "bt.4.1.INVTYPE_CLOAK": "Umhang", "bt.4.0.INVTYPE_FINGER": "Finger",
        "bt.4.0.INVTYPE_TRINKET": "Schmuck", "bt.4.0.INVTYPE_HOLDABLE": "In der Schildhand geführt", "bt.4.6": "Schild", "bt.4.0.INVTYPE_BODY": "Hemd",
        "bt.bags": "Behälter", "bt.b.standard": "Standard", "bt.1.0": "Tasche", "bt.1.1": "Seelentasche",
        "bt.b.ammo": "Munition", "bt.11.2": "Köcher", "bt.11.3": "Munitionsbeutel",
        "bt.b.reagent": "Reagenzien-Behälter", "bt.1.2": "Kräuter", "bt.1.3": "Verzauberkunst", "bt.1.4": "Ingenieurskunst", "bt.1.6": "Bergbau",
        "bt.1.7": "Lederverarbeitung", "bt.1.9": "Angelkasten", "bt.1.10": "Kochen", "bt.1.11": "Reagenz",
        "bt.0": "Verbrauchbar", "bt.0.1": "Trank", "bt.0.2": "Elixier", "bt.0.3": "Fläschchen", "bt.0.4": "Rolle", "bt.0.5": "Essen & Trinken",
        "bt.0.7": "Verband", "bt.0.8": "Andere", "bt.0.0": "Verbrauchbar", "bt.0.enh": "Item-Verbesserung",
        "bt.7": "Handwerkswaren",
        "bt.6": "Projektile", "bt.6.2": "Pfeil", "bt.6.3": "Kugel",
        "bt.9": "Rezepte", "bt.9.1": "Lederverarbeitung", "bt.9.2": "Schneiderei", "bt.9.3": "Ingenieurskunst", "bt.9.4": "Schmiedekunst",
        "bt.9.5": "Kochkunst", "bt.9.6": "Alchemie", "bt.9.7": "Erste Hilfe", "bt.9.8": "Verzauberkunst", "bt.9.9": "Angeln", "bt.9.0": "Buch",
        "bt.12": "Questitems",
        "bt.15": "Verschiedenes", "bt.15.0": "Plunder", "bt.15.1": "Reagenz", "bt.15.2": "Haustiere", "bt.15.3": "Feiertag", "bt.15.4": "Andere",
        "bt.15.5": "Reittier",
        "i.mine": "Meine Items",
        "i.counted": "Gezählt: Taschen, die Bank wie zuletzt gelesen und deine laufenden Auktionen, Stand des letzten Ausloggens oder /reload jedes Charakters. Nicht gezählt: Post und die Kriegsmeutenbank. Ein Charakter, der {=stock_keep} Tage nicht eingeloggt war, fällt beim nächsten Ausloggen eines anderen heraus.",
        "i.items.asof": "Items Stand {0}",
        "i.first": "Noch nichts aus dem Spiel. Logg dich einmal aus oder tipp /reload mit eingeschaltetem NyoTrades: Dann schreibt das Spiel, was deine Charaktere haben und ihr Gold, und der Begleiter liest es binnen Sekunden.",
        "i.loading": "Wird geladen …",
        "i.f.craft": "Herstellen",
        "i.c.pays": "lohnt sich, und es verkauft sich",
        "i.c.unsold": "würde sich lohnen, aber nichts zeigt, dass es sich verkauft",
        "i.c.sell_mats": "die Materialien bringen verkauft mehr",
        "i.c.loses": "verliert Geld",
        "i.c.noprice": "nicht beurteilt: ein Preis fehlt",
        "i.h.ai": "KI",
        "i.ai.head": "KI-Empfehlung",
        "i.ai.when": "Geschrieben {0} ({1}) von {2}, einer KI.",
        "i.ai.short": "Wie das Spiel sie zeigt",
        "i.ai.differs": "Warum sie von NyoTrades abweicht: {0}",
        "i.ai.given": "Das Urteil von NyoTrades, das sie bekam: {0}.",
        "i.ai.given.craft": "Das Urteil von NyoTrades, das sie bekam: {0}; Herstellen: {1}.",
        "i.ai.given.none": "NyoTrades hatte kein Urteil dazu, als sie geschrieben wurde.",
        "i.ai.remove": "Entfernen",
        "i.ai.confirm": "Die KI-Empfehlung zu diesem Item entfernen?",
        "i.ai.none": "Noch keine KI-Empfehlung zu diesem Item in diesem Haus.",
        "i.ai.off": "Die KI-Ansicht ist in diesem Lauf des Begleiters nicht verfügbar.",
        "i.ai.sent": "Was dafür zum Anbieter geht: die gespeicherten Marktdaten, dein Handelsverlauf, dein Gold und was deine Charaktere haben, Charaktere nach Nummer, nie der Name eines Charakters.",
        "i.ai.get": "Empfehlung von KI holen",
        "i.ai.other": "Ein anderer KI-Lauf ist im Gang; dieser kann starten, wenn er vorbei ist.",
        "i.ai.run": "Item {0} im Haus {1}",
        "i.ai.p.bad_item": "Dieses Item oder Haus kennt der Speicher des Begleiters nicht.",
        "i.ai.p.store_busy": "Der Speicher ist gerade belegt. Versuch es gleich noch einmal.",
        "i.ai.p.no_advice": "Es gab keine Empfehlung zum Entfernen.",
        "i.ai.p.busy": "Ein KI-Lauf ist schon im Gang. Warte, bis er vorbei ist.",
        "i.ai.p.cap": "Die KI-Läufe dieses Monats sind aufgebraucht. Erhöh die Grenze in der KI-Ansicht, um mehr zu starten.",
        "i.ai.p.no_key": "Gib zuerst in der KI-Ansicht einen Schlüssel ein und speichere ihn.",
        "i.ai.p.no_address": "Gib zuerst in der KI-Ansicht die Adresse ein und speichere sie.",
        "i.ai.p.no_model": "Wähl zuerst in der KI-Ansicht ein Modell.",
        "i.ai.p.no_setup": "Der Begleiter ist noch nicht eingerichtet: die Ersteinrichtung abschließen oder, falls vorhanden, config.json prüfen.",
        "ai.running.item": "Gerade läuft eine Item-Empfehlung (Item {0} im Haus {1}).",
        "ai.running.calendar": "Gerade läuft eine Suche nach den Ereignissen des Spiels (Ansicht Kalender).",
        "ai.running.plan": "Gerade werden Pläne für die Ereignisse des Spiels geschrieben (Ansicht Kalender).",
        "ai.searches": "{0} Suchen",
        "ai.searches.1": "eine Suche",
        "ai.cout.ok": "Ereignisse gesucht und gespeichert, Pläne geschrieben. Sie stehen in der Ansicht Kalender; der Plan für das nächste Ereignis ist nach einem /reload der Ereignis-Rat im Spiel.",
        "ai.cout.searched_only": "Ereignisse gesucht und gespeichert. Es sind alles Gerüchte, darum wurden keine Pläne geschrieben.",
        "ai.cout.plans_only": "Ereignisse gesucht und gespeichert, Pläne geschrieben; aber für das Spiel wurde kein Ereignis-Rat geschrieben.",
        "ai.cout.plan_stopped": "Die Ereignisse sind gespeichert, aber es wurden keine Pläne geschrieben: Der Lauf wurde beim Planen angehalten.",
        "ai.cout.plan_limit": "Die Ereignisse sind gespeichert, aber es wurden keine Pläne geschrieben: Das Planen erreichte seine Grenzen (Runden, Lesen, Ausgabe oder Zeit).",
        "ai.cout.plan_declined": "Die Ereignisse sind gespeichert, aber es wurden keine Pläne geschrieben: Das Modell lehnte das Planen ab.",
        "ai.cout.plan_no_credit": "Die Ereignisse sind gespeichert, aber es wurden keine Pläne geschrieben: kein Guthaben mehr beim Anbieter. Lade dein Konto dort auf.",
        "ai.cout.plan_failed": "Die Ereignisse sind gespeichert, aber es wurden keine Pläne geschrieben: Der Anbieter versagte beim Planen, oder das Modell speicherte keine. Versuch es später noch einmal.",
        "ai.cout.no_events": "Die Suche fand für die nächsten 8 Wochen kein angekündigtes Ereignis mit Quelle. Was vorher im Kalender stand, bleibt stehen.",
        "ai.cout.no_search": "Die KI antwortete, ohne zu suchen; nichts wurde gespeichert. Versuch es noch einmal oder wähl ein anderes Modell.",
        "c.last": "Letzte Suche {0}: {1}",
        "c.searches": "Suchen: {0}.",
        "c.counts": "Ereignisse: {0} gefunden, {1} gespeichert, {2} verworfen.",
        "c.plans": "Pläne geschrieben: {0}.",
        "c.plan": "Plan:",
        "c.plan.items": "Items:",
        "c.moves": "Was es bewegt:",
        "c.noplan": "Kein Plan für ein Gerücht.",
        "c.sent.head": "Was zum Anbieter geht:",
        "c.sent.plan": "Schritt 2, Planen (ohne Websuche): die gefundenen Ereignisse, Marktdaten, dein Gold, dein Bestand und dein Handel. Nie der Name eines Charakters.",
        "c.replaces": "Der Plan für das nächste Ereignis wird zum Ereignis-Rat im Spiel: Er ersetzt den Ereignis-Rat, den eine andere KI dort hinterlassen hat.",
        "c.planning": "Plant seit {0} ({1}) …",
        "c.schedule": "Von selbst suchen",
        "c.s.off": "aus",
        "c.s.weekly": "wöchentlich",
        "c.schedule.note": "Wöchentlich: eine neue Suche, sobald die letzte Suche 7 Tage alt ist. Nur solange der Begleiter läuft; jeder Lauf kostet beim Anbieter eine Suchgebühr.",
        "c.next": "Nächste Suche ab {0}.",
        "c.retry": "Die letzte geplante Suche schlug fehl; nächster Versuch ab {0}.",
        "c.skipped.busy": "Wartet: Ein anderer KI-Lauf ist im Gang.",
        "c.skipped.cap": "Wartet: Die Läufe dieses Monats sind aufgebraucht.",
        "c.skipped.no_key": "Wartet: kein Schlüssel gespeichert.",
        "c.skipped.no_model": "Wartet: kein Modell gewählt.",
        "c.skipped.no_address": "Wartet: keine Adresse gespeichert.",
        "c.skipped.no_web_gemini": "Wartet: Gemini hat für den Kalender noch keine Websuche; wähl Claude (Anthropic) oder OpenAI.",
        "c.skipped.no_web_custom": "Wartet: Deine eigene Adresse hat keine Websuche; wähl Claude (Anthropic) oder OpenAI.",
        "ai.cout.search_unreadable": "Die Suche antwortete in einer Form, die sich nicht lesen ließ; nichts wurde gespeichert. Versuch es noch einmal oder wähl ein anderes Modell.",
        "ai.cout.search_cut_off": "Die Antwort der Suche brach ab, bevor ihre Liste ganz war; nichts wurde gespeichert. Versuch es noch einmal oder wähl ein größeres Modell.",
        "ai.cout.search_busy": "Jede Suche wurde abgelehnt: gerade zu viele Anfragen beim Anbieter. Versuch es später noch einmal.",
        "ai.cout.search_unavailable": "Jede Suche schlug fehl: Die Websuche ist beim Anbieter gerade nicht verfügbar. Versuch es später noch einmal.",
        "ai.cout.search_failed": "Jede Suche schlug beim Anbieter fehl; nichts wurde gespeichert. Versuch es später noch einmal.",
        "ai.cout.search_refused": "Der Anbieter lehnte die Suche ab: Die Websuche ist dort für dein Konto vielleicht abgeschaltet, oder dieses Modell hat sie nicht.",
        "ai.cout.no_web_gemini": "Websuche mit Gemini kommt später: Vorerst braucht der Kalender Claude (Anthropic) oder OpenAI.",
        "ai.cout.no_web_custom": "Diese Adresse hat keine Websuche: Der Kalender braucht Claude (Anthropic) oder OpenAI.",
        "ai.cout.run_limit": "Die Suche erreichte ihre Grenze (Zeit), bevor sie antwortete.",
        "ai.cout.not_saved": "Der Kalender ließ sich gerade nicht speichern (seine Datei ist belegt). Versuch es gleich noch einmal.",
        "v.calendar": "Kalender",
        "c.about": "Die angekündigten Ereignisse des Spiels für die nächsten 8 Wochen (Raid-Starts, Phasen, Patches, saisonale Ereignisse), wie deine KI sie mit der Websuche ihres Anbieters fand: mit Datum, wie sicher sie sind und der Seite, von der jedes stammt.",
        "c.search": "Ereignisse suchen",
        "c.none": "Noch keine Suche. Such unten nach Ereignissen: Deine KI schaut im Netz, was angekündigt ist.",
        "c.empty": "Die letzte Suche fand für die nächsten 8 Wochen kein angekündigtes Ereignis mit Quelle.",
        "c.searched": "Gesucht {0} ({1}) von {2}, einer KI. Text aus dem Netz: Prüf die Quelle, bevor du danach handelst.",
        "c.unchecked": "Der Anbieter nannte für diese Suche keine Adressen: Die Quellen ließen sich nicht damit abgleichen.",
        "c.notchecked": "(nicht mit der Suche abgeglichen)",
        "c.today": "heute",
        "c.in": "in {0} Tagen",
        "c.in.1": "morgen",
        "c.ago": "vor {0} Tagen",
        "c.ago.1": "gestern",
        "c.h.day": "Tag (UTC)",
        "c.h.off": "Wann",
        "c.h.title": "Ereignis",
        "c.h.kind": "Art",
        "c.h.certainty": "Wie sicher",
        "c.h.source": "Quelle",
        "c.k.raid": "Raid",
        "c.k.phase": "Phase",
        "c.k.patch": "Patch",
        "c.k.season": "saisonales Ereignis",
        "c.k.other": "anderes",
        "c.c.confirmed": "bestätigt",
        "c.c.announced": "angekündigt",
        "c.c.rumour": "nur Gerücht",
        "c.sent": "Schritt 1, Suchen: das Spiel, die Region, die Modi und Fraktionen deiner Auktionshäuser und die Sprache. Nichts über dein Gold, deine Items oder deinen Handel.",
        "c.cost": "Die Websuche kostet beim Anbieter extra: eine kleine Gebühr je Suche neben den Tokens. Der Begleiter verlangt höchstens {=searches_most} Suchen je Lauf; wie viele es waren, steht bei jedem Lauf.",
        "c.go": "Ereignisse suchen",
        "c.running": "Sucht seit {0} ({1}) …",
        "c.other": "Ein anderer KI-Lauf ist im Gang; die Suche kann starten, wenn er vorbei ist.",
        "c.p.none": "Die Ansicht Kalender braucht den Begleiter selbst: In diesem Fenster gibt es sie nicht.",
        "c.p.failed": "Der Kalender ließ sich gerade nicht lesen. Versuch es gleich noch einmal.",
        "c.p.noanswer": "Der Begleiter antwortet nicht.",
        "c.p.no_web_gemini": "Websuche mit Gemini kommt später: Vorerst braucht der Kalender Claude (Anthropic) oder OpenAI. Wähl einen davon in der KI-Ansicht.",
        "c.p.no_web_custom": "Deine eigene Adresse hat keine Websuche: Der Kalender braucht Claude (Anthropic) oder OpenAI. Wähl einen davon in der KI-Ansicht.",
        "c.p.busy": "Ein KI-Lauf ist schon im Gang. Warte, bis er vorbei ist.",
        "c.p.cap": "Die KI-Läufe dieses Monats sind aufgebraucht. Erhöh die Grenze in der KI-Ansicht, um mehr zu starten.",
        "c.p.no_key": "Gib zuerst in der KI-Ansicht einen Schlüssel ein und speichere ihn.",
        "c.p.no_address": "Gib zuerst in der KI-Ansicht die Adresse ein und speichere sie.",
        "c.p.no_model": "Wähl zuerst in der KI-Ansicht ein Modell.",
        "ai.iout.ok": "Empfehlung geschrieben. Sie steht jetzt auf der Seite des Items und nach einem /reload im Spiel.",
        "ai.iout.cut_off": "Die Antwort brach ab, bevor die Empfehlung gespeichert war. Versuch es noch einmal oder wähl ein größeres Modell.",
        "ai.iout.no_result": "Das Modell hörte auf, ohne eine Empfehlung zu speichern. Versuch es noch einmal oder wähl ein anderes Modell.",
        "ai.iout.run_limit": "Der Lauf erreichte seine Grenzen (Runden, Lesen oder Zeit), bevor eine Empfehlung gespeichert war.",
        "ai.rout.ok": "Recherche geschrieben. Sie steht jetzt auf der Seite des Items.",
        "ai.rout.cut_off": "Die Antwort brach ab, bevor die Recherche ganz war. Versuch es noch einmal oder wähl ein größeres Modell.",
        "ai.rout.run_limit": "Die Recherche erreichte ihre Grenze (Zeit), bevor sie antwortete.",
        "ai.rout.research_unreadable": "Die Antwort ließ sich nicht als Recherche lesen; nichts wurde gespeichert. Versuch es noch einmal oder wähl ein anderes Modell.",
        "ai.rout.research_bad": "Die Felder der Antwort waren nicht wie verlangt (zu lang, oder ein Nachfrage-Wort, das keins ist); nichts wurde gespeichert. Versuch es noch einmal.",
        "ai.rout.research_parts": "Die Teile der Antwort begannen nicht mit ihren Quellen, oder nannten eine Quelle, die es nicht gab; nichts wurde gespeichert. Versuch es noch einmal.",
        "ai.rout.research_price": "Die Antwort nannte einen Preis oder ein Prozent, was eine Recherche nicht darf; nichts wurde gespeichert. Versuch es noch einmal.",
        "ai.rout.research_name": "Die Antwort nannte einen deiner Charaktere; nichts wurde gespeichert. Versuch es noch einmal.",
        "ai.rout.not_saved": "Die Recherche ließ sich gerade nicht speichern (ihre Datei ist belegt). Versuch es gleich noch einmal.",
        "ai.rout.search_busy": "Jede Suche wurde abgelehnt: gerade zu viele Anfragen beim Anbieter. Nichts wurde gespeichert. Versuch es später noch einmal.",
        "ai.rout.search_unavailable": "Jede Suche schlug fehl: Die Websuche ist beim Anbieter gerade nicht verfügbar. Nichts wurde gespeichert. Versuch es später noch einmal.",
        "ai.rout.search_failed": "Jede Suche schlug beim Anbieter fehl; nichts wurde gespeichert. Versuch es später noch einmal.",
        "ai.rout.search_refused": "Der Anbieter lehnte die Suche ab: Die Websuche ist dort für dein Konto vielleicht ausgeschaltet, oder dieses Modell hat sie nicht.",
        "ai.sent.research": "Was bei einer Recherche zu einem Item zum Anbieter geht: sein Name und seine ID, das Spiel und die Werte, die das Spiel von ihm zeigt; nichts von dir.",
        "ai.running.research": "Gerade läuft eine Recherche zu einem Item ({0}).",
        "rs.head": "KI-Recherche",
        "rs.none": "Noch keine Recherche zu diesem Item. Die KI kann nachsehen, was das Stück ist und wer nach so einem Stück sucht.",
        "rs.go": "Recherchieren",
        "rs.again": "Neu recherchieren",
        "rs.running": "Recherchiert seit {0} ({1}) …",
        "rs.run": "Recherche: {0}",
        "rs.when": "Recherchiert am {0} ({1}) von {2} (KI).",
        "rs.noweb": "Ohne Websuche.",
        "rs.nofacts": "Ohne Spieldaten.",
        "rs.reload": "Die Werte des Items aus dem Spiel sind noch nicht da: Nach einem /reload im Spiel hat eine neue Recherche sie.",
        "rs.demand": "Nachfrage laut KI: {0}",
        "rs.endings.fit": "Endungen, die passen: {0}",
        "rs.endings.poor": "Endungen, die schlecht passen: {0}",
        "rs.d.sought": "gesucht",
        "rs.d.few": "für wenige",
        "rs.d.low": "kaum gefragt",
        "rs.d.unknown": "unbekannt",
        "rs.for": "für {0}",
        "rs.turnover": "Zum Vergleich die Zahl des Begleiters: {0} Stück verlassen am Tag die Listen.",
        "rs.sources": "Quellen:",
        "rs.remove": "Entfernen",
        "rs.confirm": "Die Recherche zu diesem Item entfernen?",
        "rs.sent": "Was zum Anbieter geht: Name und ID des Items, das Spiel und die Werte, die das Spiel von ihm zeigt; nichts von dir. Jede Recherche zählt als ein Lauf im Monat; mit Websuche kommt eine Suchgebühr des Anbieters dazu.",
        "i.back": "← Zurück zur Suche",
        "i.back.mine": "← Zurück zu meinem Bestand",
        "i.retry": "Erneut versuchen",
        "i.p.none": "Die Ansicht Items braucht den Begleiter selbst: In diesem Fenster gibt es sie nicht.",
        "i.p.nostore": "Es gibt noch keinen Speicher: Der Begleiter hat das Auktionshaus bisher nicht gelesen.",
        "i.p.nosetup": "Der Begleiter ist noch nicht eingerichtet: die Ersteinrichtung abschließen oder, falls vorhanden, config.json prüfen.",
        "i.p.busy": "Der Speicher ist gerade belegt. Gleich wird erneut gefragt.",
        "i.p.nohouse": "Dieses Auktionshaus ist nicht eingeschaltet.",
        "i.p.nomarket": "Dieser Realm steht nicht in der Liste.",
        "i.p.retail": "Für Retail folgt das später.",
        "i.p.failed": "Das ließ sich gerade nicht lesen. Versuch es gleich noch einmal.",
        "i.p.noanswer": "Der Begleiter antwortet nicht.",
        "i.gold": "Gold, alle Charaktere",
        "i.gold.sub": "{0} Charaktere, jeder Stand seines letzten Ausloggens",
        "i.gold.sub.1": "Ein Charakter, Stand seines letzten Ausloggens",
        "i.asof": "Stand {0}",
        "i.char": "Charakter {0}",
        "i.classlevel": "{0}, Stufe {1}",
        "i.level": "Stufe {0}",
        "i.h.char": "Charakter",
        "i.h.gold": "Gold",
        "i.h.written": "Stand",
        "i.h.bank": "Bank gelesen",
        "i.h.lines": "Items geschrieben",
        "i.bank.never": "nie",
        "i.left": "{0}: {1} weitere Items ausgelassen (das Addon schreibt je Charakter nur so viele, die wertvollsten zuerst).",
        "i.held.list": "Im Besitz",
        "i.mine.none": "Deine Charaktere haben nichts, was das Auktionshaus kennt.",
        "i.watched": "Beobachtet, nirgends im Besitz",
        "i.h.item": "Item",
        "i.h.id": "ID",
        "i.h.house": "Haus",
        "i.h.bags": "Taschen",
        "i.h.bankunits": "Bank",
        "i.h.auctions": "Auktionen",
        "i.h.worth": "Wert jetzt",
        "i.h.verdict": "NyoTrades sagt",
        "i.v.sell": "Verkaufen",
        "i.v.fair": "Neutral",
        "i.v.hold": "Halten",
        "i.v.buy": "Nachkaufen",
        "i.v.lone": "Einzelpreis",
        "i.v.jump": "Preissprung",
        "i.v.long.sell": "Verkaufen: Der Preis liegt deutlich über dem üblichen.",
        "i.v.long.fair": "Neutral: Der Preis liegt etwa beim üblichen.",
        "i.v.long.hold": "Halten: Der Preis liegt unter dem üblichen und strebt dorthin zurück.",
        "i.v.long.buy": "Nachkaufen: Der Preis liegt unter dem üblichen, und es verkauft sich.",
        "i.v.long.lone": "Kein Rat: Der Preis ist nur verlangt, von einem einzelnen Verkäufer oder in einer Höhe, zu der sich nichts verkaufen sieht.",
        "i.v.long.jump": "Preissprung: Der Preis liegt gerade beim Mehrfachen seines Niveaus. Verkauf hinein.",
        "i.where": "Item {0} im Haus {1}",
        "i.now": "Preis jetzt",
        "i.notlisted": "Nicht gelistet",
        "i.now.sub": "Üblich {0} · {1}",
        "i.usual.only": "Üblich {0}",
        "i.nousual": "Noch kein üblicher Preis: Dafür braucht es eine Woche an Tagen.",
        "i.held": "Du hast",
        "i.held.sub": "Stück, auf {0} Charakteren",
        "i.held.sub.1": "Stück, auf einem Charakter",
        "i.held.none": "keine in diesem Haus",
        "i.verdict": "NyoTrades sagt",
        "i.verdict.sub": "Stand {0}, von {1}",
        "i.verdict.short": "kein Urteil",
        "i.verdict.head": "Urteil von NyoTrades",
        "i.verdict.none": "Das Addon hatte beim letzten Ausloggen kein Urteil dazu, etwa weil es noch keinen üblichen Preis gibt.",
        "i.verdict.watch": "Kein Charakter hat oder beobachtet es, also hat das Addon kein Urteil dazu. Beobachte es im Spiel (Rechtsklick auf eine Zeile, oder /nyo add), dann kommt sein Urteil mit dem nächsten Ausloggen oder /reload.",
        "i.f.price": "Beurteilter Preis",
        "i.f.usual": "Üblicher Preis",
        "i.f.off": "Gegen üblich",
        "i.f.sold": "Verkauft am Tag",
        "i.f.sold.f": "{0} (Forever AH)",
        "i.f.sold.t": "{0} (TradeSkillMaster)",
        "i.f.sold.n": "{0}",
        "i.f.sellat": "Preis zum Verkaufen",
        "i.f.paid": "Von dir bezahlt (Schnitt)",
        "i.f.trend": "Richtung",
        "i.trend.up": "steigend",
        "i.trend.flat": "seitwärts",
        "i.trend.down": "fallend",
        "i.held.head": "Was du hast",
        "i.held.nothing": "Kein Charakter hat es in diesem Haus.",
        "i.held.elsewhere": "Auch in anderen Häusern vorhanden ({0} weitere): Haus oben wählen.",
        "i.h.posted": "Eigene Auktion ab",
        "i.gold.line": "Dein Gold: {0}, die älteste Lesung {1}.",
        "i.history": "Preisverlauf",
        "i.history.none": "Noch keine Tage davon.",
        "i.range.hours": "24 Std.",
        "i.range.blocks": "7 Tage",
        "i.range.days": "30 Tage",
        "i.range.all": "Alles",
        "i.range.all.tip": "{0} Tage",
        "i.block": "{0} {1}–{2} Uhr",
        "i.band": "Tief bis Hoch: {0} – {1}",
        "i.lists": "Listen: {0}",
        "i.fine.line.hours": "Linie: mittlerer Marktpreis der Listen der Stunde; Band: ihr niedrigster bis höchster Marktpreis.",
        "i.fine.line.blocks": "Linie: mittlerer Marktpreis der Listen der {=block_hours} Stunden; Band: ihr niedrigster bis höchster Marktpreis.",
        "i.fine.few.hours": "Noch zu wenige Daten: Listen aus {0} der letzten {=fine_hours} Stunden; der Verlauf braucht mindestens 2.",
        "i.fine.few.blocks": "Noch zu wenige Daten: Listen aus {0} der letzten {=fine_blocks} Blöcke zu {=block_hours} Stunden; der Verlauf braucht mindestens 2.",
        "i.fine.filling": "Die Blöcke der letzten Tage werden noch aus den gespeicherten Listen gebaut, mit jedem Blick ein Teil.",
        "i.market": "Markt",
        "i.lowest": "Niedrigster",
        "i.usual": "üblich",
        "i.units": "Stück gelistet",
        "i.listed": "Jetzt gelistet",
        "i.nodata": "Der Speicher hat nichts von diesem Item im Haus {0}.",
        "i.f.market": "Markt",
        "i.f.lowest": "Niedrigster",
        "i.f.units": "Stück gelistet",
        "i.f.listings": "Auktionen",
        "i.f.read": "Gelesen",
        "i.f.posted": "Neu gelistet am Tag (letzte Woche)",
        "i.f.gone": "Weg am Tag: verkauft, abgebrochen oder abgelaufen (letzte Woche)",
        "i.variants": "Mit Zufallsendungen",
        "i.h.variant": "Art",
        "i.deal": "Gerade ein Schnäppchen",
        "i.deal.text": "{0} Stück für {1} liegen unter dem, was der Rest verlangt ({2} je Stück): {3}, wenn dort nach Gebühr wieder verkauft.",
        "i.week": "Wochenmuster",
        "i.week.none": "Noch kein Wochentag sticht heraus ({0} Wochen Verlauf, {1} nötig).",
        "i.week.cheap": "Am günstigsten {0}: {1} gegen sein Niveau.",
        "i.week.dear": "Am teuersten {0}: {1} gegen sein Niveau.",
        "i.lives": "Einzelne Auktionen",
        "i.lives.note": "Vermutungen aus einzelnen Auktionen, die kommen und gehen: Kein Verkäufer ist bekannt. Das Vertrauen wächst mit wiederholten, übereinstimmenden Fällen.",
        "i.h.seen": "Gesehen",
        "i.h.bought": "Wohl gekauft",
        "i.h.mid": "Wahrscheinlicher Preis",
        "i.h.trust": "Vertrauen",
        "i.h.ranout": "Abgelaufen",
        "i.h.flips": "Flips anderer",
        "i.flip": "{0}: gekauft zu {1}, eingestellt zu {2}",
        "i.fah": "Forever AH",
        "i.f.fah14": "Markt (zwei Wochen)",
        "i.f.fah60": "Historisch (zwei Monate)",
        "i.f.fahleft": "Verlässt die Listen am Tag",
        "i.f.vendor": "Händlerpreis",
        "i.fah.note": "Das Verlassen der Listen zählt auch abgebrochene Auktionen: Der Wert liegt zu hoch.",
        "i.tsm": "TradeSkillMaster",
        "i.f.tsm.market": "Marktwert (dieses Haus)",
        "i.f.tsm.min": "Niedrigster Sofortkauf (dieses Haus)",
        "i.f.tsm.hist": "Historisch (dieses Haus)",
        "i.f.tsm.rmarket": "Marktwert (Region)",
        "i.f.tsm.paid": "Im Schnitt bezahlt (Region)",
        "i.f.tsm.sold": "Verkauft am Tag (Region)",
        "i.trading": "Dein Handel",
        "i.trading.none": "Kein Kauf, Verkauf oder Rücklauf davon in den letzten {0} Tagen.",
        "i.trading.sums": "Letzte {0} Tage: {1} gekauft für {2}, {3} verkauft für {4} nach Gebühr, {5} unverkauft zurück.",
        "i.h.when": "Wann",
        "i.h.kind": "Was",
        "i.h.units": "Stück",
        "i.h.copper": "Gold",
        "i.k.b": "Gekauft",
        "i.k.s": "Verkauft",
        "i.k.x": "Zurückgekommen",
        "i.k.p": "Schnäppchen gekauft",
        "v.flips": "Flips",
        "f.running.n": "Gerade laufen {0} Sprünge.",
        "f.running.n.1": "Gerade läuft ein Sprung.",
        "f.running.none": "Gerade läuft kein Sprung.",
        "f.since": "Das Protokoll reicht bis {0} zurück.",
        "f.since.full": "Für {=flip_window} Tage ist es ab {0} vollständig.",
        "f.wait": "Erst wenn das Protokoll aufgebaut ist.",
        "f.since.title": "Ab {0} für {=flip_days} Tage vollständig.",
        "f.since.none": "Das Protokoll beginnt mit dem nächsten Blick des Begleiters.",
        "f.build": "Das Protokoll wird noch aufgebaut: {0} von {1} Listen gelesen.",
        "f.limits": "Das Protokoll kennt nur, was der Begleiter gesehen hat, während er lief. Ein Kandidat muss nicht wieder springen.",
        "f.h.running": "Läuft gerade",
        "f.h.cands": "Kandidaten zum Einlagern",
        "f.h.log": "Protokoll",
        "f.c.factor": "Faktor",
        "f.c.since": "Seit",
        "f.c.base": "Grundpreis",
        "f.c.base.title": "Üblicher Preis der letzten Tage ohne Sprungtage.",
        "f.c.price": "Preis jetzt",
        "f.c.held": "Bestand",
        "f.c.j30": "Sprünge {=flip_window} T",
        "f.c.j90": "Sprünge {=flip_days} T",
        "f.c.tfactor": "Üblicher Faktor",
        "f.c.thours": "Übliche Dauer",
        "f.c.last": "Letzter Sprung",
        "f.c.dev": "Preis zum Grundpreis",
        "f.c.potential": "Potenzial",
        "f.c.potential.title": "Flip-Potenzial 0–100: die Zahl, die das Spiel unter Flip-Daten zeigt.",
        "f.c.buy": "Einkauf",
        "f.c.buy.title": "{=flip_share} % des Goldes deiner Charaktere an diesem Auktionshaus, höchstens der Verkauf von {=flip_buy_days} Tagen, abzüglich Bestand.",
        "f.c.start": "Beginn",
        "f.c.end": "Ende",
        "f.c.hours": "Dauer",
        "f.c.peak": "Spitze",
        "f.c.before": "Angebot vorher",
        "f.c.low": "Angebot am Tiefsten",
        "f.c.looks": "Listen",
        "f.c.looks.title": "Listen, in denen der Preis über der Schwelle stand. Ein Sprung aus nur einer Liste zählt nirgends.",
        "f.end.running": "läuft",
        "f.note.slow": "verkauft sich langsam",
        "f.note.unknown": "Verkauf pro Tag unbekannt",
        "f.tag.coarse": "grob",
        "f.tag.coarse.title": "Aus Tageswerten: Beginn und Ende auf den Tag genau.",
        "f.tag.level": "neues Niveau",
        "f.tag.level.title": "Hielt länger als {=jump_cap} Tage: ein neues Preisniveau, zählt nicht als Sprung.",
        "f.cands.none": "Noch zu wenige Daten: Ein Kandidat braucht {=flip_least} Sprünge in {=flip_days} Tagen.",
        "f.pot.few": "Potenzial –: Noch zu wenige Daten (kein Verkauf pro Tag bekannt oder unter {=least_known} Tagen mit Preis).",
        "f.buy.nogold": "Einkauf –: Für dieses Auktionshaus ist noch kein Gold eines Charakters bekannt.",
        "f.log.none": "Noch kein Sprung gesehen.",
        "f.x": "{0}×",
        "f.dur.min": "{0} Min.",
        "f.dur.h": "{0} Std.",
        "f.dur.d": "{0} Tage",
        "f.dur.d.1": "{0} Tag",
        "j.head": "Sprünge",
        "j.none": "Noch kein Sprung gesehen.",
        "j.few": "Noch zu wenige Daten: Wochentage und Uhrzeit ab {=jump_pattern} Sprüngen.",
        "j.days": "Meist {0}.",
        "j.days.none": "Kein Wochentag hebt sich ab.",
        "j.hours": "Meist zwischen {0} und {1} Uhr.",
        "j.hours.none": "Keine Tageszeit hebt sich ab.",
        "j.and": " und ",
        # (die Spiele, getrennt; Retails Ansichten und Einstellungen)
        "game.forever": "Forever",
        "game.retail": "Retail",
        "v.settings": "Einstellungen",
        "retail.later": "Für Retail folgt das später.",
        "retail.ai": "Die KI für Retail folgt später.",
        "retail.none": "Noch kein Realm gewählt. In den Einstellungen unter \u201eAuktionshäuser\u201c einen Realm hinzufügen.",
        "retail.tosettings": "Zu den Einstellungen",
        "realm.number": "Realm {0}",
        "s.houses": "Auktionshäuser",
        "s.mode": "Realmtyp",
        "s.hardcore": "ab Februar 2027",
        "s.region": "Region",
        "s.search": "Realm suchen",
        "s.find": "Suchen",
        "s.searching": "Suche läuft\u2026",
        "s.nohits": "Kein Realm gefunden.",
        "s.add": "Hinzufügen",
        "s.remove": "Entfernen",
        "s.chosen": "Gewählte Realms",
        "s.none": "Noch kein Realm gewählt.",
        "s.none.here": "Die Einstellungen sind hier nicht zu haben.",
        "s.shared": "Gemeinsames Auktionshaus mit: {0}",
        "s.remove.note": "Entfernen nimmt einen Realm aus der Liste. Seine Datenbank bleibt auf der Festplatte.",
        "s.off.note": "Abgeschaltete Auktionshäuser werden nicht mehr abgerufen. Ihre Daten bleiben erhalten und veralten. Änderungen gelten ab dem nächsten Abruf.",
        "s.limit": "Höchstens drei Realms können gleichzeitig eingeschaltet sein.",
        "s.unreadable": "Die Datei {0} ist nicht lesbar. Die Auswahl wird deshalb nicht geändert.",
        "s.aside": "Datei beiseitelegen und neu beginnen",
        "s.listed": "Höchstens zwölf Realms können in der Liste stehen.",
        "s.regionlocked": "Die Region lässt sich nur ändern, solange die Liste leer ist. Erst die Realms entfernen.",
        "s.file": "Das steht in der Datei {0}. Die Seite ändert sie nicht: bitte die Datei selbst bearbeiten.",
        "v.setup": "Ersteinrichtung",
        "pill.setup": "Einrichtung nicht fertig",
        "kind.setup": "Einrichtung",
        "log.setup": "Die Ersteinrichtung ist noch nicht fertig. Die Ansicht Ersteinrichtung zeigt, was fehlt.",
        "fs.about": "Drei Schritte sind nötig, bevor der Begleiter Preise abrufen kann.",
        "fs.access": "Blizzard-Zugang",
        "fs.region": "Region",
        "fs.houses": "Auktionshäuser",
        "fs.region.note": "Die Region, in der die Charaktere spielen.",
        "fs.region.save": "Region bestätigen",
        "fs.region.set": "Bestätigte Region: {0}",
        "fs.region.file": "Die Region steht in der Datei config.json.",
        "fs.houses.note": "Mindestens ein Auktionshaus ankreuzen oder einen Retail-Realm suchen und hinzufügen.",
        "fs.done": "Die Ersteinrichtung ist fertig. Nach dem ersten Abruf im Spiel /reload eingeben.",
        "fs.look": "Jetzt abrufen",
        "ac.head": "Zugang",
        "ac.portal": "Mit dem Battle.net-Konto auf Blizzards Entwicklerportal anmelden:",
        "ac.create": "Dort \u201eAPI Access\u201c öffnen, dann \u201eCreate Client\u201c. Der Name ist beliebig.",
        "ac.redirect": "Falls das Formular nach einer Redirect-URL fragt:",
        "ac.copy": "Danach Client-ID und Client-Secret in die beiden Felder kopieren.",
        "ac.own": "Jeder Spieler braucht einen eigenen Zugang. Er kostet nichts und darf nicht weitergegeben werden.",
        "ac.id": "Client-ID",
        "ac.secret": "Client-Secret",
        "ac.save": "Prüfen und speichern",
        "ac.forget": "Zugang entfernen",
        "ac.checking": "Blizzard wird gefragt\u2026",
        "ac.where": "Der Zugang bleibt auf diesem Rechner (fetcher\\data\\blizzard_key.json), nur für dieses Benutzerkonto. Er geht nur an Blizzard.",
        "ac.state.none": "Kein Zugang gespeichert.",
        "ac.state.set": "Ein Zugang ist gespeichert.",
        "ac.state.unchecked": "Ein Zugang ist gespeichert, aber noch nicht geprüft: Blizzard war nicht erreichbar. Der nächste Abruf prüft ihn.",
        "ac.state.unreadable": "Der gespeicherte Zugang lässt sich auf diesem Rechner oder von diesem Windows-Benutzer nicht lesen. Bitte neu eingeben.",
        "ac.state.file": "Der Zugang kommt aus der Datei credentials.json.",
        "ac.state.refused": "Blizzard hat den gespeicherten Zugang abgelehnt. Bitte ID und Secret neu eingeben.",
        "ac.refused": "Blizzard hat den Zugang abgelehnt, er wurde nicht gespeichert. Bitte die ID prüfen und das Secret neu eingeben.",
        "ac.unreachable": "Blizzard war nicht erreichbar, der neue Zugang wurde nicht gespeichert. Der bisherige Zugang bleibt. Bitte später noch einmal versuchen.",
        "ac.bad": "ID oder Secret fehlt oder enthält ein Zeichen, das nicht stimmen kann. Bitte beide neu kopieren.",
        "ac.unsaved": "Der Zugang konnte nicht gespeichert oder entfernt werden: Die Datei ist gesperrt oder schreibgeschützt. Gleich noch einmal versuchen.",
        "ac.first": "Blizzard lässt sich nur mit einem Zugang fragen. Bitte zuerst den Blizzard-Zugang eingeben.",
        "ac.confirm": "Den gespeicherten Blizzard-Zugang entfernen? Ohne ihn werden keine Preise abgerufen.",
        "side.Alliance": "Allianz",
        "side.Horde": "Horde",
        "side.Blackwater": "Blackwater",
        "retail.names": "Item-Namen kommen aus dem Spiel: mit dem Addon auf Retail einloggen, kurz warten, dann /reload. "
                        "So bekommen die Items einen Namen, die die Charaktere in Taschen, Bank oder Auktionen haben; die übrigen stehen mit ihrer ID.",
        "names.retail": "Namen bekannt für {0} der {1} Items auf dieser Seite: die Namen, die das Spiel gespeichert hat; die übrigen mit ihrer ID.",
        # (die Updates: das Banner oben, der Block "Version" der Einstellungen; u.p.: die Codes von update.Trouble)
        "u.head": "Version",
        "u.offer": "Version {0} ist verfügbar.",
        "u.install": "Update installieren",
        "u.what": "Ersetzt die Programmdateien in den Spielordnern, behält die vorige Version und startet den Begleiter neu.",
        "u.what.hand": "Ersetzt die Programmdateien in den Spielordnern, behält die vorige Version und beendet den Begleiter; er muss danach neu gestartet werden.",
        "u.asked": "Das Update beginnt gleich.",
        "u.asked.look": "Beginnt, sobald die Auktionsdaten geholt sind.",
        "u.downloading": "Das Update wird heruntergeladen.",
        "u.installing": "Das Update wird installiert. Bitte den Begleiter nicht schließen.",
        "u.installing.back": "Die vorige Version wird zurückgeholt. Bitte den Begleiter nicht schließen.",
        "u.restarting": "Der Begleiter startet neu. Diese Seite lädt danach von selbst neu.",
        "u.ended": "Installiert. Bitte den Begleiter neu starten.",
        "u.missing": "Der Begleiter ist nicht zurückgekommen. Bitte den Begleiter neu starten.",
        "u.done": "Version {0} ist installiert. Im Spiel lädt /reload das neue Addon.",
        "u.done.back": "Version {0} ist zurück. Im Spiel lädt /reload das Addon.",
        "u.left": "NyoTrades Berufe wurde in {0} nicht gefunden und ausgelassen.",
        "u.failed": "Das Update wurde nicht installiert.",
        "u.failed.back": "Die vorige Version wurde nicht zurückgeholt.",
        "u.before": "Alles ist wie vorher.",
        "u.installed": "Installierte Version: {0}",
        "u.unknown": "unbekannt",
        "u.checking": "Suche nach einer neuen Version läuft\u2026",
        "u.never": "Noch nicht geprüft.",
        "u.newest": "Letzte Prüfung {0}: keine neuere Version.",
        "u.found": "Letzte Prüfung {0}: Version {1} ist verfügbar.",
        "u.nocheck": "Letzte Prüfung {0}: kein Ergebnis. {1}",
        "u.check": "Jetzt prüfen",
        "u.back": "Version {0} zurückholen",
        "u.back.confirm": "Version {0} zurückholen? Die Programmdateien in den Spielordnern werden ersetzt. Preise, Einstellungen und Verlauf bleiben.",
        "u.p.look": "Nicht möglich, solange Auktionsdaten geholt werden.",
        "u.p.ai": "Nicht möglich, solange die KI läuft.",
        "u.p.fetch": "Gerade werden an anderer Stelle Auktionsdaten geholt. Bitte später noch einmal versuchen.",
        "u.p.under_way": "Es läuft schon ein Update.",
        "u.p.off": "Die Suche nach Updates ist abgeschaltet.",
        "u.p.gone": "Das Update wird nicht mehr angeboten.",
        "u.p.changed": "Inzwischen ist eine neuere Version erschienen. Bitte ansehen und noch einmal installieren.",
        "u.p.noanswer": "GitHub hat nicht geantwortet.",
        "u.p.time": "Es hat zu lange gedauert.",
        "u.p.status": "GitHub antwortete mit einem Fehler.",
        "u.p.none_yet": "Es gibt noch keine Veröffentlichung.",
        "u.p.redirect": "Die Antwort führte zu einer anderen Website und wurde abgelehnt.",
        "u.p.too_large": "Der Download ist größer als erlaubt.",
        "u.p.bad_answer": "Die Versionsangaben der Veröffentlichung sind nicht lesbar.",
        "u.p.damaged": "Der Download ist unvollständig oder beschädigt.",
        "u.p.package": "Das Paket ist nicht, wie es sein soll, und wurde abgelehnt. Das Fenster des Begleiters nennt den Grund.",
        "u.p.place": "Der Begleiter liegt nicht im Ordner eines installierten Addons.",
        "u.p.other_companion": "Im Ordner des anderen Spiels läuft ein zweiter Begleiter. Bitte zuerst beenden.",
        "u.p.files": "Eine Datei ließ sich nicht schreiben, vielleicht weil ein anderes Programm sie festhält.",
        "u.p.stuck": "Einige Dateien ließen sich nicht zurücklegen. Bitte das Spiel schließen und den Begleiter neu starten: Er legt sie dann zurück.",
        "u.p.no_backup": "Die vorige Version ist nicht lesbar.",
        "u.p.other_version": "Inzwischen ist eine andere Version installiert. Die Sicherung passt nicht dazu.",
        "u.p.linked": "Ein verknüpfter Ordner wird nicht aktualisiert.",
        "u.p.unexpected": "Ein unerwarteter Fehler ist aufgetreten. Das Fenster des Begleiters nennt ihn.",
    },
}
# The program's bounds the page's words and script name, from the constants that decide them: in WORDS
# as {=name}, filled in here; in the script as FIGURES.name. None is written into the page by hand.
FIGURES = {
    "level_days": outlook.LEVEL_DAYS, "week": outlook.WEEK, "index_least": outlook.INDEX_LEAST,
    "moved": round(outlook.MOVED * 100), "breadth": round(outlook.BREADTH * 100), "breadth_least": stats.BREADTH_LEAST,
    "pick_skip": outlook.PICK_SKIP, "pick_days": outlook.PICK_DAYS, "pick_least": outlook.PICK_LEAST,
    "pick_under": round(outlook.PICK_UNDER * 100), "rose": store.PICK_ROSE - 100, "pick_after": store.PICK_AFTER,
    "picks_judged": stats.PICKS_JUDGED, "trade_shown": stats.TRADE_SHOWN, "flow_hours": store.FLOW_LEAST // 3600,
    "slot_lists": outlook.SLOT_LISTS, "slot_least": outlook.SLOT_LEAST, "per_week": 24 // store.DAY_PARTS,
    "keep_hours": store.KEEP_LIST_HOURS, "fine_hours": store.FINE_HOURS, "fine_blocks": store.FINE_BLOCKS, "block_hours": store.BLOCK_HOURS,
    "plan_window": outlook.PLAN_WINDOW, "plan_weeks_most": (store.DAILY_READ_DAYS - outlook.PLAN_WINDOW + 1) // 7,
    "slots": outlook.SLOTS, "edge": round(outlook.PLAN_EDGE * 100), "margin": round(outlook.PLAN_MARGIN * 100), "cut": deals.CUT,
    "short_min": lives.TIME_LEFT[lives.SHORT][1] // 60, "firm": lives.FIRM, "maybe": lives.MAYBE,
    "lives_items": export.LIVES_ITEMS, "lives_seen": export.LIVES_SEEN, "min_bought": lives.MIN_BOUGHT,
    "min_bought_days": lives.MIN_BOUGHT_DAYS, "tsm_old": TSM_OLD_HOURS, "cap_most": ai.CAP_MOST,
    "stock_keep": learn.STOCK_KEEP_DAYS, "searches_most": ai.SEARCHES_MOST, "retry_seconds": ITEMS_RETRY_SECONDS, "retry_most": ITEMS_RETRY_MOST,
    "browse_field": BROWSE_FIELD,
    "flip_field": FLIP_FIELD, "flip_window": jumps.WINDOW, "flip_days": jumps.CANDIDATE_DAYS, "flip_least": jumps.CANDIDATE_LEAST,
    "flip_share": round(jumps.FLIP_GOLD_SHARE * 100), "flip_buy_days": jumps.BUY_DAYS, "jump_cap": jumps.JUMP_CAP,
    "jump_pattern": jumps.PATTERN_LEAST, "least_known": jumps.LEAST_KNOWN,
    "realms_most": markets.MOST_REALMS, "search_most": SEARCH_MOST,
}


def _safe_json(value):
    """JSON for a data block of the page: nothing in it read as markup"""
    return json.dumps(value, ensure_ascii=False).replace("&", "\\u0026").replace("<", "\\u003c").replace(">", "\\u003e")


# the words as the page carries them, the figures filled in
WORDS_FILLED = {
    language: {key: re.sub(r"\{=([a-z_]+)\}", lambda found: str(FIGURES[found[1]]), text) for key, text in words.items()}
    for language, words in WORDS.items()
}
WORDS_JSON = _safe_json(WORDS_FILLED)
FIGURES_JSON = _safe_json(FIGURES)


SOURCE = ' &middot; <a href="https://github.com/%s" target="_blank" rel="noopener noreferrer">GitHub</a>'


def source():
    """the footer's link to the program's repository on GitHub, the one its updates come from
    (update.REPOSITORY); nothing where the program names none"""
    named = update.REPOSITORY
    return SOURCE % named if update.REPOSITORY_NAME.fullmatch(named or "") else ""


def html(token, run, nonce):
    """the page as served: this run's token and mark, the nonce of its style and script, the footer's link
    to the repository, its words and the figures they name"""
    return (PAGE.replace("{{token}}", token).replace("{{run}}", run).replace("{{nonce}}", nonce)
            .replace("{{source}}", source()).replace("{{words}}", WORDS_JSON).replace("{{figures}}", FIGURES_JSON))


# the page: one file, its style and script within; what comes from the state is put in as text only
PAGE = """<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="token" content="{{token}}">
<meta name="run" content="{{run}}">
<title>NyoTrades Companion</title>
<style nonce="{{nonce}}">
:root { color-scheme: dark; --bg: #151618; --panel: #1e1f23; --fg: #e6e6e6; --dim: #a0a0a0; --line: #34363c;
  --ok: #7fd88f; --warn: #f0c060; --bad: #ff8f85; --busy: #8cc4ff; --one: #8cc4ff; --two: #f5a25d; }
* { box-sizing: border-box; }
body { margin: 0; background: var(--bg); color: var(--fg);
  font: 15px/1.5 system-ui, -apple-system, "Segoe UI", Roboto, sans-serif; }
/* (the bar at the top: opaque, over all that scrolls under it) */
header.top { position: sticky; top: 0; z-index: 10; display: flex; flex-wrap: wrap; align-items: center; gap: .5rem 1rem;
  padding: .6rem 1rem; background: var(--panel); border-bottom: 1px solid var(--line); }
.name { font-weight: 650; font-size: 1.05rem; }
.pill { border-radius: 999px; padding: .1rem .75rem; font-size: .9rem; font-weight: 600; border: 1px solid currentColor; }
.pill.ok { color: var(--ok); } .pill.warn { color: var(--warn); } .pill.bad { color: var(--bad); }
.pill.busy { color: var(--busy); } .pill.off { color: var(--dim); }
#next { font-variant-numeric: tabular-nums; color: var(--dim); }
.grow { flex: 1; }
nav { display: flex; flex-wrap: wrap; align-items: center; gap: .25rem; padding: .9rem 1rem 0; max-width: 68rem; margin: 0 auto;
  border-bottom: 1px solid var(--line); }
nav a { color: var(--dim); text-decoration: none; padding: .4rem .8rem; border-bottom: 2px solid transparent; }
nav a.on { color: var(--fg); border-bottom-color: var(--one); }
nav a:hover { color: var(--fg); }
#house-box { margin-left: auto; color: var(--dim); font-size: .9rem; }
main { max-width: 68rem; margin: 0 auto; padding: .5rem 1rem 2rem; }
h2 { font-size: .8rem; font-weight: 650; letter-spacing: .06em; text-transform: uppercase; color: var(--dim); margin: 1.8rem 0 .5rem; }
h3 { font-size: .95rem; font-weight: 600; margin: 0 0 .3rem; }
p { margin: .25rem 0; }
.dim { color: var(--dim); }
.small { font-size: .85rem; }
button, select { font: inherit; color: var(--fg); background: transparent; border: 1px solid var(--line);
  border-radius: 6px; padding: .25rem .8rem; cursor: pointer; }
select { background: var(--panel); }
input { font: inherit; color: var(--fg); background: var(--panel); border: 1px solid var(--line); border-radius: 6px; padding: .25rem .5rem; }
#ai-key, #ai-address, #ai-model-own, #a-id, #a-secret { width: 22rem; max-width: 100%; }
#ai-cap { width: 6rem; }
.ai-form p { margin: .5rem 0; }
.ai-warn { color: var(--warn); }
.label { margin-bottom: 0; color: var(--muted, inherit); font-weight: 600; }
.pre { white-space: pre-wrap; overflow-wrap: anywhere; }
button:hover:not(:disabled) { border-color: var(--dim); }
button:disabled { opacity: .45; cursor: default; }
.lang button { padding: .2rem .5rem; font-size: .85rem; }
.lang button.on { border-color: var(--one); color: var(--one); }
.box { background: var(--panel); border: 1px solid var(--line); border-radius: 8px; padding: .8rem 1rem; }
.tiles { display: grid; grid-template-columns: repeat(auto-fit, minmax(14rem, 1fr)); gap: .8rem; margin-top: 1rem; }
.tile .big { font-size: 1.35rem; font-weight: 600; font-variant-numeric: tabular-nums; }
.tile.warn { border-color: var(--warn); }
.tile.warn .big::before { content: "! "; color: var(--warn); }
.figs { display: grid; grid-template-columns: repeat(auto-fit, minmax(13rem, 1fr)); gap: .8rem; }
.figs .big { font-size: 1.2rem; font-weight: 600; font-variant-numeric: tabular-nums; }
.banner { border: 1px solid var(--warn); color: var(--warn); border-radius: 8px; padding: .5rem .8rem; margin-top: .8rem; }
#update p { margin: .3rem 0; }
.u-text { color: var(--fg); }
#note { min-height: 1.5em; }
#s-part h3 { margin: 1.6rem 0 .6rem; }
#s-part .box, #a-part .box { margin: .6rem 0 1rem; }
#s-part table { margin-bottom: 1rem; }
.s-list { margin: .4rem 0 1.2rem; }
.s-row { display: flex; align-items: center; gap: .8rem; padding: .45rem 0; border-bottom: 1px solid var(--line); }
.s-row .s-name { flex: 1; }
.s-row .s-sub { display: block; margin-top: .15rem; }
.s-note { margin: .4rem 0; }
.s-later { margin-left: .6rem; }
ul.rows { list-style: none; padding: 0; margin: 0; }
ul.rows li { display: grid; grid-template-columns: 7.5rem minmax(8rem, 15rem) 1fr; gap: .8rem; padding: .35rem 0;
  border-bottom: 1px solid var(--line); align-items: baseline; }
.tag { font-size: .8rem; font-weight: 650; border-radius: 4px; padding: .05rem .45rem; border: 1px solid currentColor; justify-self: start; }
.tag-pick, .tag-buy { color: var(--one); } .tag-up, .tag-sell { color: var(--two); } .tag-down { color: var(--busy); }
.tag-info { color: var(--dim); }
ul.plain { margin: .3rem 0; padding-left: 1.2rem; }
table { border-collapse: collapse; width: 100%; }
th, td { text-align: left; vertical-align: top; padding: .3rem .8rem .3rem 0; border-bottom: 1px solid var(--line); }
th { font-size: .85rem; font-weight: 600; color: var(--dim); }
td.num, th.num { text-align: right; font-variant-numeric: tabular-nums; white-space: nowrap; }
td.when, td.kind { white-space: nowrap; font-variant-numeric: tabular-nums; }
tr.failed td { color: var(--bad); }
tr.partly td.kind { color: var(--warn); }
.cols { display: grid; grid-template-columns: repeat(auto-fit, minmax(20rem, 1fr)); gap: 0 2rem; }
.chart { position: relative; }
.chart svg { width: 100%; height: auto; display: block; }
.chart text { fill: var(--dim); font-size: 13px; }
.chart .grid { stroke: var(--line); stroke-width: 1; }
.chart .base { stroke: var(--dim); stroke-width: 1; stroke-dasharray: 3 3; }
.chart .s0 { stroke: var(--one); fill: none; stroke-width: 2; }
.chart .s1 { stroke: var(--two); fill: none; stroke-width: 2; stroke-dasharray: 6 4; }
.chart .bridge { opacity: .45; }
.chart .p0 { fill: var(--one); } .chart .p1 { fill: var(--two); }
.chart .cursor { stroke: var(--fg); stroke-width: 1; opacity: .5; }
.chart .band { fill: var(--one); stroke: var(--one); stroke-width: 3; stroke-linejoin: round; opacity: .18; }
.stretch { display: flex; gap: .3rem; flex-wrap: wrap; margin: .2rem 0 .5rem; }
.stretch button { padding: .2rem .5rem; font-size: .85rem; }
.stretch button.on { border-color: var(--one); color: var(--one); }
.tip { position: absolute; top: 0; pointer-events: none; background: var(--bg); border: 1px solid var(--line); border-radius: 6px;
  padding: .3rem .5rem; font-size: .85rem; white-space: nowrap; }
.legend { display: flex; gap: 1.2rem; flex-wrap: wrap; font-size: .85rem; color: var(--dim); }
.legend .key0::before { content: "\\2014\\2014 "; color: var(--one); font-weight: 700; }
.legend .key1::before { content: "- - "; color: var(--two); font-weight: 700; }
table.heat { width: auto; }
table.heat td { text-align: center; min-width: 6.5rem; font-variant-numeric: tabular-nums; border: 1px solid var(--bg); }
.bars { display: grid; grid-template-columns: 7rem 1fr 5rem; gap: .2rem .6rem; align-items: center; max-width: 36rem; }
.bars .bar { height: .8rem; border-radius: 3px; }
.bars .bar.lo { background: var(--one); } .bars .bar.hi { background: var(--two); }
#ns { display: none; }
details { margin-top: .8rem; }
summary { cursor: pointer; color: var(--dim); }
#advice-text, #event-text { white-space: pre-wrap; overflow-wrap: anywhere; }
footer { max-width: 68rem; margin: 0 auto; padding: 0 1rem 2rem; font-size: .85rem; }
a { color: var(--one); }
.down .live { opacity: .5; }
button.link { border: none; padding: 0; color: var(--one); text-align: left; }
button.link:hover { text-decoration: underline; }
.subtabs { display: flex; gap: .25rem; margin: .4rem 0 .8rem; border-bottom: 1px solid var(--line); }
.subtabs a { color: var(--dim); text-decoration: none; padding: .3rem .8rem; border-bottom: 2px solid transparent; }
.subtabs a.on { color: var(--fg); border-bottom-color: var(--one); }
.browse { display: grid; grid-template-columns: 15rem 1fr; gap: 1rem; align-items: start; }
@media (max-width: 50rem) { .browse { grid-template-columns: 1fr; } }
.tree button { display: block; width: 100%; border: none; background: none; color: var(--fg); text-align: left; padding: .15rem .3rem; border-radius: 4px; }
.tree button:hover { background: var(--panel); }
.tree button.on { background: var(--line); }
.tree button .n { color: var(--dim); font-size: .85rem; }
.tree .l1 { padding-left: 1rem; } .tree .l2 { padding-left: 2rem; } .tree .l3 { padding-left: 3rem; }
.b-form { display: flex; flex-direction: column; gap: .4rem; }
.b-row { display: flex; flex-wrap: wrap; gap: .4rem 1rem; align-items: center; }
.pair { display: inline-flex; gap: .4rem; align-items: center; white-space: nowrap; }
#b-q { width: 14rem; max-width: 100%; }
.b-rarity { border: none; padding: 0; margin: 0; display: flex; flex-wrap: wrap; gap: .2rem .7rem; }
.b-rarity legend { float: left; margin-right: .5rem; padding: 0; }
.b-pages { display: flex; gap: 1rem; align-items: center; }
.tag { font-size: .75rem; border: 1px solid var(--ok); color: var(--ok); border-radius: 4px; padding: 0 .3rem; margin-left: .4rem; }
button.link.q0, .b-rarity .q0 { color: #9d9d9d; } button.link.q1, .b-rarity .q1 { color: #ffffff; }
button.link.q2, .b-rarity .q2 { color: #1eff00; } button.link.q3, .b-rarity .q3 { color: #0070dd; }
button.link.q4, .b-rarity .q4 { color: #a335ee; } button.link.q5, .b-rarity .q5 { color: #ff8000; }
button.link.q6 { color: #e6cc80; } button.link.q7 { color: #00ccff; }
th button { border: none; background: none; padding: 0; color: inherit; font: inherit; font-weight: 600; }
#i-title { font-size: 1.3rem; margin-top: .6rem; }
</style>
</head>
<body>
<header class="top">
<span class="name">NyoTrades</span>
<span class="lang" role="group"><button id="game-forever" type="button" data-t="game.forever"></button> <button id="game-retail" type="button" data-t="game.retail"></button></span>
<span id="pill" class="pill off" role="status"></span>
<span id="next"></span>
<span class="grow"></span>
<span id="db-size" class="dim small"></span>
<button id="look" type="button" data-t="b.look"></button>
<button id="pause" type="button"></button>
<span class="lang" role="group"><button id="lang-de" type="button">DE</button> <button id="lang-en" type="button">EN</button></span>
</header>
<nav id="tabs">
<a id="tab-setup" href="#setup" data-t="v.setup" hidden></a>
<a id="tab-overview" href="#overview" data-t="v.overview"></a>
<a id="tab-market" href="#market" data-t="v.market"></a>
<a id="tab-week" href="#week" data-t="v.week"></a>
<a id="tab-auctions" href="#auctions" data-t="v.auctions"></a>
<a id="tab-items" href="#items" data-t="v.items"></a>
<a id="tab-flips" href="#flips" data-t="v.flips"></a>
<a id="tab-calendar" href="#calendar" data-t="v.calendar"></a>
<a id="tab-learned" href="#learned" data-t="v.learned"></a>
<a id="tab-ai" href="#ai" data-t="v.ai"></a>
<a id="tab-settings" href="#settings" data-t="v.settings"></a>
<a id="tab-log" href="#log" data-t="v.log"></a>
<label id="house-box" hidden><span data-t="house"></span> <select id="house"></select></label>
</nav>
<main class="live">
<p id="down" class="banner" hidden></p>
<div id="update" class="banner" role="status" hidden>
<p id="u-title"></p>
<p id="u-notes" class="pre u-text"></p>
<p id="u-what" class="dim small"></p>
<p id="u-act"><button id="u-install" type="button" data-t="u.install"></button> <span id="u-why" class="dim small"></span></p>
</div>
<p id="stats-note" class="banner" hidden></p>
<p id="note" class="dim"></p>
<p id="retail-note" class="banner" hidden><span id="retail-text"></span> <a id="retail-link" href="#settings" data-t="retail.tosettings" hidden></a></p>

<section id="v-setup" hidden>
<p id="fs-about" class="dim" data-t="fs.about" hidden></p>
<div id="fs-done" class="box" role="status" hidden><p data-t="fs.done"></p><p><button id="fs-look" type="button" data-t="fs.look"></button></p></div>
<h2><span id="fs-mark-access"></span> <span data-t="fs.access"></span></h2>
<div id="fs-access"></div>
<h2><span id="fs-mark-region"></span> <span data-t="fs.region"></span></h2>
<p id="fs-region-state"></p>
<div id="fs-region-form" class="box ai-form">
<p class="dim small" data-t="fs.region.note"></p>
<p><label><span data-t="fs.region"></span> <select id="fs-region"><option value="eu">EU</option><option value="us">US</option><option value="kr">KR</option><option value="tw">TW</option></select></label>
<button id="fs-region-save" type="button" data-t="fs.region.save"></button></p>
<p id="fs-region-note" class="ai-warn s-note" role="status"></p>
</div>
<h2><span id="fs-mark-houses"></span> <span data-t="fs.houses"></span></h2>
<p class="dim small" data-t="fs.houses.note"></p>
<div id="fs-houses"></div>
</section>

<section id="v-overview">
<div class="tiles">
<div class="box tile" id="tile-auctions"><h3 data-t="o.auctions"></h3><p class="big" id="ta-big"></p><p class="dim small" id="ta-sub"></p></div>
<div class="box tile" id="tile-game"><h3 data-t="o.game"></h3><p class="big" id="tg-big"></p><p class="dim small" id="tg-sub"></p></div>
<div class="box tile" id="tile-tsm"><h3 data-t="o.tsm"></h3><p class="big" id="tt-big"></p><p class="dim small" id="tt-sub"></p></div>
<div class="box tile" id="tile-history"><h3 data-t="o.history"></h3><p class="big" id="th-big"></p><p class="dim small" id="th-sub"></p></div>
</div>
<h2 data-t="o.today"></h2>
<p class="dim small" id="today-head"></p>
<ul class="rows" id="today"></ul>
<h2 data-t="e.head"></h2>
<div class="box">
<h3 id="event-title"></h3>
<p id="event-day" class="dim small"></p>
<p id="event-when" class="dim small"></p>
<p id="event-text"></p>
<p><button id="clearevent" type="button" data-t="b.clear" hidden></button></p>
</div>
<h2 id="advice-head" data-t="a.head"></h2>
<div class="box">
<h3 id="advice-title"></h3>
<p id="advice-when" class="dim small"></p>
<p id="advice-text"></p>
<p><button id="clear" type="button" data-t="b.clear" hidden></button></p>
</div>
<h2 data-t="o.level"></h2>
<div id="o-level"></div>
<h2 data-t="o.looks"></h2>
<div id="o-looks"></div>
<p><a href="#log" data-t="o.tolog"></a></p>
<p class="dim small" id="o-names"></p>
</section>

<section id="v-market" hidden>
<p class="dim" id="m-head"></p>
<div id="m-body">
<div class="figs" id="m-figs"></div>
<h2 data-t="m.supply"></h2><div id="m-supply"></div>
<h2 data-t="m.level.series"></h2><div id="m-level"></div>
<h2 data-t="m.flows"></h2><div id="m-flows"></div><p class="dim small" data-t="m.flows.note"></p>
<div class="cols"><div><h2 data-t="m.up"></h2><div id="m-up"></div></div><div><h2 data-t="m.down"></h2><div id="m-down"></div></div></div>
<h2 data-t="m.picks"></h2><div id="m-picks"></div><p class="dim small" id="m-picks-note" data-t="m.picks.note"></p>
<h2 data-t="m.trade"></h2><div id="m-trade"></div>
<h2 data-t="m.times"></h2><p class="dim small" data-t="m.times.note"></p><div id="m-times"></div>
<details><summary data-t="m.busy"></summary><p class="dim small" data-t="m.busy.note"></p><div id="m-busy"></div></details>
</div>
<p class="dim small" id="m-names"></p>
</section>

<section id="v-week" hidden>
<p id="w-status"></p>
<p class="dim small" data-t="w.about"></p>
<div id="w-body">
<h2 data-t="w.plans"></h2><div id="w-plans"></div>
<h2 data-t="w.one"></h2><div id="w-one"></div>
<h2 data-t="w.market"></h2><p class="dim small" data-t="w.market.note"></p><div id="w-days"></div>
</div>
<p class="dim small" id="w-names"></p>
</section>

<section id="v-auctions" hidden>
<p id="l-head"></p>
<div id="l-body"></div>
<p class="dim small" data-t="l.about"></p>
<p class="dim small" data-t="l.sums"></p>
</section>

<section id="v-items" hidden>
<p id="i-note" class="banner" hidden></p>
<div id="i-list">
<p class="dim" data-t="i.about"></p>
<p class="subtabs"><a id="i-tab-search" href="#items" data-t="b.tab.search"></a><a id="i-tab-mine" href="#items/mine" data-t="b.tab.mine"></a></p>
<div id="b-part">
<p id="b-note" class="banner" hidden></p>
<div class="browse">
<div class="tree"><h3 class="dim small" data-t="b.tree"></h3><div id="b-tree"></div></div>
<div class="b-main">
<form id="b-form" class="b-form" autocomplete="off">
<div class="b-row">
<label><span data-t="b.f.q"></span> <input id="b-q" type="search" spellcheck="false" maxlength="60"></label>
<span class="pair"><label><span data-t="b.f.level"></span> <input id="b-lmin" inputmode="numeric" maxlength="3" size="3"></label>
<label><span data-t="b.f.to"></span> <input id="b-lmax" inputmode="numeric" maxlength="3" size="3"></label></span>
</div>
<div class="b-row">
<span class="pair"><label><span data-t="b.f.pmin"></span> <input id="b-pmin" inputmode="decimal" maxlength="12" size="7"></label>
<label><span data-t="b.f.to"></span> <input id="b-pmax" inputmode="decimal" maxlength="12" size="7"></label></span>
<label class="pair"><span data-t="b.f.gone"></span> <input id="b-gone" inputmode="decimal" maxlength="9" size="5"></label>
<label class="pair"><input id="b-now" type="checkbox" checked> <span data-t="b.f.now"></span></label>
<label class="pair"><input id="b-deal" type="checkbox"> <span data-t="b.f.deal"></span></label>
</div>
<div class="b-row">
<fieldset id="b-rarity" class="b-rarity"><legend data-t="b.f.rarity"></legend></fieldset>
<button id="b-reset" type="button" data-t="b.f.reset"></button>
</div>
</form>
<p id="b-status" class="dim" role="status"></p>
<div id="b-hints" class="dim small"></div>
<div id="b-table"></div>
<p id="b-pages" class="b-pages"></p>
</div>
</div>
</div>
<div id="m-part" hidden>
<div class="figs" id="i-gold"></div>
<h2 data-t="i.mine"></h2>
<p class="dim small" data-t="i.counted"></p>
<div id="i-chars"></div>
<div id="i-mine"></div>
</div>
</div>
<div id="i-detail" hidden>
<p><button id="i-back" type="button" data-t="i.back"></button></p>
<p class="name" id="i-title"></p>
<p class="dim small" id="i-where"></p>
<p id="i-loading" class="dim" data-t="i.loading" role="status"></p>
<div id="i-body"></div>
</div>
</section>

<section id="v-flips" hidden>
<p id="f-note" class="banner" hidden></p>
<div id="f-head"></div>
<p class="dim small" data-t="f.limits"></p>
<h2 data-t="f.h.running"></h2>
<div id="f-running"></div>
<h2 data-t="f.h.cands"></h2>
<div id="f-cands"></div>
<p id="f-cpages" class="b-pages"></p>
<h2 data-t="f.h.log"></h2>
<div id="f-log"></div>
<p id="f-lpages" class="b-pages"></p>
<p class="dim small" id="f-stand"></p>
</section>

<section id="v-calendar" hidden>
<p class="dim" data-t="c.about"></p>
<div id="c-body"></div>
<h2 data-t="c.search"></h2>
<div id="c-ai" class="box ai-form"></div>
<div class="box ai-form">
<p><label><span data-t="c.schedule"></span> <select id="c-schedule"></select></label> <button id="c-schedule-save" type="button" data-t="b.save"></button></p>
<p class="dim small" data-t="c.schedule.note"></p>
<p id="c-next" class="dim small"></p>
</div>
</section>

<section id="v-learned" hidden>
<h2 data-t="r.head"></h2>
<div id="rules"></div>
<h2 data-t="r.came"></h2>
<p id="came" class="dim"></p>
<div id="learned"></div>
<h2 data-t="r.tips"></h2>
<div id="tips"></div>
<details><summary data-t="r.how"></summary><p class="dim small" id="tip-note"></p></details>
</section>

<section id="v-ai" hidden>
<p class="dim" data-t="ai.about"></p>
<p id="ai-off" class="banner" data-t="ai.off" hidden></p>
<p id="ai-note" class="ai-warn" role="status"></p>
<p id="ai-reset" class="ai-warn" data-t="ai.reset" hidden></p>
<div id="ai-body">
<h2 data-t="ai.conn"></h2>
<div class="box ai-form">
<p><label><span data-t="ai.provider"></span> <select id="ai-provider"></select></label></p>
<div id="ai-address-row">
<p><label><span data-t="ai.address"></span> <input id="ai-address" type="text" autocomplete="off" spellcheck="false"></label>
<button id="ai-address-save" type="button" data-t="b.save"></button></p>
<p id="ai-address-note" class="dim small"></p>
</div>
<p><label><span data-t="ai.key"></span> <input id="ai-key" type="password" autocomplete="off" spellcheck="false"></label>
<button id="ai-key-save" type="button" data-t="ai.key.save"></button> <button id="ai-key-forget" type="button" data-t="ai.key.forget"></button></p>
<p id="ai-key-state"></p>
<p id="ai-key-where" class="dim small"></p>
<p><label><span data-t="ai.model"></span> <select id="ai-model"></select></label> <button id="ai-models" type="button" data-t="ai.models.load"></button></p>
<p><label><span class="dim small" data-t="ai.model.own"></span> <input id="ai-model-own" type="text" autocomplete="off" spellcheck="false"></label>
<button id="ai-model-save" type="button" data-t="b.save"></button></p>
<p id="ai-model-state" class="dim small"></p>
<p class="dim small" data-t="ai.cost"></p>
<p><label><span data-t="ai.language"></span> <select id="ai-language"></select></label></p>
<p><button id="ai-test" type="button" data-t="ai.test"></button> <span id="ai-test-state"></span></p>
</div>
<h2 data-t="ai.forecast"></h2>
<div class="box ai-form">
<p class="dim small" data-t="ai.forecast.about"></p>
<p class="dim small" data-t="ai.sent"></p>
<p class="dim small" data-t="ai.sent.research"></p>
<p class="dim small" data-t="ai.replaces"></p>
<p><button id="ai-run" type="button" data-t="ai.run"></button> <button id="ai-stop" type="button" data-t="ai.stop"></button> <span id="ai-running"></span></p>
<p><label><span data-t="ai.schedule"></span> <select id="ai-schedule"></select></label>
<label><span data-t="ai.cap"></span> <input id="ai-cap" type="number" min="1" step="1"></label>
<button id="ai-plan-save" type="button" data-t="b.save"></button></p>
<p class="dim small" data-t="ai.schedule.note"></p>
<p id="ai-month" class="dim small"></p>
<p id="ai-next" class="dim small"></p>
</div>
<h2 data-t="ai.research"></h2>
<div class="box ai-form">
<p class="dim small" data-t="ai.research.about"></p>
<p><label><span data-t="ai.research.auto"></span> <select id="ai-research-auto"></select></label>
<button id="ai-research-save" type="button" data-t="b.save"></button></p>
<p id="ai-research-state" class="dim small"></p>
</div>
<h2 data-t="ai.runs"></h2>
<div id="ai-runs"></div>
<p class="dim small" data-t="ai.used.note"></p>
</div>
</section>

<section id="v-settings" hidden>
<h2 data-t="s.houses"></h2>
<div id="s-houses"><div id="s-part">
<div id="s-files"></div>
<p id="s-load" class="ai-warn s-note" role="status"></p>
<div id="s-part-forever">
<h3 data-t="game.forever"></h3>
<p id="s-forever-note" class="ai-warn s-note" role="status"></p>
<div id="s-forever"></div>
</div>
<div id="s-part-retail">
<h3 data-t="game.retail"></h3>
<div class="box ai-form">
<form id="s-form" autocomplete="off">
<p><label><span data-t="s.region"></span> <select id="s-region"></select></label>
<label><span data-t="s.search"></span> <input id="s-q" type="search" spellcheck="false" maxlength="40"></label>
<button id="s-find" type="submit" data-t="s.find"></button></p>
</form>
<div id="s-hits" class="s-list"></div>
</div>
<h3 data-t="s.chosen"></h3>
<p id="s-note" class="ai-warn s-note" role="status"></p>
<div id="s-realms" class="s-list"></div>
<p class="dim small" data-t="s.remove.note"></p>
</div>
<p class="dim small" data-t="s.off.note"></p>
</div></div>
<h2 data-t="ac.head"></h2>
<div id="s-access"><div id="a-part">
<p id="a-state"></p>
<div id="a-form" class="box ai-form">
<p><span data-t="ac.portal"></span> <a href="https://develop.battle.net/access/clients" target="_blank" rel="noopener noreferrer">develop.battle.net</a></p>
<p data-t="ac.create"></p>
<p><span data-t="ac.redirect"></span> <code>https://localhost</code></p>
<p data-t="ac.copy"></p>
<p><label><span data-t="ac.id"></span> <input id="a-id" type="text" autocomplete="off" spellcheck="false" maxlength="200"></label></p>
<p><label><span data-t="ac.secret"></span> <input id="a-secret" type="password" autocomplete="off" spellcheck="false" maxlength="200"></label></p>
<p><button id="a-save" type="button" data-t="ac.save"></button> <button id="a-forget" type="button" data-t="ac.forget"></button></p>
<p id="a-note" class="ai-warn s-note" role="status"></p>
<p class="dim small" data-t="ac.own"></p>
<p class="dim small" data-t="ac.where"></p>
</div>
</div></div>
<div id="u-block" hidden>
<h2 data-t="u.head"></h2>
<p id="u-installed"></p>
<p id="u-checked" class="dim"></p>
<p id="u-done" class="dim small"></p>
<p id="u-note" class="ai-warn s-note" role="status"></p>
<p><button id="u-check" type="button" data-t="u.check"></button> <button id="u-again" type="button" data-t="u.install"></button> <button id="u-back" type="button"></button></p>
</div>
</section>

<section id="v-log" hidden>
<h2 data-t="g.looks"></h2>
<p class="dim small" id="every"></p>
<div id="history"></div>
<h2 data-t="g.files"></h2>
<p id="tsm" class="dim"></p>
<p id="profile" class="dim"></p>
<p id="read" class="dim"></p>
<p id="database" class="dim"></p>
<div id="days" class="dim"></div>
<p id="took" class="dim"></p>
<h2 data-t="g.end"></h2>
<p class="dim small" data-t="g.end.note"></p>
<p><button id="quit" type="button" data-t="b.quit"></button></p>
</section>
</main>
<footer class="dim"><span data-t="credit"></span>
(<a href="https://tradeskillmaster.com" target="_blank" rel="noopener noreferrer">tradeskillmaster.com</a>){{source}}</footer>
<svg id="ns" hidden></svg>
<script type="application/json" id="words">{{words}}</script>
<script type="application/json" id="figures">{{figures}}</script>
<script nonce="{{nonce}}">
"use strict";
const $ = (id) => document.getElementById(id);
const token = document.querySelector('meta[name="token"]').content;
const run = document.querySelector('meta[name="run"]').content;
const WORDS = JSON.parse($("words").textContent);
// the program's own bounds the words and the page go by (page.FIGURES, from the Python constants)
const FIGURES = JSON.parse($("figures").textContent);
// (the namespace of SVG as the browser gives the <svg> in the page: no address written here)
const SVG = $("ns").namespaceURI;
const VIEWS = ["setup", "overview", "market", "week", "auctions", "items", "flips", "calendar", "learned", "ai", "settings", "log"];
// the pages that show a house's figures (the choice of the house is shown on them)
const HOUSE_VIEWS = ["overview", "market", "week", "auctions", "items", "flips"];
// on a Retail realm: the pages that need what Retail does not have yet (one sentence instead), and the AI's
const RETAIL_LATER = ["flips", "learned"];
const RETAIL_AI = ["ai", "calendar"];
// rows of "Today" from the weekly plans at most (the rest are on the weekly plan's page)
const TODAY_PLANS = 8;
let state = null, got = null, gotMark = null, offset = 0, down = null, polling = false, fetching = false;
let lang = firstLanguage(), house = kept("nyo.house"), named = null;
// the game shown (Forever or Retail: apart in every view), the Retail realm chosen (its market's name), the
// houses and realms switched on (GET /markets)
let game = kept("nyo.game") === "retail" ? "retail" : "forever", realm = kept("nyo.realm"), marketsGot = null;

function kept(name) { try { return localStorage.getItem(name); } catch (error) { return null; } }
function keep(name, value) { try { localStorage.setItem(name, value); } catch (error) { /* (not kept: no harm) */ } }
function firstLanguage() {
  const chosen = kept("nyo.lang");
  if (chosen === "de" || chosen === "en") return chosen;
  return String(navigator.language || "").toLowerCase().startsWith("de") ? "de" : "en";
}
// a word of the page, {0}… filled in (as text: whatever is filled in stays text)
function t(key, ...values) {
  const text = Object.prototype.hasOwnProperty.call(WORDS[lang], key) ? WORDS[lang][key] : key;
  return text.replace(/\\{(\\d)\\}/g, (_, i) => values[i] === undefined || values[i] === null ? "" : String(values[i]));
}
// a word with a count: its ".1" form for one where it has one ("1 day", not "1 days")
function tn(key, n, ...values) {
  return t(n === 1 && Object.prototype.hasOwnProperty.call(WORDS[lang], key + ".1") ? key + ".1" : key, ...values);
}
function has(key) { return Object.prototype.hasOwnProperty.call(WORDS[lang], key); }
// a look's sentence in the page's language (what it was made of: the companion's args), else as it was said
function logged(look) { return Array.isArray(look.args) && has("log." + look.kind) ? tn("log." + look.kind, look.args[0], ...look.args) : look.said; }
// a rule by what it decides, its name beside it; one the page has no words for by its name
function ruleName(name) { return has("rule." + name) ? t("rule." + name) + " (" + name + ")" : name; }
function locale() { return lang === "de" ? "de-DE" : "en-GB"; }
function num(n, digits) {
  return new Intl.NumberFormat(locale(), {maximumFractionDigits: digits || 0}).format(n);
}
function signed(v, digits) {
  const text = num(Math.abs(v), digits === undefined ? 1 : digits);
  return v > 0 ? "+" + text : v < 0 ? "\\u2212" + text : text;
}
function pct(v, digits) { return v === null || v === undefined ? "\\u2013" : t("fmt.pct", signed(v, digits)); }
// copper as the addon says it: the two largest coins that are not zero ("12g 40s", "1s 38c", "45c")
function coins(copper) {
  if (copper === null || copper === undefined) return "\\u2013";
  copper = Math.max(0, Math.round(copper));
  const parts = [];
  let shown = 0;
  for (const [size, mark] of [[10000, "g"], [100, "s"], [1, "c"]]) {
    const amount = Math.floor(copper / size);
    copper -= amount * size;
    if ((amount > 0 || (size === 1 && shown === 0)) && shown < 2) {
      parts.push(num(amount) + mark);
      shown += 1;
    } else if (shown > 0) {
      shown = 2;  // (a zero between two coins: "12g" and not "12g 5c")
    }
  }
  return parts.join(" ");
}
function pad(n) { return String(n).padStart(2, "0"); }
function now() { return Date.now() / 1000 + offset; }
function clock(at) { const d = new Date(at * 1000); return pad(d.getHours()) + ":" + pad(d.getMinutes()); }
function when(at) {
  const d = new Date(at * 1000);
  if (d.toDateString() === new Date().toDateString()) return clock(at);
  return d.toLocaleDateString(locale(), {month: "short", day: "numeric"}) + " " + clock(at);
}
function span(s) {
  s = Math.max(0, Math.round(s));
  const h = Math.floor(s / 3600), m = Math.floor(s % 3600 / 60), x = s % 60;
  return (h ? h + ":" + pad(m) : pad(m)) + ":" + pad(x);
}
function age(s) {
  s = Math.max(0, s);
  return s < 3600 ? t("age.min", Math.round(s / 60)) : s < 172800 ? t("age.h", Math.round(s / 3600)) : t("age.d", Math.round(s / 86400));
}
function ago(at) {
  const s = Math.max(0, now() - at);
  return s < 172800 ? t("ago", age(s)) : t("ago.d", Math.round(s / 86400));
}
function stand(at) { return t("stand", when(at)); }
// a day number (Unix time / 86400, a UTC day) as its date; a weekday (1 Monday … 7 Sunday) by name
function dayLabel(day) { return new Date(day * 86400000).toLocaleDateString(locale(), {timeZone: "UTC", month: "short", day: "numeric"}); }
function weekdayName(wd, form) { return new Date((wd + 3) * 86400000).toLocaleDateString(locale(), {timeZone: "UTC", weekday: form || "long"}); }
function onWeekdays(wd) { return lang === "de" ? weekdayName(wd).toLowerCase() + "s" : "on " + weekdayName(wd) + "s"; }
function utcWeekday(day) { return (day + 3) % 7 + 1; }

// an item by the name the game saved, else by its ID; counted for the note on names
function item(key) {
  const names = got && got.stats ? got.stats.names : {};
  const name = Object.prototype.hasOwnProperty.call(names, key) ? names[key] : null;
  if (named) {
    named.all.add(key);
    if (name) named.known.add(key);
  }
  if (name) return name;
  const [id, bonus] = String(key).split(":");
  return bonus ? t("item.variant", id, bonus) : t("item.id", id);
}
function namesNote(id) {
  // (Retail: names come only of what the game saved; none yet: how they come)
  if (retail()) {
    $(id).textContent = !named || !named.all.size ? "" : named.known.size ? t("names.retail", named.known.size, named.all.size) : t("retail.names");
    return;
  }
  $(id).textContent = named && named.all.size ? t("names", named.known.size, named.all.size) : "";
}

// the page's building blocks: elements with text, never markup
function el(tag, cls, text, parent) {
  const e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text !== undefined && text !== null) e.textContent = text;
  if (parent) parent.appendChild(e);
  return e;
}
function emptied(id) { const box = $(id); box.replaceChildren(); return box; }
function note(box, text) { return el("p", "dim", text, box); }
// a table: heads [text or [text, class]], rows [{cls, cells: [text or [text, class]]}]
function table(box, heads, rows) {
  const tab = el("table", null, null, box);
  const head = el("tr", null, null, tab);
  for (const h of heads) Array.isArray(h) ? el("th", h[1], h[0], head) : el("th", null, h, head);
  for (const row of rows) {
    const tr = el("tr", row.cls || null, null, tab);
    for (const c of row.cells) Array.isArray(c) ? el("td", c[1], c[0], tr) : el("td", null, c, tr);
  }
  return tab;
}
function figure(box, label, value, sub) {
  const card = el("div", "box", null, box);
  el("h3", "dim small", label, card);
  el("p", "big", value, card);
  if (sub) el("p", "dim small", sub, card);
  return card;
}
function svg(name, attributes, parent) {
  const e = document.createElementNS(SVG, name);
  for (const [key, value] of Object.entries(attributes)) e.setAttribute(key, value);
  if (parent) parent.appendChild(e);
  return e;
}

// the step of an axis: a round number, some three to five steps from lo to hi
function step(lo, hi) {
  const raw = (hi - lo) / 4, power = Math.pow(10, Math.floor(Math.log10(raw)));
  return [1, 2, 5, 10].map((f) => f * power).find((s) => s >= raw) || raw;
}

// A line chart of a value per day (first: the day number of the first; series [{values, label}], one
// or two, the second dashed), with a labelled baseline (base) or zero, a pale line over the days that have
// none (as the curves in the game), and
// a hover that names the day and the values (fmt; the axis by axis, else fmt). Too few days: said,
// with how many there are. more (the price history's hours and blocks): {label(i): a place's name in
// place of the day's, band: {lo, hi} (a pale band from lo to hi under the lines, a gap where a place has
// none), tip(i): more lines of the hover}
function lineChart(box, first, series, fmt, base, axis, more) {
  box.replaceChildren();
  box.className = "chart";
  const n = series[0].values.length;
  const present = (v) => v !== null && v !== undefined;
  const extra = more || {};
  const label = extra.label || ((i) => dayLabel(first + i));
  const band = extra.band;
  const all = series.flatMap((s) => s.values.filter(present)).concat(band ? band.lo.concat(band.hi).filter(present) : []);
  const days = series[0].values.map((_, i) => series.some((s) => present(s.values[i]))).filter(Boolean).length;
  if (days < 2) { note(box, t("few.days", days, n)); return; }
  const W = 1000, H = 250, L = 80, R = 10, T = 12, B = 26;
  let lo = Math.min(...all, base === undefined ? 0 : base.value), hi = Math.max(...all, base === undefined ? 0 : base.value);
  if (hi === lo) { hi += 1; lo -= 1; }
  // (the axis from a round step under the lowest to one over the highest)
  const unit = step(lo, hi);
  hi = Math.ceil(hi / unit + 1e-9) * unit;
  lo = Math.floor(lo / unit - 1e-9) * unit;
  if (base === undefined && Math.min(...all) >= 0) lo = Math.max(lo, 0);
  const x = (i) => L + (W - L - R) * (n === 1 ? 0.5 : i / (n - 1));
  const y = (v) => T + (H - T - B) * (1 - (v - lo) / (hi - lo));
  const chart = svg("svg", {viewBox: `0 0 ${W} ${H}`, role: "img"}, box);
  svg("title", {}, chart).textContent = series.map((s) => s.label).join(", ");
  for (let k = 0, v = lo; v <= hi + unit / 2; k += 1, v = lo + k * unit) {
    svg("line", {x1: L, x2: W - R, y1: y(v), y2: y(v), class: "grid"}, chart);
    svg("text", {x: L - 6, y: y(v) + 4, "text-anchor": "end"}, chart).textContent = (axis || fmt)(v);
  }
  const zero = base === undefined ? 0 : base.value;
  svg("line", {x1: L, x2: W - R, y1: y(zero), y2: y(zero), class: "base"}, chart);
  if (base !== undefined) svg("text", {x: W - R, y: y(zero) - 4, "text-anchor": "end"}, chart).textContent = base.label;
  for (const i of [0, Math.floor((n - 1) / 2), n - 1]) {
    svg("text", {x: x(i), y: H - 6, "text-anchor": i === 0 ? "start" : i === n - 1 ? "end" : "middle"}, chart).textContent = label(i);
  }
  if (band) {
    // (each run of places with a band: along its highs, back along its lows; a place alone a stroke)
    let run = [];
    const close = () => {
      if (!run.length) return;
      const d = run.map((i, k) => (k ? "L" : "M") + x(i).toFixed(1) + " " + y(band.hi[i]).toFixed(1)).join("")
        + run.slice().reverse().map((i) => "L" + x(i).toFixed(1) + " " + y(band.lo[i]).toFixed(1)).join("") + "Z";
      svg("path", {d, class: "band"}, chart);
      run = [];
    };
    for (let i = 0; i < n; i++) {
      if (present(band.lo[i]) && present(band.hi[i])) run.push(i);
      else close();
    }
    close();
  }
  series.forEach((s, k) => {
    let d = "", bridge = "", last = "";
    s.values.forEach((v, i) => {
      if (!present(v)) return;
      const joined = i > 0 && present(s.values[i - 1]);
      const at = x(i).toFixed(1) + " " + y(v).toFixed(1);
      d += (joined ? "L" : "M") + at;
      // (days without a value before this one: from the last that has one, nothing measured between)
      if (!joined && last) bridge += "M" + last + "L" + at;
      last = at;
      // (a day alone between two such stretches: a dot, as no line of its own reaches it)
      if (!joined && !present(s.values[i + 1])) svg("circle", {cx: x(i), cy: y(v), r: 2.5, class: "p" + k}, chart);
    });
    if (bridge) svg("path", {d: bridge, class: "bridge s" + k}, chart);
    if (d) svg("path", {d, class: "s" + k}, chart);
  });
  const cursor = svg("line", {x1: 0, x2: 0, y1: T, y2: H - B, class: "cursor", visibility: "hidden"}, chart);
  const tip = el("div", "tip", null, box);
  tip.hidden = true;
  const over = svg("rect", {x: L, y: T, width: W - L - R, height: H - T - B, fill: "transparent"}, chart);
  over.addEventListener("pointermove", (event) => {
    const rect = chart.getBoundingClientRect();
    const at = (event.clientX - rect.left) / rect.width * W;
    const i = Math.max(0, Math.min(n - 1, Math.round((at - L) / (W - L - R) * (n - 1))));
    cursor.setAttribute("x1", x(i));
    cursor.setAttribute("x2", x(i));
    cursor.setAttribute("visibility", "visible");
    tip.replaceChildren();
    el("strong", null, label(i), tip);
    for (const s of series) el("div", null, s.label + ": " + (present(s.values[i]) ? fmt(s.values[i]) : "\\u2013"), tip);
    if (extra.tip) for (const line of extra.tip(i)) el("div", null, line, tip);
    tip.hidden = false;
    const left = x(i) / W * rect.width;
    tip.style.left = Math.min(Math.max(0, left + 12), Math.max(0, rect.width - tip.offsetWidth)) + "px";
  });
  over.addEventListener("pointerleave", () => { cursor.setAttribute("visibility", "hidden"); tip.hidden = true; });
  if (series.length > 1) {
    const legend = el("div", "legend", null, box);
    series.forEach((s, k) => el("span", "key" + k, s.label, legend));
  }
}

// The week's 28 fields (Monday's night first, four a day) as a grid: each with its value as text, and
// a tint by colour(value) besides
function heatGrid(box, values, fmt, colour) {
  box.replaceChildren();
  const tab = el("table", "heat", null, box);
  const head = el("tr", null, null, tab);
  el("th", null, "", head);
  for (let q = 0; q < 4; q++) el("th", null, t("q." + q), head);
  for (let d = 0; d < 7; d++) {
    const row = el("tr", null, null, tab);
    el("th", null, weekdayName(d + 1, "short"), row);
    for (let q = 0; q < 4; q++) {
      const v = values[d * 4 + q];
      const cell = el("td", null, v === null || v === undefined ? "\\u2013" : fmt(v), row);
      if (v !== null && v !== undefined) cell.style.background = colour(v);
    }
  }
}

function setDown(key, ...values) { down = key ? [key, ...values] : null; }

function applyWords() {
  document.documentElement.lang = lang;
  document.title = t("title");
  for (const e of document.querySelectorAll("[data-t]")) e.textContent = t(e.dataset.t);
  $("lang-de").classList.toggle("on", lang === "de");
  $("lang-en").classList.toggle("on", lang === "en");
  $("lang-de").setAttribute("aria-pressed", String(lang === "de"));
  $("lang-en").setAttribute("aria-pressed", String(lang === "en"));
}

function view() {
  // (#items/2770: an item's page, on the Items view; #items?k=…: the search with its filters)
  const name = location.hash.slice(1).split(/[/?]/)[0];
  return VIEWS.includes(name) ? name : "overview";
}
function showView() {
  const shown = view();
  // (Retail: a page that needs what Retail does not have yet, the AI's, or any house's page without a
  // realm switched on, says so in one sentence instead)
  const why = !retail() ? null : RETAIL_AI.includes(shown) ? "retail.ai" : RETAIL_LATER.includes(shown) ? "retail.later"
    : HOUSE_VIEWS.includes(shown) && !realms().length ? "retail.none" : null;
  for (const name of VIEWS) {
    $("v-" + name).hidden = name !== shown || !!why;
    $("tab-" + name).classList.toggle("on", name === shown);
    if (name === shown) $("tab-" + name).setAttribute("aria-current", "page");
    else $("tab-" + name).removeAttribute("aria-current");
  }
  setupView(shown);
  $("retail-note").hidden = !why;
  $("retail-text").textContent = why ? t(why) : "";
  $("retail-link").hidden = why !== "retail.none";
  for (const code of ["forever", "retail"]) {
    $("game-" + code).classList.toggle("on", game === code);
    $("game-" + code).setAttribute("aria-pressed", String(game === code));
  }
  $("house-box").hidden = !(HOUSE_VIEWS.includes(shown) && !why && (retail() ? realms().length : houses().length) > 1);
  itemsView(shown === "items" && !why);
  if (why) return;
  if (shown === "items") showItems();
  if (shown === "flips") showFlips();
  if (shown === "calendar") showCalendar();
  if (shown === "settings" || shown === "setup") showSettings();
}

function retail() { return game === "retail"; }
// the Retail realms switched on, and the one chosen
function realms() { return marketsGot && marketsGot.retail ? marketsGot.retail.realms.filter((r) => r.on) : []; }
function realmChosen() {
  const all = realms();
  return all.find((r) => r.market === realm) || all[0] || null;
}
function realmName(r) { return r.name || t("realm.number", r.number); }
// the market shown: "forever", or the Retail realm chosen's market ("" with none)
function shownMarket() { const r = realmChosen(); return retail() ? (r ? r.market : "") : "forever"; }
// a house as its views name it: Forever's by its key, a Retail realm by its name (the log keeps the key)
function houseName(h) {
  if (!retail()) return h.key;
  const r = realms().find((x) => x.key === h.key);
  return r ? realmName(r) : t("realm.number", h.id);
}
// a view's request of the market shown: Retail's names its realm (none chosen: no market at all)
function withMarket(path) {
  if (!retail()) return path;
  const r = realmChosen();
  return path + (path.includes("?") ? "&" : "?") + "market=" + encodeURIComponent(r ? r.market : "none");
}
function houses() { return got && got.stats ? got.stats.houses : []; }
function chosen() {
  const all = houses();
  return all.find((h) => h.key === house) || all[0] || null;
}
function fillHouses() {
  const box = $("house");
  box.replaceChildren();
  if (retail()) {
    for (const r of realms()) el("option", null, realmName(r), box).value = r.market;
    const r = realmChosen();
    if (r) box.value = r.market;
    return;
  }
  for (const h of houses()) el("option", null, h.key, box).value = h.key;
  const h = chosen();
  if (h) box.value = h.key;
}
// the game switched: what was shown of the other game goes, the statistics of this one are asked for
function setGame(code) {
  if (code === game) return;
  game = code;
  keep("nyo.game", code);
  got = null;
  gotMark = null;
  itemsGot = null;
  itemGot = null;
  itemAsked = null;
  browseAsked = null;
  flipsAsked = null;
  renderAll();
  loadStats(null);
}
async function loadMarkets() {
  try {
    const told = await getJson("/markets?lang=" + lang);
    if (told && !told.problem) marketsGot = told;
    else if (told && told.problem === "none") marketsGot = null;
  } catch (error) {
    // (asked again with the next statistics)
  }
  await loadSetup();
  fillHouses();
  showView();
}
// what a page of the statistics says when there are none
function missing() { return got && got.failed ? t("stats.unavailable") : t("stats.notyet"); }

// the top bar: one state, when the next look comes, the buttons
function bar() {
  const pill = $("pill");
  let kind, text;
  if (down) [kind, text] = ["bad", "\\u25a0 " + t("pill.ended")];
  else if (!state) [kind, text] = ["off", t("pill.connecting")];
  else if (state.doing === "quitting") [kind, text] = ["off", "\\u25a0 " + t("pill.quitting")];
  else if (state.doing === "looking") [kind, text] = ["busy", "\\u21bb " + t("pill.looking")];
  else if (state.doing === "paused") [kind, text] = ["warn", "\\u2016 " + t("pill.paused")];
  else if (unfinished()) [kind, text] = ["warn", "! " + t("pill.setup")];
  else if (state.last && state.last.kind === "failed") [kind, text] = ["bad", "\\u2717 " + t("pill.failed")];
  else if (state.last && state.last.kind === "partly") [kind, text] = ["warn", "! " + t("pill.partly")];
  else [kind, text] = ["ok", "\\u2713 " + t("pill.running")];
  pill.className = "pill " + kind;
  pill.textContent = text;
  let next = "";
  if (state && !down) {
    if (state.doing === "looking") next = state.since ? t("next.looking", clock(state.since)) : "";
    else if (state.doing === "paused") next = t("next.paused");
    else if (state.doing !== "quitting") next = state.until ? t("next.in", span(state.until - now()), clock(state.until)) : t("next.starting");
  }
  $("next").textContent = next;
  const off = !!down || !state || state.doing === "quitting";
  $("look").disabled = off || state.doing === "looking";
  $("pause").disabled = off;
  $("quit").disabled = off;
  $("pause").textContent = t(state && state.paused ? "b.resume" : "b.pause");
  $("down").hidden = !down;
  $("down").textContent = down ? t(...down) : "";
  document.body.classList.toggle("down", !!down);
}

// the four tiles of the overview
function tiles() {
  const h = chosen(), s = state;
  const lists = h ? Object.values(h.lists).filter((at) => at) : [];
  if (lists.length) {
    const newest = Math.max(...lists);
    $("ta-big").textContent = ago(newest);
    $("ta-sub").textContent = tn("o.lists", h.lists_day, num(h.lists_day), when(newest)) + " \\u00b7 " + houseName(h);
  } else {
    $("ta-big").textContent = "\\u2013";
    $("ta-sub").textContent = s && s.last_new ? t("o.lastnew", when(s.last_new)) : t("o.nolists");
  }
  const r = s && s.read;
  $("tg-big").textContent = r ? ago(r.at) : "\\u2013";
  $("tg-sub").textContent = r ? t("o.game.sub", num(r.lines), when(r.saved)) + " \\u00b7 " + stand(r.at) : t("o.game.none");
  const f = s && s.tsm;
  let big = "\\u2013", sub = t("o.tsm.none"), old = false;
  if (f && f.off) sub = t("o.tsm.off");
  else if (f) {
    const read = f.files.filter((x) => x.checked && !x.missing && x.updated), none = f.files.filter((x) => x.missing);
    if (read.length) {
      // (the age shown is the oldest file's: the one a warning would be about)
      const oldest = Math.min(...read.map((x) => x.updated)), stale = read.filter((x) => now() - x.updated > FIGURES.tsm_old * 3600);
      big = ago(oldest);
      sub = read.map((x) => t("o.tsm.file", x.name, when(x.updated))).join(" \\u00b7 ");
      old = stale.length > 0;
      if (old) sub += " \\u00b7 " + t("o.tsm.old", FIGURES.tsm_old, stale.map((x) => x.name).join(", "));
    }
    // (a file that cannot be had: named; it tints the tile only when no file is read at all)
    if (none.length) sub += " \\u00b7 " + t("o.tsm.missing", none.map((x) => x.name).join(", "));
    if (!read.length && none.length) old = true;
  }
  $("tt-big").textContent = big;
  $("tt-sub").textContent = sub;
  $("tile-tsm").classList.toggle("warn", old);
  // (Retail: the game's saved file and TSM's files follow later)
  if (retail()) {
    for (const part of ["tg", "tt"]) { $(part + "-big").textContent = "\\u2013"; $(part + "-sub").textContent = t("retail.later"); }
    $("tile-tsm").classList.remove("warn");
  }
  const lines = [];
  if (h) {
    $("th-big").textContent = tn("o.history.days", h.history.own, num(h.history.own));
    lines.push(t("o.history.sub", h.history.keep));
    const w = h.weekly;
    lines.push(!w ? t("o.history.weeknone") : w.weeks >= w.least ? t("o.history.weekready", w.weeks) : t("o.history.week", w.weeks, w.least));
  } else {
    $("th-big").textContent = "\\u2013";
  }
  if (s && s.profile && !retail()) lines.push(t("o.history.profile", s.profile.measured_days, s.profile.least));
  $("th-sub").textContent = lines.join(" \\u00b7 ");
}

// why a pick is one, saying where its past price and its units a day come from
function pickWhy(p) {
  return t(p.from === "known" ? "today.pick.known" : "today.pick.days", pct(p.change, 0), coins(p.past), num(p.sold, 1));
}

function todayRow(box, kind, what, why) {
  const li = el("li", null, null, box);
  el("span", "tag tag-" + kind, t("tag." + kind), li);
  el("span", null, what, li);
  el("span", "dim", why, li);
}

// "Today": what the program can say today of the chosen house
function today(h) {
  const box = emptied("today");
  if (!h) { $("today-head").textContent = ""; todayRow(box, "info", "", missing()); return; }
  $("today-head").textContent = t("o.today.head", houseName(h), h.at ? stand(h.at) : "");
  const m = h.market;
  if (!m) todayRow(box, "info", "", t("stats.nomarket"));
  else {
    for (const p of m.picks) todayRow(box, "pick", item(p.key), pickWhy(p));
    // (Retail: picks stand on figures it does not have yet)
    if (!m.picks.length) todayRow(box, "info", "", h.known ? t("today.nopicks") : t(retail() ? "retail.later" : "today.noknown"));
    for (const x of m.up.slice(0, 3)) todayRow(box, "up", item(x.key), t("today.up", pct(x.change, 0), coins(x.market)));
    for (const x of m.down.slice(0, 3)) todayRow(box, "down", item(x.key), t("today.up", pct(x.change, 0), coins(x.market)));
  }
  const w = h.weekly;
  if (!w) { todayRow(box, "info", "", t("today.week.none")); return; }
  if (w.weeks < w.least) { todayRow(box, "info", "", t("today.week.few", w.weeks, w.least)); return; }
  const wd = utcWeekday(Math.floor(now() / 86400)), edge = t("fmt.pct", num(FIGURES.edge));
  const rows = [];
  for (const p of w.plans) {
    if (p.buy === wd) rows.push([p.cheap_weeks, -p.cheap, "buy", p.key, t("today.buy", onWeekdays(wd), pct(p.cheap), edge, p.cheap_weeks, p.cheap_of)]);
    if (p.sell === wd) rows.push([p.dear_weeks, p.dear, "sell", p.key, t("today.sell", onWeekdays(wd), pct(p.dear), edge, p.dear_weeks, p.dear_of)]);
  }
  // (those standing on most weeks first, then the furthest off)
  rows.sort((a, b) => b[0] - a[0] || b[1] - a[1]);
  for (const [, , kind, key, why] of rows.slice(0, TODAY_PLANS)) todayRow(box, kind, item(key), why);
  if (rows.length > TODAY_PLANS) todayRow(box, "info", "", t("today.week.more", rows.length - TODAY_PLANS));
  if (!rows.length) todayRow(box, "info", "", t("today.week.nothing", weekdayName(wd)));
}

function levelChart(box, m) {
  lineChart(box, m.first, [{values: m.level, label: t("m.level.series")}], (v) => t("fmt.of", num(v, 1)), {value: 100, label: t("m.level.base")}, (v) => t("fmt.pct", num(v)));
}

function lastLooks(box, looks) {
  box.replaceChildren();
  if (!looks.length) { note(box, t("g.looks.none")); return; }
  table(box, [t("g.col.time"), t("g.col.result"), t("g.col.said")], looks.map((look) => ({
    cls: look.kind === "failed" || look.kind === "partly" ? look.kind : null,
    cells: [[when(look.at), "when"], [(look.kind === "failed" ? "\\u2717 " : "") + t("kind." + look.kind), "kind"], logged(look)],
  })));
}

// the event advice an AI left through mcp_server.py, as the advice, with its day (a UTC date, as the AI
// gave it); the game shows it till 2 days after that day (Advisor.lua's EVENT_AFTER_DAYS)
function eventAdvice(e, off) {
  // (Retail: the AI follows later; what it left is Forever's)
  if (retail()) e = null;
  $("event-title").textContent = e && e.title ? e.title : "";
  $("event-title").hidden = !(e && e.title);
  $("event-text").textContent = e ? e.text : "";
  const day = e && e.day ? e.day / 86400 : null;
  $("event-day").textContent = day === null ? "" : t("e.day", dayLabel(day)) + (Math.floor(now() / 86400) > day + 2 ? " " + t("e.over") : "");
  $("event-day").hidden = day === null;
  $("event-when").textContent = e ? t("a.written", e.at ? when(e.at) : "", e.at ? ago(e.at) : "") : t(retail() ? "retail.ai" : "e.none");
  $("clearevent").hidden = !e;
  $("clearevent").disabled = off;
}

// the advice an AI left through mcp_server.py: its words as text only, never read as markup
function advice(a, off) {
  // (Retail: the AI follows later; what it left is Forever's)
  if (retail()) a = null;
  // (the companion's own AI's forecast is headed as the game heads it)
  const forecast = !!a && a.kind === "forecast";
  $("advice-head").textContent = t(forecast ? "a.forecast" : "a.head");
  $("advice-title").textContent = a && a.title ? a.title : "";
  $("advice-title").hidden = !(a && a.title);
  $("advice-text").textContent = a ? a.text : "";
  $("advice-when").textContent = a ? t(forecast ? "a.written.forecast" : "a.written", a.at ? when(a.at) : "", a.at ? ago(a.at) : "") : t(retail() ? "retail.ai" : "a.none");
  $("clear").hidden = !a;
  $("clear").disabled = off;
}

// the companion's own AI (ai.py): provider, key, model, test, the forecast's runs and schedule. The
// state says only whether a key is set; the key typed goes once to /ai/key and the field is emptied.
const AI_PROVIDERS = ["anthropic", "openai", "gemini", "custom"];
const AI_SCHEDULES = ["off", "daily", "weekly"];
// a field filled from the state only while it is not being edited, and only when the state changed it
function aiFill(id, value) {
  const e = $(id), text = value === null || value === undefined ? "" : String(value);
  if (document.activeElement === e || e.dataset.was === text) return;
  e.value = text;
  e.dataset.was = text;
}
// a choice's options, made anew only when they or the language changed
function aiOptions(id, values, label) {
  const box = $(id), mark = JSON.stringify([lang, values]);
  if (box.dataset.mark === mark) return;
  box.replaceChildren();
  for (const v of values) el("option", null, label(v), box).value = v;
  box.dataset.mark = mark;
  delete box.dataset.was;
}
function aiUsed(u) { return u ? t("ai.used", num(u.in || 0), num(u.cached || 0), num(u.out || 0)) : ""; }
function aiView(a, off) {
  $("ai-off").hidden = !!a;
  $("ai-body").hidden = !a;
  $("ai-reset").hidden = !(a && a.reset);
  if (!a) return;
  aiOptions("ai-provider", AI_PROVIDERS, (p) => t("ai.p." + p));
  aiFill("ai-provider", a.provider);
  const custom = a.provider === "custom";
  $("ai-address-row").hidden = !custom;
  aiFill("ai-address", a.address);
  $("ai-address-note").textContent = t(a.plain_address ? "ai.address.plain" : "ai.address.note");
  $("ai-address-note").className = a.plain_address ? "small ai-warn" : "dim small";
  $("ai-key-state").textContent = t(a.key === "set" ? "ai.key.set" : a.key === "unreadable" ? "ai.key.unreadable" : custom ? "ai.key.none.custom" : "ai.key.none");
  $("ai-key-state").className = a.key === "unreadable" ? "ai-warn" : "";
  $("ai-key-where").textContent = t(a.protected ? "ai.key.where" : "ai.key.where.plain");
  $("ai-key-forget").disabled = off || a.key === "none";
  const c = a.choices || {list: []}, models = [""].concat(c.list || []);
  for (const m of [a.chosen, a.model]) if (m && !models.includes(m)) models.push(m);
  aiOptions("ai-model", models, (m) => m || t("ai.model.none"));
  aiFill("ai-model", a.model || "");
  $("ai-model-state").textContent = c.loading ? t("ai.models.loading")
    : c.failed ? t("ai.models.failed", t("ai.out." + c.failed))
    : !a.model ? t("ai.model.pick")
    : c.at ? t("ai.models.count", num((c.list || []).length), when(c.at)) : "";
  $("ai-models").disabled = off || !!c.loading;
  aiOptions("ai-language", ["en", "de"], (x) => t("ai.lang." + x));
  aiFill("ai-language", a.language);
  const test = a.test;
  $("ai-test-state").textContent = !test ? "" : test.loading ? t("ai.test.loading")
    : test.outcome === "ok" ? t("ai.test.ok", test.model) : t("ai.test.failed", test.model, t("ai.out." + test.outcome));
  $("ai-test-state").className = test && !test.loading && test.outcome !== "ok" ? "ai-warn" : "dim";
  $("ai-test").disabled = off || !!(test && test.loading);
  const r = a.running;
  // (an item's run under the forecast reads as what it is; Start now stays off while it runs)
  $("ai-running").textContent = !r ? t("ai.idle") : r.stopping ? t("ai.stopping")
    : r.job === "item" && r.subject ? t("ai.running.item", r.subject.id, r.subject.house)
    : r.job === "research" && r.subject ? t("ai.running.research", r.subject.name || t("item.id", r.subject.id))
    : r.job === "calendar" ? t(r.step === "plan" ? "ai.running.plan" : "ai.running.calendar") : t("ai.running", when(r.since), r.model, r.round, r.calls);
  $("ai-run").disabled = off || !!r;
  $("ai-stop").disabled = off || !r || r.stopping;
  // (the research's automatic mode: off, 3 or 5 a day; today's count, and how many asks from the game wait)
  aiOptions("ai-research-auto", ["off", "3", "5"], (s) => t("ai.ra." + s));
  aiFill("ai-research-auto", a.research_auto || "off");
  $("ai-research-state").textContent = (a.research_auto && a.research_auto !== "off" ? t("ai.research.today", num(a.research_today || 0), a.research_auto) + " " : "")
    + t("ai.research.waiting", num(a.research_waiting || 0));
  aiOptions("ai-schedule", AI_SCHEDULES, (s) => t("ai.s." + s));
  aiFill("ai-schedule", a.schedule);
  aiFill("ai-cap", a.cap);
  $("ai-month").textContent = t("ai.month", a.month, a.cap);
  $("ai-next").textContent = a.skipped ? t("ai.skipped." + a.skipped) + (a.next ? " " + t("ai.next", when(a.next)) : "")
    : a.next ? t("ai.next", when(a.next)) : "";
  const box = emptied("ai-runs");
  if (!a.runs.length) { note(box, t("ai.runs.none")); return; }
  table(box, [t("ai.h.when"), t("ai.h.how"), t("ai.h.model"), t("ai.h.outcome"), t("ai.h.used")], a.runs.map((x) => ({
    cls: ["ok", "running"].includes(x.outcome) ? null : "failed",
    // (an item's run: its item and house beside how it began, and its own words where they are not the forecast's)
    // (a calendar's run: its searches and its own words)
    // (a research's run: the item's name (or ID) and its searches, and its own words)
    cells: [[when(x.start), "when"], t("ai.how." + x.trigger) + (x.job === "item" && x.subject ? " \\u00b7 " + t("i.ai.run", x.subject.id, x.subject.house) : "")
      + (x.job === "research" && x.subject ? " \\u00b7 " + t("rs.run", x.subject.name || t("item.id", x.subject.id)) : "")
      + (x.job === "calendar" || x.job === "research" ? " \\u00b7 " + tn("ai.searches", x.searches || 0, x.searches || 0) : ""),
      x.model, t((x.job === "item" && has("ai.iout." + x.outcome) ? "ai.iout." : x.job === "calendar" && has("ai.cout." + x.outcome) ? "ai.cout."
        : x.job === "research" && has("ai.rout." + x.outcome) ? "ai.rout." : "ai.out.")
        + (x.job === "calendar" || (x.job === "research" && has("ai.rout." + x.outcome)) || has("ai.out." + x.outcome) ? x.outcome : "unexpected")),
      aiUsed(x.used)],
  })));
}
async function aiAct(action, body, asked) {
  if (asked && !confirm(t(asked))) return;
  $("ai-note").textContent = "";
  try {
    const answer = await fetch("/ai/" + action, {method: "POST", headers: {"X-Companion-Token": token, "Content-Type": "application/json"},
      body: JSON.stringify(body || {})});
    if (!answer.ok) $("ai-note").textContent = t("note.notdone", answer.status);
    else {
      const told = await answer.json();
      if (told.problem) $("ai-note").textContent = t("ai.problem." + told.problem);
    }
  } catch (error) {
    $("ai-note").textContent = t("note.noanswer");
  }
  poll();
}

function moverTable(box, lines) {
  box.replaceChildren();
  if (!lines.length) { note(box, t("m.moved.none")); return; }
  table(box, [t("col.item"), [t("col.change"), "num"], [t("col.price"), "num"]],
    lines.map((x) => ({cells: [item(x.key), [pct(x.change), "num"], [coins(x.market), "num"]]})));
}

function market(h) {
  named = {all: new Set(), known: new Set()};
  const body = $("m-body");
  if (!h || !h.market) {
    $("m-head").textContent = h ? t("stats.nomarket") : missing();
    body.hidden = true;
    namesNote("m-names");
    return;
  }
  body.hidden = false;
  const m = h.market;
  $("m-head").textContent = t("m.head", houseName(h), stand(h.at));
  // (the picks' note speaks of Forever AH's figures: Retail has none)
  $("m-picks-note").hidden = retail();
  const figs = emptied("m-figs");
  figure(figs, t("m.items"), num(m.items));
  figure(figs, t("m.auctions"), num(m.auctions));
  figure(figs, t("m.units"), num(m.units));
  // (as the addon's start page: rose and fell said from so many items compared, the picks' record from so many judged)
  figure(figs, t("m.breadth"), m.compared >= FIGURES.breadth_least ? t("m.breadth.value", num(m.rising), num(m.falling))
    : t("few.of", num(m.compared), num(FIGURES.breadth_least)), t("m.breadth.sub", num(m.compared)));
  figure(figs, t("m.index7"), m.index7 === null ? t("m.index.few") : pct(m.index7), t("m.index7.sub"));
  figure(figs, t("m.index1"), m.index1 === null ? t("m.index.few") : pct(m.index1), t("m.index1.sub"));
  figure(figs, t("m.flow"), m.posted === null ? t("m.flow.none") : t("m.flow.value", num(m.posted), num(m.gone)));
  figure(figs, t("m.record"), m.judged >= FIGURES.picks_judged ? t("m.record.value", m.rose, m.judged)
    : t("few.of", m.judged, FIGURES.picks_judged), t("m.record.sub"));
  lineChart($("m-supply"), m.first, [{values: m.supply, label: t("m.supply.series")}], (v) => num(v));
  levelChart($("m-level"), m);
  lineChart($("m-flows"), m.first, [{values: m.posted_days, label: t("m.flows.posted")}, {values: m.gone_days, label: t("m.flows.gone")}], (v) => num(v));
  moverTable($("m-up"), m.up);
  moverTable($("m-down"), m.down);
  const picks = emptied("m-picks");
  if (!m.picks.length) note(picks, h.known ? t("today.nopicks") : t(retail() ? "retail.later" : "today.noknown"));
  else table(picks, [t("col.item"), [t("col.change"), "num"], [t("col.price"), "num"], [t("col.past"), "num"], t("col.from"), [t("col.sold"), "num"]],
    m.picks.map((p) => ({cells: [item(p.key), [pct(p.change), "num"], [coins(p.market), "num"], [coins(p.past), "num"],
      t(p.from === "known" ? "src.known" : "src.days"), [num(p.sold, 1), "num"]]})));
  const trade = emptied("m-trade");
  if (!m.trade.length) note(trade, h.known ? t("none") : t(retail() ? "retail.later" : "m.trade.noknown"));
  else table(trade, [[t("col.rank"), "num"], t("col.item"), [t("col.price"), "num"], [t("col.sold"), "num"], [t("col.week"), "num"]],
    m.trade.map((x, i) => ({cells: [[String(i + 1), "num"], item(x.key), [coins(x.market), "num"], [num(x.sold, 1), "num"], [pct(x.change), "num"]]})));
  const timesBox = $("m-times"), rated = m.times.filter((v) => v !== null).length;
  if (!rated) { timesBox.replaceChildren(); note(timesBox, t("m.times.few", rated)); }
  else {
    const most = Math.max(1, ...m.times.filter((v) => v !== null).map(Math.abs));
    heatGrid(timesBox, m.times, (v) => pct(v), (v) => (v < 0 ? "rgba(90, 160, 255, " : "rgba(245, 150, 70, ") + (0.12 + 0.5 * Math.abs(v) / most).toFixed(2) + ")");
    note(timesBox, t("m.times.legend")).className = "dim small";
    if (rated < FIGURES.slots) note(timesBox, t("m.times.part", rated)).className = "dim small";
  }
  const busyBox = $("m-busy"), counted = m.busy.filter((v) => v !== null);
  if (!counted.length) { busyBox.replaceChildren(); note(busyBox, t("m.times.few", 0)); }
  else {
    const top = Math.max(...counted);
    heatGrid(busyBox, m.busy, (v) => t("fmt.pct", num(v)), (v) => "rgba(200, 200, 200, " + (0.05 + 0.3 * v / top).toFixed(2) + ")");
    note(busyBox, t("m.busy.legend")).className = "dim small";
  }
  namesNote("m-names");
}

function week(h) {
  named = {all: new Set(), known: new Set()};
  const w = h && h.weekly, body = $("w-body");
  body.hidden = true;
  if (!h) { $("w-status").textContent = missing(); namesNote("w-names"); return; }
  if (!w) { $("w-status").textContent = houseName(h) + ": " + t("w.none"); namesNote("w-names"); return; }
  const status = houseName(h) + ": " + (w.weeks >= w.least ? t("w.enough", w.weeks, w.least) : t("w.status", w.weeks, w.least)) + ". " + t("w.at", when(w.at), w.since === null ? "\\u2013" : dayLabel(w.since));
  if (w.weeks < w.least) { $("w-status").textContent = status + " " + t("w.few", w.weeks, w.least); namesNote("w-names"); return; }
  $("w-status").textContent = status;
  body.hidden = false;
  const both = w.plans.filter((p) => p.buy !== null && p.sell !== null), one = w.plans.filter((p) => (p.buy === null) !== (p.sell === null));
  both.sort((a, b) => Math.max(b.cheap_weeks, b.dear_weeks) - Math.max(a.cheap_weeks, a.dear_weeks) || (b.gain || 0) - (a.gain || 0));
  const plans = emptied("w-plans");
  if (!both.length) note(plans, t("w.plans.none"));
  else table(plans, [t("col.item"), t("w.col.buy"), t("w.col.sell"), [t("w.col.cycles"), "num"], [t("w.col.gain"), "num"], t("w.col.evidence")],
    both.map((p) => ({cells: [item(p.key), weekdayName(p.buy) + " (" + pct(p.cheap) + ")", weekdayName(p.sell) + " (" + pct(p.dear) + ")",
      [t("w.made", p.made, p.cycles), "num"], [pct(p.gain), "num"], t("w.evidence", p.cheap_weeks, p.cheap_of, p.dear_weeks, p.dear_of)]})));
  const ones = emptied("w-one");
  if (!one.length) note(ones, t("w.one.none"));
  else {
    const list = el("ul", "plain", null, ones);
    for (const p of one) {
      const li = el("li", null, null, list);
      el("span", null, item(p.key) + ": ", li);
      el("span", "dim", p.buy !== null ? t("w.cheap", onWeekdays(p.buy), pct(p.cheap), p.cheap_weeks, p.cheap_of)
        : t("w.dear", onWeekdays(p.sell), pct(p.dear), p.dear_weeks, p.dear_of), li);
    }
  }
  const days = emptied("w-days");
  if (!w.days.some((v) => v !== null)) note(days, t("w.market.few"));
  else {
    const grid = el("div", "bars", null, days), most = Math.max(0.5, ...w.days.filter((v) => v !== null).map(Math.abs));
    w.days.forEach((v, i) => {
      el("span", null, weekdayName(i + 1), grid);
      const track = el("div", null, null, grid);
      if (v !== null) {
        const bar = el("div", "bar " + (v < 0 ? "lo" : "hi"), null, track);
        bar.style.width = Math.max(2, 100 * Math.abs(v) / most) + "%";
      }
      el("span", "num", pct(v), grid);
    });
  }
  namesNote("w-names");
}

function auctions(h) {
  const body = emptied("l-body");
  if (!h) { $("l-head").textContent = missing(); return; }
  const l = h.lives;
  if (!l) { $("l-head").textContent = houseName(h) + ": " + t("l.none"); return; }
  $("l-head").textContent = t("l.head", houseName(h), when(l.since), l.days, when(l.at));
  const figs = el("div", "figs", null, body);
  figure(figs, t("l.keys"), t("l.keys.value", num(l.keys), num(l.priced)));
  figure(figs, t("l.seen"), num(l.seen));
  figure(figs, t("l.bought"), num(l.bought));
  figure(figs, t("l.ranout"), num(l.ranout));
  figure(figs, t("l.trust"), t("l.trust.value", num(l.firm), num(l.medium), num(l.low)));
  figure(figs, t("l.flips"), t("l.flips.value", num(l.flips_done), num(l.flip_keys)));
  figure(figs, t("l.bases"), num(l.bases));
}

// The Items view (GET /items and /item: mcp_server.ItemPages, the store read by the request's own
// read-only connection): the gold, what the characters hold, a search, and an item's page. The list is
// asked for when the view is shown and when the saved settings were read anew (state.read); an item's
// page when it is opened, the house changes or the saved settings were read anew, with a line that says
// it is loading meanwhile. Everything from the answers is put in as text.
let itemsGot = null, itemsRead = null, itemsAsking = false, itemGot = null, itemAsked = null, searchTimer = null;
const EN_WEEKDAYS = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"];
function itemRoute() {
  const id = location.hash.slice(1).split("/")[1] || "";
  return /^\\d{1,10}$/.test(id) ? id : null;
}
// (what makes the view's answers old: the saved settings read anew, or new market lists)
function readMark() {
  // (what the views show only: the stock read anew, the newest lists, the kept recommendations; a run of
  // the AI that begins or ends is none of these)
  return JSON.stringify([state && state.read ? state.read.at : null, state ? state.last_new : null, state ? state.item_ai : null]);
}
// (an answer that says "a moment": asked again after FIGURES.retry_seconds, FIGURES.retry_most times at
// most. A wait belongs to what it was made for ({timer, asked}): another thing asked for, or the view
// left, clears it. The tries used up, the sentence stays with a button that asks anew; so does coming
// back to the view.)
let itemsRetry = null, itemsTries = 0, itemsTriedFor = null, itemRetry = null, itemTries = 0, itemTriedFor = null;
let itemArgs = null, itemsOn = false, itemOpen = null;
function dropRetry(retry) { if (retry) clearTimeout(retry.timer); return null; }
function leaveItems() { itemsRetry = dropRetry(itemsRetry); itemRetry = dropRetry(itemRetry); }
// a sentence with, beside it, the button that asks anew (the tries used up)
function tryAgain(box, ask) {
  const b = el("button", null, t("i.retry"), box);
  b.type = "button";
  b.addEventListener("click", ask);
}
function itemsAgain() { itemsTries = 0; loadItems(); }
function itemAgain() { itemTries = 0; if (itemArgs) loadItem(...itemArgs); }
function verdictWord(v) { return v ? t("i.v." + v) : "\\u2013"; }
function money(v) { return v === null || v === undefined ? null : coins(v); }
function charOf(list, label) { return (list || []).find((c) => c.character === label) || {character: label}; }
// a character as the page names it: its number, class and level, house (never its name: the addon gives none)
function charName(c) {
  const parts = [t("i.char", c.character)];
  if (c.class && c.level) parts.push(t("i.classlevel", c.class, c.level));
  else if (c.class) parts.push(c.class);
  else if (c.level) parts.push(t("i.level", c.level));
  if (c.house) parts.push(c.house);
  return parts.join(" \\u00b7 ");
}
function itemButton(box, id, name) {
  const b = el("button", "link", name, box);
  b.type = "button";
  b.addEventListener("click", () => { location.hash = "#items/" + id; });
  return b;
}
// a table whose first cell opens an item's page: rows [{id, name, cells: [text or [text, class]]}]
function itemTable(box, heads, rows) {
  const tab = el("table", null, null, box);
  const head = el("tr", null, null, tab);
  for (const h of heads) Array.isArray(h) ? el("th", h[1], h[0], head) : el("th", null, h, head);
  for (const row of rows) {
    const tr = el("tr", null, null, tab);
    itemButton(el("td", null, null, tr), row.id, row.name);
    for (const c of row.cells) Array.isArray(c) ? el("td", c[1], c[0], tr) : el("td", null, c, tr);
  }
}
// label and value a line, those without a value left out
function factRows(box, rows) {
  const shown = rows.filter((r) => r[1] !== null && r[1] !== undefined && r[1] !== "");
  if (!shown.length) return;
  const tab = el("table", null, null, box);
  for (const [label, value] of shown) {
    const tr = el("tr", null, null, tab);
    el("td", "dim", label, tr);
    el("td", "num", value, tr);
  }
}
async function getJson(path) {
  // (the views of a house's figures ask for the market shown: a Retail realm's names it)
  if (/^\\/(items|item|browse|flips)(\\?|$)/.test(path)) path = withMarket(path);
  const answer = await fetch(path, {cache: "no-store"});
  return answer.ok ? answer.json() : {problem: "noanswer"};
}
async function loadItems() {
  if (itemsAsking) return;
  // (the name search is the search tab's now: the list asks for no query)
  const q = "";
  // (a wait made for another query goes; its tries with it)
  if (itemsRetry && itemsRetry.asked !== q) itemsRetry = dropRetry(itemsRetry);
  if (itemsTriedFor !== q) { itemsTries = 0; itemsTriedFor = q; }
  itemsAsking = true;
  try {
    itemsGot = await getJson("/items" + (q ? "?q=" + encodeURIComponent(q) : ""));
  } catch (error) {
    itemsGot = {problem: "noanswer"};
  } finally {
    itemsAsking = false;
  }
  if (!again(itemsGot)) itemsTries = 0;
  else if (!itemsRetry && itemsTries < FIGURES.retry_most && view() === "items") {
    itemsTries += 1;
    itemsRetry = {asked: q, timer: setTimeout(() => {
      itemsRetry = null;
      if (view() === "items" && !itemRoute()) loadItems();
    }, FIGURES.retry_seconds * 1000)};
  }
  renderItems();
}
async function loadItem(id, h, asked) {
  // (a wait made for another item, house or reading goes; its tries with it)
  if (itemRetry && itemRetry.asked !== asked) itemRetry = dropRetry(itemRetry);
  if (itemTriedFor !== asked) { itemTries = 0; itemTriedFor = asked; }
  // (the same item and house asked again: what is shown stays till the new answer is there; another
  // item or house: the page empties, saying it loads)
  const same = !!(itemArgs && itemArgs[0] === id && itemArgs[1] === h && itemGot && !itemGot.problem);
  itemAsked = asked;
  itemArgs = [id, h, asked];
  if (!same) {
    itemGot = null;
    renderItem();
  }
  let told;
  try {
    told = await getJson("/item?id=" + id + (h ? "&house=" + encodeURIComponent(h) : ""));
  } catch (error) {
    told = {problem: "noanswer"};
  }
  if (itemAsked !== asked) return;  // (another was asked for meanwhile)
  itemGot = told;
  if (!again(told)) itemTries = 0;
  else if (!itemRetry && itemTries < FIGURES.retry_most && itemRoute() === id) {
    itemTries += 1;
    itemRetry = {asked: asked, timer: setTimeout(() => {
      itemRetry = null;
      if (itemAsked === asked && view() === "items" && itemRoute() === id) loadItem(id, h, asked);
    }, FIGURES.retry_seconds * 1000)};
  }
  renderItem();
}
// (an answer that says "a moment": the store busy, or no answer)
function again(told) { return !!told && (told.problem === "busy" || told.problem === "noanswer"); }
// the view shown (entering it: what said "a moment" is asked anew) or left (its waits go)
function itemsView(on) {
  if (on && !itemsOn) {
    if (again(itemsGot)) { itemsGot = null; itemsTries = 0; }
    if (again(itemGot)) { itemAsked = null; itemTries = 0; }
  }
  if (!on && itemsOn) leaveItems();
  itemsOn = on;
}
function showItems() {
  const id = itemRoute();
  $("i-list").hidden = !!id;
  $("i-detail").hidden = !id;
  if (id) {
    // (an item opened: its page from its top, the way back first)
    if (itemOpen !== id) { itemOpen = id; window.scrollTo(0, 0); }
    // (the way back says where it goes: the search or my stock)
    $("i-back").textContent = t(itemsFrom.split("?")[0] === "#items/mine" ? "i.back.mine" : "i.back");
    const h = chosen(), there = h ? h.key : "", asked = [id, there, readMark()].join("@");
    if (itemAsked !== asked) loadItem(id, there, asked);
  } else {
    itemOpen = null;
    itemRetry = dropRetry(itemRetry);
    // (two tabs: #items the search, #items/mine what the characters hold; the one shown is the way back)
    const mine = itemsMine();
    itemsFrom = location.hash || "#items";
    if (!mine) lastBrowse = itemsFrom;
    $("b-part").hidden = mine;
    $("m-part").hidden = !mine;
    $("i-tab-search").classList.toggle("on", !mine);
    $("i-tab-mine").classList.toggle("on", mine);
    if (mine) $("i-tab-mine").setAttribute("aria-current", "page"); else $("i-tab-mine").removeAttribute("aria-current");
    if (!mine) $("i-tab-search").setAttribute("aria-current", "page"); else $("i-tab-search").removeAttribute("aria-current");
    if (mine && retail()) renderItems();
    else if (mine && (itemsGot === null || itemsRead !== readMark())) {
      itemsRead = readMark();
      loadItems();
    }
    if (!mine) showBrowse();
  }
}
function itemsMine() { return location.hash.slice(1).split("?")[0] === "items/mine"; }

// The search tab (GET /browse: mcp_server.ItemPages.browse, rows by base item ID of the companion's last
// look): the categories as the game's auction house has them, filters, a table that sorts by its heads,
// pages of 50. What is asked stands in the address (#items?k=…&q=…&page=2), so the way back from an item's
// page finds it as it was. Names of items and of the game's categories are put in as text.
let itemsFrom = "#items", lastBrowse = "#items", browseGot = null, browseAsked = null, browseAsking = false;
const B_FIELDS = ["k", "q", "lmin", "lmax", "r", "now", "deal", "pmin", "pmax", "gone", "sort", "dir", "page"];
const B_QUALITIES = [0, 1, 2, 3, 4, 5];
// the tree: [word key or null (then the game's name), conditions "class.sub.equip" (empty: any), kids]
function bLeaf(c, s, e) { return ["bt." + c + "." + s + (e ? "." + e : ""), c + "." + s + "." + (e || "")]; }
function bLeaves(c, subs) { return subs.map((s) => bLeaf(c, s)); }
function bJoin(nodes) { return nodes.map((n) => n[1]).join(","); }
function bGroup(key, kids) { return [key, bJoin(kids), kids]; }
const B_PLACES = [["bt.p.head", ["INVTYPE_HEAD"]], ["bt.p.shoulder", ["INVTYPE_SHOULDER"]], ["bt.p.chest", ["INVTYPE_CHEST", "INVTYPE_ROBE"]],
  ["bt.p.waist", ["INVTYPE_WAIST"]], ["bt.p.legs", ["INVTYPE_LEGS"]], ["bt.p.feet", ["INVTYPE_FEET"]], ["bt.p.wrist", ["INVTYPE_WRIST"]], ["bt.p.hands", ["INVTYPE_HAND"]]];
function bArmor(s) { return ["bt.4." + s, "4." + s + ".", B_PLACES.map(([key, places]) => [key, places.map((e) => "4." + s + "." + e).join(",")])]; }
function bTree() {
  const weapons = [bGroup("bt.w.one", bLeaves(2, [0, 4, 7, 15, 13, 19])), bGroup("bt.w.two", bLeaves(2, [1, 5, 8, 6, 10])),
    bGroup("bt.w.ranged", bLeaves(2, [2, 18, 3, 16])), bGroup("bt.w.misc", bLeaves(2, [20, 14]))];
  const armorMisc = [bLeaf(4, 0, "INVTYPE_NECK"), bLeaf(4, 1, "INVTYPE_CLOAK"), bLeaf(4, 0, "INVTYPE_FINGER"), bLeaf(4, 0, "INVTYPE_TRINKET"),
    bLeaf(4, 0, "INVTYPE_HOLDABLE"), bLeaf(4, 6), bLeaf(4, 0, "INVTYPE_BODY")];
  const armor = [bArmor(4), bArmor(3), bArmor(2), bArmor(1), bGroup("bt.a.relic", bLeaves(4, [8, 7, 9])),
    // (as in the game: all of the misc subclass, and cloaks, which are cloth by subclass)
    ["bt.a.misc", "4.0.,4.6.,4.1.INVTYPE_CLOAK", armorMisc]];
  const bags = [bGroup("bt.b.standard", bLeaves(1, [0, 1])), bGroup("bt.b.ammo", bLeaves(11, [2, 3])),
    bGroup("bt.b.reagent", bLeaves(1, [2, 3, 4, 6, 7, 9, 10, 11]))];
  const consumable = bLeaves(0, [1, 2, 3, 4, 5, 7, 8, 0]).concat([bGroup("bt.0.enh", bLeaves(0, [6, 15]))]);
  return [
    ["bt.2", "2..", weapons], ["bt.4", "4..", armor], ["bt.bags", "1..,11..", bags], ["bt.0", "0..", consumable],
    ["bt.7", "7..", []], ["bt.6", "6..", bLeaves(6, [2, 3])], ["bt.9", "9..", bLeaves(9, [1, 2, 3, 4, 5, 6, 7, 8])], ["bt.12", "12..", []],
    ["bt.15", "15..", bLeaves(15, [0, 1, 2, 3, 4, 5])]];
}
// (the counts as the answer gives them: "class.sub.equip" -> listed items)
function bCounted(g) {
  return Object.entries(g.counts || {}).filter(([key]) => key !== "none").map(([key, n]) => {
    const [c, s, e] = key.split(".");
    return {c: c, s: s, e: e || "", n: n};
  });
}
function bMatches(conds, x) {
  return conds.split(",").some((one) => {
    const [c, s, e] = one.split(".");
    return c === x.c && (!s || s === x.s) && (!e || e === x.e);
  });
}
function bCount(counted, conds) { return counted.reduce((sum, x) => sum + (bMatches(conds, x) ? x.n : 0), 0); }
// the tree with what the hand-made one leaves out added: other subclasses of its classes (under their class,
// last; book last of the recipes) and other classes (after them), both by the game's names
function bFull(g) {
  const tree = bTree(), counted = bCounted(g);
  const covered = (x) => tree.some((top) => (top[2] || []).some(function inside(n) { return bMatches(n[1], x) || (n[2] || []).some(inside); }));
  for (const top of tree) {
    if (top[0] === "bt.12") continue;  // (quest items: one node)
    const classes = top[1].split(",").map((one) => one.split(".")[0]);
    const extra = new Set(counted.filter((x) => classes.includes(x.c) && !covered(x)).map((x) => x.c + "." + x.s));
    if (top[0] === "bt.9") extra.delete("9.0");
    const leaves = [...extra].sort((a, b) => a.split(".")[1] - b.split(".")[1]).map((cs) => ["bt." + cs, cs + "."]);
    if (top[0] === "bt.9") leaves.push(bLeaf(9, 0));  // (the books last)
    top[2] = top[2].concat(leaves);
  }
  const hand = new Set(tree.flatMap((top) => top[1].split(",").map((one) => one.split(".")[0])));
  const others = [...new Set(counted.map((x) => x.c))].filter((c) => !hand.has(c)).sort((a, b) => a - b);
  return tree.concat(others.map((c) => ["bt." + c, c + "..", []]));
}
// a node's name: the page's own words, else the game's (as text), else "Class N" / "Subclass N"
function bName(key, g) {
  if (has(key)) return t(key);
  const cs = key.slice(3).split(".");
  const names = (g && g.names) || {};
  const game = names[cs.slice(0, 2).join(".")];
  if (typeof game === "string" && game) return game;
  return cs.length > 1 ? t("b.sub.n", cs[1]) : t("b.class.n", cs[0]);
}
function bParams() { return new URLSearchParams(location.hash.slice(1).split("?")[1] || ""); }
// the search as asked: the address's fields, the defaults where it has none
function bAsked() {
  const p = bParams(), asked = {};
  for (const name of B_FIELDS) if (p.has(name)) asked[name] = p.get(name).slice(0, FIGURES.browse_field);
  return asked;
}
// a changed search into the address: a click a step back can undo (push), a typed letter none
function bSet(changes, push) {
  const asked = Object.assign(bAsked(), changes);
  if (!("page" in changes)) delete asked.page;
  const p = new URLSearchParams();
  for (const name of B_FIELDS) if (asked[name] !== undefined && asked[name] !== null && asked[name] !== "") p.set(name, asked[name]);
  const hash = "#items" + (p.toString() ? "?" + p.toString() : "");
  if (push) location.hash = hash;
  else { history.replaceState(null, "", hash); showView(); }
}
function showBrowse() {
  const p = bParams(), h = chosen(), there = h ? h.key : "";
  p.delete("house");
  const query = new URLSearchParams();
  for (const name of B_FIELDS) if (p.has(name)) query.set(name, p.get(name));
  if (there) query.set("house", there);
  const asked = query.toString() + "@" + readMark();
  fillForm();
  if (asked === browseAsked) return;
  loadBrowse(query.toString(), asked);
}
async function loadBrowse(query, asked) {
  browseAsked = asked;
  browseAsking = true;
  renderBrowse();
  let told;
  try {
    told = await getJson("/browse" + (query ? "?" + query : ""));
  } catch (error) {
    told = {problem: "noanswer"};
  }
  if (browseAsked !== asked) return;  // (another was asked for meanwhile)
  browseAsking = false;
  browseGot = told;
  renderBrowse();
}
// the form as the address says (a field being typed in is left alone)
function fillForm() {
  const a = bAsked();
  for (const name of ["q", "lmin", "lmax", "pmin", "pmax", "gone"]) {
    const box = $("b-" + name);
    if (document.activeElement !== box) box.value = a[name] || "";
  }
  $("b-now").checked = a.now !== "0";
  $("b-deal").checked = a.deal === "1";
  const on = a.r === undefined ? null : a.r.split(",");
  for (const q of B_QUALITIES) $("b-r" + q).checked = on === null || on.includes(String(q));
}
function bRarity() {
  const box = $("b-rarity");
  for (const old of box.querySelectorAll("label")) old.remove();
  for (const q of B_QUALITIES) {
    const label = el("label", null, null, box), check = el("input", null, null, label);
    check.type = "checkbox";
    check.id = "b-r" + q;
    check.checked = true;
    label.append(" ");
    // (its word put anew with the page's language, as every data-t)
    el("span", "q" + q, t("b.r." + q), label).dataset.t = "b.r." + q;
    check.addEventListener("change", () => {
      const on = B_QUALITIES.filter((x) => $("b-r" + x).checked);
      // (all on: no filter; none on: "none", which nothing of a known rarity passes)
      bSet({r: on.length === B_QUALITIES.length ? "" : on.length ? on.join(",") : "none"}, true);
    });
  }
}
function browseHooks() {
  bRarity();
  for (const name of ["q", "lmin", "lmax", "pmin", "pmax", "gone"]) {
    $("b-" + name).addEventListener("input", () => {
      clearTimeout(searchTimer);
      searchTimer = setTimeout(() => bSet({[name]: $("b-" + name).value.trim()}, false), 350);
    });
  }
  $("b-now").addEventListener("change", () => bSet({now: $("b-now").checked ? "" : "0"}, true));
  $("b-deal").addEventListener("change", () => bSet({deal: $("b-deal").checked ? "1" : ""}, true));
  $("b-reset").addEventListener("click", () => { location.hash = "#items"; });
  // (the tab "Search" comes back to this session's last search, its filters, sort and page; "Clear filters" to the plain list)
  $("i-tab-search").addEventListener("click", (event) => { event.preventDefault(); location.hash = lastBrowse; });
  $("b-form").addEventListener("submit", (event) => event.preventDefault());
}
function bTreeDraw(g) {
  const box = emptied("b-tree"), a = bAsked(), chosenK = a.k || "", counted = bCounted(g);
  const all = Object.values(g.counts || {}).reduce((sum, n) => sum + n, 0);
  const node = (label, conds, n, depth) => {
    const b = el("button", "l" + depth + (conds === chosenK ? " on" : ""), label + " ", box);
    b.type = "button";
    if (conds === chosenK) b.setAttribute("aria-current", "true");
    el("span", "n", "(" + num(n) + ")", b);
    b.addEventListener("click", () => bSet({k: conds}, true));
  };
  node(t("b.all"), "", all, 0);
  // (a node's kids shown while it or one under it is chosen; nodes without a listed item left out)
  const draw = (n, depth) => {
    const count = bCount(counted, n[1]);
    if (!count) return;
    node(bName(n[0], g), n[1], count, depth);
    const kids = n[2] || [];
    const open = n[1] === chosenK || kids.some(function under(k) { return k[1] === chosenK || (k[2] || []).some(under); });
    if (open) for (const k of kids) draw(k, depth + 1);
  };
  for (const top of bFull(g)) draw(top, 0);
  if (g.counts && g.counts.none) node(t("b.none"), "none", g.counts.none, 0);
}
function bSortHead(tr, key, label, title, cls) {
  const a = bAsked(), sort = a.sort || "gone", dir = a.dir || "desc";
  const th = el("th", cls || null, null, tr), b = el("button", null, label + (sort === key ? (dir === "asc" ? " \\u25b2" : " \\u25bc") : ""), th);
  b.type = "button";
  if (title) th.title = title;
  if (sort === key) th.setAttribute("aria-sort", dir === "asc" ? "ascending" : "descending");
  // (another column: its natural way first, names from A, figures from the most)
  b.addEventListener("click", () => bSet(sort === key ? {sort: key, dir: dir === "asc" ? "desc" : "asc"} : {sort: key, dir: key === "name" ? "asc" : "desc"}, true));
}
function renderBrowse() {
  const g = browseGot, status = $("b-status"), hints = emptied("b-hints"), box = emptied("b-table"), pages = emptied("b-pages"), banner = $("b-note");
  status.textContent = browseAsking || !g ? t("i.loading") : "";
  banner.hidden = true;
  if (!g) { emptied("b-tree"); return; }
  if (g.problem) {
    banner.hidden = false;
    banner.textContent = t("i.p." + g.problem);
    if (again(g)) { banner.append(" "); tryAgain(banner, () => { browseAsked = null; showBrowse(); }); }
    return;
  }
  bTreeDraw(g);
  if (!browseAsking) status.textContent = tn("b.total", g.total, num(g.total));
  if (g.kindless) note(hints, tn("b.kindless", g.kindless, num(g.kindless)));
  if (g.unknown_left) note(hints, tn("b.unknown", g.unknown_left, num(g.unknown_left)));
  note(hints, g.at ? t("b.stand", when(g.at)) : t("b.nolists"));
  // (Retail: no name for any item shown yet: how names come)
  if (retail() && g.rows.length && !g.rows.some((r) => r.name)) note(hints, t("retail.names"));
  const a = bAsked();
  if (!g.rows.length) {
    note(box, t("b.none.found"));
    if (/^\\d{1,10}$/.test((a.q || "").trim())) itemButton(el("p", null, null, box), a.q.trim(), t("b.open", a.q.trim()));
    return;
  }
  const tab = el("table", null, null, box), head = el("tr", null, null, tab);
  bSortHead(head, "name", t("b.h.name"));
  bSortHead(head, "level", t("b.h.level"), null, "num");
  bSortHead(head, "low", t("b.h.low"), null, "num");
  bSortHead(head, "market", t("b.h.market"), null, "num");
  bSortHead(head, "dev", t("b.h.dev"), t("b.h.dev.title"), "num");
  bSortHead(head, "units", t("b.h.units"), null, "num");
  bSortHead(head, "gone", t("b.h.gone"), null, "num");
  for (const r of g.rows) {
    const tr = el("tr", null, null, tab), first = el("td", null, null, tr);
    const b = itemButton(first, r.id, r.name || t("item.id", r.id));
    if (r.quality !== null && r.quality !== undefined) b.classList.add("q" + r.quality);
    if (r.deal) el("span", "tag", t("b.deal"), first);
    if (r.variants) {
      // (listed by its endings only: the cheapest's figures, said so, with the why in the title)
      const said = el("span", "dim small", " " + tn(r.cheapest ? "b.variants.cheapest" : "b.variants", r.variants, num(r.variants)), first);
      if (r.cheapest) said.title = t("b.variants.cheapest.title");
    }
    el("td", "num", r.level === null || r.level === undefined ? "?" : r.level === 0 ? "" : String(r.level), tr);
    el("td", "num", r.listed ? coins(r.low) : "\\u2013", tr);
    el("td", "num", r.listed ? coins(r.market) : "\\u2013", tr);
    el("td", "num", pct(r.dev), tr);
    el("td", "num", num(r.units), tr);
    el("td", "num", r.gone === null || r.gone === undefined ? "\\u2013" : num(r.gone, 1), tr);
  }
  if (g.pages > 1) {
    const back = el("button", null, t("b.back"), pages), on = el("button", null, t("b.next"), pages);
    back.type = on.type = "button";
    pages.insertBefore(el("span", null, t("b.page", num(g.page), num(g.pages))), on);
    back.disabled = g.page <= 1;
    on.disabled = g.page >= g.pages;
    back.addEventListener("click", () => bSet({page: String(g.page - 1)}, true));
    on.addEventListener("click", () => bSet({page: String(g.page + 1)}, true));
  }
}
// The Flips view (GET /flips: mcp_server.ItemPages.flips, the jump log of jumps.py at the chosen house): what
// runs and since when the log is written, the jumps running now, the candidates to stock and the whole log,
// those two sorted by their heads, pages of 50. Their order and pages stand in the address
// (#flips?csort=…&lpage=2); the server checks every value (one not as it should be: the default). Names of
// items are put in as text.
let flipsGot = null, flipsAsked = null;
const F_FIELDS = ["csort", "cdir", "cpage", "lsort", "ldir", "lpage"];
function fAsked() {
  const p = new URLSearchParams(location.hash.slice(1).split("?")[1] || ""), asked = {};
  for (const name of F_FIELDS) if (p.has(name)) asked[name] = p.get(name).slice(0, FIGURES.flip_field);
  return asked;
}
// a changed order or page into the address (a step back undoes it)
function fSet(changes) {
  const asked = Object.assign(fAsked(), changes), p = new URLSearchParams();
  for (const name of F_FIELDS) if (asked[name] !== undefined && asked[name] !== null && asked[name] !== "") p.set(name, asked[name]);
  location.hash = "#flips" + (p.toString() ? "?" + p.toString() : "");
}
function showFlips() {
  const a = fAsked(), h = chosen(), query = new URLSearchParams();
  // (only what such a value can be is sent on: anything else in the address gives the default)
  for (const name of F_FIELDS) if (a[name] && /^[a-z0-9]{1,12}$/.test(a[name])) query.set(name, a[name]);
  if (h) query.set("house", h.key);
  const asked = query.toString() + "@" + readMark();
  if (asked === flipsAsked) return;
  loadFlips(query.toString(), asked);
}
async function loadFlips(query, asked) {
  flipsAsked = asked;
  let told;
  try {
    told = await getJson("/flips" + (query ? "?" + query : ""));
  } catch (error) {
    told = {problem: "noanswer"};
  }
  if (flipsAsked !== asked) return;  // (another was asked for meanwhile)
  flipsGot = told;
  renderFlips();
}
function dateOf(at) { return new Date(at * 1000).toLocaleDateString(locale(), {month: "short", day: "numeric"}); }
// a jump's time: a coarse one's as its UTC day (its whole days are UTC days), any other's as its time here
function fWhen(at, coarse) { return coarse ? dayLabel(Math.floor(at / 86400)) : when(at); }
// a length of time as the log says it: minutes, hours, from two days on days (a coarse jump's always in days)
function fDuration(seconds, coarse) {
  if (seconds === null || seconds === undefined) return "\\u2013";
  if (coarse || seconds >= 172800) {
    const d = Math.max(1, Math.round(seconds / 86400));
    return tn("f.dur.d", d, num(d));
  }
  if (seconds < 3600) return t("f.dur.min", num(Math.max(1, Math.round(seconds / 60))));
  return t("f.dur.h", num(seconds / 3600, 1));
}
function fSortHead(tr, part, key, label, title, cls) {
  const a = fAsked(), sort = a[part + "sort"] || (part === "c" ? "potential" : "start"), dir = a[part + "dir"] || "desc";
  const th = el("th", cls || null, null, tr), b = el("button", null, label + (sort === key ? (dir === "asc" ? " \\u25b2" : " \\u25bc") : ""), th);
  b.type = "button";
  if (title) th.title = title;
  if (sort === key) th.setAttribute("aria-sort", dir === "asc" ? "ascending" : "descending");
  // (another column: its natural way first, names from A, figures from the most; the first page)
  b.addEventListener("click", () => fSet(sort === key ? {[part + "sort"]: key, [part + "dir"]: dir === "asc" ? "desc" : "asc", [part + "page"]: ""}
    : {[part + "sort"]: key, [part + "dir"]: key === "name" ? "asc" : "desc", [part + "page"]: ""}));
}
function fPages(box, part, g) {
  if (g.pages <= 1) return;
  const back = el("button", null, t("b.back"), box), on = el("button", null, t("b.next"), box);
  back.type = on.type = "button";
  box.insertBefore(el("span", null, t("b.page", num(g.page), num(g.pages))), on);
  back.disabled = g.page <= 1;
  on.disabled = g.page >= g.pages;
  back.addEventListener("click", () => fSet({[part + "page"]: String(g.page - 1)}));
  on.addEventListener("click", () => fSet({[part + "page"]: String(g.page + 1)}));
}
// a row's first cell: the item's button (its name as text)
function fItem(tr, r) {
  const td = el("td", null, null, tr);
  itemButton(td, r.id, r.name || t("item.id", r.id));
  return td;
}
function fTag(td, key) { el("span", "tag tag-info", t(key), td).title = t(key + ".title"); }
function renderFlips() {
  const g = flipsGot, head = emptied("f-head"), running = emptied("f-running"), cands = emptied("f-cands"), log = emptied("f-log");
  const cpages = emptied("f-cpages"), lpages = emptied("f-lpages"), banner = $("f-note");
  banner.hidden = true;
  $("f-stand").textContent = "";
  if (!g) { note(head, t("i.loading")); return; }
  if (g.problem) {
    banner.hidden = false;
    banner.textContent = t("i.p." + g.problem);
    if (again(g)) { banner.append(" "); tryAgain(banner, () => { flipsAsked = null; showFlips(); }); }
    return;
  }
  // (what runs now, how far back the log reaches and, while it lies ahead, from when it is whole; the
  // longer bound in its title. While it is built the first time: that alone, and the two sections wait)
  const n = g.running.length, m = g.mark;
  if (g.building && m) {
    el("p", null, t("f.build", num(m.read), num(m.total)), head);
    note(running, t("f.wait"));
  } else {
    const top = el("p", null, n ? tn("f.running.n", n, num(n)) : t("f.running.none"), head);
    if (m) {
      top.append(" " + t("f.since", dateOf(m.begin)));
      const full = m.begin + FIGURES.flip_window * 86400, longer = m.begin + FIGURES.flip_days * 86400;
      if (full > now()) top.append(" " + t("f.since.full", dateOf(full)));
      if (longer > now()) top.title = t("f.since.title", dateOf(longer));
    } else top.append(" " + t("f.since.none"));
  }
  if (n) {
    const tab = el("table", null, null, running), tr = el("tr", null, null, tab);
    el("th", null, t("i.h.item"), tr);
    el("th", "num", t("f.c.factor"), tr);
    el("th", null, t("f.c.since"), tr);
    el("th", "num", t("f.c.base"), tr).title = t("f.c.base.title");
    el("th", "num", t("f.c.price"), tr);
    el("th", "num", t("f.c.held"), tr);
    for (const r of g.running) {
      const row = el("tr", null, null, tab), first = fItem(row, r);
      // (one the addon would not call a jump now: why, muted)
      if (r.note) el("span", "dim small", " " + t("f.note." + r.note), first);
      el("td", "num", r.factor === null ? "\\u2013" : t("f.x", num(r.factor)), row);
      el("td", "when", fWhen(r.since, r.coarse), row);
      el("td", "num", coins(r.base), row);
      el("td", "num", r.price === null ? "\\u2013" : coins(r.price), row);
      el("td", "num", r.held ? num(r.held) : "", row);
    }
  }
  const c = g.candidates;
  if (g.building) note(cands, t("f.wait"));
  else if (!c.total) note(cands, t("f.cands.none"));
  else {
    const tab = el("table", null, null, cands), tr = el("tr", null, null, tab);
    fSortHead(tr, "c", "name", t("i.h.item"));
    fSortHead(tr, "c", "j30", t("f.c.j30"), null, "num");
    fSortHead(tr, "c", "j90", t("f.c.j90"), null, "num");
    fSortHead(tr, "c", "factor", t("f.c.tfactor"), null, "num");
    fSortHead(tr, "c", "hours", t("f.c.thours"), null, "num");
    fSortHead(tr, "c", "last", t("f.c.last"));
    fSortHead(tr, "c", "dev", t("f.c.dev"), t("f.c.base.title"), "num");
    fSortHead(tr, "c", "gone", t("b.h.gone"), null, "num");
    fSortHead(tr, "c", "potential", t("f.c.potential"), t("f.c.potential.title"), "num");
    fSortHead(tr, "c", "buy", t("f.c.buy"), t("f.c.buy.title"), "num");
    fSortHead(tr, "c", "held", t("f.c.held"), null, "num");
    for (const r of c.rows) {
      const row = el("tr", null, null, tab);
      fItem(row, r);
      el("td", "num", num(r.j30), row);
      el("td", "num", num(r.j90), row);
      el("td", "num", t("f.x", num(r.factor, 1)), row);
      el("td", "num", fDuration(r.hours * 3600), row);
      el("td", "when", dateOf(r.last), row);
      el("td", "num", pct(r.dev), row).title = coins(r.price) + " / " + coins(r.base);
      el("td", "num", r.gone === null ? "\\u2013" : num(r.gone, 1), row);
      el("td", "num", r.potential === null ? "\\u2013" : num(r.potential), row);
      el("td", "num", r.buy === null ? "\\u2013" : num(r.buy), row);
      el("td", "num", r.held ? num(r.held) : "", row);
    }
    if (c.rows.some((r) => r.potential === null)) note(cands, t("f.pot.few"));
    if (!g.gold_known) note(cands, t("f.buy.nogold"));
  }
  fPages(cpages, "c", c);
  const l = g.log;
  if (!l.total) note(log, t("f.log.none"));
  else {
    const tab = el("table", null, null, log), tr = el("tr", null, null, tab);
    fSortHead(tr, "l", "name", t("i.h.item"));
    fSortHead(tr, "l", "start", t("f.c.start"));
    fSortHead(tr, "l", "end", t("f.c.end"));
    fSortHead(tr, "l", "hours", t("f.c.hours"), null, "num");
    fSortHead(tr, "l", "base", t("f.c.base"), t("f.c.base.title"), "num");
    fSortHead(tr, "l", "peak", t("f.c.peak"), null, "num");
    fSortHead(tr, "l", "factor", t("f.c.factor"), null, "num");
    fSortHead(tr, "l", "before", t("f.c.before"), null, "num");
    fSortHead(tr, "l", "low", t("f.c.low"), null, "num");
    fSortHead(tr, "l", "looks", t("f.c.looks"), t("f.c.looks.title"), "num");
    for (const r of l.rows) {
      const row = el("tr", null, null, tab), first = fItem(row, r);
      if (r.coarse) fTag(first, "f.tag.coarse");
      if (r.level) fTag(first, "f.tag.level");
      el("td", "when", fWhen(r.start, r.coarse), row);
      el("td", "when", r.running ? t("f.end.running") : fWhen(r.end, r.coarse), row);
      el("td", "num", r.looks > 1 || r.coarse ? fDuration(r.hours * 3600, r.coarse) : "\\u2013", row);
      el("td", "num", coins(r.base), row);
      el("td", "num", coins(r.peak), row);
      el("td", "num", r.factor === null ? "\\u2013" : t("f.x", num(r.factor)), row);
      el("td", "num", r.before === null ? "\\u2013" : num(r.before), row);
      el("td", "num", r.low === null ? "\\u2013" : num(r.low), row);
      el("td", "num", num(r.looks), row);
    }
  }
  fPages(lpages, "l", l);
  $("f-stand").textContent = g.at ? t("b.stand", when(g.at)) : t("b.nolists");
}
// The item's price history (its page's chart; c: the answer's chart, mcp_server.item_chart): four stretches,
// the one chosen kept while the page is open, for every item (itemStretch): the last 24 hours by clock hour
// and the last 7 days by block of six hours (the middle market of the lists in it as the line, their lowest
// to highest market as a pale band, the units below; an hour or block without a list a gap), the 30 days as
// before (the item tool's days), and every day value held where more than 30 are (all). Times by this
// computer's clock, the browser's as the companion's.
let itemStretch = "30";
function itemHistory(box, m, c, usual) {
  box.replaceChildren();
  const held = c && c.days ? c.days : [];
  const all = held.length > 30;
  // (all chosen on an item with fewer days: its 30, the choice kept for the next item)
  const chosen = itemStretch === "all" && !all ? "30" : itemStretch;
  const bar = el("div", "stretch", null, box);
  for (const [key, word] of [["hours", "i.range.hours"], ["blocks", "i.range.blocks"], ["30", "i.range.days"], ["all", "i.range.all"]]) {
    if (key === "all" && !all) continue;
    const button = el("button", chosen === key ? "on" : null, t(word), bar);
    button.type = "button";
    button.setAttribute("aria-pressed", String(chosen === key));
    if (key === "all") button.title = t("i.range.all.tip", num(held.length));
    button.addEventListener("click", () => { itemStretch = key; itemHistory(box, m, c, usual); });
  }
  const base = usual ? {value: usual, label: t("i.usual")} : undefined;
  if (chosen === "hours" || chosen === "blocks") {
    const hourly = chosen === "hours";
    // (no chart data, an item before any list: no place, so "too little" with 0)
    const n = !c ? 0 : hourly ? FIGURES.fine_hours : c.bounds ? c.bounds.length - 1 : 0;
    const starts = [];
    for (let i = 0; i < n; i++) starts.push(hourly ? c.hours_from + i * 3600 : c.bounds[i]);
    const found = new Map(((c && (hourly ? c.hours : c.blocks)) || []).map((x) => [hourly ? x.at : x.start, x]));
    const rows = starts.map((s) => found.get(s) || null);
    const count = rows.filter((x) => x).length;
    if (count < 2) {
      note(box, t(hourly ? "i.fine.few.hours" : "i.fine.few.blocks", count) + (!hourly && c && c.filling ? " " + t("i.fine.filling") : ""));
      return;
    }
    const label = (i) => hourly ? clockTime(starts[i]) : blockLabel(starts[i], c.bounds[i + 1]);
    const tip = (i) => rows[i] ? [t("i.band", coins(rows[i].low), coins(rows[i].high)), t("i.lists", num(rows[i].lists))] : [];
    lineChart(el("div", null, null, box), 0, [{values: rows.map((x) => x ? x.market : null), label: t("i.market")}], coins, base, coins,
      {label, tip, band: {lo: rows.map((x) => x ? x.low : null), hi: rows.map((x) => x ? x.high : null)}});
    note(box, t(hourly ? "i.fine.line.hours" : "i.fine.line.blocks")).className = "dim small";
    if (!hourly && c.filling) note(box, t("i.fine.filling")).className = "dim small";
    el("h3", null, t("i.units"), box);
    lineChart(el("div", null, null, box), 0, [{values: rows.map((x) => x ? x.units : null), label: t("i.units")}], (x) => num(x), undefined, undefined, {label});
    return;
  }
  // (the days: the item tool's 30 as before, or every one held; day numbers either way)
  const days = chosen === "all" ? held.map((x) => ({day: x.day, market: x.market, lowest: x.low, units: x.units}))
    : (m.daily_history || []).map((x) => ({day: dayNumber(x.day), market: x.market, lowest: x.lowest, units: x.units}));
  if (!days.length) { note(box, t("i.history.none")); return; }
  const first = days[0].day, n = days[days.length - 1].day - first + 1;
  const markets = new Array(n).fill(null), lows = new Array(n).fill(null), counts = new Array(n).fill(null);
  for (const x of days) {
    const i = x.day - first;
    markets[i] = x.market || null;
    lows[i] = x.lowest || null;
    counts[i] = x.units;
  }
  lineChart(el("div", null, null, box), first, [{values: markets, label: t("i.market")}, {values: lows, label: t("i.lowest")}], coins, base, coins);
  el("h3", null, t("i.units"), box);
  lineChart(el("div", null, null, box), first, [{values: counts, label: t("i.units")}], (x) => num(x));
}
// a time's clock hour ("14:00") and a block of the day ("Mo 06–12 Uhr": from its start to the next block's, so a
// change of summer time reads right; one ending at midnight ends at 24), by this computer's clock
function clockTime(at) { return new Date(at * 1000).toLocaleTimeString(locale(), {hour: "2-digit", minute: "2-digit"}); }
function blockLabel(start, next) {
  const from = new Date(start * 1000), to = new Date(next * 1000);
  const day = from.toLocaleDateString(locale(), {weekday: "short"}).replace(/\\.$/, "");
  const two = (h) => String(h).padStart(2, "0");
  return t("i.block", day, two(from.getHours()), two(to.getHours() || 24));
}
// The item's jumps at the house (the jump log): the newest, and from FIGURES.jump_pattern counted jumps of single
// lists the weekdays and hours they mostly start at, by this computer's clock (worked out by the companion)
function itemJumps(body, j) {
  el("h2", null, t("j.head"), body);
  if (!j || !j.rows.length) { note(body, t("j.none")); return; }
  table(body, [t("f.c.start"), [t("f.c.hours"), "num"], [t("f.c.factor"), "num"], [t("f.c.base"), "num"], [t("f.c.peak"), "num"], [t("f.c.looks"), "num"]],
    j.rows.map((r) => ({cells: [
      [fWhen(r.start, r.coarse) + (r.running ? " (" + t("f.end.running") + ")" : "") + (r.coarse ? " \\u00b7 " + t("f.tag.coarse") : "")
        + (r.level ? " \\u00b7 " + t("f.tag.level") : ""), "when"],
      [r.looks > 1 || r.coarse ? fDuration(r.hours * 3600, r.coarse) : "\\u2013", "num"], [r.factor === null ? "\\u2013" : t("f.x", num(r.factor)), "num"],
      [coins(r.base), "num"], [coins(r.peak), "num"], [num(r.looks), "num"]]})));
  // (the weekdays and the window as the companion worked them out, jumps.pattern: the game is told the same)
  const p = j.pattern;
  if (!p) { note(body, t("j.few")); return; }
  const days = Array.isArray(p.days) ? p.days.filter((wd) => Number.isInteger(wd) && wd >= 1 && wd <= 7) : [];
  el("p", null, days.length ? t("j.days", days.map((wd) => onWeekdays(wd)).join(t("j.and"))) : t("j.days.none"), body);
  const from = Number.isInteger(p.from) && p.from >= 0 && p.from <= 23 ? p.from : null;
  el("p", null, from === null ? t("j.hours.none") : t("j.hours", pad(from) + ":00", pad((from + 6) % 24) + ":00"), body);
}
function itemsNote(p) {
  const box = $("i-note");
  box.hidden = !p;
  box.textContent = p ? t("i.p." + p) : "";
  // (the tries used up: a button beside the sentence that asks anew)
  if (p && again(itemsGot) && !itemsRetry) { box.append(" "); tryAgain(box, itemsAgain); }
}
function renderItems() {
  const g = itemsGot, gold = emptied("i-gold"), chars = emptied("i-chars"), mine = emptied("i-mine");
  if (!itemsMine()) { itemsNote(null); renderBrowse(); return; }
  // (what the characters hold comes of the game's saved file: Retail's follows later)
  if (retail()) { itemsNote(null); note(mine, t("retail.later")); return; }
  if (!g) { itemsNote(null); note(mine, t("i.loading")); return; }
  itemsNote(g.problem);
  if (g.problem) return;
  if (!g.characters.length) { note(mine, t("i.first")); return; }
  // (the gold first, all characters' and each's, with how old its reading is)
  figure(gold, t("i.gold"), coins(g.gold), tn("i.gold.sub", g.characters.length, g.characters.length));
  for (const c of g.characters) figure(gold, charName(c), coins(c.gold), t("i.asof", ago(c.at)));
  table(chars, [t("i.h.char"), [t("i.h.gold"), "num"], t("i.h.written"), t("i.h.bank"), [t("i.h.lines"), "num"]], g.characters.map((c) => ({cells: [
    charName(c), [coins(c.gold), "num"], ago(c.at) + (c.items_at && c.items_at !== c.at ? " \\u00b7 " + t("i.items.asof", ago(c.items_at)) : ""),
    c.bank_at ? ago(c.bank_at) : t("i.bank.never"), [num(c.lines), "num"]]})));
  for (const c of g.characters) if (c.left > 0) note(chars, t("i.left", t("i.char", c.character), num(c.left)));
  const held = g.mine.filter((r) => r.units > 0), watched = g.mine.filter((r) => r.units === 0);
  const several = new Set(g.mine.map((r) => r.house)).size > 1;
  const houseCell = (r) => several ? [r.house || "\\u2013"] : [];
  el("h3", null, t("i.held.list"), mine);
  if (!held.length) note(mine, t("i.mine.none"));
  else itemTable(mine, [t("i.h.item")].concat(several ? [t("i.h.house")] : [], [[t("i.h.bags"), "num"], [t("i.h.bankunits"), "num"],
    [t("i.h.auctions"), "num"], [t("i.h.worth"), "num"], t("i.h.verdict"), t("i.h.ai")]), held.map((r) => ({id: r.key.split(":")[0], name: r.name || item(r.key),
    cells: houseCell(r).concat([[r.bags ? num(r.bags) : "", "num"], [r.bank ? num(r.bank) : "", "num"], [r.auctions ? num(r.auctions) : "", "num"],
      [r.worth === null ? "\\u2013" : coins(r.worth), "num"], verdictWord(r.verdict), r.advice_at ? when(r.advice_at) : ""])})));
  if (watched.length) {
    el("h3", null, t("i.watched"), mine);
    itemTable(mine, [t("i.h.item")].concat(several ? [t("i.h.house")] : [], [t("i.h.verdict"), t("i.h.ai")]),
      watched.map((r) => ({id: r.key.split(":")[0], name: r.name || item(r.key),
        cells: houseCell(r).concat([verdictWord(r.verdict), r.advice_at ? when(r.advice_at) : ""])})));
  }
}
function dayNumber(text) { return Math.round(Date.parse(text + "T00:00:00Z") / 86400000); }
// The item's AI recommendation: the one kept (its date and model, the long form, the short one as the
// game shows it, why it differs, the addon's verdict it was given, Remove), and the button that gets one
// with what it costs and this month's count, the run while it goes on (round, calls, since, Stop), and
// a problem in a plain sentence. The AI's own state is the poll's (state.ai). Drawn anew only when what
// it shows changed (aiSign: the recommendation, the run's state, month and cap, the sentence, the
// language): the buttons stay the same elements between polls; while a run is on only the status line
// changes, in place. A problem's sentence belongs to the item and house it was said for (itemAiSaid).
let itemAiBox = null;
const itemAiSaid = {};
function aiKey(d) { return d.id + "@" + d.house; }
function aiRunning(d) {
  const a = state && state.ai, r = a && a.running;
  return {a, r, ours: !!(r && r.job === "item" && r.subject && r.subject.id === d.id && r.subject.house === d.house)};
}
function aiStatus(d) {
  const {r, ours} = aiRunning(d);
  return !r ? "" : ours ? (r.stopping ? t("ai.stopping") : t("ai.running", when(r.since), r.model, r.round, r.calls)) : t("i.ai.other");
}
function aiSign(d) {
  const {a, r, ours} = aiRunning(d), kept = d.advice;
  return JSON.stringify([lang, !!down, kept ? [kept.at, kept.model, kept.short] : null, a ? [a.month, a.cap] : null,
    r ? [ours, !!r.stopping] : null, itemAiSaid[aiKey(d)] || null]);
}
function fillItemAi(box, d) {
  if (retail()) { aiLater(box); return; }
  const sign = aiSign(d);
  // (drawn already with this sign: nothing else changed, the status line only, in place; a box drawn
  // without one, as where the AI view is not there, stays as it is)
  if (box.dataset.sign === sign && box.drawn) {
    if (box.status) box.status.textContent = aiStatus(d);
    return;
  }
  box.dataset.sign = sign;
  box.drawn = true;
  box.replaceChildren();
  box.status = null;
  const {a, r, ours} = aiRunning(d), kept = d.advice;
  if (kept) {
    el("p", "dim small", t("i.ai.when", when(kept.at), ago(kept.at), kept.model || "\\u2013"), box);
    el("p", "pre", kept.text, box);
    el("h3", null, t("i.ai.short"), box);
    el("p", null, kept.short, box);
    if (kept.differs) el("p", "small", t("i.ai.differs", kept.differs), box);
    const given = kept.addon || {};
    // (the craft verdict named only where there was one)
    el("p", "dim small", given.verdict || given.craft ? (given.craft ? t("i.ai.given.craft", verdictWord(given.verdict), t("i.c." + given.craft))
      : t("i.ai.given", verdictWord(given.verdict))) : t("i.ai.given.none"), box);
    const remove = el("button", null, t("i.ai.remove"), el("p", null, null, box));
    remove.type = "button";
    remove.disabled = !!down;
    remove.addEventListener("click", () => itemAct("itemclear", {id: d.id, house: d.house}, "i.ai.confirm", aiKey(d)));
  } else note(box, t("i.ai.none"));
  if (!a) { note(box, t("i.ai.off")); return; }
  note(box, t("i.ai.sent"));
  note(box, t("ai.cost") + " " + t("ai.month", a.month, a.cap));
  const row = el("p", null, null, box);
  const get = el("button", null, t("i.ai.get"), row);
  get.type = "button";
  get.disabled = !!down || !!r;
  get.addEventListener("click", () => itemAct("item", {id: d.id, house: d.house}, null, aiKey(d)));
  if (ours) {
    row.append(" ");
    const stop = el("button", null, t("ai.stop"), row);
    stop.type = "button";
    stop.disabled = !!down || r.stopping;
    stop.addEventListener("click", () => itemAct("stop", {}, null, aiKey(d)));
  }
  box.status = el("p", "dim small", aiStatus(d), box);
  const said = itemAiSaid[aiKey(d)];
  if (said) el("p", "ai-warn", t(...said), box);
}
// The item's research by the AI (the note kept per item ID): its text as it came (each part opening with
// its source), the demand word and who it is for, beside it the program's own turnover of the item where
// it has one (said as the program's figure), the sources as links (sourceLink, as the calendar's), when and
// by which model, without a web search or the game's values where so (and then the hint that a /reload
// brings them), Remove; the button that researches (anew), its run while it goes on, a problem's sentence.
let itemResearchBox = null;
function researchRunning(d) {
  const a = state && state.ai, r = a && a.running;
  return {a, r, ours: !!(r && r.job === "research" && r.subject && r.subject.id === d.id)};
}
function researchSign(d) {
  const {a, r, ours} = researchRunning(d), n = d.research;
  return JSON.stringify([lang, !!down, n ? [n.at, n.model, n.short] : null, a ? [a.month, a.cap] : null, r ? [ours, !!r.stopping] : null,
    itemAiSaid["r@" + d.id] || null]);
}
function researchStatus(d) {
  const {r, ours} = researchRunning(d);
  return !r ? "" : ours ? (r.stopping ? t("ai.stopping") : t("rs.running", when(r.since), r.model)) : t("i.ai.other");
}
// the program's own turnover of the item at the house shown, where it has one (units leaving the lists a day)
function researchTurnover(d) {
  const m = d.market || {};
  const week = m.units_a_day_last_week ? m.units_a_day_last_week["gone (sold, cancelled or run out)"] : null;
  const ah = m.forever_ah ? m.forever_ah.left_the_lists_a_day : null;
  return typeof week === "number" ? week : typeof ah === "number" ? ah : null;
}
// the three openings of a note's parts, by its language (companion.NOTE_PARTS)
const RESEARCH_OPENINGS = {de: ["Werte aus dem Spiel:", "Aus dem Netz:", "Einschätzung:"], en: ["From the game:", "From the web:", "Assessment:"]};
// (an AI part on a Retail realm's item: one sentence, drawn once)
function aiLater(box) {
  if (box.dataset.sign === "retail" && box.drawn) return;
  box.dataset.sign = "retail";
  box.drawn = true;
  box.replaceChildren();
  note(box, t("retail.ai"));
}
function fillResearch(box, d) {
  if (retail()) { aiLater(box); return; }
  const sign = researchSign(d);
  if (box.dataset.sign === sign && box.drawn) {
    if (box.status) box.status.textContent = researchStatus(d);
    return;
  }
  box.dataset.sign = sign;
  box.drawn = true;
  box.replaceChildren();
  box.status = null;
  const {a, r, ours} = researchRunning(d), n = d.research;
  if (n) {
    el("p", "dim small", t("rs.when", when(n.at), ago(n.at), n.model || "\\u2013") + (n.web ? "" : " " + t("rs.noweb"))
      + (n.facts ? "" : " " + t("rs.nofacts")), box);
    // (the text line by line; a line that is exactly one of the three openings a small label)
    const openings = RESEARCH_OPENINGS[n.language] || RESEARCH_OPENINGS.en;
    const text = el("div", null, null, box);
    for (const line of String(n.text).split("\\n")) el("p", openings.includes(line.trim()) ? "label small" : null, line, text);
    // (two lines: the demand as the AI says it, then the companion's own figure where it has one)
    el("p", null, t("rs.demand", t("rs.d." + n.demand)) + (n.for ? " \\u00b7 " + t("rs.for", n.for) : ""), box);
    const turnover = researchTurnover(d);
    if (turnover !== null) el("p", "dim small", t("rs.turnover", num(turnover, 1)), box);
    // (the endings, by their names from the game's facts (the ending's key where none is known), 20 at most)
    const named = {};
    for (const e of (d.facts && d.facts.endings) || []) {
      const at = String(e.key).indexOf(":");
      if (at > 0) named[String(e.key).slice(at + 1)] = e.name;
    }
    const endings = Object.entries(n.endings || {}).slice(0, 20);
    for (const fit of ["fit", "poor"]) {
      const these = endings.filter(([, f]) => f === fit).map(([k]) => named[k] || t("item.variant", d.id, k));
      if (these.length) el("p", "small", t("rs.endings." + fit, these.join(", ")), box);
    }
    if (n.sources && n.sources.length) {
      const line = el("p", "small", t("rs.sources") + " ", box);
      n.sources.forEach((s, i) => {
        if (i) line.append(", ");
        sourceLink(line, s.source, s.host);
      });
      if (!n.checked) el("span", "dim small", " " + t("c.notchecked"), line);
    }
    if (!n.facts) note(box, t("rs.reload"));
  } else note(box, t("rs.none"));
  if (!a) { note(box, t("i.ai.off")); return; }
  note(box, t("rs.sent"));
  note(box, t("ai.month", a.month, a.cap));
  // (one row of buttons under the note: research (again), remove, then the run's state)
  const row = el("p", null, null, box);
  const go = el("button", null, t(n ? "rs.again" : "rs.go"), row);
  go.type = "button";
  go.disabled = !!down || !!r;
  go.addEventListener("click", () => itemAct("research", {id: d.id}, null, "r@" + d.id));
  if (n) {
    row.append(" ");
    const remove = el("button", null, t("rs.remove"), row);
    remove.type = "button";
    remove.disabled = !!down;
    remove.addEventListener("click", () => itemAct("researchclear", {id: d.id}, "rs.confirm", "r@" + d.id));
  }
  if (ours) {
    row.append(" ");
    const stop = el("button", null, t("ai.stop"), row);
    stop.type = "button";
    stop.disabled = !!down || r.stopping;
    stop.addEventListener("click", () => itemAct("stop", {}, null, "r@" + d.id));
  }
  row.append(" ");
  box.status = el("span", "dim small", researchStatus(d), row);
  const said = itemAiSaid["r@" + d.id];
  if (said) el("p", "ai-warn", t(...said), box);
}
// a request of the item's AI part; its problem kept as the words' key (said in the page's language) for
// the item and house it was asked for (about), never under another
async function itemAct(action, body, asked, about) {
  if (asked && !confirm(t(asked))) return;
  delete itemAiSaid[about];
  try {
    const answer = await fetch("/ai/" + action, {method: "POST", headers: {"X-Companion-Token": token, "Content-Type": "application/json"},
      body: JSON.stringify(body)});
    if (!answer.ok) itemAiSaid[about] = ["note.notdone", answer.status];
    else {
      const told = await answer.json();
      if (told.problem) itemAiSaid[about] = [has("i.ai.p." + told.problem) ? "i.ai.p." + told.problem : "ai.problem." + told.problem];
    }
  } catch (error) {
    itemAiSaid[about] = ["note.noanswer"];
  }
  // (removed: the page asked anew; a run begun or a problem: the box drawn anew at the poll)
  if ((action === "itemclear" || action === "researchclear") && !itemAiSaid[about]) itemAsked = null;
  poll();
}
// The Calendar view (GET /calendar: the kept calendar, companion.read_calendar): the game's announced
// events in order of date, each with how far off it is, its kind, its certainty in words (a rumour
// marked), its source as a link whose text is its host, and "not checked" where the search reported no
// addresses; then the search's part: its button, its run, its notes. Everything put in as text.
let calGot = null, calMark = null, calAsking = false;
const calSaid = {list: null};
function calendarMark() { return state ? JSON.stringify(state.calendar) : null; }
async function loadCalendar() {
  if (calAsking) return;
  calAsking = true;
  const asked = calendarMark();
  calMark = asked;
  try {
    calGot = await getJson("/calendar");
  } catch (error) {
    calGot = {problem: "noanswer"};
  } finally {
    calAsking = false;
  }
  renderCalendar();
  // (the file's mark moved while the request was under way: asked once more)
  if (calendarMark() !== asked) loadCalendar();
}
function showCalendar() {
  // (asked anew when the file's mark moved, and at every poll while a problem stands)
  if (calGot === null || calMark !== calendarMark() || calGot.problem) loadCalendar();
}
// the last calendar search of the runs: its outcome's sentence, and for one that searched its counts
function lastSearch() {
  const runs = state && state.ai && state.ai.runs ? state.ai.runs : [];
  return runs.find((x) => x.job === "calendar" && x.outcome !== "running") || null;
}
// how far off a day is: "today", "in N days", "N days ago" (UTC days)
function daysOff(day) {
  const n = Math.round(day / 86400) - Math.floor(now() / 86400);
  return n === 0 ? t("c.today") : n > 0 ? tn("c.in", n, n) : tn("c.ago", -n, -n);
}
// The one link out of the page besides the credit: an event's source, its text the host, opened outside;
// only for an address the script itself sees begin with the web's two schemes (the program checked it too)
function sourceLink(box, address, host) {
  if (typeof address !== "string" || !/^https?:\\/\\//.test(address)) { el("span", null, host, box); return; }
  const a = el("a", null, host, box);
  a.setAttribute("href", address);
  a.setAttribute("rel", "noopener noreferrer");
  a.setAttribute("target", "_blank");
}
function renderCalendar() {
  const body = emptied("c-body"), g = calGot;
  if (!g) { note(body, t("i.loading")); return; }
  if (g.problem) { note(body, t("c.p." + (has("c.p." + g.problem) ? g.problem : "failed"))); return; }
  const c = g.calendar;
  if (!c) { note(body, t("c.none")); return; }
  el("p", "dim small", t("c.searched", when(c.searched_at), ago(c.searched_at), c.model || "\\u2013"), body);
  if (!c.checked && c.events.length) el("p", "ai-warn", t("c.unchecked"), body);
  if (!c.events.length) { note(body, t("c.empty")); return; }
  const tab = el("table", null, null, body);
  const head = el("tr", null, null, tab);
  for (const h of [t("c.h.day"), t("c.h.off"), t("c.h.title"), t("c.h.kind"), t("c.h.certainty"), t("c.h.source")]) el("th", null, h, head);
  for (const e of c.events) {
    const tr = el("tr", null, null, tab);
    el("td", "when", dayLabel(Math.floor(e.day / 86400)), tr);
    el("td", "when", daysOff(e.day), tr);
    el("td", null, e.title, tr);
    el("td", null, t("c.k." + e.kind), tr);
    el("td", e.certainty === "rumour" ? "ai-warn" : null, t("c.c." + e.certainty), tr);
    const cell = el("td", null, null, tr);
    sourceLink(cell, e.source, e.host);
    if (!e.checked) el("span", "dim small", " " + t("c.notchecked"), cell);
    // (under it: what it moves as a page the search found says, its source a link (sourceLink), before its plan)
    if (typeof e.moves === "string" && e.moves) {
      const box = planRow(tab);
      el("span", "dim", t("c.moves") + " ", box);
      el("span", null, e.moves, box);
      box.append(" (");
      sourceLink(box, e.moves_source, e.moves_host);
      box.append(")");
    }
    // (under it: its plan with its items, each opening its page in the Items view at the house chosen
    // here; a rumour says it gets none; an event without a plan, nothing)
    if (e.certainty === "rumour") planRow(tab).append(el("span", "dim small", t("c.noplan")));
    else if (e.plan && typeof e.plan.text === "string") {
      const box = planRow(tab);
      el("span", "dim", t("c.plan") + " ", box);
      el("span", null, e.plan.text, box);
      const items = Array.isArray(e.plan.items) ? e.plan.items : [];
      if (items.length) {
        const line = el("div", "small", t("c.plan.items") + " ", box);
        items.forEach((item, i) => {
          if (i) line.append(", ");
          itemButton(line, String(item.id), String(item.name || item.id));
        });
      }
    }
  }
}
// a row under an event's, one cell over all columns
function planRow(tab) {
  const cell = el("td", "plan", null, el("tr", null, null, tab));
  cell.colSpan = 6;
  return cell;
}
// the search's part: drawn anew only when what it shows changed (as the item page's AI part)
function calSign() {
  const a = state && state.ai, r = a && a.running;
  const last = lastSearch();
  return JSON.stringify([lang, !!down, a ? [a.month, a.cap, a.provider] : null, r ? [r.job === "calendar", !!r.stopping] : null, calSaid.list,
    last ? [last.start, last.outcome, last.searches, last.found, last.kept, last.dropped, last.plans] : null]);
}
// the step under way named: searching, planning
function calStatus() {
  const a = state && state.ai, r = a && a.running;
  return !r ? "" : r.job === "calendar" ? (r.stopping ? t("ai.stopping") : t(r.step === "plan" ? "c.planning" : "c.running", when(r.since), r.model))
    : t("c.other");
}
// the calendar's own schedule: off or weekly, when the next search may start, why it waits
function calSchedule(a) {
  $("c-schedule").disabled = $("c-schedule-save").disabled = !a || !!down;
  if (!a) { $("c-next").textContent = ""; return; }
  aiOptions("c-schedule", ["off", "weekly"], (s) => t("c.s." + s));
  aiFill("c-schedule", a.calendar_schedule || "off");
  // (after a scheduled search that failed: when it is tried again, a day on; a time already past is not
  // said: then the reason it waits alone)
  const next = a.calendar_next && a.calendar_next > now() ? t(a.calendar_retry ? "c.retry" : "c.next", when(a.calendar_next)) : "";
  $("c-next").textContent = a.calendar_skipped && has("c.skipped." + a.calendar_skipped) ? t("c.skipped." + a.calendar_skipped) + (next ? " " + next : "") : next;
}
function fillCalendarAi(box) {
  const sign = calSign();
  if (box.dataset.sign === sign && box.drawn) {
    if (box.status) box.status.textContent = calStatus();
    return;
  }
  box.dataset.sign = sign;
  box.drawn = true;
  box.replaceChildren();
  box.status = null;
  const a = state && state.ai, r = a && a.running;
  if (!a) { note(box, t("i.ai.off")); return; }
  // (what goes to the provider: one heading, a line for each step)
  el("p", "small", t("c.sent.head"), box);
  note(box, t("c.sent"));
  note(box, t("c.sent.plan"));
  note(box, t("c.replaces"));
  note(box, t("c.cost") + " " + t("ai.month", a.month, a.cap));
  if (a.provider === "gemini" || a.provider === "custom") {
    // (a provider whose web search the calendar does not use: a sentence, no button)
    el("p", "ai-warn", t("c.p.no_web_" + a.provider), box);
    return;
  }
  const row = el("p", null, null, box);
  const go = el("button", null, t("c.go"), row);
  go.type = "button";
  go.disabled = !!down || !!r;
  go.addEventListener("click", () => calAct("calendar"));
  if (r && r.job === "calendar") {
    row.append(" ");
    const stop = el("button", null, t("ai.stop"), row);
    stop.type = "button";
    stop.disabled = !!down || r.stopping;
    stop.addEventListener("click", () => calAct("stop"));
  }
  box.status = el("p", "dim small", calStatus(), box);
  // (how the last search went: its sentence, a warning where it was not ok; its counts where it searched)
  const last = lastSearch();
  if (last) {
    const sentence = t(has("ai.cout." + last.outcome) ? "ai.cout." + last.outcome : "ai.out." + (has("ai.out." + last.outcome) ? last.outcome : "unexpected"));
    el("p", ["ok", "searched_only"].includes(last.outcome) ? "small" : "small ai-warn", t("c.last", when(last.start), sentence), box);
    // (one line: the searches whenever the run searched, the events after them only when it found any,
    // the plans written where there were any)
    if (last.searches) {
        el("p", "dim small", t("c.searches", num(last.searches)) +
            (last.found ? " " + t("c.counts", num(last.found), num(last.kept || 0), num(last.dropped || 0)) : "") +
            (last.plans ? " " + t("c.plans", num(last.plans)) : ""), box);
    }
  }
  if (calSaid.list) el("p", "ai-warn", t(...calSaid.list), box);
}
async function calAct(action, given) {
  calSaid.list = null;
  try {
    const answer = await fetch("/ai/" + action, {method: "POST", headers: {"X-Companion-Token": token, "Content-Type": "application/json"},
      body: JSON.stringify(given || {})});
    if (!answer.ok) calSaid.list = ["note.notdone", answer.status];
    else {
      const told = await answer.json();
      if (told.problem) calSaid.list = [has("c.p." + told.problem) ? "c.p." + told.problem : "ai.problem." + told.problem];
    }
  } catch (error) {
    calSaid.list = ["note.noanswer"];
  }
  poll();
}
function itemTrading(body, tr) {
  el("h2", null, t("i.trading"), body);
  const s = tr.sums || {};
  if (!tr.recent.length) { note(body, t("i.trading.none", tr.days)); return; }
  el("p", null, t("i.trading.sums", tr.days, num(s.bought_units || 0), coins(s.bought_copper || 0), num(s.sold_units || 0),
    coins(s.sold_copper_after_cut || 0), num(s.came_back_units || 0)), body);
  table(body, [t("i.h.when"), t("i.h.kind"), [t("i.h.units"), "num"], [t("i.h.copper"), "num"]], tr.recent.map((x) => ({cells: [
    [when(x.at), "when"], t("i.k." + x.kind), [num(x.units), "num"], [coins(x.copper), "num"]]})));
}
function renderItem() {
  const body = emptied("i-body"), d = itemGot;
  itemAiBox = itemResearchBox = null;
  $("i-loading").hidden = !!d;
  if (!d) return;
  if (d.problem) {
    $("i-title").textContent = "";
    $("i-where").textContent = "";
    const said = note(body, t("i.p." + d.problem));
    // (the tries used up: a button beside the sentence that asks anew)
    if (again(d) && !itemRetry) { said.append(" "); tryAgain(said, itemAgain); }
    return;
  }
  $("i-title").textContent = d.name || t("item.id", d.id);
  $("i-where").textContent = t("i.where", d.id, d.house);
  const m = d.market, mine = d.mine;
  const listed = m && m.listed_now && typeof m.listed_now === "object" ? m.listed_now : null;
  const usual = m && m.usual_price ? m.usual_price.value : null;
  const held = mine.held.filter((x) => x.house === d.house), elsewhere = mine.held.length - held.length;
  const units = held.reduce((sum, x) => sum + x.bags + x.bank + x.auctions, 0);
  const holders = new Set(held.map((x) => x.character)).size;
  const v = mine.verdicts.find((x) => x.house === d.house);
  // (the most important first: the price now against its usual one, what the player holds, the addon's verdict)
  const figs = el("div", "figs", null, body);
  figure(figs, t("i.now"), listed ? coins(listed.market) : t("i.notlisted"),
    listed && usual ? t("i.now.sub", coins(usual), pct((listed.market / usual - 1) * 100)) : usual ? t("i.usual.only", coins(usual)) : t("i.nousual"));
  figure(figs, t("i.held"), num(units), units ? tn("i.held.sub", holders, holders) : t("i.held.none"));
  figure(figs, t("i.verdict"), v ? verdictWord(v.verdict) : "\\u2013", v ? t("i.verdict.sub", ago(v.at), t("i.char", v.character)) : t("i.verdict.short"));
  el("h2", null, t("i.verdict.head"), body);
  if (v) {
    el("p", null, t("i.v.long." + v.verdict), body);
    factRows(body, [
      [t("i.f.price"), money(v.price)], [t("i.f.usual"), money(v.usual)], [t("i.f.off"), v.off === null ? null : pct(v.off, 0)],
      [t("i.f.sold"), v.sold === null ? null : t(v.by === "t" ? "i.f.sold.t" : v.by === "f" ? "i.f.sold.f" : "i.f.sold.n", num(v.sold, 1))],
      [t("i.f.sellat"), money(v.sell_at)], [t("i.f.paid"), money(v.paid)], [t("i.f.trend"), v.trend ? t("i.trend." + v.trend) : null],
      [t("i.f.craft"), v.craft ? t("i.c." + v.craft) : null]]);
  } else note(body, mine.listed ? t("i.verdict.none") : t("i.verdict.watch"));
  // (the AI's recommendation, drawn anew at every poll while the page is shown: its run's state)
  el("h2", null, t("i.ai.head"), body);
  itemAiBox = el("div", "box ai-form", null, body);
  fillItemAi(itemAiBox, d);
  // (the AI's research on the item: what it is and who looks for such a piece)
  el("h2", null, t("rs.head"), body);
  itemResearchBox = el("div", "box ai-form", null, body);
  fillResearch(itemResearchBox, d);
  el("h2", null, t("i.held.head"), body);
  note(body, t("i.counted"));
  if (!held.length) note(body, t("i.held.nothing"));
  else table(body, [t("i.h.char"), [t("i.h.bags"), "num"], [t("i.h.bankunits"), "num"], [t("i.h.auctions"), "num"], [t("i.h.posted"), "num"],
    t("i.h.written"), t("i.h.bank")], held.map((x) => ({cells: [
      charName(charOf(d.characters, x.character)) + (x.key !== d.id ? " (" + t("item.variant", d.id, x.key.split(":").slice(1).join(":")) + ")" : ""),
      [num(x.bags), "num"], [num(x.bank), "num"], [num(x.auctions), "num"], [x.posted === null ? "" : coins(x.posted), "num"],
      ago(x.at), x.bank_at ? ago(x.bank_at) : t("i.bank.never")]})));
  if (elsewhere > 0) note(body, t("i.held.elsewhere", num(elsewhere)));
  if (d.characters.length) note(body, t("i.gold.line", coins(d.characters.reduce((sum, c) => sum + c.gold, 0)), ago(Math.min(...d.characters.map((c) => c.at)))));
  if (!m) { el("h2", null, t("i.listed"), body); note(body, t("i.nodata", d.house)); itemTrading(body, mine.trading); return; }
  // (the price over the hours, blocks and days, then what is listed now and how it turns over)
  el("h2", null, t("i.history"), body);
  itemHistory(el("div", null, null, body), m, d.chart, usual);
  el("h2", null, t("i.listed"), body);
  const flow = m.units_a_day_last_week;
  factRows(body, [
    [t("i.f.market"), listed ? coins(listed.market) : t("i.notlisted")], [t("i.f.lowest"), listed ? coins(listed.lowest) : null],
    [t("i.f.units"), listed ? num(listed.units) : null], [t("i.f.listings"), listed ? num(listed.listings) : null],
    [t("i.f.read"), d.times && d.times.lists ? when(d.times.lists) + " (" + ago(d.times.lists) + ")" : null],
    [t("i.f.posted"), flow ? num(flow.listed_anew, 1) : null], [t("i.f.gone"), flow ? num(flow["gone (sold, cancelled or run out)"], 1) : null]]);
  if (m.listed_now_with_random_endings) {
    el("h3", null, t("i.variants"), body);
    table(body, [t("i.h.variant"), [t("i.f.market"), "num"], [t("i.f.units"), "num"]], m.listed_now_with_random_endings.map((x) => ({cells: [
      t("item.variant", d.id, x.key.split(":").slice(1).join(":")), [coins(x.market), "num"], [num(x.units), "num"]]})));
  }
  if (m.deal_now) {
    el("h2", null, t("i.deal"), body);
    const deal = m.deal_now;
    el("p", null, t("i.deal.text", num(deal.lot_units), coins(deal.lot_cost), coins(deal.rest_market), coins(Math.max(0, deal.profit_if_resold_at_rest_market))), body);
  }
  itemJumps(body, d.jumps);
  const w = m.weekly_pattern;
  if (w) {
    el("h2", null, t("i.week"), body);
    const p = w.pattern;
    if (!p) note(body, t("i.week.none", w.weeks_of_history, w.weeks_needed));
    else {
      if (p.cheap_day) el("p", null, t("i.week.cheap", onWeekdays(EN_WEEKDAYS.indexOf(p.cheap_day) + 1), pct(p.cheap_day_against_level)), body);
      if (p.dear_day) el("p", null, t("i.week.dear", onWeekdays(EN_WEEKDAYS.indexOf(p.dear_day) + 1), pct(p.dear_day_against_level)), body);
    }
  }
  const lv = m.auction_lives;
  if (lv && lv.keys && Object.keys(lv.keys).length) {
    el("h2", null, t("i.lives"), body);
    note(body, t("i.lives.note"));
    table(body, [t("i.h.variant"), [t("i.h.seen"), "num"], [t("i.h.bought"), "num"], [t("i.h.mid"), "num"], [t("i.h.trust"), "num"], [t("i.h.ranout"), "num"], t("i.h.flips")],
      Object.entries(lv.keys).slice(0, 10).map(([k, f]) => ({cells: [
        k === d.id ? t("item.id", k) : t("item.variant", d.id, k.split(":").slice(1).join(":")), [num(f.seen || 0), "num"], [f.bought ? num(f.bought) : "", "num"],
        [f.mid ? coins(f.mid) : "", "num"], [f.trust === undefined ? "" : num(f.trust), "num"],
        [f.ranout ? num(f.ranout) + (f.ranout_low ? " \\u2265 " + coins(f.ranout_low) : "") : "", "num"],
        f.flips_done ? t("i.flip", num(f.flips_done), coins(f.flip_buy), coins(f.flip_sell)) : ""]})));
  }
  // (Forever AH's and TradeSkillMaster's figures, the latter with the credit its terms ask for)
  const f = m.forever_ah;
  if (f) {
    el("h2", null, t("i.fah"), body);
    factRows(body, [[t("i.f.fah14"), money(f.market_14_days)], [t("i.f.fah60"), money(f.historical_60_days)],
      [t("i.f.fahleft"), num(f.left_the_lists_a_day, 1)], [t("i.f.vendor"), f.vendor_sell_price ? coins(f.vendor_sell_price) : null],
      [t("i.f.read"), d.times && d.times.known ? ago(d.times.known) : null]]);
    note(body, t("i.fah.note"));
  }
  const th = m.tradeskillmaster_house, tg = d.region;
  if (th || tg) {
    el("h2", null, t("i.tsm"), body);
    factRows(body, [
      [t("i.f.tsm.market"), th ? money(th.market_value) : null], [t("i.f.tsm.min"), th ? money(th.min_buyout) : null],
      [t("i.f.tsm.hist"), th ? money(th.historical) : null], [t("i.f.tsm.rmarket"), tg ? money(tg.market_value) : null],
      [t("i.f.tsm.paid"), tg ? money(tg.average_paid) : null],
      [t("i.f.tsm.sold"), tg && tg.sold_per_day !== null && tg.sold_per_day !== undefined ? num(tg.sold_per_day, 1) : null],
      [t("i.f.read"), d.times && (d.times.tsm_house || d.times.tsm_region) ? ago(Math.max(d.times.tsm_house || 0, d.times.tsm_region || 0)) : null]]);
    note(body, t("credit") + " (tradeskillmaster.com)");
  }
  itemTrading(body, mine.trading);
}

// what came of the advice: the journal's figures, and per rule what its outcomes suggest (shown only:
// nothing of it is used)
function learned(l) {
  const box = emptied("learned"), tips = emptied("tips");
  if (!l) { $("came").textContent = t("r.notyet"); $("tip-note").textContent = ""; return; }
  $("came").textContent = t("r.worked", when(l.at), num(l.lines), num(l.decided), num(l.settled), num(l.uncertain), num(l.open));
  table(box, [t("r.col.rule"), t("r.col.now"), t("r.col.suggested"), t("r.col.outcomes"), t("r.col.share")], l.rules.map((r) => ({cells: [
    ruleName(r.name), String(r.now),
    [r.why === "ok" ? String(r.value) : r.why === "few" ? t("r.few", r.n, l.few) : t("r.unmeasurable") + reasonText(r), r.why === "ok" ? "" : "dim"],
    r.why === "none" ? "" : String(r.n),
    r.hit === null || r.hit === undefined ? "" : t("fmt.pct", Math.round(r.hit * 100)),
  ]})));
  // the chance of sale the addon showed against what came of it, per band (under chance_least judged: too few)
  if (l.chance && l.chance.length) {
    el("h3", null, t("r.chance.head"), box);
    for (const b of l.chance) {
      const said = b.n < l.chance_least ? t("r.chance.few." + b.band) : t("r.chance." + b.band, num(b.n), b.mean_k, num(b.sold))
        + (b.cancelled > 0 ? " " + t("r.chance.down", num(b.cancelled)) : "");
      el("p", null, said, box);
    }
  }
  note(box, t("r.leftout"));
  $("tip-note").textContent = t("r.explain", l.follow_hours);
  // the tips the addon's page gave: per sort, given (one a day and item), followed as far as the journal
  // shows, settled (followed and its outcome known), and the share of those that came about
  if (!l.tips || !l.tips.length) { note(tips, t("r.tips.none")); return; }
  table(tips, [t("r.col.tip"), t("r.col.given"), t("r.col.over"), t("r.col.followed"), t("r.col.settled"), t("r.col.came")], l.tips.map((x) => {
    // (a buy-up or reset: of the followed, how many bought clearly more than advised; of the settled, how they came out)
    const more = typeof x.bought_more === "number" && x.bought_more > 0 ? " " + t("r.more", x.bought_more) : "";
    const parts = ["held", "fell", "lost", "unsold"].filter((key) => typeof x[key] === "number" && x[key] > 0).map((key) => t("r." + key) + " " + x[key]);
    const how = parts.length ? " (" + parts.join(", ") + ")" : "";
    return {cells: [
      WORDS[lang]["tip." + x.sort] !== undefined ? t("tip." + x.sort) : x.sort, String(x.n), String(x.over),
      [x.sort === "unlearned" ? t("r.unseen") : String(x.followed) + more, x.sort === "unlearned" ? "dim" : ""],
      String(x.settled), x.hit === null || x.hit === undefined ? "" : t("fmt.pct", Math.round(x.hit * 100)) + how,
    ]};
  }));
}

// why a rule cannot be measured, in the page's language where it has words for it
function reasonText(r) {
  if (r.reason_code && has("reason." + r.reason_code)) return ": " + t("reason." + r.reason_code);
  return r.reason ? ": " + r.reason : "";
}

function rules(given) {
  const box = emptied("rules"), names = Object.keys(given).sort();
  if (!names.length) { note(box, t("r.none")); return; }
  const tab = el("table", null, null, box);
  for (const name of names) {
    const row = el("tr", null, null, tab);
    el("td", null, ruleName(name), row);
    el("td", null, String(given[name]), row);
  }
}

function tsmLine(f) {
  if (!f) return "";
  if (f.off) return t("o.tsm.off");
  // (a file that answered "no file" last is said to have none, whatever was read of it before)
  const read = f.files.filter((x) => x.checked && !x.missing), none = f.files.filter((x) => x.missing);
  if (!read.length && !none.length) return t("o.tsm.none");
  let line = "";
  if (read.length) line = t("g.tsm.read", when(Math.max(...read.map((x) => x.checked))),
    read.map((x) => x.updated ? t("g.tsm.file", x.name, when(x.updated), age(now() - x.updated)) : x.name).join(", "));
  if (none.length) line += (line ? " " : "") + t("o.tsm.missing", none.map((x) => x.name).join(", "));
  return line;
}
// how much the day profile (the hours of the day each item sells and is cheap at) has counted; its
// hours are this computer's local time
function profileLine(p) {
  if (!p) return "";
  return t("g.profile", num(p.days), num(p.looks), p.measured_days >= p.least ? t("g.profile.enough") : t("g.profile.needs", p.least));
}
// what Companion.lua carries of it: of how many of the player's items hours are named, and how far
function hoursLine(h) {
  if (!h || !h.chosen) return "";
  return " " + (h.days >= h.need ? t("g.hours.enough", h.found, h.chosen) : t("g.hours", h.found, h.chosen, h.days, h.need));
}
// when the addon's saved settings (the game writes them at logout and /reload) were last read, to the second
function readLine(r) {
  if (!r) return t("g.read.none");
  return t("g.read", when(r.at) + ":" + pad(new Date(r.at * 1000).getSeconds()), num(r.lines), when(r.saved));
}

function log(s) {
  lastLooks($("history"), s.history);
  $("every").textContent = t("g.every", Math.round(s.every / 60));
  $("tsm").textContent = tsmLine(s.tsm);
  $("profile").textContent = profileLine(s.profile) + hoursLine(s.hours);
  $("read").textContent = readLine(s.read);
  const snap = got && got.stats;
  // (with how much of the file no table uses: what the cut lists freed, used again as the store grows)
  const free = snap && typeof snap.free === "number" ? num(snap.free / 1048576, 1) : null;
  $("database").textContent = snap && snap.database !== null ? (free !== null ? t("g.database.free", num(snap.database / 1048576, 1), free)
    : t("g.database", num(snap.database / 1048576, 1))) : "";
  // (the same figure in the header, on every view; empty until known; how much is free in its hover)
  $("db-size").textContent = snap && snap.database !== null && snap.database !== undefined ? t("g.dbsize", num(snap.database / 1048576, 1)) : "";
  $("db-size").title = free !== null ? t("g.dbsize.free", free) : "";
  const days = emptied("days");
  for (const h of houses()) {
    el("p", null, t("g.history", h.key, h.history.first === null ? "\\u2013" : dayLabel(h.history.first), h.history.own, h.history.keep), days);
    // (lists older than the 48 hours still kept, and what keeps them)
    const held = h.lists_held || {};
    const whys = ["blocks", "jumps", "profile", "cut"].filter((why) => held[why]);
    if (whys.length) {
      const n = whys.reduce((sum, why) => sum + held[why], 0);
      // (a count of one in its own words where the language needs them: tn)
      el("p", null, tn("g.held", n, h.key, num(n), whys.map((why) => tn("g.held." + why, held[why], num(held[why]))).join(", ")), days);
    }
  }
  $("took").textContent = snap ? t("stats.took", when(snap.at), num(snap.took, 2)) : missing();
}

// all that comes of /state: every two seconds
function renderState() {
  bar();
  if (!state) return;
  const off = !!down || state.doing === "quitting";
  tiles();
  updateView(state.update, off);
  eventAdvice(state.event, off);
  advice(state.advice, off);
  aiView(state.ai, off);
  // (the Items view asks anew once the saved settings were read anew: what the characters hold)
  if (view() === "items" && !down) showItems();
  // (the Flips view asks anew with every new list: the log is read with each look)
  if (view() === "flips" && !down) showFlips();
  if (view() === "items" && itemRoute() && itemAiBox && itemGot && !itemGot.problem) fillItemAi(itemAiBox, itemGot);
  if (view() === "items" && itemRoute() && itemResearchBox && itemGot && !itemGot.problem) fillResearch(itemResearchBox, itemGot);
  // (the Calendar view: asked anew when the kept calendar changed; its search's part, drawn anew only when it changed)
  if (view() === "calendar" && !down) showCalendar();
  fillCalendarAi($("c-ai"));
  calSchedule(state.ai);
  lastLooks($("o-looks"), state.history.slice(0, 3));
  rules(state.rules);
  learned(state.learned);
  log(state);
}

// all that comes of /stats: when they were worked out anew (and when the house or language changes)
function renderStats() {
  fillHouses();
  showView();
  const banner = $("stats-note"), snap = got && got.stats;
  banner.hidden = !(got && got.failed) && !!snap;
  banner.textContent = got && got.failed ? t("stats.failed", got.failed.kind, when(got.failed.at)) + (snap ? " " + t("stats.older", when(snap.at)) : "")
    : snap ? "" : t("stats.notyet");
  const h = chosen();
  named = {all: new Set(), known: new Set()};
  today(h);
  const level = $("o-level");
  if (h && h.market) levelChart(level, h.market);
  else { level.replaceChildren(); note(level, h ? t("stats.nomarket") : missing()); }
  namesNote("o-names");
  market(h);
  week(h);
  auctions(h);
  named = null;
}

function renderAll() {
  applyWords();
  renderStats();
  renderState();
  renderItems();
  renderItem();
  renderFlips();
  renderCalendar();
  renderSettings();
  renderSetup();
}

// The first setup (GET /setup: companion.Markets.first_setup), a view of its own while it is not finished:
// the Blizzard access, the region, the auction houses. The access's fields and the choice of the houses are
// the settings' own parts, moved into whichever of the two views is shown. The access typed in is sent once
// (POST /settings/access) and never comes back: the page learns only how it stands.
// (setupLook: the look it was last asked after; setupAsked: as settingsAsked; accessTold, regionTold: what the
// last change of each came to, its sentence made when it is drawn, in the page's language)
let setupGot = null, setupAsked = 0, setupLook = null, accessTold = null, accessAsking = false, regionTold = null;
function unfinished() { return !!setupGot && !setupGot.done; }
async function loadSetup() {
  const asked = ++setupAsked;
  let told;
  try {
    told = await getJson("/setup");
  } catch (error) {
    return;  // (asked again with the next statistics)
  }
  if (asked !== setupAsked || !told || told.problem) return;
  const before = setupGot;
  setupGot = told;
  // (at the first answer, without a config.json: a game that is there)
  if (!before && !told.config && told.games.length && !told.games.includes(game)) game = told.games[0];
  // (not finished, or no longer: its view, unless the player looks at another than the first)
  if (!told.done && (!before || before.done) && view() === "overview") location.hash = "#setup";
  renderSetup();
}
function setupView(shown) {
  const first = shown === "setup";
  $("tab-setup").hidden = !first && !unfinished();
  // (moved only when they are elsewhere: what is being typed keeps its place)
  for (const [part, box] of [["a-part", first ? "fs-access" : "s-access"], ["s-part", first ? "fs-houses" : "s-houses"]]) {
    if ($(part).parentNode !== $(box)) $(box).appendChild($(part));
  }
  // (the setup asks only for the houses of the games that are there)
  const there = first && setupGot ? setupGot.games : [];
  for (const code of ["forever", "retail"]) $("s-part-" + code).hidden = there.length > 0 && !there.includes(code);
}
function renderSetup() {
  const s = setupGot;
  const ready = {access: !!s && ["file", "set", "unchecked"].includes(s.access), region: !!s && !!(s.config || s.region), houses: !!s && s.houses};
  ["access", "region", "houses"].forEach((step, i) => { $("fs-mark-" + step).textContent = ready[step] ? "\\u2713" : (i + 1) + "."; });
  $("fs-about").hidden = !unfinished();
  $("fs-done").hidden = !s || !s.done;
  $("a-state").textContent = s ? t("ac.state." + s.access) : "";
  $("a-form").hidden = !s || s.access === "file";
  $("a-save").disabled = $("a-forget").disabled = accessAsking;
  $("a-forget").hidden = !s || !["set", "unchecked", "refused", "unreadable"].includes(s.access);
  $("a-note").textContent = accessAsking ? t("ac.checking") : accessTold && accessTold.problem === "bad" ? t("ac.bad") : settingsWhy(accessTold);
  $("fs-region-state").textContent = !s ? "" : s.config ? t("fs.region.file") : s.region ? t("fs.region.set", s.region.toUpperCase()) : "";
  $("fs-region-form").hidden = !s || s.config;
  $("fs-region-note").textContent = settingsWhy(regionTold);
  // (the region confirmed is shown chosen, once: what the player picks meanwhile stays)
  const region = $("fs-region");
  if (s && s.region && region.dataset.got !== s.region) { region.value = s.region; region.dataset.got = s.region; }
}
async function saveAccess() {
  // (the secret leaves its field at once: sent once, never shown again)
  const body = {id: $("a-id").value.trim(), secret: $("a-secret").value.trim()};
  $("a-secret").value = "";
  if (accessAsking) return;
  if (!body.id || !body.secret) { accessTold = {problem: "bad"}; renderSetup(); return; }
  accessAsking = true;
  renderSetup();
  await setAct("access", body);
  accessAsking = false;
  if (!accessTold || !accessTold.problem) $("a-id").value = "";
  renderSetup();
}

// The settings' part "Auction houses" (GET /settings, POST /settings/...: companion.Markets): Forever's
// houses as a table of ticks, the Retail realms chosen with their ticks, the search of a region's realms.
// Every change is the server's to check; what it refuses is said in one line (s-note). Names of realms
// are put in as text.
// (settingsGot: the last settings that came whole; settingsFailed: why the last asking did not, shown in one
// line while what came before stays; the notes of a change: at Forever's table or at the realm list)
// (settingsAsked: the number of the newest asking; an answer of an older one, come late, is dropped)
// (settingsNone: this window has no settings at all, the preview of an older make: said, never asked again)
let settingsGot = null, settingsFailed = "", settingsAsked = 0, settingsNone = false, houseNote = "", realmNote = "", hits = null, hitsProblem = "",
  hitsAsking = false;
function showSettings() {
  // (none yet, or the last asking failed: asked again)
  if ((!settingsGot && !settingsNone) || settingsFailed) loadSettings();
}
async function loadSettings() {
  const asked = ++settingsAsked;
  let told;
  try {
    told = await getJson("/settings?lang=" + lang);
  } catch (error) {
    told = {problem: "noanswer"};
  }
  if (asked !== settingsAsked) return;
  if (told && !told.problem) { settingsGot = told; settingsFailed = ""; settingsNone = false; }
  // (no settings in this window at all: said, and nothing failed that asking again would mend)
  else if (told && told.problem === "none") { settingsGot = null; settingsFailed = ""; settingsNone = true; }
  else settingsFailed = settingsWhy(told || {problem: "noanswer"});
  renderSettings();
}
// what a change that was not done says (the limits, the region, a file that cannot be written, a lookup that failed)
function settingsWhy(told) {
  if (!told || !told.problem) return "";
  if (told.problem === "limit") return t("s.limit");
  if (told.problem === "listed") return t("s.listed");
  if (told.problem === "region") return t("s.regionlocked");
  if (told.problem === "updating") return t("ai.problem.updating");
  if (told.problem === "refused") return t("ac.refused");
  if (told.problem === "unreachable") return t("ac.unreachable");
  if (told.problem === "unsaved") return t("ac.unsaved");
  if (told.problem === "noaccess") return t("ac.first");
  if (told.problem === "file") return t("s.file", told.name || "");
  if (told.problem === "unreadable") return t("s.unreadable", told.name || "");
  if (told.problem === "unwritable" || told.problem === "lookup") return told.message || t("note.notdone", told.problem);
  if (told.problem === "noanswer") return t("note.noanswer");
  return t("note.notdone", told.status || told.problem);
}
async function setAct(action, body) {
  let told;
  try {
    const answer = await fetch("/settings/" + action, {method: "POST", headers: {"X-Companion-Token": token, "Content-Type": "application/json"},
      body: JSON.stringify(body)});
    told = answer.ok ? await answer.json() : {done: false, problem: "status", status: answer.status};
  } catch (error) {
    told = {done: false, problem: "noanswer"};
  }
  // (said where the change was made: a house's at Forever's table, the access's and the region's at their
  // fields, a realm's at the realm list)
  accessTold = action === "access" || action === "forget" ? told : null;
  regionTold = action === "region" ? told : null;
  houseNote = action === "house" ? settingsWhy(told) : "";
  realmNote = action === "house" || accessTold || regionTold ? "" : settingsWhy(told);
  // (the realm search starts from the region just confirmed)
  if (action === "region") delete $("s-region").dataset.made;
  await loadSetup();
  await loadSettings();
  // (the houses and realms switched on anew: the choice above the views with them)
  got = null;
  gotMark = null;
  loadStats(null);
}
function renderSettings() {
  const s = settingsGot, files = emptied("s-files"), fbox = emptied("s-forever"), rbox = emptied("s-realms");
  $("s-load").textContent = settingsFailed;
  $("s-forever-note").textContent = houseNote;
  $("s-note").textContent = realmNote;
  if (!s) { if (!settingsFailed) note(fbox, t(settingsNone ? "s.none.here" : "i.loading")); return; }
  for (const name of s.unreadable || []) {
    const p = el("p", "banner", t("s.unreadable", name) + " ", files);
    const button = el("button", null, t("s.aside"), p);
    button.type = "button";
    button.addEventListener("click", () => setAct("aside", {name: name}));
  }
  // (Forever: rows the realm types, columns the sides, a tick each house there is)
  const f = s.forever, tableBox = el("table", null, null, fbox), head = el("tr", null, null, el("thead", null, null, tableBox));
  el("th", null, t("s.mode"), head);
  for (const side of f.sides) el("th", null, has("side." + side) ? t("side." + side) : side, head);
  const body = el("tbody", null, null, tableBox);
  for (const row of f.rows) {
    const tr = el("tr", null, null, body), th = el("th", null, row.mode, tr);
    if (row.mode === "Hardcore") el("span", "dim small s-later", t("s.hardcore"), th);
    for (const cell of row.cells) {
      const td = el("td", null, cell ? null : "\\u2013", tr);
      if (!cell) continue;
      const box = el("input", null, null, td);
      box.type = "checkbox";
      box.checked = cell.on;
      box.setAttribute("aria-label", cell.key);
      box.addEventListener("change", () => setAct("house", {key: cell.key, on: box.checked}));
    }
  }
  // (Retail: the region, the realms chosen with their ticks, the search)
  const r = s.retail, region = $("s-region");
  if (!region.options.length || region.dataset.made !== r.regions.join(",")) {
    region.replaceChildren();
    for (const code of r.regions) el("option", null, code.toUpperCase(), region).value = code;
    region.dataset.made = r.regions.join(",");
    region.value = r.region;
  }
  if (!r.realms.length) note(rbox, t("s.none"));
  // (a realm a row: its tick and name, the realms sharing its auction house under the name, the button at the end)
  for (const one of r.realms) {
    const row = el("div", "s-row", null, rbox), box = el("input", null, null, row), name = el("label", "s-name", null, row);
    box.type = "checkbox";
    box.checked = one.on;
    box.id = "s-realm-" + one.number;
    name.htmlFor = box.id;
    box.addEventListener("change", () => setAct("switch", {number: one.number, on: box.checked}));
    el("span", null, realmName(one), name);
    if (one.shared && one.shared.length) el("span", "dim small s-sub", t("s.shared", one.shared.join(", ")), name);
    const remove = el("button", null, t("s.remove"), row);
    remove.type = "button";
    remove.addEventListener("click", () => setAct("remove", {number: one.number}));
  }
  renderHits();
}
async function searchRealms() {
  const text = $("s-q").value.trim().slice(0, FIGURES.search_most), region = $("s-region").value;
  if (text.length < 2) { hits = []; hitsProblem = ""; renderHits(); return; }
  hitsAsking = true;
  renderHits();
  let told;
  try {
    told = await getJson("/realms?region=" + encodeURIComponent(region) + "&q=" + encodeURIComponent(text) + "&lang=" + lang);
  } catch (error) {
    told = {problem: "noanswer"};
  }
  hitsAsking = false;
  hits = told.hits || [];
  hitsProblem = told.problem ? settingsWhy(told) : "";
  renderHits();
}
function renderHits() {
  const box = emptied("s-hits");
  if (hitsAsking) { note(box, t("s.searching")); return; }
  if (hitsProblem) note(box, hitsProblem);
  if (!hits) return;
  if (!hits.length && !hitsProblem) note(box, t("s.nohits"));
  for (const h of hits) {
    const row = el("div", "s-row", null, box);
    el("span", "s-name", h.name, row);
    const add = el("button", null, t("s.add"), row);
    add.type = "button";
    add.addEventListener("click", () => setAct("add", {region: $("s-region").value, id: h.id}));
  }
}

// The updates (/state's "update", POST /update/...: update.Updates): a banner above every view while a new
// version is on offer, one is being installed, one failed, or was just installed; and the settings' block
// "Version". The notes are put in as text. A version the player went back from gets no banner again.
// (updateSaid: what a button's request came to, [key, ...values]; updateSeen: when this page last saw the
// companion about to start anew, in milliseconds: gone then, it is waited for, and the page loads itself again)
const UPDATE_WAIT = 60000;
let updateSaid = null, updateSeen = 0;
function updateWhy(code) { return t(has("u.p." + code) ? "u.p." + code : "u.p.unexpected"); }
function updateNotes(notes) { return notes[lang] || notes.en || ""; }
function updateFailed(u) {
  return t(u.kind === "back" ? "u.failed.back" : "u.failed") + " " + updateWhy(u.problem) + (u.problem === "stuck" ? "" : " " + t("u.before"));
}
function updateView(u, off) {
  const box = $("update"), offer = u && u.offer;
  let title = "", notes = "", what = "", act = false;
  // (asked for while a look runs: it is done right after it)
  if (u && u.phase) title = t(u.phase === "asked" && u.waited ? "u.asked.look" : u.kind === "back" && u.phase === "installing" ? "u.installing.back" : "u." + u.phase);
  else if (u) {
    const shown = offer && !u.skipped;
    title = u.problem ? updateFailed(u) : shown ? t("u.offer", offer.version)
      : u.fresh ? t(u.done.kind === "back" ? "u.done.back" : "u.done", u.done.to) : "";
    if (shown) {
      if (u.problem) title += " " + t("u.offer", offer.version);
      notes = updateNotes(offer.notes);
      what = t(u.restarts ? "u.what" : "u.what.hand");
      act = true;
    }
  }
  const why = u && u.busy && !u.waited && !u.phase ? updateWhy(u.busy) : "";
  // (the companion gone: the line above says how things stand)
  box.hidden = !title || !!down;
  $("u-title").textContent = title;
  $("u-notes").textContent = notes;
  $("u-notes").hidden = !notes;
  $("u-what").textContent = what;
  $("u-what").hidden = !what;
  $("u-act").hidden = !act;
  $("u-why").textContent = why;
  $("u-install").disabled = off || !!why;
  // (the settings' block: without a repository the installed version only, and the way back while there is one)
  $("u-block").hidden = !u;
  if (!u) return;
  $("u-installed").textContent = t("u.installed", u.installed || t("u.unknown"));
  $("u-checked").hidden = !u.enabled;
  $("u-checked").textContent = u.checking ? t("u.checking") : !u.checked ? t("u.never") : u.result === "newest" ? t("u.newest", when(u.checked))
    : u.result === "offer" ? (offer ? t("u.found", when(u.checked), offer.version) : t("u.newest", when(u.checked)))
      : t("u.nocheck", when(u.checked), updateWhy(u.result));
  const left = u.done && u.done.left_out.length ? " " + t("u.left", u.done.left_out.join(", ")) : "";
  $("u-done").textContent = u.fresh ? t(u.done.kind === "back" ? "u.done.back" : "u.done", u.done.to) + left : "";
  // (asked for while a look runs: said here too, the buttons under it stay grey for as long)
  $("u-note").textContent = updateSaid ? t(...updateSaid) : u.phase ? (u.phase === "asked" && u.waited ? t("u.asked.look") : "")
    : u.problem ? updateFailed(u) : why && (offer || u.previous) ? why : "";
  $("u-check").hidden = !u.enabled;
  $("u-check").disabled = off || u.checking || !!u.phase;
  $("u-again").hidden = !offer;
  $("u-again").disabled = $("u-back").disabled = off || !!u.phase || !!why;
  $("u-back").hidden = !u.previous;
  $("u-back").textContent = u.previous ? t("u.back", u.previous) : "";
}
async function updateAct(action) {
  const u = state && state.update;
  if (action === "back" && !confirm(t("u.back.confirm", u ? u.previous : ""))) return;
  updateSaid = null;
  try {
    const answer = await fetch("/update/" + action, {method: "POST", headers: {"X-Companion-Token": token}});
    if (!answer.ok) updateSaid = ["note.notdone", answer.status];
    else {
      const told = await answer.json();
      if (told.problem) updateSaid = [has("u.p." + told.problem) ? "u.p." + told.problem : "u.p.unexpected"];
    }
  } catch (error) {
    updateSaid = ["note.noanswer"];
  }
  // (said at the top too: the banner's button is on every view)
  $("note").textContent = updateSaid ? t(...updateSaid) : "";
  poll();
}
// what the page says while the companion does not answer (ended by the player, it is not waited for)
function goneKey() { return !updateSeen || state && state.doing === "quitting" ? "down.gone" : state && state.update && state.update.phase === "ended" ? "u.ended"
  : Date.now() - updateSeen < UPDATE_WAIT ? "u.restarting" : "u.missing"; }

async function loadStats(mark) {
  if (fetching) return;
  fetching = true;
  // (the houses and realms switched on first: Retail's statistics are of the realm chosen among them)
  await loadMarkets();
  // (the game and the realm asked for: an answer for another than is shown by then is not kept)
  const asked = shownMarket();
  try {
    if (retail() && !realmChosen()) {
      got = null;
      gotMark = mark;
    } else {
      const answer = await fetch(withMarket("/stats"), {cache: "no-store"});
      if (answer.ok && asked === shownMarket()) {
        got = await answer.json();
        gotMark = mark;
      }
    }
  } catch (error) {
    // (asked again at the next poll)
  } finally {
    fetching = false;
  }
  renderStats();
  renderState();
}

async function poll() {
  if (polling) return;  // (one at a time: a slow answer is not overtaken by the next)
  polling = true;
  try {
    const answer = await fetch("/state", {cache: "no-store"});
    if (answer.ok) {
      state = await answer.json();
      offset = state.now - Date.now() / 1000;
      const u = state.update;
      // (another run after an update: the page of the version before gives way to the new one's)
      if (state.run !== run && (updateSeen || u && u.fresh)) { location.reload(); return; }
      updateSeen = u && ["installing", "restarting", "ended"].includes(u.phase) ? Date.now() : 0;
      setDown(state.run === run ? null : "down.anew");
    } else {
      setDown("down.error", answer.status);
    }
  } catch (error) {
    setDown(goneKey());
  } finally {
    polling = false;
  }
  renderState();
  // (the statistics only when they were worked out anew or failed: not every two seconds)
  if (state && !down) {
    const mark = JSON.stringify([state.stats_at, state.stats_failed]);
    if (mark !== gotMark) loadStats(mark);
    // (after each look how the setup stands: Blizzard may have refused the access, and no statistics need come)
    const look = state.last ? state.last.at : null;
    if (look !== setupLook) {
      setupLook = look;
      loadSetup().then(showView);
    }
  }
}

async function act(action) {
  if (action === "quit" && !confirm(t("confirm.quit"))) return;
  if (action === "clear" && !confirm(t("confirm.clear"))) return;
  if (action === "clearevent" && !confirm(t("confirm.clearevent"))) return;
  $("note").textContent = "";
  try {
    const answer = await fetch("/" + action, {method: "POST", headers: {"X-Companion-Token": token}});
    if (!answer.ok) $("note").textContent = t("note.notdone", answer.status);
  } catch (error) {
    if (action !== "quit") $("note").textContent = t("note.noanswer");
  }
  poll();
}

$("look").addEventListener("click", () => act("look"));
$("pause").addEventListener("click", () => act(state && state.paused ? "resume" : "pause"));
$("quit").addEventListener("click", () => act("quit"));
$("clear").addEventListener("click", () => act("clear"));
$("clearevent").addEventListener("click", () => act("clearevent"));
for (const id of ["u-install", "u-again"]) $(id).addEventListener("click", () => updateAct("install"));
$("u-check").addEventListener("click", () => updateAct("check"));
$("u-back").addEventListener("click", () => updateAct("back"));
$("ai-research-save").addEventListener("click", () => aiAct("settings", {research_auto: $("ai-research-auto").value}));
$("c-schedule-save").addEventListener("click", () => calAct("settings", {calendar_schedule: $("c-schedule").value}));
$("ai-provider").addEventListener("change", () => aiAct("settings", {provider: $("ai-provider").value}));
$("ai-address-save").addEventListener("click", () => aiAct("settings", {address: $("ai-address").value.trim()}));
$("ai-key-save").addEventListener("click", () => {
  // (the key leaves the field at once: sent once, never shown again)
  const key = $("ai-key").value.trim();
  $("ai-key").value = "";
  aiAct("key", {key: key});
});
$("ai-key-forget").addEventListener("click", () => aiAct("forget", {}, "confirm.forget"));
$("ai-model").addEventListener("change", () => aiAct("settings", {model: $("ai-model").value}));
$("ai-model-save").addEventListener("click", () => { aiAct("settings", {model: $("ai-model-own").value.trim()}); $("ai-model-own").value = ""; });
$("ai-models").addEventListener("click", () => aiAct("models"));
$("ai-language").addEventListener("change", () => aiAct("settings", {language: $("ai-language").value}));
$("ai-test").addEventListener("click", () => aiAct("test"));
$("ai-run").addEventListener("click", () => aiAct("run"));
$("ai-stop").addEventListener("click", () => aiAct("stop"));
$("ai-plan-save").addEventListener("click", () => aiAct("settings", {schedule: $("ai-schedule").value, cap: parseInt($("ai-cap").value, 10)}));
for (const code of ["de", "en"]) {
  $("lang-" + code).addEventListener("click", () => { lang = code; keep("nyo.lang", code); renderAll(); });
}
// (back from an item's page: to the list it was opened from, its filters and page as they were)
$("i-back").addEventListener("click", () => { location.hash = itemsFrom; });
browseHooks();
$("house").addEventListener("change", () => {
  // (Retail: another realm is another store: its statistics asked for)
  if (retail()) { realm = $("house").value; keep("nyo.realm", realm); got = null; gotMark = null; loadStats(null); return; }
  house = $("house").value; keep("nyo.house", house); renderStats(); renderState();
});
for (const code of ["forever", "retail"]) $("game-" + code).addEventListener("click", () => setGame(code));
$("a-save").addEventListener("click", saveAccess);
$("a-forget").addEventListener("click", () => { if (confirm(t("ac.confirm"))) setAct("forget", {}); });
$("fs-region-save").addEventListener("click", () => setAct("region", {region: $("fs-region").value}));
$("fs-look").addEventListener("click", () => { location.hash = "#overview"; act("look"); });
$("s-form").addEventListener("submit", (event) => { event.preventDefault(); searchRealms(); });
$("s-region").addEventListener("change", () => { hits = null; hitsProblem = ""; renderHits(); });
window.addEventListener("hashchange", showView);
renderAll();
setInterval(poll, 2000);
setInterval(bar, 1000);
poll();
</script>
</body>
</html>
"""


if __name__ == "__main__":
    if sys.argv[1:2] != ["--preview"] or len(sys.argv) > 3 or sys.argv[2:] and sys.argv[2] not in PreviewUpdates.SHOWN + Preview.SETUP:
        sys.exit("python page.py --preview [offer|installing|failed|none|current|setup|setup-refused|setup-later-refused|setup-done]     the page with a made-up state")
    preview(*sys.argv[2:])
