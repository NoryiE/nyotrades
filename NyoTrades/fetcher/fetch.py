"""NyoTrades' fetcher: reads the auction houses named in config.json from Blizzard's API, keeps one
line per item in the history (data/nyotrades.sqlite) and writes Data.lua for the addon.

    python fetch.py              read what is new, write Data.lua
    python fetch.py houses       the houses config.json can name
    python fetch.py price 2770   what the history has for an item now
    python fetch.py week 2770    what an item did over the week so far, by weekday and time of day
    python fetch.py outcomes     what became of the offers of the last weeks
    python fetch.py write        write Data.lua from what the history holds, reading nothing
    python fetch.py realms Black the WoW Retail realms whose name holds the text (markets.py; not with --log)
    python fetch.py --log        as the first, printing into data/fetch.log (for the scheduled task)

companion.py does the first again and again, in a window of its own.

config.json     region, game, houses [{"mode", "side"}], history_days (the days Data.lua carries),
                hourly_days (the days the single lists are never kept past, 7 when not given: they go after
                KEEP_LIST_HOURS (store.py), 48 hours, what is older living on in the blocks and the days, and stay
                longer only while something still has to read them; set under 2 days, it wins; under 1 day
                it is taken as 1: a cut within today's day would freeze its line), deals (how many offers a house
                carries in Data.lua at most, 600 when not given), known (false: Forever AH is not asked),
                tsm (false: TradeSkillMaster's public files are not read, nor written into Data.lua)
                Without the file: the region confirmed on the companion's page (data/setup.json, markets.py), all
                else as when it is not given
credentials.json   client_id, client_secret of a Battle.net API client; never printed. Without the file: the
                access typed into the companion's page (access.py)
data/forever.json  Forever's houses switched on in the companion's page (markets.py): while it is not
                there, config.json's houses are the ones fetched, as ever
data/retail.json   the WoW Retail realms chosen and switched on (markets.py): each fetched after Forever's
                houses into a store of its own (data/retail-<region>-<number>.sqlite), all of them into the
                Retail game's Data.lua (when its NyoTrades folder is there); config.json is Forever's alone.
                A market that fails (no answer, a broken one, a full disk) is said in a line and stops none
                of the others
"""

import json
import os
import re
import sys
import time
import traceback
from pathlib import Path

import access
import deals
import export
import game
import hours
import jumps
import known
import market
import markets
import outlook
import retail
import tsm
import api as api_module
from api import Api, ApiError
from store import KEEP_LIST_HOURS, Store

HERE = Path(__file__).resolve().parent
CONFIG, CREDENTIALS = HERE / "config.json", HERE / "credentials.json"
DATA = HERE / "data"
DATABASE = HERE / "data" / "nyotrades.sqlite"
# (Forever's NyoTrades folder and game folder: the program's own as ever, Forever's beside it when the
# program runs in Retail's folder: markets.forever_places)
FOREVER_ADDON, FOREVER_ROOT = markets.forever_places(HERE)
DATA_LUA = FOREVER_ADDON / "Data.lua"
LOCK = HERE / "data" / "running.lock"
LOCK_STALE = 30 * 60
LOG = HERE / "data" / "fetch.log"
LOG_BYTES = 200_000

# the games config.json's "game" may name: Forever's alone (Retail's realms stand in data/retail.json)
SOURCES = {name: module.SOURCE for name, module in game.GAMES.items() if name == game.CURRENT.GAME}
# the game this process serves by config.json (game.py)
THE_GAME = game.CURRENT
# what the Retail markets' last look found, for the companion's page (Forever's are the globals below and
# above): {market name: {"profile": see_profile's, "market": write_data's market_seen, of that market}}
retail_seen = {}
# the days a Retail realm's store keeps its daily lines
RETAIL_DAILY_DAYS = 90
# hours: how old what Forever AH knows of a house may get before it is read again (figures of weeks)
KNOWN_HOURS = 6
# The earlier days of the items with offers are asked of Forever AH once each, an item a request: for
# so many seconds a run at most, as far back as Data.lua carries
FILL_SECONDS = 240
# The list of what Forever AH knows of a house is read for so many seconds a run at most (it is busy for
# minutes at times, and no auctions are read meanwhile): the rest at the next. A whole list (some 40 pages)
# takes about 200 where every request first waits for Forever AH's IPv6 address to refuse, and fits
LEARN_SECONDS = 240
# the lists given up on the way, for the next run to go on from: {house ID: (when begun, known.read's part)}
known_parts = {}
# what read_tsm last found of TradeSkillMaster's files, for the companion's page: {"off", "files":
# [{"name", "checked", "updated", "missing"}]}; None before it ran
tsm_seen = None
# how much the day profile has counted (see_profile), for the companion's page: {"days", "looks",
# "measured_days", "least"}; None before it was asked
profile_seen = None
# the figures Data.lua's h.outlook was last written from (write_data), for the companion's page
# (stats.py: it shows the same and need not work them out again): {"at", "houses": {house key:
# export.outlook_figures' dict, with at and today}}; None before Data.lua was written in this run
market_seen = None
# whether someone waits for this look to end (the companion's main() sets it: an update was asked for,
# update.Updates.under_way): what can wait for the next look is then left to it. By itself nobody waits
hurried = lambda: False  # noqa: E731


def read_json(path, needed):
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        sys.exit(f"Not found: {path}")
    except json.JSONDecodeError as error:
        sys.exit(f"{path.name} is not valid JSON: {error}")
    missing = [key for key in needed if not data.get(key)]
    if missing:
        sys.exit(f"{path.name} lacks: {', '.join(missing)}")
    return data


