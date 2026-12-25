"""The markets one companion serves: what one store (database) holds.

    forever                  WoW Forever, as config.json names its houses (data/nyotrades.sqlite, as ever)
    retail-<region>-<id>     one connected realm of WoW Retail (data/retail-<region>-<id>.sqlite), with
                             the region's commodities in the same store

The Retail realms the player chose stand in data/retail.json, numbers only (no realm's name):

    {"region": "eu", "realms": [1403, 1105], "off": [1105], "picked": {"1403": 1404}}
        picked: by connected realm, the realm the player picked it by (the page shows its name);
        realms: the connected realms' numbers in the player's order, MOST_LISTED at most; off: those of
        them not fetched just now (switched off: they stay listed, their stores stay as they are and
        age). At most MOST_REALMS are on: of a file that has more, the first MOST_REALMS on count as on
        and the rest as off. A missing "off" is none off.

Forever's houses are switched on and off in the page too (any of forever.HOUSES, Hardcore's as well),
in a file of the data folder the page owns, by the houses' keys; config.json, which only the player
edits, is never written:

    data/forever.json   {"on": ["Normal-Alliance", "PvP-Horde", ...]}
        the houses fetched, all into the one Forever store as ever. While the file (or its "on") is
        not there, config.json's houses are the choice, as ever; once the page wrote it, it is the
        choice, and config.json's list was only where it started from.

A switched-off house or realm is not fetched; nothing of it is deleted.

What the API says of a region's realms is kept beside it:

    data/retail-<region>-realms.json      the region's realms, {"at", "locale", "realms": [{"id", "name",
                                          "slug"}]}: public, the one place realm names are kept (for the
                                          page's settings: shown nowhere else), read anew after INDEX_DAYS
    data/retail-<region>-connected.json   {"at", "houses": {connected realm number: [its realms' numbers]}}

Where the games are: the program stands in <game folder>/Interface/AddOns/NyoTrades/fetcher, and the game
folders are siblings (_forever_, _retail_). It runs from either; its data folder, config.json and
credentials.json are those beside it. A game's Data.lua goes into that game's NyoTrades folder: the
program's own when it runs in that game's folder (Forever's: as it always was), else the sibling's, when
there is one.

config.json is read by read_config alone (fetch.read_json for the look, with its own words for a file not as
it should be). A player need not have one: without it the program goes by its defaults and by what the page's
first setup wrote,

    data/setup.json     {"region": "eu", "access": "unchecked"}
        region: the one the player confirmed on the page (not there: none confirmed yet); access: the
        Blizzard access the page keeps is not checked yet, or "refused" (access.py; not there: checked)

and the houses are those of forever.json and retail.json. With a config.json its region counts, never
setup.json's. credentials.json is never read here.
"""

import functools
import json
import os
import re
import tempfile
import threading
import time
from collections import namedtuple
from pathlib import Path

import forever
import retail

# the folders of the games under the game's root folder, by the game
FOLDERS = {forever.GAME: "_forever_", retail.GAME: "_retail_"}
ADDON = Path("Interface") / "AddOns" / "NyoTrades"
# the Retail realms (connected realms) one companion fetches at most (those switched on), and lists at most
MOST_REALMS = 3
MOST_LISTED = 12
# days after which the region's list of realms is asked for anew
INDEX_DAYS = 7
# the texts a realm's name and slug may be (any other entry of the API's list is left out)
SLUG = re.compile(r"[a-z0-9][a-z0-9-]{0,63}", re.ASCII)
NAME_MOST = 64
# a realm's link to its connected realm, as the API gives it
CONNECTED_HREF = re.compile(r"/connected-realm/([1-9][0-9]{0,9})(?:[/?]|$)", re.ASCII)
# the hits a search gives at most
FOUND_MOST = 25

# name: "forever" or "retail-eu-1403"; game: the game's module; region; houses: the game's Houses;
# database: the store's file; data_lua: the Data.lua the market's houses go into (None: that game's
# NyoTrades folder is not there); saved_root: the game folder whose WTF holds the addon's saved settings;
# off: the keys of its houses listed but switched off (a Retail realm's; Forever's market has only the
# houses switched on); enabled: whether it is fetched
Market = namedtuple("Market", "name game region houses database data_lua saved_root off enabled",
                    defaults=(frozenset(), True))


def fetched(market):
    """the houses of a market that are fetched: those not switched off"""
    return tuple(house for house in market.houses if house.key not in market.off)


