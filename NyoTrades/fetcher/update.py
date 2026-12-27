"""New versions of NyoTrades (the addons and the companion, one package with one version): looked for in a
public GitHub repository's releases, installed when the player says so, and the version before brought
back when the player wants that.

    python update.py --recover     an install that was broken off half way (the computer went off) put back;
                                   the launcher does it before it starts the companion. Never asks the network
    python update.py --failed      the launcher's when the companion ended with an error: a version that never came
                                   up can be taken back here, without the page. Ends with 0 when it was

This file imports nothing of ours: with an install broken off half way, the other files may be of two
versions, and this one must still run to put them back.

A release carries two files: version.json ({"version", "sha256", "size", "notes": {"de", "en"}}, of the
package) and NyoTrades.zip (tools/build_release.py makes both). The package holds the folders NyoTrades (with
fetcher inside) and NyoTrades_Professions, perhaps further ones named NyoTrades_<Name> (_goes says where those
are written), and in fetcher/release.json what it is: {"version", "files": {name: SHA-256}}, a file's name its
path in the package. Only names such a list has are ever written or removed: the
new package's written, those only the old one had removed (and only while they are as the old package made
them); release.json itself besides. protected() is a second guard on top: the player's own files.

What is kept in the folder the caller names (the companion: data/update):
    previous.zip   the files as they were before the last install (index.json in it says where they belong)
    undo.zip       the same, of the install under way; it becomes previous.zip when all went well
    journal.json   there only while files are being changed: {"phase": "writing" or "done", "keep"}
    state.json     {"done": the last install, "skipped": the version the player went back from, "up": the version that
                   has come up, "coming", "port", "paused": what the program started anew by an update goes by}
    update.lock    held by the one process that changes files (_alone)

Every failure is a Trouble with a code; the page has the words for each ("u.p.<code>").
"""

import contextlib
import hashlib
import http.client
import io
import json
import os
import re
import stat
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import warnings
import zipfile
from collections import namedtuple
from pathlib import Path

# "owner/name" of the public repository whose releases are looked at; empty: no looking for updates at all
REPOSITORY = "NoryiE/nyotrades"
# where a repository's newest release has its files (%s: the repository)
ADDRESS = "https://github.com/%s/releases/latest/download/"
VERSION_FILE, PACKAGE_FILE = "version.json", "NyoTrades.zip"
REPOSITORY_NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9._-]{1,100}", re.ASCII)
# bytes at most: version.json, the package, and all its files unpacked; files in it at most
VERSION_BYTES, PACKAGE_BYTES, UNPACKED_BYTES, FILES_MOST = 64 * 1024, 32 * 1024 * 1024, 64 * 1024 * 1024, 2000
# the notes' characters at most, in each language
NOTES_MOST = 1500
# seconds at most: one wait for the network, a whole check, a whole download, the changing of the files
QUIET, CHECK_SECONDS, DOWNLOAD_SECONDS, INSTALL_SECONDS = 20, 60, 15 * 60, 120
# seconds between two checks
EVERY = 24 * 3600
# seconds after an install the page still says so at its top
FRESH = 30 * 60
# seconds a program runs after which its version counts as come up, its first look over or not
UP_SECONDS = 120
# the code the companion ends with to be started anew by its launcher
RESTART = 75
# the busy codes that end by themselves, the loop doing right after them what was asked for meanwhile: an
# install is taken all the same (Updates.ask)
WAITED = ("look",)

MAIN, PROFESSIONS = "NyoTrades", "NyoTrades_Professions"
# the name of an addon's folder that goes along with NyoTrades; the folders in a package at most, NyoTrades counted
COMPANION, FOLDERS_MOST = re.compile(r"NyoTrades_[A-Za-z0-9]{1,24}", re.ASCII), 8
MANIFEST = "NyoTrades/fetcher/release.json"
TOCS = (f"{MAIN}/{MAIN}.toc", f"{PROFESSIONS}/{PROFESSIONS}.toc")
# without these a package is none
NEEDED = TOCS + ("NyoTrades/fetcher/companion.py", "NyoTrades/fetcher/update.py", "NyoTrades/fetcher/NyoTrades Companion.cmd")
# the files that are the player's or made while the program runs, never in a package, never touched, in
# lower case: Data.lua and Companion.lua with what they are written to first (export.py, companion.py), the
# settings the player writes, the data folder
PROTECTED = frozenset(("nyotrades/data.lua", "nyotrades/data.tmp", "nyotrades/companion.lua", "nyotrades/fetcher/config.json",
                       "nyotrades/fetcher/credentials.json", "nyotrades/fetcher/rules.json"))
PROTECTED_FOLDER = "nyotrades/fetcher/data"
# the ending of a file being written, before it takes its place
NEW = ".nyo-new"
VERSION = re.compile(r"\d{1,5}(?:\.\d{1,5}){1,3}", re.ASCII)
SHA = re.compile(r"[0-9a-f]{64}", re.ASCII)
# a part of a name in a package: plain letters only, neither a dot nor a space at its end (Windows drops those)
PART = re.compile(r"[A-Za-z0-9_](?:[A-Za-z0-9_. -]*[A-Za-z0-9_-])?", re.ASCII)
RESERVED = re.compile(r"(?:con|prn|aux|nul|com[0-9]|lpt[0-9])(?:\..*)?", re.IGNORECASE)
LOOPBACK = ("127.0.0.1", "localhost")
# the games' folders, side by side (markets.FOLDERS)
GAMES = ("_forever_", "_retail_")
UNDO, PREVIOUS, JOURNAL, STATE, ALONE = "undo.zip", "previous.zip", "journal.json", "state.json", "update.lock"
# the detail of a Trouble when a backup is of another folder than the program's: the game was moved since
MOVED = "another folder"
# (state.json is written by the loop and by the thread that says the version has come up)
_STATE = threading.Lock()
# a file held by another program: tried so often, so many seconds apart
HELD_TRIES, HELD_PAUSE = 20, 0.05

# what a newer release is: notes {"de", "en"}, either or both, {} without
Offer = namedtuple("Offer", "version sha256 size notes")
# an AddOns folder with NyoTrades in it: whether its NyoTrades has a fetcher and whether NyoTrades_Professions is
# beside it; files: {name: SHA-256} the package installed there owns ({} when it was not a package's); known: the
# folders that package had, in lower case (none when it cannot be told)
Place = namedtuple("Place", "addons fetcher professions files known")
# a file to write (data: bytes) or to remove (None) in the place of that number
Change = namedtuple("Change", "place name data")