class NotSetUp(SystemExit):
    """the first setup is not finished (companion.Markets.first_setup, by the same rule): what is missing, as text"""


def _missing(what):
    return NotSetUp(f"The first setup is not finished ({what}): start the companion and finish it on its page.")


def read_config(needed):
    """config.json as read_json gives it; without the file what the page's first setup chose (markets.read_config).
    needed: the keys a look cannot do without ("houses": one on the page's list counts)."""
    if CONFIG.exists():
        return read_json(CONFIG, needed)
    config = markets.read_config(CONFIG)
    if not config.get("region"):
        raise _missing("no region confirmed")
    if "houses" in needed:
        try:
            chosen = markets.forever_on(DATA)
        except markets.FileTrouble as error:
            sys.exit(f"{error}: set it aside on the companion's page (Settings).")
        if not chosen:
            raise _missing("no auction house chosen")
    return config


def read_access():
    """(client ID, secret) of credentials.json, else those the page keeps (access.py)"""
    if CREDENTIALS.exists():
        credentials = read_json(CREDENTIALS, ("client_id", "client_secret"))
        return credentials["client_id"], credentials["client_secret"]
    kept = access.kept(CREDENTIALS.parent / "data")
    if kept is None:
        raise _missing("no Blizzard access that can be read")
    return kept


def _api(client_id, client_secret, region):
    """the Api of read_access' access; the page's hears how its token request ends (access.hearer)"""
    api = Api(client_id, client_secret, region)
    if not CREDENTIALS.exists():
        api.heard = access.hearer(CREDENTIALS.parent / "data", client_id, client_secret)
    return api


def retail_on(here=None, folder=None):
    """whether a WoW Retail realm is switched on (data/retail.json); a file that cannot be read is said
    in a line and switches none on"""
    try:
        return any(each.enabled for each in markets.retail_markets(here or HERE, folder or DATA))
    except markets.FileTrouble as error:
        print(f"{error}: Retail is not fetched.")
        return False


def setup():
    """config.json and credentials.json (without them the page's: read_config, read_access; NotSetUp while
    something is missing) as (config, source, houses): Forever's source and the houses of
    it switched on (data/forever.json when it is there, else config.json's, as ever). config.json may name
    no house when a Retail realm is switched on (data/retail.json)."""
    retail_too = retail_on()
    config = read_config(("region", "game") if retail_too else ("region", "game", "houses"))
    client_id, client_secret = read_access()
    if config["game"] not in SOURCES:
        sys.exit(f"config.json: game is one of {', '.join(SOURCES)}")
    try:
        api = _api(client_id, client_secret, config["region"])
    except ValueError:
        sys.exit(f"config.json: region is one of {', '.join(api_module.REGIONS)}")
    source = SOURCES[config["game"]](api, config["region"])
    try:
        chosen = markets.forever_on(DATA)
    except markets.FileTrouble as error:
        print(f"{error}: " + ("the houses of config.json are fetched." if CONFIG.exists() else "Forever is not fetched."))
        chosen = None
    if chosen is None:
        try:
            houses = [source.resolve(entry) for entry in config.get("houses") or ()]
        except ValueError as error:
            sys.exit(f"config.json: {error}")
    else:
        found = markets.forever_market(config, HERE, DATA)
        houses = list(found.houses) if found else []
    return config, source, houses


def started(pid):
    """when the process of this number began (Windows' FILETIME count), None where that cannot be
    told (not Windows, no such process, not to be asked)"""
    if os.name != "nt" or not isinstance(pid, int) or not 0 < pid < 2**32:
        return None
    import ctypes
    from ctypes import wintypes

    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel.OpenProcess.restype = wintypes.HANDLE
    kernel.OpenProcess.argtypes = (wintypes.DWORD, wintypes.BOOL, wintypes.DWORD)
    handle = kernel.OpenProcess(0x1000, False, pid)  # (PROCESS_QUERY_LIMITED_INFORMATION)
    if not handle:
        return None
    try:
        times = [wintypes.FILETIME() for _ in range(4)]
        if not kernel.GetProcessTimes(wintypes.HANDLE(handle), *(ctypes.byref(each) for each in times)):
            return None
        return times[0].dwHighDateTime << 32 | times[0].dwLowDateTime
    finally:
        kernel.CloseHandle(wintypes.HANDLE(handle))


def alive(pid, since=None):
    """whether a process of this number runs (and, `since` given, is the one that began then: a
    number Windows gave anew to another is not it); a number no process can have is not running"""
    if not isinstance(pid, int) or isinstance(pid, bool) or not 0 < pid < 2**32:
        return False
    if os.name == "nt":
        import ctypes
        from ctypes import wintypes

        kernel = ctypes.WinDLL("kernel32", use_last_error=True)
        kernel.OpenProcess.restype = wintypes.HANDLE
        kernel.OpenProcess.argtypes = (wintypes.DWORD, wintypes.BOOL, wintypes.DWORD)
        try:
            handle = kernel.OpenProcess(0x1000, False, pid)  # (PROCESS_QUERY_LIMITED_INFORMATION)
        except (ctypes.ArgumentError, OverflowError, TypeError):
            return False
        if not handle:
            # (one that may not be asked is there all the same)
            return ctypes.get_last_error() == 5
        code = wintypes.DWORD()
        kernel.GetExitCodeProcess(wintypes.HANDLE(handle), ctypes.byref(code))
        kernel.CloseHandle(wintypes.HANDLE(handle))
        if code.value != 259:  # (STILL_ACTIVE)
            return False
        began = started(pid) if since is not None else None
        return began is None or began == since
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    except (OSError, OverflowError, ValueError):
        return False
    return True