class TooMany(ValueError):
    """a realm switched on more than MOST_REALMS"""


class TooManyListed(TooMany):
    """a realm listed more than MOST_LISTED"""


class RegionLocked(ValueError):
    """a realm of another region added while the list holds realms (the list is of one region)"""


# a market's name as the page and its server name it: Forever's, or a Retail realm's ("retail-eu-1403")
MARKET_NAME = re.compile(r"forever|retail-(?:us|eu|kr|tw)-[1-9][0-9]{0,9}", re.ASCII)


# --- where things are -----------------------------------------------------------------------------

def game_folders(here):
    """{game: its game folder} of the program in `here` (the fetcher folder): its own game's folder, the
    other game's beside it (whether there or not). A program not in a game's folder counts as Forever's,
    as it always did, with no other game beside it."""
    here = Path(here)
    try:
        own = here.parents[3]
    except IndexError:
        return {forever.GAME: None}
    found = {game: own.parent / folder for game, folder in FOLDERS.items()}
    if own.name not in FOLDERS.values():
        return {forever.GAME: own}
    found[next(game for game, folder in FOLDERS.items() if folder == own.name)] = own
    return found


def own_game(here):
    """the game whose folder the program stands in (Forever when it stands in none)"""
    here = Path(here)
    try:
        name = here.parents[3].name
    except IndexError:
        return forever.GAME
    return next((game for game, folder in FOLDERS.items() if folder == name), forever.GAME)


def forever_places(here):
    """(Forever's NyoTrades folder, Forever's game folder) of the program in `here`: its own, as they always
    were, when it runs in Forever's folder (or in no game's folder); Forever's beside it when it runs in
    Retail's (Forever's Data.lua, Companion.lua and saved settings are there, whether that folder is there
    or not: the caller looks)"""
    here = Path(here)
    folders = game_folders(here)
    if own_game(here) == forever.GAME or folders.get(forever.GAME) is None:
        try:
            return here.parent, here.parents[3]
        except IndexError:
            return here.parent, here.parent
    return folders[forever.GAME] / ADDON, folders[forever.GAME]


def data_lua(here, game):
    """the Data.lua of a game: beside the program for its own game (fetch.DATA_LUA), else in the other
    game's NyoTrades folder; None when that folder is not there"""
    here = Path(here)
    if game == own_game(here):
        return here.parent / "Data.lua"
    folder = game_folders(here).get(game)
    if folder is None or not (folder / ADDON).is_dir():
        return None
    return folder / ADDON / "Data.lua"


# --- files of the data folder ---------------------------------------------------------------------

class FileTrouble(Exception):
    """a file of the data folder that cannot be read or written: the message names the file alone"""


class Unreadable(FileTrouble):
    """retail.json or forever.json is there but cannot be read: it is never written over (set_aside
    moves it out of the way, on the player's word)"""


class Unwritable(FileTrouble):
    """a file could not be written (held open by another program, no room, no right): left as it was"""


# tries and the seconds between them when the file to replace is held open (Windows refuses meanwhile)
REPLACE_TRIES, REPLACE_WAIT = 5, 0.2


def _read(path, cache=False):
    """A JSON object of the data folder (a byte-order mark at its start is no fault: the player may
    edit these files), None when the file is not there. One that is there but cannot be read, or is no
    JSON object: Unreadable; a cache's (cache True) counts as not there, it is asked for anew."""
    path = Path(path)
    found = None
    for attempt in range(REPLACE_TRIES):
        try:
            found = json.loads(path.read_text(encoding="utf-8-sig"))
            break
        except FileNotFoundError:
            return None
        except PermissionError:
            # (the page may be putting a new one in its place just now)
            if attempt < REPLACE_TRIES - 1:
                time.sleep(REPLACE_WAIT)
        except (OSError, ValueError, RecursionError):
            break
    if isinstance(found, dict):
        return found
    if cache:
        return None
    raise Unreadable(f"{path.name} cannot be read")