class Trouble(Exception):
    """what went wrong: a code the page has words for, and a detail for the window and the log (names of the
    package's files or a kind of error only, no folder)"""

    def __init__(self, code, detail=""):
        super().__init__(f"{code}: {detail}" if detail else code)
        self.code, self.detail = code, detail


class Stopped(Exception):
    """the program is to end: given up"""


# --- versions and names -----------------------------------------------------------------------------

def numbers(version):
    """a version's numbers, the zeros at its end left out (0.6 is 0.6.0)"""
    found = [int(part) for part in version.split(".")]
    while found and not found[-1]:
        found.pop()
    return tuple(found)


def newer(version, than):
    """whether a version is higher than another, number by number (0.10.0 is higher than 0.9.0)"""
    return numbers(version) > numbers(than)


def toc_version(text):
    """the version a .toc's text names, None when it names none"""
    found = re.search(r"(?m)^## Version:[ \t]*(\S+)[ \t]*\r?$", text)
    return found[1] if found and VERSION.fullmatch(found[1]) else None


def installed(addon):
    """the version of the addon in the folder `addon`, as its .toc says (true of a hand-made copy too)"""
    try:
        return toc_version((Path(addon) / f"{MAIN}.toc").read_text(encoding="utf-8", errors="replace"))
    except OSError:
        return None


def safe_name(name):
    """whether a name is a file's in a folder a package may have (NyoTrades, NyoTrades_<Name>), and nothing
    else: no way out of it, no drive, no name Windows reads as something else"""
    if not isinstance(name, str) or len(name) > 160:
        return False
    parts = name.split("/")
    return 2 <= len(parts) <= 8 and (parts[0] == MAIN or COMPANION.fullmatch(parts[0]) is not None) \
        and all(PART.fullmatch(part) and not RESERVED.fullmatch(part) for part in parts)


def protected(name):
    """whether a name is one of the player's own files, or one made while the program runs"""
    name = name.lower()
    return name in PROTECTED or name == PROTECTED_FOLDER or name.startswith(PROTECTED_FOLDER + "/") \
        or "__pycache__" in name.split("/") or name.endswith((".pyc", ".tmp", NEW))


def digest(data):
    return hashlib.sha256(data).hexdigest()


def manifest_of(text):
    """{"version", "files"} of a release.json's text; None when it is not one (one bad name: none)"""
    try:
        given = json.loads(text)
        version, files = given["version"], given["files"]
        good = isinstance(version, str) and VERSION.fullmatch(version) and isinstance(files, dict) and all(
            safe_name(name) and not protected(name) and name != MANIFEST and isinstance(sha, str) and SHA.fullmatch(sha)
            for name, sha in files.items())
    except (ValueError, KeyError, TypeError, RecursionError):
        return None
    return {"version": version, "files": files} if good else None


# --- asking the repository --------------------------------------------------------------------------

def _loopback(url):
    parts = urllib.parse.urlsplit(url)
    return parts.scheme == "http" and parts.hostname in LOOPBACK


def _allowed(url):
    """whether an address is GitHub's own, or one GitHub serves release files from, by https"""
    try:
        parts = urllib.parse.urlsplit(url)
        host = parts.hostname or ""
        return parts.scheme == "https" and parts.port in (None, 443) and parts.username is None \
            and (host == "github.com" or host.endswith(".githubusercontent.com"))
    except ValueError:
        return False


class _Redirects(urllib.request.HTTPRedirectHandler):
    """a redirect followed only to GitHub's hosts (the tests' stub on this computer: only to itself)"""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        local = _loopback(req.full_url)
        if not (_loopback(newurl) if local else _allowed(newurl)):
            raise Trouble("redirect")
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def _open(request, timeout):
    return urllib.request.build_opener(_Redirects).open(request, timeout=timeout)


# what opens every address asked here (the tests give one that fails for any but this computer's own)
OPEN = _open


def _read(url, version, most, halt=None):
    """the answer of an address in pieces, `most` bytes at most. Nothing of the player goes with the
    request: the program's name and version only. halt: an event that ends the reading."""
    if not (_allowed(url) or _loopback(url)):
        raise Trouble("redirect")
    request = urllib.request.Request(url, headers={"User-Agent": f"NyoTrades-Companion/{version}"})
    try:
        with OPEN(request, QUIET) as answer:
            length = answer.headers.get("Content-Length") or ""
            if length.isdigit() and int(length) > most:
                raise Trouble("too_large")
            count = 0
            while True:
                # (read1: what has come, so that a slow sender is noticed between two pieces)
                piece = answer.read1(65536)
                if halt is not None and halt.is_set():
                    raise Stopped
                if not piece:
                    break
                count += len(piece)
                if count > most:
                    raise Trouble("too_large")
                yield piece
            if length.isdigit() and count < int(length):
                raise Trouble("noanswer", "cut short")
    except urllib.error.HTTPError as error:
        error.close()
        # (no release yet, or one without these files)
        raise Trouble("none_yet" if error.code == 404 else "status", str(error.code)) from None
    except (OSError, http.client.HTTPException, ValueError) as error:
        raise Trouble("noanswer", type(error).__name__) from None


def clean_notes(given):
    """the notes of a version.json as plain text, {"de", "en"} (a language without any left out): control
    characters gone, cut at NOTES_MOST with an ellipsis"""
    notes = {}
    for language in ("de", "en"):
        text = given.get(language) if isinstance(given, dict) else None
        if not isinstance(text, str):
            continue
        text = "".join(c for c in text.replace("\r\n", "\n") if c == "\n" or c.isprintable()).strip()
        if len(text) > NOTES_MOST:
            text = text[:NOTES_MOST - 1].rstrip() + "\u2026"
        if text:
            notes[language] = text
    return notes