def take_lock(path=None, stale=LOCK_STALE):
    """One run at a time: False when another is under way. The lock names the process that holds it
    ("<pid> <when it began>", or the pid alone where that cannot be told, as older locks do): one left
    by a process that is gone (a window closed in the middle of a run) is taken over at once, any
    other once it is older than `stale` seconds (None: never)."""
    path = path or LOCK
    path.parent.mkdir(parents=True, exist_ok=True)
    try:
        mark = path.stat().st_mtime_ns
        holder = path.read_text(encoding="utf-8", errors="replace").strip()
        old = stale is not None and time.time() - mark / 1e9 > stale
        named = re.fullmatch(r"(\d+)(?: (\d+))?", holder, re.ASCII)
        gone = named and not alive(int(named[1]), int(named[2]) if named[2] else None)
        # (another starter may have taken it over meanwhile: only the lock judged here is removed)
        if (old or gone) and path.stat().st_mtime_ns == mark \
                and path.read_text(encoding="utf-8", errors="replace").strip() == holder:
            path.unlink()
    except OSError:
        pass
    began = started(os.getpid())
    try:
        with path.open("x", encoding="utf-8") as file:
            file.write(f"{os.getpid()} {began}" if began is not None else str(os.getpid()))
        return True
    except FileExistsError:
        return False


def fetch():
    """One look: Forever's houses as ever (when any is on), then the Retail realms switched on. A failure
    of Forever's (raised, as ever) lets Retail's look run before it is raised; Retail's never raises. When
    hurried by then, Retail's is left out: the program starts anew after an update, and its first look reads all."""
    config, source, houses = setup()
    try:
        alone = take_lock()
    except OSError:
        print("The folder data beside the program cannot be written: check whether it is write-protected.")
        return 1
    if not alone:
        print("Another run is under way.")
        return 1
    results = []
    if houses and not DATA_LUA.parent.is_dir():
        # (started in Retail's folder, and no Forever beside it: never a game folder made)
        print("Forever's NyoTrades folder is not there: its houses are not fetched.")
        houses = []
    try:
        if houses:
            results.append(fetch_forever(config, source, houses))
    except Exception:
        if not hurried():
            fetch_retail(config, source.api)
        raise
    else:
        if not hurried():
            results.append(fetch_retail(config, source.api))
        if not houses and not retail_on():
            # (every house unticked in the page: a state, not a failure)
            print("No auction house is switched on.")
    finally:
        LOCK.unlink(missing_ok=True)
    return max(results, default=0)


def fetch_forever(config, source, houses):
    """Forever's part of a look, as it always was"""
    store = Store(DATABASE)
    try:
        # (TSM's files first, seconds at most: Data.lua is then written once with them and the auctions)
        read_tsm(config, houses, store)
        result = read_and_write(config, source, houses, store, DATA / "forever.json")
        # (after Data.lua is written: this takes minutes, and the auctions should not wait for it)
        learned = learn(config, houses, store)
        filled = fill(config, houses, store, first=own_items())
        if learned or filled or tsm_waiting(config, store):
            write_data(config, source, houses, store, int(time.time()))
        return result
    except PermissionError:
        print("Data.lua could not be replaced: the game is reading it. The next run writes it.")
        return 1
    finally:
        store.close()


def read_and_write(config, source, houses, store, choice=None):
    """Forever's lists read and Data.lua written. choice: the page's file of the houses switched on
    (data/forever.json): one changed since Data.lua was written makes it written anew, as config.json does"""
    now = int(time.time())
    failed, anything_new = False, False
    for house in houses:
        for kind in source.KINDS:
            try:
                rows, made = source.fetch(house, kind, store.last_snapshot(house.id, kind))
            except ApiError as error:
                print(f"{house.key} {kind}: {error}")
                failed = True
                continue
            if rows is None:
                print(f"{house.key} {kind}: nothing new")
                continue
            lines = market.summarize(rows)
            # (a list the server gives no time for counts as made now)
            new = store.add_snapshot(house.id, kind, made or now, lines, deals.find(rows))
            flows = None
            if new and getattr(source, "listed", None) is not None:
                flows = store.add_flows(house.id, kind, made or now, source.listed)
            if new:
                count_profile(store, house.id, kind, made or now, lines, flows)
            # (the lives by the server's list times only: a list without one is not taken)
            if new and made and kind == "items" and getattr(source, "lots", None) is not None:
                follow_lives(store, house.id, made, source.lots)
            anything_new = anything_new or new
            print(f"{house.key} {kind}: {len(rows)} auctions, {len(lines)} items" + ("" if new else " (already read)"))
    see_profile(store, houses)
    # (before the prune: the hourly lines the blocks are made of stay till they are made)
    fill_blocks(store, now)
    # (before the prune: the hourly lines the log has still to read stay a run longer)
    track_jumps(config, houses, store)
    unchanged = DATA_LUA.exists() and not _newer(markets.config_file(CONFIG), DATA_LUA) and not _newer(choice, DATA_LUA)
    if not anything_new and unchanged and not tsm_waiting(config, store):
        # (nothing read and the same houses asked for: the file would come out as it is)
        return 1 if failed else 0
    # (before the hourly lines an offer is judged by are dropped)
    store.judge_picks(now)
    judged = store.judge_offers(now)
    if judged:
        print(f"{judged} offers judged")
    # (a prune that fails leaves old lines a run longer, never the file unwritten; the single lists cut after
    # they were read, the blocks filled, the jump log written and the offers judged, CUT_SECONDS (store.py) a look)
    try:
        said_cut(*store.prune(now, config.get("hourly_days", 7)))
    except Exception as error:
        print(f"Prune failed: {type(error).__name__}")
    write_data(config, source, houses, store, now)
    return 1 if failed else 0