def _write(path, value):
    """A JSON object written whole or not at all: into a file of its own beside it first, then put in
    its place (tried REPLACE_TRIES times while the place is held open). Unwritable when it cannot be."""
    path = Path(path)
    temporary = None
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        handle, temporary = tempfile.mkstemp(prefix=path.name + ".", suffix=".tmp", dir=path.parent)
        with os.fdopen(handle, "w", encoding="utf-8") as file:
            file.write(json.dumps(value, ensure_ascii=False, separators=(",", ":")))
        for attempt in range(REPLACE_TRIES):
            try:
                os.replace(temporary, path)
                return
            except PermissionError:
                if attempt == REPLACE_TRIES - 1:
                    raise
                time.sleep(REPLACE_WAIT)
    except PermissionError:
        raise Unwritable(f"{path.name} could not be written: another program holds it open") from None
    except OSError as error:
        raise Unwritable(f"{path.name} could not be written ({type(error).__name__})") from None
    finally:
        if temporary is not None and os.path.exists(temporary):
            try:
                os.unlink(temporary)
            except OSError:
                pass


def set_aside(folder, name):
    """A file of the player's choice that cannot be read (retail.json, forever.json) moved out of the way
    as <name>.broken (an older such one replaced), so that a new choice can be written; the player is
    asked first (the page). Nothing when it is not there; ValueError for one that can be read."""
    if name not in ("retail.json", "forever.json"):
        raise ValueError("no such file")
    path = Path(folder) / name
    try:
        found = _read(path)
    except Unreadable:
        pass
    else:
        if found is not None:
            raise ValueError("the file can be read")
        return
    try:
        os.replace(path, path.with_name(name + ".broken"))
    except FileNotFoundError:
        pass
    except OSError as error:
        raise Unwritable(f"{name} could not be moved ({type(error).__name__})") from None


def _number(value):
    return retail._number(value)


# the page's requests come in threads of their own: a change reads a file and writes it anew whole, one
# change at a time (choose, add_realm, remove_realm, switch_realm, switch_house)
_LOCK = threading.RLock()


def _locked(change):
    @functools.wraps(change)
    def locked(*arguments, **named):
        with _LOCK:
            return change(*arguments, **named)
    return locked


# --- config.json, or the first setup's file -------------------------------------------------------

SETUP_FILE = "setup.json"


def read_setup(folder):
    """what the page's first setup wrote (data/setup.json): {"region": one of the API's, "access": "unchecked" or "refused"},
    each only where it is there; {} without the file. One that cannot be read counts as not there: it is
    the page's own, the setup asks again."""
    found = _read(Path(folder) / SETUP_FILE, cache=True) or {}
    kept = {"region": found["region"]} if found.get("region") in retail.REGIONS else {}
    if found.get("access") in ("unchecked", "refused"):
        kept["access"] = found["access"]
    return kept


@_locked
def write_setup(folder, **changes):
    """values of data/setup.json changed (None: taken out), the others kept; not written when nothing
    changes. ValueError for a region that is none; Unwritable when it cannot be written."""
    if changes.get("region") is not None and changes["region"] not in retail.REGIONS:
        raise ValueError("no such region")
    had = read_setup(folder)
    kept = {name: value for name, value in {**had, **changes}.items() if value is not None}
    if kept != had:
        _write(Path(folder) / SETUP_FILE, kept)


def read_config(path):
    """config.json's content as it is (whatever JSON value it holds); without the file the defaults: the
    region confirmed on the page (none: no "region"), Forever, no house (the page's choice files have
    them), all else as when config.json does not name it. OSError or ValueError for a file that is there
    but does not read."""
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        region = read_setup(path.parent / "data").get("region")
        return {"game": forever.GAME, "houses": [], **({"region": region} if region else {})}


def config_file(path):
    """the file read_config goes by: config.json, or the first setup's while there is none"""
    return path if path.exists() else path.parent / "data" / SETUP_FILE


def chosen(folder):
    """(region, [connected realm numbers], {those switched off}) of data/retail.json: the realms the
    player chose, in their order, MOST_LISTED at most; of those not named off the first MOST_REALMS are
    on, any more count as off. (None, [], set()) when there is none, or names no known region; Unreadable
    when it is there but cannot be read. Any other key it holds is not read."""
    found = _read(Path(folder) / "retail.json") or {}
    region = found.get("region") if found.get("region") in retail.REGIONS else None
    given = found.get("realms") if region and isinstance(found.get("realms"), list) else []
    numbers = []
    for each in given:
        if _number(each) is not None and each not in numbers:
            numbers.append(each)
    numbers = numbers[:MOST_LISTED]
    # (numbers only: true is no 1, and what cannot be one is passed over)
    named = {each for each in found.get("off") if _number(each) is not None} if isinstance(found.get("off"), list) else set()
    off = {each for each in numbers if each in named}
    # (the limit counts the realms switched on)
    on = [each for each in numbers if each not in off]
    off.update(on[MOST_REALMS:])
    return region, numbers, off


