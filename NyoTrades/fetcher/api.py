"""Blizzard's web API: a token from the client credentials, and GET requests with it.

Nothing here knows about a game or an auction house; forever.py and retail.py do. The secret and the
token are never printed or written anywhere, and never sent to another host: the region must be one of
REGIONS (it is part of the host's name), and a redirect that leaves the host or https is refused (the
headers would go with it).
"""

import base64
import codecs
import email.utils
import gzip
import http.client
import json
import urllib.error
import urllib.parse
import urllib.request
import zlib

TOKEN_URL = "https://oauth.battle.net/token"
# the regions whose API is asked ({region}.api.blizzard.com; China has its own, not served)
REGIONS = ("us", "eu", "kr", "tw")
# the hosts the tests' stub server may stand on (base, token_url)
LOOPBACK = ("127.0.0.1", "localhost")


# the answers of the token request that refuse the access (any other failure says nothing of it)
REFUSED = (400, 401, 403)


class ApiError(Exception):
    """status: the HTTP status the token request was refused with (Api.token), None for anything else"""

    def __init__(self, *arguments, status=None):
        super().__init__(*arguments)
        self.status = status


# what a download cut short, a timeout while reading, or an answer that is not the JSON expected raises
BROKEN = (OSError, EOFError, ValueError, KeyError, http.client.HTTPException)


class _SameHost(urllib.request.HTTPRedirectHandler):
    """a redirect followed only to the same host by the same scheme, https (http only on the loopback,
    the tests' stub): any other would take the Authorization header (the secret, the token) along"""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        old, new = urllib.parse.urlsplit(req.full_url), urllib.parse.urlsplit(newurl)
        if (new.scheme, (new.netloc or "").lower()) != (old.scheme, (old.netloc or "").lower()) \
                or (new.scheme != "https" and new.hostname not in LOOPBACK):
            raise ApiError("A redirect to another host was refused.")
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def _loopback(url):
    """whether a URL is http on the loopback (the tests' stub)"""
    parts = urllib.parse.urlsplit(url) if isinstance(url, str) else None
    return bool(parts) and parts.scheme == "http" and parts.hostname in LOOPBACK