def _newer(path, than):
    """whether a file is there and was changed after `than` (both paths; None: no file)"""
    try:
        return path is not None and path.stat().st_mtime >= than.stat().st_mtime
    except OSError:
        return False


# --- WoW Retail -------------------------------------------------------------------------------------

class _Region:
    """What a look works out of the region's commodities once, for every realm: their lines and offers
    (market.summarize_tiers, deals.find), and what went and came against the list before
    (Store.count_flows_bulk, in data/retail-<region>-commodities.sqlite: the auctions of one list, near a
    million, kept once and not in every realm's store), for every realm's store to keep (Store.keep_flows).
    A flow that cannot be counted is said in a line (failed: the look is a partial failure); the realms then
    keep no flow of that list."""

    def __init__(self, folder, region):
        self.path, self.found, self.summed, self.failed = Path(folder) / f"retail-{region}-commodities.sqlite", None, None, False

    def summary(self, kind, tiers, rows):
        """(lines, offers) of a list: the region's commodities worked out once a look"""
        if kind != "commodities":
            return market.summarize_tiers(tiers), deals.find(rows)
        if self.summed is None or self.summed[0] is not tiers:
            self.summed = tiers, market.summarize_tiers(tiers), deals.find(rows)
        return self.summed[1], self.summed[2]

    def flows(self, at, listed):
        if self.found is None:
            self.found = None, None
            try:
                store = Store(self.path)
                try:
                    self.found = store.count_flows_bulk(0, "commodities", at, listed.rows(), keep=False)
                finally:
                    store.close()
            except Exception as error:
                self.failed = True
                print(f"Retail commodities flow not counted: {type(error).__name__}")
        return self.found


def fetch_retail(config, credentials, here=None, folder=None, api=None, now=None):
    """The Retail realms switched on (markets.py), each into its own store, then all of them into the
    Retail game's Data.lua (when its NyoTrades folder is there). credentials: an Api whose client ID and
    secret are taken (Forever's); api: the Api to ask (the tests'). The region's commodities are read
    once. A realm that fails is said in a line (by its key, never a name) and stops none of the others;
    nothing here raises but KeyboardInterrupt. Returns 1 when something failed, else 0."""
    here, folder = here or HERE, folder or DATA
    try:
        listed = markets.retail_markets(here, folder)
    except markets.FileTrouble as error:
        print(f"{error}: Retail is not fetched.")
        return 1
    # (what the page shows of markets no longer listed goes)
    for name in [name for name in retail_seen if name not in {each.name for each in listed}]:
        del retail_seen[name]
    found = [each for each in listed if each.enabled]
    if not found:
        return clear_retail(config, here, folder, now)
    region, failed, stores, committed, unopened = found[0].region, False, {}, [], []
    try:
        if api is None:
            api = Api(credentials.client_id, credentials.client_secret, region)
            api.heard = getattr(credentials, "heard", None)
        source = retail.Retail(api, region)
        for at, market_ in enumerate(found):
            house = market_.houses[0]
            try:
                stores[market_.name] = Store(market_.database, RETAIL_DAILY_DAYS)
            except Exception as error:
                print(f"{house.key}: store not opened ({type(error).__name__})")
                failed = True
                unopened.append(house.key)
                continue
            if not house.realms:
                # (the realms of the house, which the addon finds it by: asked once, kept)
                try:
                    realms = markets.refresh_members(api, region, house.id, folder)
                    found[at] = market_._replace(houses=(retail.house({"id": house.id, "realms": realms}),))
                except (ApiError, markets.FileTrouble, ValueError) as error:
                    print(f"{house.key}: its realms not known yet ({error})")
        found = [each for each in found if each.name in stores]
        # (the items' names and kinds of the Retail game's saved settings, nothing else of them)
        retail_names(here, stores)
        source.ask_commodities(stores[each.name].last_snapshot(each.houses[0].id, "commodities") for each in found)
        region_flows = _Region(folder, region)
        for market_ in found:
            try:
                failed = read_retail(config, source, market_, stores[market_.name], region_flows, now, committed) or failed
            except Exception as error:
                print(f"{market_.houses[0].key}: not read ({type(error).__name__})")
                failed = True
        failed = failed or region_flows.failed
        target = markets.data_lua(here, retail.GAME)
        if target is None:
            print("Retail Data.lua: no NyoTrades folder in the Retail game's folder")
        elif unopened:
            # (a file without a realm switched on would tell the addon it is gone: the one there stays)
            print(f"Retail Data.lua kept as it was: the store of {', '.join(unopened)} could not be opened")
        elif committed or not target.exists() or _newer(folder / "retail.json", target) \
                or _newer(folder / f"retail-{region}-connected.json", target):
            failed = write_retail(config, source, found, stores, target, now) or failed
    except Exception as error:
        print(f"Retail not read: {type(error).__name__}")
        failed = True
    finally:
        for store in stores.values():
            try:
                store.close()
            except Exception:
                pass
    return 1 if failed else 0


def clear_retail(config, here, folder, now=None):
    """No Retail realm switched on: a Retail Data.lua that still holds houses (fetched no more) is written
    once without any, while data/retail.json is there (the addon then asks the player to choose a realm).
    Returns 1 when that failed."""
    target = markets.data_lua(here, retail.GAME)
    if not (folder / "retail.json").exists() or target is None or not target.exists():
        return 0
    try:
        with target.open("rb") as file:
            head = file.read(4096)
    except OSError:
        return 0
    if b'NyoTradesData.houses["' not in head:
        return 0
    region = config.get("region") if isinstance(config.get("region"), str) and config["region"].lower() in retail.REGIONS else "eu"
    try:
        region = markets.chosen(folder)[0] or region.lower()
    except markets.FileTrouble:
        region = region.lower()
    return 1 if write_retail(config, retail.Retail(None, region), [], {}, target, now) else 0