def picked(folder):
    """{connected realm number: the number of the realm the player picked it by} of data/retail.json
    ("picked": numbers only; the page shows that realm's name from the region's realm list); a realm
    without one is shown by its connected realm's number. Unreadable as chosen."""
    found = _read(Path(folder) / "retail.json") or {}
    given = found.get("picked") if isinstance(found.get("picked"), dict) else {}
    kept = {}
    for key, value in given.items():
        if isinstance(key, str) and key.isdigit() and _number(int(key)) is not None and _number(value) is not None:
            kept[int(key)] = value
    return kept


@_locked
def choose(folder, region, numbers, off=(), picks=None):
    """data/retail.json written anew: the region, the connected realms' numbers, those switched off and
    (picks: {connected realm: realm}; None: as the file has them) the realms they were picked by, numbers
    only. TooMany for more than MOST_REALMS switched on or MOST_LISTED listed; ValueError for a region or
    number that is none; Unreadable when the file there cannot be read (it is not written over);
    Unwritable when it cannot be written."""
    if region not in retail.REGIONS:
        raise ValueError("no such region")
    numbers, off = list(numbers), list(off)
    if any(_number(each) is None for each in numbers + off):
        raise ValueError("no such connected realm")
    numbers = list(dict.fromkeys(numbers))
    off = [each for each in numbers if each in set(off)]
    _read(Path(folder) / "retail.json")
    picks = picked(folder) if picks is None else dict(picks)
    if any(_number(key) is None or _number(value) is None for key, value in picks.items()):
        raise ValueError("no such realm")
    if len(numbers) > MOST_LISTED:
        raise TooManyListed(f"at most {MOST_LISTED} realms listed")
    if len(numbers) - len(off) > MOST_REALMS:
        raise TooMany(f"at most {MOST_REALMS} realms switched on")
    kept = {str(each): picks[each] for each in numbers if each in picks}
    _write(Path(folder) / "retail.json", {"region": region, "realms": numbers, "off": off, "picked": kept})


@_locked
def add_realm(folder, region, number, realm=None):
    """A connected realm added to the list (at its end; one listed already stays where it is), switched
    on while fewer than MOST_REALMS are, else listed switched off; realm: the number of the realm the
    player picked it by. Returns whether it is on. A region other than the list's: a new list while the
    list is empty, RegionLocked while it is not. TooManyListed when MOST_LISTED are listed."""
    had, numbers, off = chosen(folder)
    picks = picked(folder)
    if had != region:
        if had and numbers:
            raise RegionLocked("the list is of another region")
        numbers, off, picks = [], set(), {}
    if number not in numbers:
        if len(numbers) - len(off) >= MOST_REALMS:
            off.add(number)
        numbers.append(number)
    if realm is not None:
        picks[number] = realm
    choose(folder, region, numbers, off, picks)
    return number not in off


@_locked
def remove_realm(folder, number):
    """A connected realm taken off the list (its store stays in the data folder)"""
    region, numbers, off = chosen(folder)
    if region and number in numbers:
        choose(folder, region, [each for each in numbers if each != number], off - {number})


@_locked
def switch_realm(folder, number, on):
    """A listed connected realm switched on or off. TooMany when switching on one more than
    MOST_REALMS; ValueError for one not listed."""
    region, numbers, off = chosen(folder)
    if number not in numbers:
        raise ValueError("no such realm in the list")
    choose(folder, region, numbers, off - {number} if on else off | {number})


def forever_on(folder):
    """the keys of Forever's houses switched on in the page (data/forever.json "on"), those that are
    keys of a house, by the house's number; None while the file says nothing of them (config.json's
    houses are the choice then, as ever); Unreadable when the file is there but cannot be read"""
    given = (_read(Path(folder) / "forever.json") or {}).get("on")
    if not isinstance(given, list):
        return None
    return sorted({each for each in given if isinstance(each, str) and forever.house_id(each) is not None}, key=forever.house_id)


def config_keys(config):
    """the keys of the houses config.json names (read by the caller), in its order, each once"""
    found = []
    for entry in (config.get("houses") or ()) if isinstance(config, dict) else ():
        house = forever.house(entry)
        if house is not None and house.key not in found:
            found.append(house.key)
    return found