def offer_of(raw):
    """the Offer a version.json's bytes make; Trouble when they are not one"""
    try:
        given = json.loads(raw.decode("utf-8"))
        version, sha, size = given["version"], given["sha256"], given["size"]
        good = isinstance(version, str) and VERSION.fullmatch(version) and isinstance(sha, str) and SHA.fullmatch(sha) \
            and isinstance(size, int) and not isinstance(size, bool) and size > 0
    except (ValueError, KeyError, TypeError, RecursionError):
        good = False
    if not good:
        raise Trouble("bad_answer")
    if size > PACKAGE_BYTES:
        raise Trouble("too_large")
    return Offer(version, sha, size, clean_notes(given.get("notes")))


def base_of(repository):
    """the address of a repository's newest release, None without a repository"""
    return ADDRESS % repository if REPOSITORY_NAME.fullmatch(repository or "") else None


def check(base, version, halt=None):
    """the release at `base` when it is newer than `version`, else None"""
    offer = offer_of(b"".join(_read(base + VERSION_FILE, version, VERSION_BYTES, halt)))
    return offer if newer(offer.version, version) else None


def download(base, offer, version, halt=None):
    """the package's bytes, of the size and the SHA-256 the offer names"""
    data = b"".join(_read(base + PACKAGE_FILE, version, offer.size, halt))
    if len(data) != offer.size or digest(data) != offer.sha256:
        raise Trouble("damaged")
    return data


# --- the package looked through ---------------------------------------------------------------------

def inspect(data, version):
    """The package's bytes looked through before anything of it is written: (its manifest, {name: bytes}).
    One entry that is not as it should be refuses the whole (Trouble "package", naming it). Everything is
    held in memory: what is written later is what was looked at here."""
    def bad(why, name=""):
        return Trouble("package", f"{why} {name!r}" if name else why)

    contents, seen, total = {}, set(), 0
    try:
        with zipfile.ZipFile(io.BytesIO(data)) as package:
            entries = package.infolist()
            if len(entries) > FILES_MOST:
                raise bad("too many files")
            for entry in entries:
                # (the name as it stands in the zip: Python turns a backslash into a slash by itself)
                name = entry.orig_filename
                if name != entry.filename or not safe_name(name):
                    raise bad("a name not allowed:", name[:200])
                if protected(name):
                    raise bad("a file of the player's:", name)
                if name.lower() in seen:
                    raise bad("a name twice:", name)
                seen.add(name.lower())
                mode = entry.external_attr >> 16
                if stat.S_IFMT(mode) not in (0, stat.S_IFREG) or entry.external_attr & 0x410:
                    raise bad("not a plain file:", name)
                if entry.flag_bits & 0x1 or entry.compress_type not in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED):
                    raise bad("not packed plainly:", name)
                # (counted by what really comes out, whatever the zip says)
                with package.open(entry) as file:
                    content = file.read(UNPACKED_BYTES - total + 1)
                total += len(content)
                if total > UNPACKED_BYTES:
                    raise bad("too large unpacked")
                contents[name] = content
    except Trouble:
        raise
    except Exception as error:
        # (whatever a broken zip brings about: zipfile's errors, zlib's, a wrong count)
        raise bad(f"not readable ({type(error).__name__})") from None
    # (a file's name that is another's folder)
    for name in seen:
        parts = name.split("/")
        if any("/".join(parts[:n]) in seen for n in range(1, len(parts))):
            raise bad("a file in a file:", name)
    manifest = manifest_of(contents[MANIFEST]) if MANIFEST in contents else None
    if manifest is None:
        raise bad("no list of its files")
    if manifest["version"] != version:
        raise bad("another version than announced")
    if set(manifest["files"]) != set(contents) - {MANIFEST}:
        raise bad("its list names other files")
    for name, sha in manifest["files"].items():
        if digest(contents[name]) != sha:
            raise bad("not as its list says:", name)
    tops = sorted({name.split("/")[0] for name in contents})
    if len(tops) > FOLDERS_MOST:
        raise bad("too many folders")
    # (two spellings of one folder: their .toc files are a name twice, see above)
    tocs = [f"{top}/{top}.toc" for top in tops]
    for name in (*NEEDED, *tocs):
        if name not in contents:
            raise bad("missing:", name)
    for name in tocs:
        if toc_version(contents[name].decode("utf-8", errors="replace")) != version:
            raise bad("another version in", name)
    for name, content in contents.items():
        if name.endswith(".py"):
            try:
                with warnings.catch_warnings():
                    warnings.simplefilter("ignore")
                    compile(content, name, "exec", dont_inherit=True)
            except (SyntaxError, ValueError):
                # (this computer's Python may be too old for it: better known now than after)
                raise bad("this Python cannot run", name) from None
    return manifest, contents


# --- the folders ------------------------------------------------------------------------------------

def _patiently(do):
    """do() again a few times while Windows says the file is held"""
    for attempt in range(HELD_TRIES):
        try:
            return do()
        except PermissionError:
            if attempt == HELD_TRIES - 1:
                raise
            time.sleep(HELD_PAUSE)


def _bytes_of(path):
    """a file's bytes, None when there is none"""
    try:
        return _patiently(Path(path).read_bytes)
    except (FileNotFoundError, NotADirectoryError):
        return None


def _at(addons, name):
    return Path(addons).joinpath(*name.split("/"))


def _real(path):
    return os.path.normcase(os.path.realpath(path))


def _manifest_in(fetcher):
    """the list in a fetcher folder; one without a version and files when there is none"""
    raw = _bytes_of(fetcher / "release.json")
    return (manifest_of(raw) if raw else None) or {"version": None, "files": {}}


def game_folders(here):
    """the game folder the program in `here` stands in, and the other games' beside it (whether there or
    not), as markets.game_folders has them (not imported: see above)"""
    own = Path(here).parent.parent.parent.parent
    return [own.parent / name for name in GAMES] if own.name in GAMES else [own]


def _addons_of(here):
    """the real paths of the AddOns folders the program in `here` may change at all: its own, and the
    other games' beside it. A backup's list that names any other is not followed."""
    return {_real(Path(here).parent.parent)} | {_real(folder / "Interface" / "AddOns") for folder in game_folders(here)}


def _unlinked(addons, name):
    """Trouble "linked" when a file's way leads through a link (a symbolic link or a junction): the addon's
    own folder, one inside it, or the file itself. What is behind it, a source tree perhaps, is not ours."""
    top, target = Path(addons) / name.split("/")[0], _at(addons, name)
    real = _real(top)
    parent = _real(target.parent)
    if real != os.path.normcase(os.path.join(os.path.realpath(addons), top.name)) or parent != real and not parent.startswith(real + os.sep) \
            or target.is_symlink():
        raise Trouble("linked", name)