# {(saved file, market name): (its modification time, its size) when its names were last kept in that store}
retail_names_seen = {}


def retail_names(here, stores):
    """Item names and kinds for the Retail realms' Items view, from the Retail game's saved settings of the
    addon (WTF/Account/*/SavedVariables/NyoTrades.lua of the Retail game's folder): its tables of item
    names (NyoTradesDB.names: the items the characters hold, as the addon names them some seconds after
    login) and item kinds (NyoTradesDB.kinds, kind_names), read with learn.py's reader, nothing else of
    the file (no character, gold, journal, ledger or stock: those follow later). Kept into each realm's
    store ({market name: store}) when the file changed since. Never a look's failure: a file that does not
    read is said in a line naming the kind of error, and read again when it changes."""
    import learn  # (here: learn's reader only)

    root = markets.game_folders(here).get(retail.GAME)
    if root is None or not stores:
        return
    for path in sorted(root.glob("WTF/Account/*/SavedVariables/NyoTrades.lua")):
        try:
            state = path.stat()
            mark = (state.st_mtime_ns, state.st_size)
        except OSError:
            continue
        waiting = [name for name in stores if retail_names_seen.get((str(path), name)) != mark]
        if not waiting:
            continue
        try:
            db = learn.read_lua(path.read_bytes().decode("utf-8-sig", errors="replace")).get("NyoTradesDB")
            db = db if isinstance(db, dict) else {}
            given = db.get("names") if isinstance(db.get("names"), dict) else {}
            names = {name: key for name, key in given.items() if isinstance(name, str) and isinstance(key, str) and learn.item_of(key)}
            kinds = learn.read_kinds(db.get("kinds"), db.get("kind_names"))
        except OSError:
            # (held by the game just now: read with the next look)
            continue
        except Exception as error:
            print(f"Retail item names not read: {type(error).__name__}")
            for name in waiting:
                retail_names_seen[(str(path), name)] = mark
            continue
        for name in waiting:
            store = stores[name]
            try:
                with store.db:
                    store.db.executemany("INSERT OR REPLACE INTO item_name VALUES (?, ?)", names.items())
                    if kinds[0] or kinds[1]:
                        store.add_kinds(*kinds)
                retail_names_seen[(str(path), name)] = mark
            except Exception as error:
                print(f"Retail item names not kept: {type(error).__name__}")


def read_retail(config, source, market_, store, region_flows, now=None, committed=None):
    """One Retail realm's lists read into its store (read_and_write's part, without Data.lua). Each list
    kept is told in committed (a list: the realm's key), before anything after it can fail, so that the
    Data.lua is written with it even when the rest of the realm's look fails. Returns whether something
    failed."""
    now = int(time.time()) if now is None else now
    house = market_.houses[0]
    committed = [] if committed is None else committed
    failed, anything_new = False, False
    for kind in source.KINDS:
        try:
            rows, made = source.fetch(house, kind, store.last_snapshot(house.id, kind))
        except ApiError as error:
            print(f"{house.key} {kind}: {error}")
            failed = True
            continue
        if rows is None:
            print(f"{house.key} {kind}: nothing new")
            continue
        lines, offers = region_flows.summary(kind, source.tiers, rows)
        at = made or now
        new = store.add_snapshot(house.id, kind, at, lines, offers)
        if new:
            committed.append(house.key)
            if kind == "commodities":
                flows, seconds = region_flows.flows(at, source.listed)
                if flows is not None:
                    store.keep_flows(house.id, kind, at, flows, seconds)
            else:
                flows, _ = store.count_flows_bulk(house.id, kind, at, source.listed.rows())
            count_profile(store, house.id, kind, at, lines, flows)
        if new and made and kind == "items" and source.lots is not None:
            follow_lives(store, house.id, made, source.lots)
        anything_new = anything_new or new
        print(f"{house.key} {kind}: {len(source.listed)} auctions, {len(lines)} items" + ("" if new else " (already read)"))
    try:
        retail_seen.setdefault(market_.name, {})["profile"] = dict(store.profile_seen(house.id), least=hours.LEAST_DAYS)
    except Exception:
        pass
    fill_blocks(store, now)
    track_jumps(config, [house], store)
    if anything_new:
        store.judge_picks(now)
        judged = store.judge_offers(now)
        if judged:
            print(f"{house.key}: {judged} offers judged")
        try:
            said_cut(*store.prune(now, config.get("hourly_days", 7)))
        except Exception as error:
            print(f"Prune failed: {type(error).__name__}")
    return failed


def write_retail(config, source, found, stores, target, now=None):
    """The Retail game's Data.lua of the realms switched on (export.write_parts, bounded by
    export.retail_caps; no TSM). Returns True when it failed (said in a line)."""
    now = int(time.time()) if now is None else now
    parts = [(stores[each.name], each.houses[0]) for each in found]
    seen = {}
    try:
        counts = export.write_parts(target, parts, source, source.region, now, config.get("history_days", 30), config.get("deals", 600),
                                    False, seen, export.retail_caps(len(parts)))
    except PermissionError:
        print("Retail Data.lua could not be replaced: the game is reading it. The next run writes it.")
        return True
    except Exception as error:
        print(f"Retail Data.lua not written: {type(error).__name__}")
        return True
    for each in found:
        key = each.houses[0].key
        retail_seen.setdefault(each.name, {})["market"] = {"at": now, "houses": {key: seen[key]} if key in seen else {}}
    for key, count in counts.items():
        print(f"Retail Data.lua: {key}, {count} items")
    if not counts:
        print("Retail Data.lua: no house has data yet")
    return False


