"""The access to Blizzard's API (a client ID and its secret): where it comes from, and the one the page keeps.

credentials.json beside the program, while it is there, is the access: the player's own file, never written,
moved or removed here. Without it, the one typed into the companion's page counts:

    data/blizzard_key.json     ID and secret as one entry, kept as the AI's key is (ai.Keys: protected by
                               Windows for this user; elsewhere a file only its owner may read)
    data/setup.json            "access": "unchecked" or "refused", how the entry stands (not there: checked);
                               a word only, nothing made of the access itself

Neither is ever told: not to the page (it learns a word of STATES only), not in a line, an error or an address.
"""

import re
import threading
import time
from pathlib import Path

import markets
from api import REFUSED, Api, ApiError

KEY_FILE, ENTRY = "blizzard_key.json", "blizzard"
# file: credentials.json is there; set: kept by the page; unchecked: kept, but Blizzard could not be asked when it
# was saved; refused: kept, but Blizzard refused it since; none; unreadable: kept, but by another Windows user or
# on another computer (the last three: to be typed in)
STATES = ("file", "set", "unchecked", "refused", "none", "unreadable")
# (the ID and the secret are sent as "ID:secret": no colon in the ID)
CLIENT_ID = re.compile(r"[\x21-\x39\x3b-\x7e]{1,200}")
SECRET = re.compile(r"[\x21-\x7e]{1,200}")
# tries and the seconds between them when the key file is there but held for a moment
HELD_TRIES, HELD_PAUSE = 10, 0.05
# one ai.Keys a file: it goes by what it last read while the file is held for a moment
_KEYS = {}
# the access and its mark are changed and compared by one thread at a time (never held while Blizzard is asked)
_LOCK = threading.RLock()


class Unsaved(Exception):
    """the access could not be kept or removed (the file held, no room, no right)"""


def _keys(folder):
    import ai  # (here: it imports fetch, which imports this module)

    path = Path(folder) / KEY_FILE
    return _KEYS.setdefault(path, ai.Keys(path))


def _read(folder, ask, nothing):
    """ask(the keys), once more when it found `nothing` though the file is there: ai.Keys reads once, and of a
    file held at the first read after the start it knows nothing yet"""
    keys = _keys(folder)
    found = ask(keys)
    for _ in range(HELD_TRIES):
        if found != nothing:
            break
        try:
            keys.path.read_bytes()
        except FileNotFoundError:
            break
        except OSError:
            time.sleep(HELD_PAUSE)
            continue
        return ask(keys)
    return found


def _state(folder):
    """how the access kept by the page stands: one of STATES but "file\""""
    found = _read(folder, lambda keys: keys.state(ENTRY), "none")
    return markets.read_setup(folder).get("access", "set") if found == "set" else found


def state(credentials, folder):
    """one of STATES; credentials: credentials.json's path"""
    return "file" if Path(credentials).exists() else _state(folder)


def kept(folder):
    """(client ID, secret) the page keeps, None when there is none to be had"""
    found = _read(folder, lambda keys: keys.get(ENTRY), None)
    parts = found.reveal().split(":", 1) if found else ()
    return tuple(parts) if len(parts) == 2 else None


def save(folder, client_id, secret, region, api=None):
    """The access typed into the page, checked by one token request (Api.token, as every look's) and kept.
    Returns "set", "refused" (not kept, what was kept before stays) or, when Blizzard could not be asked,
    "unchecked" (kept) or "unreachable" (not kept: a checked one is kept already, and stays). ValueError for
    an ID or a secret that cannot be one; Unsaved. api: the tests' stub, api(client_id, secret, region)."""
    if not CLIENT_ID.fullmatch(client_id) or not SECRET.fullmatch(secret):
        raise ValueError("no such access")
    mark = None
    try:
        (api or Api)(client_id, secret, region).token()
    except ApiError as error:
        if error.status in REFUSED:
            return "refused"
        mark = "unchecked"
    with _LOCK:
        if mark and _state(folder) == "set":
            return "unreachable"
        # (a checked one: the key first, when it cannot be written nothing has changed. An unchecked one: its mark
        # first, a key kept without it would count as checked; a mark without a key counts for nothing)
        if mark:
            before = markets.read_setup(folder).get("access")
            _marked(folder, mark)
            try:
                _put(folder, client_id, secret)
            except Unsaved:
                # (the key kept before stands as it stood. With no mark known of it "unchecked" stays: without
                # a key it counts for nothing, and a key is never taken for checked by a mark that was not read)
                if before:
                    _mark(folder, before)
                raise
        else:
            _put(folder, client_id, secret)
            _marked(folder, None)
    return mark or "set"


def _put(folder, client_id, secret):
    _change(lambda keys: keys.put(ENTRY, f"{client_id}:{secret}"), folder)


def forget(folder):
    """the access the page keeps removed (credentials.json is never touched)"""
    with _LOCK:
        _change(lambda keys: keys.remove(ENTRY), folder)
        _mark(folder, None)


def _change(change, folder):
    import ai

    try:
        change(_keys(folder))
    except (OSError, ai.Held):
        raise Unsaved from None


def _marked(folder, mark):
    """the mark written, Unsaved when it cannot be"""
    try:
        markets.write_setup(folder, access=mark)
    except markets.Unwritable:
        raise Unsaved from None


def _mark(folder, mark):
    try:
        markets.write_setup(folder, access=mark)
    except markets.Unwritable:
        pass  # (told again at the next token request)


def hearer(folder, client_id, secret):
    """what an Api made of the access kept tells how its token request ended (Api.heard): given, the access is
    checked; refused, it is marked so. Only while that very access is still the one kept: one saved meanwhile
    keeps its own mark."""
    def heard(given):
        with _LOCK:
            if kept(folder) == (client_id, secret):
                _mark(folder, None if given else "refused")
    return heard