@_locked
def switch_house(folder, key, on, config=None):
    """One of Forever's houses (by its key, "Normal-Alliance"; any of forever.HOUSES, Hardcore's too)
    switched on or off in data/forever.json. While that file names none yet, config.json's houses
    (config, read by the caller) are the start; from then on the file is the choice. config.json is
    never written. ValueError for a key that is none; Unreadable when the file there cannot be read (it
    is not written over); Unwritable when it cannot be written."""
    if forever.house_id(key) is None:
        raise ValueError("no such house")
    now = forever_on(folder)
    keys = set(config_keys(config) if now is None else now)
    keys = keys | {key} if on else keys - {key}
    _write(Path(folder) / "forever.json", {"on": sorted(keys, key=forever.house_id)})


# --- the region's realms, from the API ------------------------------------------------------------

def _region(region):
    """the region, ValueError when it is none of the API's"""
    if region not in retail.REGIONS:
        raise ValueError("no such region")
    return region


def _index_path(folder, region, locale="en_GB"):
    """the region's realm list kept in a language (its names are in it): one file a language, so that a
    page in either language finds its own and none is asked for anew at each change of language"""
    language = "de" if str(locale).lower().startswith("de") else "en"
    return Path(folder) / f"retail-{_region(region)}-realms-{language}.json"


def _connected_path(folder, region):
    return Path(folder) / f"retail-{_region(region)}-connected.json"


def _asked(api, path, namespace, said, locale="en_GB"):
    """api.get's answer as a JSON object; an answer that is none is a broken one (ApiError). said: how
    a failure is told (a realm's slug never goes into a message: it would reach the log)"""
    from api import ApiError  # (api imports nothing of this)

    try:
        data, _ = api.get(path, namespace, locale=locale)
    except ApiError as error:
        raise ApiError(f"{said}: {str(error).split(' for ')[0]}") from None
    if not isinstance(data, dict):
        raise ApiError(f"{said}: Broken answer")
    return data


def _realm(entry):
    """an entry of the API's list of realms as {"id", "name", "slug"}, None when it is not as it should be"""
    if not isinstance(entry, dict):
        return None
    number, name, slug = _number(entry.get("id")), entry.get("name"), entry.get("slug")
    if number is None or not isinstance(slug, str) or not SLUG.fullmatch(slug):
        return None
    if not isinstance(name, str) or not name.strip() or len(name) > NAME_MOST or any(c < " " for c in name):
        return None
    return {"id": number, "name": name.strip(), "slug": slug}


def index(api, region, folder, locale="en_GB", now=None):
    """The region's realms [{"id", "name", "slug"}] by name: as kept, while younger than INDEX_DAYS
    and of the same locale; else asked of the API (/data/wow/realm/index) and kept. An API that fails,
    or an answer without a realm that can be taken, leaves what was kept (api.ApiError when nothing is;
    such an answer is never kept)."""
    from api import ApiError  # (api imports nothing of this)

    path = _index_path(folder, region, locale)
    now = time.time() if now is None else now
    kept = _read(path, cache=True)
    realms = kept.get("realms") if kept else None
    fresh = isinstance(realms, list) and kept.get("locale") == locale and isinstance(kept.get("at"), (int, float)) \
        and 0 <= now - kept["at"] < INDEX_DAYS * 86400
    if fresh:
        return [each for each in map(_realm, realms) if each]
    try:
        data = _asked(api, "/data/wow/realm/index", f"dynamic-{region}", "The region's realms", locale)
        given = data.get("realms")
        found = [each for each in map(_realm, given if isinstance(given, list) else ()) if each]
        if not found:
            raise ApiError("The region's realms: no realm in the answer")
    except ApiError:
        if isinstance(realms, list):
            return [each for each in map(_realm, realms) if each]
        raise
    found.sort(key=lambda each: (each["name"].casefold(), each["id"]))
    with _LOCK:
        _write(path, {"at": int(now), "locale": locale, "realms": found})
    return found


def search(realms, text, most=FOUND_MOST):
    """the realms whose name or slug holds the text (any case), by name, `most` at most; none for a text
    of under 2 characters"""
    text = (text or "").strip().casefold()
    if len(text) < 2:
        return []
    return [each for each in realms if text in each["name"].casefold() or text in each["slug"]][:most]