def count_profile(store, house, kind, at, lines, flows):
    """A new list counted into the day profile (Store.count_look). Never a look's failure: what goes
    wrong is a line naming the kind of error only (no folder of this computer), and the list is
    counted later from its hourly lines, without what went, with the next one that is."""
    try:
        store.count_look(house, kind, at, lines, flows)
    except Exception as error:
        print(f"Day profile not counted: {type(error).__name__}")


def follow_lives(store, house, at, lots):
    """A new item list taken into the lives of its auctions (Store.add_lives). Never a look's failure:
    what goes wrong is a line naming the kind of error only; the lives go on with the next list (one
    missed list ends those gone meanwhile as unknown)."""
    try:
        store.add_lives(house, at, lots)
    except Exception as error:
        print(f"Lives not followed: {type(error).__name__}")


def said_cut(cut, held, waiting, failed=None):
    """the lines of what Store.cut_lists did: lists cut, lists kept past the 48 hours and why, lists that wait
    for the next look, the kind of error that stopped the cut (the rest of the prune went on); nothing where
    there is nothing to say"""
    if failed:
        print(f"Lists not cut: {failed}")
    if cut:
        print(f"Lists cut: {cut}")
    if held:
        print(f"Lists kept past {KEEP_LIST_HOURS} h: " + ", ".join(f"{n} ({why})" for why, n in sorted(held.items())))
    if waiting:
        print(f"Lists still to cut: {waiting}")


def fill_blocks(store, now):
    """The blocks of the lists kept before the block table was there (Store.fill_blocks: the newest first,
    store.FILL_BLOCK_SECONDS a look, the rest at the next). Never a look's failure: what goes wrong is a
    line naming the kind of error only; the blocks are made with the next look."""
    try:
        made = store.fill_blocks(now)
        if made:
            print(f"Blocks made from the lists kept: {made}")
    except Exception as error:
        print(f"Blocks not filled: {type(error).__name__}")


def track_jumps(config, houses, store):
    """The new commodities lists read into the jump log (jumps.track_all: at its first start it is filled
    from what the store holds, jumps.FILL_SECONDS a look, the rest at the next). Never a look's failure:
    what goes wrong is a line naming the kind of error only; the lists are read with the next look."""
    try:
        rules = jumps.rules_now()
        jumps.track_all(store, [house.id for house in houses], config.get("history_days", jumps.HISTORY_DAYS),
                        rules.get("lone_units", jumps.LONE_UNITS))
    except Exception as error:
        print(f"Jump log not written: {type(error).__name__}")


def see_profile(store, houses):
    """profile_seen for the companion's page: the days and lists the day profile has counted, of the
    house that has most (a store that cannot say leaves what was there)"""
    global profile_seen
    try:
        seen = [store.profile_seen(house.id) for house in houses]
    except Exception:
        return
    profile_seen = {name: max((each[name] for each in seen), default=0) for name in ("days", "looks", "measured_days")}
    profile_seen["least"] = hours.LEAST_DAYS


def write_data(config, source, houses, store, now):
    global market_seen
    change = _tsm_mark(store.tsm_change)
    seen = {}
    counts = export.write(
        DATA_LUA, store, source, houses, config["region"], now, config.get("history_days", 30), config.get("deals", 600),
        config.get("tsm") is not False, seen,
    )
    market_seen = {"at": now, "houses": seen}
    # (marked only once the file is written: one the game held is written with them next run)
    if change:
        _tsm_mark(store.set_tsm_exported, change)
    for key, count in counts.items():
        print(f"Data.lua: {key}, {count} items")
    if not counts:
        print("Data.lua: no house has data yet")


def own_items(root=None):
    """The items the player trades and watches, as the addon last saved them (the game writes its
    settings at logout and /reload: WTF/Account/*/SavedVariables/NyoTrades.lua, the goods it gave
    advice on and the watch list): plain item IDs as text, in no order. Empty when there is no such file."""
    root = root or FOREVER_ROOT
    items = set()
    for path in root.glob("WTF/Account/*/SavedVariables/NyoTrades.lua"):
        try:
            text = path.read_text(encoding="utf-8", errors="replace")
        except OSError:
            continue
        for name in ("ware_day", "watch"):
            for block in re.findall(r'\["%s"\]\s*=\s*\{(.*?)\}' % name, text, re.S):
                items.update(re.findall(r'"(\d+)"', block))
    return sorted(items, key=int)