class Api:
    def __init__(self, client_id, client_secret, region, *, base=None, token_url=None):
        """region: one of REGIONS (ValueError else). base, token_url: where the requests and the token
        request go instead of Blizzard's hosts, both or neither, and only http on the loopback: for the
        tests' stub server (nothing read from a file ever sets them: fetch.setup passes the credentials
        and the region alone), so the secret can never be sent to another host."""
        # (any case, as config.json had it: "EU" worked before; the value is used as given)
        if not isinstance(region, str) or region.lower() not in REGIONS:
            raise ValueError(f"the region is one of {', '.join(REGIONS)}")
        if (base is None) != (token_url is None) or (base is not None and not (_loopback(base) and _loopback(token_url))):
            raise ValueError("base and token_url: both, on the loopback, or neither")
        self.client_id, self.client_secret, self.region = client_id, client_secret, region
        self._base = base or f"https://{region}.api.blizzard.com"
        self._token_url = token_url or TOKEN_URL
        # (the stub's requests straight to it, no proxy of the environment between: Blizzard's as ever)
        handlers = [urllib.request.ProxyHandler({})] if base else []
        self._opener = urllib.request.build_opener(*handlers, _SameHost)
        self._token = None
        # told how a token request ended, heard(True) given, heard(False) refused (access.hearer); None: nobody is
        self.heard = None

    def _open(self, request, timeout):
        return self._opener.open(request, timeout=timeout)

    def token(self):
        if not self._token:
            pair = f"{self.client_id}:{self.client_secret}".encode()
            request = urllib.request.Request(
                self._token_url,
                data=b"grant_type=client_credentials",
                headers={"Authorization": "Basic " + base64.b64encode(pair).decode()},
            )
            try:
                with self._open(request, timeout=30) as response:
                    found = json.load(response)
                if not isinstance(found, dict) or not isinstance(found["access_token"], str) or not found["access_token"]:
                    raise ValueError("no token in the answer")
                self._token = found["access_token"]
            except urllib.error.HTTPError as error:
                if self.heard and error.code in REFUSED:
                    self.heard(False)
                raise ApiError(f"No token (HTTP {error.code}): check the client ID and secret.", status=error.code) from None
            except urllib.error.URLError as error:
                raise ApiError(f"No connection to Battle.net: {error.reason}") from None
            except BROKEN as error:
                # (the answer's text is never part of the message: it may hold the token)
                raise ApiError(f"No token: {type(error).__name__}") from None
            if self.heard:
                self.heard(True)
        return self._token

    def get(self, path, namespace, locale="en_GB", modified_since=None):
        """One GET. Returns (data, modified): the parsed JSON and the time the server last changed it
        (Unix seconds, None when it does not say). With modified_since (Unix seconds), data is None when
        the server has nothing newer."""
        query = urllib.parse.urlencode({"namespace": namespace, "locale": locale})
        headers = {"Authorization": "Bearer " + self.token(), "Accept-Encoding": "gzip"}
        if modified_since:
            headers["If-Modified-Since"] = email.utils.formatdate(modified_since, usegmt=True)
        request = urllib.request.Request(f"{self._base}{path}?{query}", headers=headers)
        try:
            with self._open(request, timeout=300) as response:
                body = response.read()
                if response.headers.get("Content-Encoding") == "gzip":
                    body = gzip.decompress(body)
                return json.loads(body), _unix(response.headers.get("Last-Modified"))
        except urllib.error.HTTPError as error:
            if error.code == 304:
                return None, modified_since
            raise ApiError(f"HTTP {error.code} for {path}") from None
        except urllib.error.URLError as error:
            raise ApiError(f"No connection for {path}: {error.reason}") from None
        except BROKEN as error:
            raise ApiError(f"Broken answer for {path}: {type(error).__name__}") from None

    def stream(self, path, namespace, each, key="auctions", locale="en_GB", modified_since=None):
        """One GET whose answer is an object with a long list under `key` (Retail's commodities: some
        100 MB of JSON), never held whole: the answer is read in STREAM_CHUNK pieces, unzipped (at most
        UNZIP_MOST bytes a step) and decoded as it comes, and each entry of the list is handed to
        each(entry) as soon as it is read; the object's other values are read and dropped, and the
        answer is read to its end (a zipped one's check with it). Returns (entries handed on, modified):
        None for the entries when the server has nothing newer than modified_since. An answer without
        such a list, or broken (cut short, not JSON, a bad zip) raises ApiError, after some entries may
        have been handed on: the caller keeps nothing of a list that did not end. What each() raises
        comes through as it is."""
        query = urllib.parse.urlencode({"namespace": namespace, "locale": locale})
        headers = {"Authorization": "Bearer " + self.token(), "Accept-Encoding": "gzip"}
        if modified_since:
            headers["If-Modified-Since"] = email.utils.formatdate(modified_since, usegmt=True)
        request = urllib.request.Request(f"{self._base}{path}?{query}", headers=headers)
        try:
            with self._open(request, timeout=300) as response:
                zipped = response.headers.get("Content-Encoding") == "gzip"
                reader = _Reader(_pieces(response, zipped))
                count = reader.walk(key, each)
                reader.finish()
                if count is None:
                    raise ApiError(f"Broken answer for {path}: no list")
                return count, _unix(response.headers.get("Last-Modified"))
        except _Each as failed:
            raise failed.args[0] from None
        except urllib.error.HTTPError as error:
            if error.code == 304:
                return None, modified_since
            raise ApiError(f"HTTP {error.code} for {path}") from None
        except urllib.error.URLError as error:
            raise ApiError(f"No connection for {path}: {error.reason}") from None
        except BROKEN as error:
            raise ApiError(f"Broken answer for {path}: {type(error).__name__}") from None


# bytes read from the answer at a time (Api.stream); bytes unzipped a step at most; characters one value
# (an entry of the list, or one of the object's other values) may have at most: a broken answer is not
# read on whole in the hope of an end
STREAM_CHUNK = 1 << 16
UNZIP_MOST = 1 << 20
VALUE_MOST = 1 << 22
# what a number may go on with in the next piece ("1." "5", "2e" "+3")
NUMBER_GOES_ON = frozenset("0123456789.eE+-")


class _Each(Exception):
    """what the caller's each() raised, carried past the answer's own errors (Api.stream)"""


def _unzipped(unzip, raw):
    """the bytes of raw unzipped, UNZIP_MOST at a time; ValueError for bytes that are no gzip"""
    try:
        data = unzip.decompress(raw, UNZIP_MOST)
        while True:
            yield data
            if not unzip.unconsumed_tail:
                break
            data = unzip.decompress(unzip.unconsumed_tail, UNZIP_MOST)
    except zlib.error:
        raise ValueError("not gzip") from None


GZIP_MAGIC = b"\x1f\x8b"