def places(here, folders=()):
    """the AddOns folders to install into: the one the program in `here` stands in, and that of each game
    folder in `folders` where NyoTrades is already; each real folder once (two games may share one)"""
    here = Path(here)
    if here.name != "fetcher" or here.parent.name != MAIN:
        raise Trouble("place")
    own = _manifest_in(here)
    found, seen = [], set()
    for addons in [here.parent.parent] + [Path(folder) / "Interface" / "AddOns" for folder in folders if folder]:
        real = _real(addons / MAIN)
        if real in seen or not (addons / MAIN).is_dir():
            continue
        seen.add(real)
        fetcher = (addons / MAIN / "fetcher").is_dir()
        # (without a fetcher there is no list of its own: it was updated along with the program's folder, unless
        # its version is another: then the program's list does not tell which folders were ever put there)
        manifest = _manifest_in(addons / MAIN / "fetcher") if fetcher else own
        told = fetcher or _same(installed(addons / MAIN), own["version"])
        known = frozenset(name.split("/")[0].lower() for name in manifest["files"]) if told else frozenset()
        found.append(Place(addons, fetcher, (addons / PROFESSIONS).is_dir(), manifest["files"], known))
    return found


def _goes(name, place):
    """whether a file of the package belongs into a place: the fetcher only where one is, and
    NyoTrades_Professions only where it is (the player may have removed it on purpose). A further folder:
    where it is, and where the list of the package installed there does not name it (place.known): it is new
    then. So one the player removed stays away for as long as that list names it, and is added again where
    it does not: after the way back to a version before the folder, or without a list that holds"""
    if name.startswith(f"{MAIN}/fetcher/"):
        return place.fetcher
    top = name.split("/")[0]
    if top == PROFESSIONS:
        return place.professions
    return top == MAIN or top.lower() not in place.known or (Path(place.addons) / top).is_dir()


def changes_for(manifest, contents, targets):
    """the changes that bring the package into the places: files that are so already left out, then those
    only the old package had, as long as they are as it made them; each place's release.json last"""
    writes, removes, lists = [], [], []
    kept = {name.lower() for name in manifest["files"]}
    for number, place in enumerate(targets):
        for name, sha in manifest["files"].items():
            if _goes(name, place):
                there = _bytes_of(_at(place.addons, name))
                if there is None or digest(there) != sha:
                    writes.append(Change(number, name, contents[name]))
        for name, sha in place.files.items():
            if name.lower() not in kept and _goes(name, place):
                there = _bytes_of(_at(place.addons, name))
                if there is not None and digest(there) == sha:
                    removes.append(Change(number, name, None))
        if place.fetcher and _bytes_of(_at(place.addons, MANIFEST)) != contents[MANIFEST]:
            lists.append(Change(number, MANIFEST, contents[MANIFEST]))
    return writes + removes + lists


# --- changing the files, and changing them back -----------------------------------------------------

def _put(path, data):
    """a file of ours replaced whole, on the disk before going on"""
    path.parent.mkdir(parents=True, exist_ok=True)
    handle, temporary = tempfile.mkstemp(dir=path.parent, prefix=path.stem + ".", suffix=".tmp")
    try:
        with os.fdopen(handle, "wb") as file:
            file.write(data)
            file.flush()
            os.fsync(file.fileno())
        _patiently(lambda: os.replace(temporary, path))
    finally:
        with contextlib.suppress(OSError):
            os.unlink(temporary)


def _drop(path):
    """a file gone, whether it was there or not"""
    _patiently(lambda: Path(path).unlink(missing_ok=True))


def _fresh(target):
    """the name a file is written under before it takes its place"""
    return target.with_name(target.name + NEW)


def _write_fresh(target, data):
    """a file written beside its place, on the disk before going on, and read back"""
    target.parent.mkdir(parents=True, exist_ok=True)

    def write():
        with open(_fresh(target), "wb") as file:
            file.write(data)
            file.flush()
            # (the journal's "done" is on the disk at once: a new file must be so before it)
            os.fsync(file.fileno())

    _patiently(write)
    if _bytes_of(_fresh(target)) != data:
        raise OSError("not written as given")


def _set(target):
    """what _write_fresh wrote, put in its place"""
    _patiently(lambda: os.replace(_fresh(target), target))