def fill(config, houses, store, source=known, clock=time.time, first=()):
    """Asks Forever AH for the earlier days of the player's own items (first: own_items, for the house
    that is theirs), then of the items with offers that were not asked for yet, the
    most profitable first, and after them of the items that turn over most (those export.py writes
    more of: their curves start with a month, not with the day the fetcher first ran), the most first;
    the first house of config.json first (the player's own), until FILL_SECONDS are over or
    the look is hurried (a wait of a request's is given up then too). Returns how many items were filled.
    "known": false in config.json turns it off."""
    if config.get("known") is False or hurried():
        return 0
    until, done = clock() + FILL_SECONDS, 0

    def stop():
        return hurried() or clock() >= until

    # (the tests' own sources know no stop)
    more = {"stop": stop} if source is known else {}
    since = int(clock()) - config.get("history_days", 30) * 86400
    for house in houses:
        # (gear with a random ending is one item there: its days would be of all endings)
        items = list(first) if house is houses[0] else []
        items += [item for item, _, _ in store.offers(house.id, config.get("deals", 600)) if ":" not in item and item not in items]
        current, _ = store.current(house.id, THE_GAME.KINDS)
        seen = set(items)
        items += [
            item for item in outlook.turned(current, {row[0]: row[1:] for row in store.known(house.id)}, export.MORE)
            if ":" not in item and item not in seen
        ]
        waiting = store.unfilled(house.id, items)
        if not waiting:
            continue
        try:
            key = source.house_key(config["region"], house.id, **more)
            for item in waiting:
                if stop():
                    break
                store.fill_days(house.id, item, source.history(key, item, since, **more))
                done += 1
        except known.Stopped:
            pass
        except known.Unavailable as error:
            print(f"{house.key}: {error}")
        if done:
            print(f"{house.key}: earlier days of {done} items from Forever AH, {max(0, len(waiting) - done)} to go")
        break  # (one house a run)
    return done


def learn(config, houses, store, read=None, now=None, clock=time.time):
    """Reads what Forever AH knows of the one house whose figures are oldest, when they are older than
    KNOWN_HOURS (one a run: a list takes minutes). True when a whole list was read and stored. One given
    up, after LEARN_SECONDS, when the look is hurried (nothing is said then) or for want of an answer, goes
    on at the next look from the pages it has (known_parts), begun anew once they are older than KNOWN_HOURS.
    read: the tests' own (None: known.read). "known": false in config.json turns it off."""
    if config.get("known") is False or not houses or hurried():
        return False
    now, until = int(clock()) if now is None else now, clock() + LEARN_SECONDS
    house = min(houses, key=lambda h: store.known_at(h.id) or 0)
    if now - (store.known_at(house.id) or 0) < KNOWN_HOURS * 3600:
        return False
    part, begun = {}, now
    if read is None:
        begun, part = known_parts.get(house.id, (now, part))
        # (one begun later than now: the clock was set back)
        if not 0 <= now - begun < KNOWN_HOURS * 3600:
            begun, part = now, {}
        known_parts[house.id] = begun, part
    try:
        if read is None:
            figures = known.read(config["region"], house.id, stop=lambda: hurried() or clock() >= until, part=part)
        else:
            figures = read(config["region"], house.id)
    except known.Stopped:
        if not hurried():
            print(f"{house.key}: Forever AH knows {len(part.get('known', ()))} items so far, the rest at the next look")
        return False
    except known.Unavailable as error:
        print(f"{house.key}: {error}")
        return False
    known_parts.pop(house.id, None)
    if not figures:
        print(f"{house.key}: Forever AH knows no item")
        return False
    # (a list put together over several looks is as old as its first page)
    store.set_known(house.id, begun, figures)
    print(f"{house.key}: Forever AH knows {len(figures)} items")
    return True


def tsm_waiting(config, store):
    """whether what was read of TSM's files is not in Data.lua yet (False when they are switched off)"""
    return config.get("tsm") is not False and bool(_tsm_mark(store.tsm_pending))


def _tsm_mark(do, *arguments):
    """the store's marks of TSM's files read or written: a store that cannot say counts as nothing to do"""
    try:
        return do(*arguments)
    except Exception:
        return None


def read_tsm(config, houses, store, ask=tsm.ask, now=None):
    """Reads those of TradeSkillMaster's public files (tsm.py) that are due: each house's at most
    every tsm.REALM_HOURS, the region's every tsm.REGION_HOURS, a file that was not there once a day.
    True when something changed that Data.lua carries. A file that fails is said in a line and left as
    it was: nothing else of the look waits on it. "tsm": false in config.json turns it off."""
    global tsm_seen
    if config.get("tsm") is False:
        tsm_seen = {"off": True, "files": []}
        return False
    now = int(time.time()) if now is None else now
    game_name, region = config.get("game", THE_GAME.GAME), config["region"]
    files = [(f"realm {h.id}", h.key, tsm.realm_url(game_name, region, h), tsm.REALM_HOURS, h.id) for h in houses]
    files.append((f"region {region}", f"region {region}", tsm.region_url(game_name, region), tsm.REGION_HOURS, None))
    changed, seen = False, []
    for name, label, url, hours, house in files:
        asked = False
        # (whatever goes wrong, the rest of the look goes on without it; a file whose state cannot be
        # read is not asked for)
        try:
            state = store.tsm_file(name)
            if state and state["asked"] > now:
                # (the clock was set back: asked now, so the file waits one interval at most)
                store.tsm_asked(name, now)
                state["asked"] = now
            if tsm.due(state, now, hours):
                asked = True
                changed = _read_tsm_file(store, name, label, url, house, region, state, ask, now) or changed
                state = store.tsm_file(name)
            if state:
                seen.append({"name": label, "checked": state["checked"], "updated": state["updated"], "missing": bool(state["missing"])})
        except Exception as error:
            print(f"TSM {label} failed: {error}")
            if asked:
                _tsm_mark(store.tsm_asked, name, now)
    tsm_seen = {"off": False, "files": seen}
    return changed