def _pieces(response, zipped):
    """the answer's text in pieces as it comes: unzipped (gzip; an answer of several gzip members one
    after the other is one text) and decoded (UTF-8) a piece at a time. EOFError for a zipped answer that
    ends before its end; ValueError for bytes after it that begin no member, for bytes that are no gzip
    and (UnicodeDecodeError) for bytes that are no UTF-8."""
    unzip = zlib.decompressobj(16 + zlib.MAX_WBITS) if zipped else None
    decode = codecs.getincrementaldecoder("utf-8")()
    waiting = b""
    while True:
        raw = response.read(STREAM_CHUNK)
        if not raw:
            break
        if unzip is None:
            text = decode.decode(raw)
            if text:
                yield text
            continue
        raw, waiting = waiting + raw, b""
        while raw:
            if unzip.eof:
                # (what follows a member must be the next one: its first two bytes may come in the next piece)
                if len(raw) < len(GZIP_MAGIC):
                    waiting = raw
                    break
                if raw[:len(GZIP_MAGIC)] != GZIP_MAGIC:
                    raise ValueError("bytes after the zipped answer")
                unzip = zlib.decompressobj(16 + zlib.MAX_WBITS)
            for data in _unzipped(unzip, raw):
                text = decode.decode(data)
                if text:
                    yield text
            raw = unzip.unused_data if unzip.eof else b""
    if unzip is not None:
        try:
            text = decode.decode(unzip.flush())
        except zlib.error:
            raise ValueError("not gzip") from None
        if text:
            yield text
        if waiting:
            raise ValueError("bytes after the zipped answer")
        if not unzip.eof:
            raise EOFError("the zipped answer ended early")
    text = decode.decode(b"", final=True)
    if text:
        yield text


class _Reader:
    """JSON read from text that comes in pieces: one value at a time (json's raw_decode), the text read
    so far dropped as it is used up"""

    WHITE = " \t\n\r"

    def __init__(self, pieces):
        self.pieces, self.text, self.at, self.ended = pieces, "", 0, False
        self.decoder = json.JSONDecoder()

    def more(self):
        """the next piece added; False at the end"""
        piece = next(self.pieces, None)
        if piece is None:
            self.ended = True
            return False
        self.text, self.at = self.text[self.at:] + piece, 0
        return True

    def char(self):
        """the next character that is no white space (not taken); "" at the end"""
        while True:
            while self.at < len(self.text) and self.text[self.at] in self.WHITE:
                self.at += 1
            if self.at < len(self.text):
                return self.text[self.at]
            if not self.more():
                return ""

    def take(self, wanted):
        if self.char() != wanted:
            raise ValueError(f"expected {wanted!r}")
        self.at += 1

    def value(self):
        """the next value. One that ends just where the text read so far ends, or a number followed
        only by what a number may go on with ("1." of "1.5"), may go on in the next piece: it is read
        again with more."""
        self.char()
        while True:
            try:
                found, end = self.decoder.raw_decode(self.text, self.at)
            except json.JSONDecodeError:
                if self.ended or len(self.text) - self.at > VALUE_MOST or not self.more():
                    raise
                continue
            # (in JSON a number is never followed by what a number may go on with: only a cut one is)
            cut = end == len(self.text) or (isinstance(found, (int, float)) and not isinstance(found, bool)
                                            and self.text[end] in NUMBER_GOES_ON)
            if cut and not self.ended and len(self.text) - self.at <= VALUE_MOST and self.more():
                continue
            self.at = end
            return found

    def walk(self, key, each):
        """the object's list under key, each entry handed to each(); returns how many, None when the
        object has no such list. What each() raises comes out as _Each."""
        count = None
        self.take("{")
        if self.char() == "}":
            self.at += 1
            return count
        while True:
            name = self.value()
            if not isinstance(name, str):
                raise ValueError("a name that is no text")
            self.take(":")
            if name == key and self.char() == "[":
                self.at += 1
                count = 0
                if self.char() == "]":
                    self.at += 1
                else:
                    while True:
                        entry = self.value()
                        try:
                            each(entry)
                        except Exception as error:
                            raise _Each(error) from error
                        count += 1
                        if self.char() == ",":
                            self.at += 1
                            continue
                        self.take("]")
                        break
            else:
                self.value()
            if self.char() == ",":
                self.at += 1
                continue
            self.take("}")
            return count

    def finish(self):
        """the rest of the answer read: nothing but white space may follow the object"""
        if self.char() != "":
            raise ValueError("more after the answer's end")


def _unix(http_date):
    if not http_date:
        return None
    try:
        return int(email.utils.parsedate_to_datetime(http_date).timestamp())
    except (TypeError, ValueError):
        return None