@contextlib.contextmanager
def _alone(folder):
    """Only one process changes the files at a time: a lock the system holds on a file of the folder, gone
    with the process whatever ends it. Trouble "under_way" while another has it."""
    try:
        folder.mkdir(parents=True, exist_ok=True)
        file = open(folder / ALONE, "ab")
    except OSError as error:
        raise Trouble("files", type(error).__name__) from None
    with file:
        try:
            if os.name == "nt":
                import msvcrt

                file.seek(0)
                msvcrt.locking(file.fileno(), msvcrt.LK_NBLCK, 1)
            else:
                with contextlib.suppress(ImportError):
                    import fcntl

                    fcntl.flock(file, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            raise Trouble("under_way") from None
        try:
            yield
        finally:
            # (closing the file lets it go too, but Windows may take a moment over that)
            if os.name == "nt":
                with contextlib.suppress(OSError):
                    file.seek(0)
                    msvcrt.locking(file.fileno(), msvcrt.LK_UNLCK, 1)


def commit(folder, *given, **more):
    """_commit, while no other process changes the files"""
    with _alone(Path(folder)):
        _commit(Path(folder), *given, **more)


def _commit(folder, targets, changes, was, becomes, keep=True, seconds=INSTALL_SECONDS, steady=time.monotonic):
    """The changes made, all or none: the files as they are first put into undo.zip, then the new ones
    written under names of their own (so a folder that cannot be written shows before anything changed),
    then each put in its place. A failure puts everything back and is raised: Trouble "files", or "stuck"
    when not all could be put back (the journal stays, recover() goes on with it). keep: undo.zip is kept as
    previous.zip after; else previous.zip is gone too (it was just brought back)."""
    for change in changes:
        if not safe_name(change.name) or protected(change.name):
            raise Trouble("package", f"a name not allowed: {change.name!r}")
        _unlinked(targets[change.place].addons, change.name)
    if (folder / JOURNAL).exists():
        # (an earlier one is not put back yet: its undo.zip is not written over)
        raise Trouble("stuck", "an earlier update")
    until = steady() + seconds
    paths = [_at(targets[change.place].addons, change.name) for change in changes]
    try:
        _back_up(folder / UNDO, targets, changes, paths, was, becomes)
        _put(folder / JOURNAL, json.dumps({"phase": "writing", "keep": keep}).encode())
    except OSError as error:
        with contextlib.suppress(OSError):
            _drop(folder / JOURNAL)
            _drop(folder / UNDO)
        raise Trouble("files", type(error).__name__) from None
    try:
        for change, path in zip(changes, paths):
            if change.data is not None:
                _write_fresh(path, change.data)
        for change, path in zip(changes, paths):
            if steady() > until:
                raise TimeoutError
            if change.data is None:
                _drop(path)
            else:
                _set(path)
        # (from here on it counts as done: broken off now, recover() only clears up)
        _put(folder / JOURNAL, json.dumps({"phase": "done", "keep": keep}).encode())
    except BaseException as error:
        _roll_back(folder, {_real(place.addons) for place in targets})
        if isinstance(error, Exception):
            raise Trouble("files", type(error).__name__) from None
        raise
    with contextlib.suppress(OSError):
        _finish(folder, keep)


def _back_up(path, targets, changes, paths, was, becomes):
    """undo.zip: the files the changes replace or remove, and index.json: {"from", "to", "places": [the AddOns
    folders], "had": [[place, name]], "made": [[place, name, SHA-256]] (files not there before), "folders":
    [[place, folder]] (folders not there before)}"""
    had, made, folders = [], [], []
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as kept:
        for change, target in zip(changes, paths):
            there = _bytes_of(target)
            if there is not None:
                kept.writestr(f"{change.place}/{change.name}", there)
                had.append([change.place, change.name])
            elif change.data is not None:
                made.append([change.place, change.name, digest(change.data)])
                parts = change.name.split("/")
                # (from the addon's own folder on: it may be new too)
                for n in range(1, len(parts)):
                    each = [change.place, "/".join(parts[:n])]
                    if each not in folders and not _at(targets[change.place].addons, each[1]).is_dir():
                        folders.append(each)
        kept.writestr("index.json", json.dumps({"from": was or "0.0", "to": becomes, "places": [str(place.addons) for place in targets],
                                                "had": had, "made": made, "folders": folders}))
    with open(path, "rb+") as file:
        os.fsync(file.fileno())


def _index(kept):
    """a backup's index.json, its names looked at as a package's are; Trouble "no_backup" when it is none"""
    try:
        index = json.loads(kept.read("index.json"))
        most = len(index["places"])
        if not all(isinstance(addons, str) and addons for addons in index["places"]):
            raise ValueError
        for number, name in [entry[:2] for entry in index["had"] + index["made"]]:
            if not (isinstance(number, int) and 0 <= number < most and safe_name(name)) or protected(name):
                raise ValueError(name)
        for number, name in index["folders"]:
            # (a folder's name: a file's in it would do)
            if not (isinstance(number, int) and 0 <= number < most and safe_name(name + "/x")):
                raise ValueError(name)
        if not all(VERSION.fullmatch(index[name]) for name in ("from", "to")):
            raise ValueError
        return index
    except Exception as error:
        # (whatever a damaged zip brings about)
        raise Trouble("no_backup", type(error).__name__) from None


def _roll_back(folder, allowed):
    """Everything as undo.zip has it. Each file is tried, whatever became of the others; one that could not
    be put back: Trouble "stuck", journal and undo.zip stay for recover(). allowed: the real paths of the
    AddOns folders it may name; with any other (the game was moved, or the list is not ours), or a link on the
    way, nothing is written at all."""
    stuck = []
    try:
        with zipfile.ZipFile(folder / UNDO) as kept:
            index = _index(kept)
            if any(_real(addons) not in allowed for addons in index["places"]):
                raise Trouble("stuck", MOVED)
            for number, name in [entry[:2] for entry in index["had"] + index["made"]] + [[at, name + "/x"] for at, name in index["folders"]]:
                _unlinked(index["places"][number], name)
            for number, name in index["had"]:
                target = _at(index["places"][number], name)
                try:
                    data = kept.read(f"{number}/{name}")
                    _drop(_fresh(target))
                    if _bytes_of(target) != data:
                        _write_fresh(target, data)
                        _set(target)
                except OSError:
                    stuck.append(name)
            for number, name, _ in index["made"]:
                target = _at(index["places"][number], name)
                try:
                    _drop(_fresh(target))
                    _drop(target)
                except NotADirectoryError:
                    pass
                except OSError:
                    stuck.append(name)
            # (the innermost first)
            for number, name in sorted(index["folders"], key=lambda each: -each[1].count("/")):
                with contextlib.suppress(OSError):
                    _at(index["places"][number], name).rmdir()
    except Trouble as trouble:
        raise Trouble("stuck", trouble.detail) from None
    except (OSError, KeyError, zipfile.BadZipFile) as error:
        raise Trouble("stuck", type(error).__name__) from None
    if stuck:
        raise Trouble("stuck", ", ".join(stuck[:3]))
    try:
        _drop(folder / JOURNAL)
        _drop(folder / UNDO)
    except OSError as error:
        raise Trouble("stuck", type(error).__name__) from None


def _finish(folder, keep):
    """after all files are in their places: undo.zip becomes previous.zip (or both are gone)"""
    if not keep:
        _drop(folder / PREVIOUS)
        _drop(folder / UNDO)
    elif (folder / UNDO).exists():
        _patiently(lambda: os.replace(folder / UNDO, folder / PREVIOUS))
    _drop(folder / JOURNAL)


def recover(folder, here):
    """What an install broken off left: put back as it was (True), or, all files being in their places
    already, cleared up (False, as when there was nothing). Trouble "stuck" when it cannot be yet, "under_way"
    while the install is not broken off at all but being done by another process: then nothing is touched.
    here: the fetcher folder of the program."""
    folder = Path(folder)
    if not folder.is_dir():
        return False
    with _alone(folder):
        return _recover(folder, here)


def _recover(folder, here):
    try:
        raw = _bytes_of(folder / JOURNAL)
    except OSError as error:
        raise Trouble("stuck", type(error).__name__) from None
    if raw is None:
        # (broken off before anything was changed)
        with contextlib.suppress(OSError):
            _drop(folder / UNDO)
        return False
    try:
        journal = json.loads(raw)
        phase, keep = journal["phase"], journal["keep"]
    except (ValueError, KeyError, TypeError):
        phase, keep = "writing", True
    if phase == "done":
        with contextlib.suppress(OSError):
            _finish(folder, keep)
        return False
    _roll_back(folder, _addons_of(here))
    return True


def _same(version, other):
    return bool(version and other) and numbers(version) == numbers(other)


def previous(folder, now):
    """the version previous.zip holds, None when there is none to bring back: also when `now`, the version
    installed, is not the one it was kept for (another was put there by hand since)"""
    try:
        with zipfile.ZipFile(Path(folder) / PREVIOUS) as kept:
            index = _index(kept)
            return index["from"] if _same(index["to"], now) else None
    except (OSError, zipfile.BadZipFile, Trouble):
        return None


def install(folder, here, folders, manifest, contents, was):
    """the package brought into its places; returns the game folders without NyoTrades_Professions, by name"""
    folder = Path(folder)
    with _alone(folder):
        try:
            targets = places(here, folders)
            changes = changes_for(manifest, contents, targets)
        except OSError as error:
            raise Trouble("files", type(error).__name__) from None
        _commit(folder, targets, changes, was, manifest["version"])
    return [place.addons.parent.parent.name for place in targets if not place.professions]


def bring_back(folder, here, folders):
    """previous.zip's files back in their places, the ones that came with the install after it gone (while
    they are as it made them); returns the version now installed. What no longer belongs into its place is
    left out (_goes: an addon's folder or a fetcher the player removed since), and so is a game folder
    without NyoTrades by now. A folder the install added is left empty: the game takes no notice of it.
    Trouble "other_version" when the version installed is not the one the backup was kept for."""
    folder, was = Path(folder), installed(Path(here).parent)
    with _alone(folder):
        targets, allowed = places(here, folders), _addons_of(here)
        there = {_real(place.addons): number for number, place in enumerate(targets)}
        changes = []
        try:
            with zipfile.ZipFile(folder / PREVIOUS) as kept:
                index = _index(kept)
                if not _same(index["to"], was):
                    raise Trouble("other_version")
                if any(_real(addons) not in allowed for addons in index["places"]):
                    raise Trouble("no_backup", MOVED)
                where = [there.get(_real(addons)) for addons in index["places"]]

                def belongs(number, name):
                    return where[number] is not None and _goes(name, targets[where[number]])

                for number, name in index["had"]:
                    if belongs(number, name):
                        changes.append(Change(where[number], name, kept.read(f"{number}/{name}")))
                for number, name, sha in index["made"]:
                    if belongs(number, name):
                        data = _bytes_of(_at(targets[where[number]].addons, name))
                        if data is not None and digest(data) == sha:
                            changes.append(Change(where[number], name, None))
        except (OSError, KeyError, ValueError, zipfile.BadZipFile) as error:
            raise Trouble("no_backup", type(error).__name__) from None
        # (release.json last, as at an install)
        changes.sort(key=lambda change: change.name == MANIFEST)
        _commit(folder, targets, changes, was, index["from"], keep=False)
    return index["from"]


# --- what is remembered from one run to the next ----------------------------------------------------

def read_state(folder):
    try:
        found = json.loads((Path(folder) / STATE).read_text(encoding="utf-8"))
    except (OSError, ValueError, RecursionError):
        return {}
    return found if isinstance(found, dict) else {}


def write_state(folder, **new):
    """state.json with these set anew (one that cannot be written now: only the words after a restart go
    without)"""
    with _STATE, contextlib.suppress(OSError):
        _put(Path(folder) / STATE, json.dumps({**read_state(folder), **new}).encode())


def remember(folder, kind, was, version, at, left_out=()):
    """What was done, for the next run: (done, skipped). "up", the version that has come up, is taken away by
    an install (Updates.came_up sets it again); a version brought back ran before, and counts as come up."""
    done = {"kind": kind, "from": was, "to": version, "at": at, "left_out": list(left_out)}
    skipped = was if kind == "back" else None
    write_state(folder, done=done, skipped=skipped, up=version if kind == "back" else None)
    return done, skipped


def _done_of(given):
    """the last install as state.json has it: {"kind": "install" or "back", "from", "to", "at", "left_out"}"""
    if not isinstance(given, dict) or given.get("kind") not in ("install", "back") or not isinstance(given.get("at"), (int, float)) \
            or not all(isinstance(given.get(name), str) and VERSION.fullmatch(given[name]) for name in ("from", "to")):
        return None
    left = given.get("left_out")
    return {**{name: given[name] for name in ("kind", "from", "to", "at")},
            "left_out": [str(each)[:40] for each in left[:4]] if isinstance(left, list) else []}


# --- for the companion ------------------------------------------------------------------------------

def aside(work, seconds, stop=None):
    """work(halt) in a thread of its own, waited for in short steps: neither a name that is not found nor a
    silent server keeps the program from ending. Trouble "time" after `seconds`, Stopped once stop() says
    so; the thread is told by `halt` then, and nothing it still finds is used."""
    halt, box = threading.Event(), {}

    def run():
        try:
            box["told"] = work(halt)
        except BaseException as error:
            box["error"] = error

    thread = threading.Thread(target=run, name="update", daemon=True)
    until = time.monotonic() + seconds
    thread.start()
    try:
        while True:
            thread.join(0.1)
            if not thread.is_alive():
                break
            if stop and stop():
                raise Stopped
            if time.monotonic() > until:
                raise Trouble("time")
    finally:
        halt.set()
    if "error" in box:
        raise box["error"]
    return box["told"]


class Updates:
    """The updates as the companion and its page know them. here: the fetcher folder, as it is named (a link
    not followed: _unlinked has to see it); folder: where the
    backup is kept; folders(): the game folders; busy(): why nothing may be installed just now (a code; None:
    it may); others(fetcher folder): whether a companion of its own runs there; take(), give(): the lock of the
    looks; quiet(): a context in which the program is not interrupted; restarts: whether the launcher starts
    the program anew by itself; say: a line for the window and the log. The page asks (ask), the loop works
    (work); the checks run in a thread of their own (start)."""

    def __init__(self, here, folder, folders=lambda: (), busy=lambda: None, others=lambda fetcher: False, take=lambda: True, give=lambda: None,
                 quiet=contextlib.nullcontext, restarts=False, say=lambda text: None, repository=None, clock=time.time,
                 steady=time.monotonic):
        self.here, self.folder, self.folders, self.busy, self.others = Path(here), Path(folder), folders, busy, others
        self.take, self.give, self.quiet, self.restarts, self.say, self.clock = take, give, quiet, restarts, say, clock
        self.base = base_of(REPOSITORY if repository is None else repository)
        self.lock = threading.Lock()
        self.asked, self.over = threading.Event(), threading.Event()
        self.steady, self.began = steady, steady()
        self.version = installed(self.here.parent)
        kept = read_state(self.folder)
        self.done, self.skipped = _done_of(kept.get("done")), kept.get("skipped")
        self.before = previous(self.folder, self.version)
        # (wanted: the offer the player clicked; up: whether the version that runs is known to have come up)
        self.offer = self.wanted = self.checked = self.result = None
        self.checking, self.up = False, kept.get("up") == self.version
        # phase: None, "asked" (the loop will see to it), "downloading", "installing", then "restarting" or "ended"
        # (the player has to start the program); kind: what is under way or failed last, "install" or "back"
        self.phase = self.kind = self.problem = None

    def snapshot(self):
        """what the page is told"""
        busy = self.busy()
        # (another version put there by hand while this one runs: the backup is not that one's)
        same = installed(self.here.parent) == self.version
        with self.lock:
            offer, done = self.offer, self.done
            return {
                "installed": self.version, "enabled": bool(self.base and self.version), "checking": self.checking, "checked": self.checked,
                "result": self.result, "offer": {"version": offer.version, "notes": offer.notes} if offer else None,
                "skipped": bool(offer and offer.version == self.skipped), "phase": self.phase, "kind": self.kind, "problem": self.problem,
                "busy": busy, "waited": busy in WAITED, "previous": self.before if same else None, "restarts": self.restarts, "done": done,
                "fresh": bool(done and done["to"] == self.version and 0 <= self.clock() - done["at"] < FRESH),
            }

    def under_way(self):
        """whether an install was asked for or is being done"""
        return self.phase is not None

    def came_up(self):
        """The version that runs has come up (its first look is over, or it has run for UP_SECONDS; that its
        page was served says little: the open page asks for it at once after an update): written down once,
        so that failed() no longer asks about it. Not once an install began: the version installed is then
        another than the one that runs (one asked for that still waits, for a look's end, has changed nothing yet)."""
        with self.lock:
            if self.up or self.phase not in (None, "asked") or not self.version:
                return
            self.up = True
            # (under the lock: an install that begins now takes it away after this)
            write_state(self.folder, up=self.version)

    def ask(self, action):
        """a button of the page: "check", "install" (what the last check found) or "back" (the version before).
        Returns a code when it cannot be, else None (asked for while a look runs, it is done after it: WAITED)."""
        busy = self.busy()
        # (by the files as they are now: another version may have been put there by hand meanwhile)
        before = previous(self.folder, installed(self.here.parent)) if action == "back" else None
        with self.lock:
            if self.phase:
                return "under_way"
            if action == "check":
                if not (self.base and self.version):
                    return "off"
                self.checking, self.problem = True, None
                self.asked.set()
                return None
            if action not in ("install", "back"):
                return "unexpected"
            if action == "install" and not self.offer:
                return "gone"
            if action == "back" and not before:
                known, self.before = self.before, None
                return "other_version" if known else "no_backup"
            if busy and busy not in WAITED:
                return busy
            self.phase, self.kind, self.problem, self.wanted = "asked", action, None, self.offer
            return None

    def start(self):
        """the checks begun, in a thread of their own: now, and every EVERY seconds; and the wait for UP_SECONDS"""
        if self.base and self.version:
            threading.Thread(target=self._watch, name="update checks", daemon=True).start()
        if not self.up:
            threading.Thread(target=self._stays, name="update up", daemon=True).start()

    def stop(self):
        """the program ends: one that ends before UP_SECONDS, with an error perhaps, did not come up by them"""
        self.over.set()

    def _stays(self):
        while self.steady() - self.began < UP_SECONDS:
            if self.over.wait(1):
                return
        if not self.over.is_set():
            self.came_up()

    def _watch(self):
        while True:
            self.look()
            due = self.clock() + EVERY
            # (by the clock, in short steps: a computer that slept checks soon after it wakes)
            while not self.asked.wait(60) and self.clock() < due:
                pass
            self.asked.clear()

    def look(self):
        """one check; a failure is a word in the page's Version block, no more"""
        with self.lock:
            if self.phase:
                self.checking = False
                return
            self.checking = True
        offer = None
        try:
            offer = aside(lambda halt: check(self.base, self.version, halt), CHECK_SECONDS)
            result = "offer" if offer else "newest"
        except Trouble as trouble:
            result = trouble.code
        except Exception:
            result = "unexpected"
        with self.lock:
            fresh = offer and offer != self.offer
            # (a check that failed takes no offer away)
            if result in ("offer", "newest"):
                self.offer = offer
            self.checked, self.result, self.checking = self.clock(), result, False
        if fresh:
            self.say(f"Version {offer.version} is available: see the page.")

    def work(self, stop=lambda: False):
        """What the page asked for, done by the loop (so that no look runs meanwhile). True when files were
        changed: the program has to start anew. A failure is told on the page, in the window and the log."""
        kind, was, left_out, taken = self.kind, installed(self.here.parent) or self.version, [], False
        try:
            busy = self.busy()
            if busy:
                raise Trouble(busy)
            if not self.take():
                raise Trouble("fetch")
            taken = True
            for place in places(self.here, self.folders()):
                fetcher = place.addons / MAIN / "fetcher"
                if place.fetcher and _real(fetcher) != _real(self.here) and self.others(fetcher):
                    raise Trouble("other_companion")
            if kind == "back":
                self._turn("installing")
                with self.quiet():
                    version = bring_back(self.folder, self.here, self.folders())
            else:
                self._turn("downloading")
                manifest, contents = self._fetched(was, stop)
                if stop():
                    raise Stopped
                self._turn("installing")
                with self.quiet():
                    left_out = install(self.folder, self.here, self.folders(), manifest, contents, was)
                version = manifest["version"]
        except Stopped:
            self._turn(None)
            return False
        except Trouble as trouble:
            return self._failed(trouble)
        except Exception as error:
            return self._failed(Trouble("unexpected", type(error).__name__))
        finally:
            if taken:
                self.give()
        done, skipped = remember(self.folder, kind, was, version, self.clock(), left_out)
        self.say(f"Version {version} is installed (before: {was}).")
        with self.lock:
            self.version, self.done, self.skipped, self.offer, self.up = version, done, skipped, None, True
            self.before = previous(self.folder, version)
            # (the player ended the program meanwhile: it ends, and is not started anew)
            self.phase = "ended" if stop() or not self.restarts else "restarting"
        return True

    def _turn(self, phase):
        with self.lock:
            self.phase = phase

    def _failed(self, trouble):
        self.say(f"The version before was not brought back ({trouble})." if self.kind == "back" else f"The update was not installed ({trouble}).")
        with self.lock:
            self.phase, self.problem = None, trouble.code
        return False

    def _fetched(self, was, stop):
        """The package, looked through. What the release is is asked once more first: one other than the player
        clicked (wanted, whatever a check found since) is not installed unseen, the page shows it and the
        player says so again. was: the version installed."""
        offer = self.wanted
        if offer is None or not self.base:
            raise Trouble("gone")
        found = aside(lambda halt: check(self.base, was, halt), CHECK_SECONDS, stop)
        if found != offer:
            with self.lock:
                self.offer = found
            raise Trouble("changed" if found else "gone")

        def work(halt):
            return inspect(download(self.base, offer, self.version, halt), offer.version)

        return aside(work, DOWNLOAD_SECONDS, stop)


# --- for the launcher -------------------------------------------------------------------------------

def _runs(pid, since):
    """whether the process of this number runs, as fetch.alive tells it (not imported: see above); since:
    when it began (Windows' count), None when not known. Where it cannot be told, it counts as running."""
    if not 0 < pid < 2**32:
        return False
    if os.name != "nt":
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            return False
        except OSError:
            return True
        return True
    import ctypes
    from ctypes import wintypes

    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel.OpenProcess.restype = wintypes.HANDLE
    kernel.OpenProcess.argtypes = (wintypes.DWORD, wintypes.BOOL, wintypes.DWORD)
    handle = kernel.OpenProcess(0x1000, False, pid)  # (PROCESS_QUERY_LIMITED_INFORMATION)
    if not handle:
        # (one that may not be asked is there all the same)
        return ctypes.get_last_error() == 5
    handle = wintypes.HANDLE(handle)
    try:
        code, times = wintypes.DWORD(), [wintypes.FILETIME() for _ in range(4)]
        kernel.GetExitCodeProcess(handle, ctypes.byref(code))
        if code.value != 259:  # (STILL_ACTIVE)
            return False
        if since is None or not kernel.GetProcessTimes(handle, *(ctypes.byref(each) for each in times)):
            return True
        # (a number Windows gave anew to another process is not it)
        return times[0].dwHighDateTime << 32 | times[0].dwLowDateTime == since
    finally:
        kernel.CloseHandle(handle)


def _companion_in(fetcher):
    """whether a companion runs out of a fetcher folder, by its lock ("<pid> <when it began>", companion.INSTANCE)"""
    try:
        holder = (Path(fetcher) / "data" / "companion.lock").read_text(encoding="utf-8", errors="replace").strip()
    except OSError:
        return False
    named = re.fullmatch(r"(\d{1,10})(?: (\d{1,20}))?", holder, re.ASCII)
    return bool(named) and _runs(int(named[1]), int(named[2]) if named[2] else None)


def failed(folder, here, ask=input):
    """The companion ended with an error. When the version installed has not come up yet (state.json's "up")
    and the one before is kept, the player is asked whether to bring that back. 0: it is back, the companion
    can be started; 1: nothing was changed (no input to be had counts as no)."""
    version = installed(Path(here).parent)
    before = previous(folder, version)
    if not before or (Path(folder) / JOURNAL).exists() or read_state(folder).get("up") == version:
        return 1
    print(f"Die neue Version {version} ist nicht gestartet. / The new version {version} did not start.")
    try:
        answer = ask(f"Version {before} zurückholen? / Bring back version {before}? [j/y = ja/yes] ")
    except (EOFError, OSError, RuntimeError, ValueError, KeyboardInterrupt):
        print()
        return 1
    if answer.strip().lower() not in ("j", "ja", "y", "yes"):
        return 1
    try:
        # (its files would be changed under it, as at an install)
        if any(_companion_in(place.addons / MAIN / "fetcher") for place in places(here, game_folders(here))):
            print("Nicht zurückgeholt: In einem anderen Fenster läuft noch ein Begleiter. Bitte zuerst beenden.")
            print("Not brought back: a companion is still running in another window. Please end it first.")
            return 1
        bring_back(folder, here, game_folders(here))
    except Trouble as trouble:
        print(f"Nicht zurückgeholt. / Not brought back. ({trouble})")
        return 1
    remember(folder, "back", version, before, time.time())
    print(f"Version {before} ist zurück. / Version {before} is back.")
    return 0


def main(arguments):
    # (as it is named, a link not followed: _unlinked has to see it)
    here = Path(os.path.abspath(__file__)).parent
    folder = here / "data" / "update"
    # (a console that lacks a letter shows another in its place)
    with contextlib.suppress(AttributeError, ValueError):
        sys.stdout.reconfigure(errors="replace")
    if arguments == ["--failed"]:
        return failed(folder, here)
    if arguments != ["--recover"]:
        print(__doc__)
        return 2
    try:
        if recover(folder, here):
            print("An update was broken off: the version before is in place again.")
    except Trouble as trouble:
        if trouble.code == "under_way":
            # (not broken off: another window is at it, and what it does is left alone)
            return 0
        print(f"An update was broken off, and not all files could be put back yet ({trouble}).")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