def _read_tsm_file(store, name, label, url, house, region, state, ask, now):
    """One of TSM's files asked for (by its ETag and time when it was read before) and kept. True when
    what Data.lua carries of it changed."""
    status, text, etag, modified = ask(url, state and state["etag"], state and state["modified"])
    if status == 304:
        store.tsm_asked(name, now, checked=True, etag=etag, modified=modified)
        print(f"TSM {label}: not changed")
        return False
    if status == 404:
        store.tsm_asked(name, now, missing=True)
        print(f"TSM {label}: no file")
        return bool(state and state["updated"])
    rows, updated = tsm.parse(text, tsm.REALM if house is not None else tsm.REGION)
    if not rows:
        raise tsm.Unavailable("the file has no items")
    if house is not None:
        store.set_tsm_realm(house, name, now, updated, etag, modified, rows)
    else:
        store.set_tsm_region(region, name, now, updated, etag, modified, rows)
    made = time.strftime(" (file of %Y-%m-%d %H:%M UTC)", time.gmtime(updated)) if updated else ""
    print(f"TSM {label}: {len(rows)} items read{made}")
    return True


def realms(text, folder=None, api=None, region=None):
    """The WoW Retail realms whose name or slug holds the text, from the region's list (markets.index:
    asked of the API once a week, kept in the data folder): name and slug a line. The region is that
    of data/retail.json, else config.json's. Says nothing of the realms chosen. Its lines carry realms'
    names: they are for the window, never to be sent into a file (main refuses it with --log)."""
    folder = folder or DATA
    if api is None or region is None:
        config = read_config(("region",))
        client_id, client_secret = read_access()
        try:
            region = markets.chosen(folder)[0] or config["region"]
        except markets.FileTrouble:
            region = config["region"]
        try:
            api = _api(client_id, client_secret, region)
        except ValueError:
            api, region = None, None
    try:
        found = markets.search(markets.index(api, region, folder), text)
    except ApiError as error:
        print(f"Realms: {error}")
        return 1
    except ValueError:
        print("Realms: the region is none of " + ", ".join(markets.retail.REGIONS))
        return 1
    except markets.FileTrouble as error:
        print(f"Realms: {error}")
        return 1
    if not found:
        print("No realm found (at least 2 letters).")
    for each in found:
        print(f"{each['name']:<32} {each['slug']}")
    return 0


def list_houses():
    for line in THE_GAME.house_table():
        print(line)
    return 0


def price(item):
    _, source, houses = setup()
    store = Store(DATABASE)
    for house in houses:
        current, at = store.current(house.id, source.KINDS)
        line = current.get(item)
        age = f"{(int(time.time()) - at) // 60} min old" if at else "no data"
        if line:
            print(f"{house.key} ({age}): market {line[0]}, low {line[1]}, {line[2]} units in {line[3]} listings")
        else:
            print(f"{house.key} ({age}): not listed")
    store.close()
    return 0


def week(item):
    _, _, houses = setup()
    store = Store(DATABASE)
    parts = ("00-06", "06-12", "12-18", "18-24")
    for house in houses:
        slots = store.week(house.id, item)
        print(f"{house.key}: " + ("mean market / units gone per list (lists read)" if slots else "nothing yet"))
        for slot in sorted(slots):
            n, mean, gone = slots[slot]
            print(f"  {('Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun')[slot // 4]} {parts[slot % 4]}  {mean:>9}  {gone:>8.1f}  ({n})")
    store.close()
    return 0


def write():
    config, source, houses = setup()
    store = Store(DATABASE)
    try:
        write_data(config, source, houses, store, int(time.time()))
    except PermissionError:
        print("Data.lua could not be replaced: the game is reading it. Try again.")
        return 1
    finally:
        store.close()
    return 0


def outcomes():
    _, _, houses = setup()
    store = Store(DATABASE)
    for house in houses:
        rows = store.outcomes(house.id)
        print(f"{house.key}: " + ("sat when found / outcome / offers" if rows else "nothing judged yet"))
        totals = {}
        for sat, outcome, count in rows:
            totals[sat] = totals.get(sat, 0) + count
        for sat, outcome, count in rows:
            print(f"  {sat:<7} {outcome:<5} {count:>6}  {100 * count // totals[sat]:>3}%")
    store.close()
    return 0


def trim_log():
    """the log's older half is dropped once it is long (written beside it, then put in its place; a
    log another process holds just now is left whole till the next time)"""
    LOG.parent.mkdir(parents=True, exist_ok=True)
    if LOG.exists() and LOG.stat().st_size > LOG_BYTES:
        temporary = LOG.with_suffix(".tmp")
        try:
            lines = LOG.read_text(encoding="utf-8", errors="replace").splitlines(keepends=True)
            temporary.write_text("".join(lines[len(lines) // 2:]), encoding="utf-8")
            os.replace(temporary, LOG)
        except OSError:
            try:
                temporary.unlink(missing_ok=True)
            except OSError:
                pass


def log_to_file():
    """Everything printed goes to data/fetch.log, each run under a line with its time: a run the
    scheduled task starts has no window to print in. The log's older half is dropped once it is long."""
    trim_log()
    sys.stdout = sys.stderr = LOG.open("a", encoding="utf-8", buffering=1)
    print(time.strftime("--- %Y-%m-%d %H:%M"))


def main(arguments):
    # (realms' names are never written into the log)
    if "--log" in arguments and "realms" in arguments:
        print(__doc__)
        return 2
    if "--log" in arguments:
        arguments = [argument for argument in arguments if argument != "--log"]
        log_to_file()
        try:
            return main(arguments)
        except Exception:  # (without a window, an error not written here is never seen)
            traceback.print_exc()
            return 1
    if not arguments:
        return fetch()
    if arguments == ["houses"]:
        return list_houses()
    if len(arguments) == 2 and arguments[0] == "price":
        return price(arguments[1])
    if arguments == ["outcomes"]:
        return outcomes()
    if arguments == ["write"]:
        return write()
    if len(arguments) == 2 and arguments[0] == "week":
        return week(arguments[1])
    if len(arguments) == 2 and arguments[0] == "realms":
        return realms(arguments[1])
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