def connected(api, region, slug, folder, now=None):
    """(connected realm number, [the numbers of its realms]) of a realm by its slug, asked of the API
    (/data/wow/realm/{slug}, then members) and kept in the connected file. ValueError for a slug that
    is none; api.ApiError for an answer without a connected realm, or as asked (never with the slug)."""
    from api import ApiError  # (api imports nothing of this)

    if not isinstance(slug, str) or not SLUG.fullmatch(slug):
        raise ValueError("no such realm")
    data = _asked(api, f"/data/wow/realm/{slug}", f"dynamic-{_region(region)}", "The realm's auction house")
    link = data.get("connected_realm")
    href = link.get("href") if isinstance(link, dict) else None
    found = CONNECTED_HREF.search(href) if isinstance(href, str) else None
    if not found or _number(int(found[1])) is None:
        raise ApiError("The realm's auction house: none in the answer")
    number = int(found[1])
    return number, refresh_members(api, region, number, folder, now)


def refresh_members(api, region, number, folder, now=None):
    """[the numbers of a connected realm's realms] asked of the API (/data/wow/connected-realm/{id}) and
    kept in the connected file; api.ApiError for an answer without a realm"""
    from api import ApiError  # (api imports nothing of this)

    data = _asked(api, f"/data/wow/connected-realm/{number}", f"dynamic-{_region(region)}", f"Realm-{number}")
    given = data.get("realms")
    realms = sorted({_number(each.get("id")) for each in given if isinstance(each, dict)} - {None}) if isinstance(given, list) else []
    if not realms:
        raise ApiError(f"Realm-{number}: no realm in the answer")
    keep_members(folder, region, number, realms, now)
    return realms


@_locked
def keep_members(folder, region, number, realms, now=None):
    """a connected realm's realms kept in the connected file (numbers only)"""
    path = _connected_path(folder, region)
    if _number(number) is None or any(_number(each) is None for each in realms):
        raise ValueError("no such connected realm")
    kept = _read(path, cache=True) or {}
    houses = kept.get("houses") if isinstance(kept.get("houses"), dict) else {}
    houses[str(number)] = list(realms)
    _write(path, {"at": int(time.time() if now is None else now), "houses": houses})


def members(folder, region, number):
    """the numbers of a connected realm's realms as kept; [] when not known"""
    kept = _read(_connected_path(folder, region), cache=True) or {}
    houses = kept.get("houses") if isinstance(kept.get("houses"), dict) else {}
    given = houses.get(str(number))
    return sorted({each for each in given if _number(each) is not None}) if isinstance(given, list) else []


# --- the markets ----------------------------------------------------------------------------------

def forever_market(config, here, folder):
    """Forever's market: config.json's region (read by the caller) and the houses switched on, all in
    the one store as ever. The houses: data/forever.json's "on" once the page wrote it, else config.json's
    (as ever, in its order, the player's own first); of the file's, those config.json names first in its
    order, then the rest by their numbers. None when no house is on (the store stays as it is)."""
    given = config_keys(config)
    on = forever_on(folder)
    keys = given if on is None else [key for key in given if key in on] + [key for key in on if key not in given]
    if not keys:
        return None
    houses = tuple(forever.House(forever.house_id(key), key, *key.rsplit("-", 1)) for key in keys)
    region = config.get("region") if isinstance(config, dict) else None
    return Market(forever.GAME, forever, region, houses, Path(folder) / "nyotrades.sqlite",
                  data_lua(here, forever.GAME), game_folders(here).get(forever.GAME))


def retail_markets(here, folder):
    """the Retail markets the player chose (data/retail.json), one a connected realm, in their order,
    those switched off among them (enabled False)"""
    region, numbers, off = chosen(folder)
    if not region:
        return []
    target, root = data_lua(here, retail.GAME), game_folders(here).get(retail.GAME)
    found = []
    for number in numbers:
        house = retail.house({"id": number, "realms": members(folder, region, number)})
        found.append(Market(f"retail-{region}-{number}", retail, region, (house,), Path(folder) / f"retail-{region}-{number}.sqlite",
                            target, root, frozenset({house.key}) if number in off else frozenset(), number not in off))
    return found


def every(config, here, folder):
    """every market: Forever's first (when config.json names houses), then the Retail realms chosen;
    switched off ones too (enabled False: their stores are shown, not fetched)"""
    first = forever_market(config, here, folder)
    return ([first] if first else []) + retail_markets(here, folder)
